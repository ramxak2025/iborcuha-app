import type { FastifyInstance, FastifyRequest } from "fastify";
import { z } from "zod";
import type { Config } from "./config.js";
import { digest, equal, passwordHash, seal, token, verifyPassword } from "./crypto.js";
import { type DB, one, type Pool, transaction } from "./db.js";
import { ApiError, conflict, forbidden, invalid, ok, parse, role, title, unauthorized } from "./http.js";

export interface Account {
  id: string;
  email: string;
  name: string;
  phone: string | null;
  isCoach: boolean;
  isSuperadmin: boolean;
  preferredRole: "athlete" | "coach";
  verifiedAt: Date | null;
  createdAt: Date;
}
interface AccountRecord extends Account {
  passwordHash: string;
  disabledAt: Date | null;
  deletedAt: Date | null;
}
export interface Actor extends Account {
  sessionId: string;
  csrfToken: string | null;
}

export const accountFields = `a.id, a.email, a.name, a.phone, a.is_coach AS "isCoach",
  a.is_superadmin AS "isSuperadmin", a.preferred_role AS "preferredRole",
  a.verified_at AS "verifiedAt", a.created_at AS "createdAt"`;
const privateFields = `a.password_hash AS "passwordHash", a.disabled_at AS "disabledAt", a.deleted_at AS "deletedAt"`;
export const email = z.string().trim().toLowerCase().pipe(z.email().max(254));
export const password = z.string().min(10).max(128);
const loginPassword = z.string().min(1).max(128);
const opaque = z.string().regex(/^[A-Za-z0-9_-]{43}$/);
const refreshBody = z.object({ refreshToken: opaque });
export const credentials = z.object({ email, password: loginPassword });
const loginThrottle = { config: { rateLimit: { max: 12, timeWindow: "1 minute" } } };
const mailThrottle = { config: { rateLimit: { max: 5, timeWindow: "5 minutes" } } };

function publicAccount(record: AccountRecord): Account {
  const { passwordHash: _password, disabledAt: _disabled, deletedAt: _deleted, ...account } = record;
  return account;
}

async function accountByEmail(db: DB, address: string, lock = false) {
  return one<AccountRecord>(db, `SELECT ${accountFields}, ${privateFields}
    FROM accounts a WHERE a.email = $1 ${lock ? "FOR UPDATE" : ""}`, [address]);
}

export async function checkCredentials(pool: Pool, body: unknown, channel: "native" | "admin") {
  const input = parse(credentials, body);
  const account = await accountByEmail(pool, input.email);
  let hash = account?.passwordHash;
  if (account && !account.verifiedAt && !account.disabledAt) {
    const pending = await one<{ hash: string }>(pool, `SELECT registration_password_hash AS hash FROM auth_tokens
      WHERE account_id=$1 AND purpose='verify' AND used_at IS NULL AND expires_at>now()
      ORDER BY expires_at DESC,digest LIMIT 1`, [account.id]);
    hash = pending?.hash;
  }
  const valid = await verifyPassword(input.password, hash);
  if (!account || !valid || account.disabledAt || account.deletedAt) {
    throw new ApiError(401, "INVALID_CREDENTIALS", "Проверьте электронную почту и пароль");
  }
  if (!account.verifiedAt) {
    throw new ApiError(403, "EMAIL_UNVERIFIED", "Подтвердите электронную почту по ссылке из письма");
  }
  if (channel === "admin" && !account.isSuperadmin) throw forbidden();
  return account;
}

export async function authenticate(db: DB, raw: string | undefined, channel: "native" | "admin") {
  if (!raw || !opaque.safeParse(raw).success) throw unauthorized();
  const actor = await one<Actor>(db, `SELECT ${accountFields}, s.id AS "sessionId", s.csrf_token AS "csrfToken"
    FROM access_tokens t JOIN sessions_auth s ON s.id=t.session_id JOIN accounts a ON a.id=s.account_id
    WHERE t.digest=$1 AND s.channel=$2 AND t.expires_at>now() AND s.expires_at>now()
      AND s.revoked_at IS NULL AND a.verified_at IS NOT NULL AND a.disabled_at IS NULL AND a.deleted_at IS NULL`,
  [digest(raw), channel]);
  if (!actor) throw unauthorized();
  if (channel === "admin" && !actor.isSuperadmin) throw forbidden();
  return actor;
}

export function nativeActor(db: DB, req: FastifyRequest) {
  const bearer = req.headers.authorization?.match(/^Bearer (\S+)$/i);
  return authenticate(db, bearer?.[1], "native");
}

export function coach(actor: Actor) {
  if (!actor.isCoach) throw forbidden();
  return actor.id;
}

export async function issueSession(pool: Pool, account: AccountRecord, channel: "native" | "admin") {
  return transaction(pool, async db => {
    const current = await accountByEmail(db, account.email, true);
    if (!current || current.id !== account.id || current.passwordHash !== account.passwordHash ||
        current.disabledAt || current.deletedAt || !current.verifiedAt) throw unauthorized();
    if (channel === "admin" && !current.isSuperadmin) throw forbidden();

    const csrfToken = channel === "admin" ? token() : null;
    const lifetime = channel === "admin" ? "8 hours" : "30 days";
    const session = await one<{ id: string }>(db, `INSERT INTO sessions_auth
      (account_id,channel,csrf_token,expires_at) VALUES ($1,$2,$3,now()+$4::interval) RETURNING id`,
    [current.id, channel, csrfToken, lifetime]);
    const sessionId = session!.id;
    const accessToken = await issueAccess(db, sessionId, channel === "admin" ? lifetime : "15 minutes");
    const refreshToken = channel === "native" ? await issueRefresh(db, sessionId) : undefined;
    return { accessToken, refreshToken, user: publicAccount(current) };
  });
}
async function issueAccess(db: DB, sessionId: string, lifetime: string) {
  const raw = token();
  await db.query("INSERT INTO access_tokens (digest,session_id,expires_at) VALUES ($1,$2,now()+$3::interval)",
    [digest(raw), sessionId, lifetime]);
  return raw;
}
async function issueRefresh(db: DB, sessionId: string) {
  const raw = token();
  await db.query("INSERT INTO refresh_tokens (digest,session_id) VALUES ($1,$2)", [digest(raw), sessionId]);
  return raw;
}
export async function revokeAccountSessions(db: DB, id: string) {
  await db.query("UPDATE sessions_auth SET revoked_at=now() WHERE account_id=$1 AND revoked_at IS NULL", [id]);
  await db.query("DELETE FROM devices WHERE account_id=$1", [id]);
}

async function rotate(pool: Pool, raw: string) {
  const result = await transaction(pool, async db => {
    const row = await one<AccountRecord & { sessionId: string; rotated: boolean }>(db, `SELECT ${accountFields},
        ${privateFields}, s.id AS "sessionId", t.rotated_at IS NOT NULL AS rotated
      FROM refresh_tokens t JOIN sessions_auth s ON s.id=t.session_id JOIN accounts a ON a.id=s.account_id
      WHERE t.digest=$1 AND s.channel='native' AND s.revoked_at IS NULL AND s.expires_at>now()
      FOR UPDATE OF t,s`, [digest(raw)]);
    if (!row || row.deletedAt || row.disabledAt || !row.verifiedAt) return undefined;
    if (row.rotated) {
      await db.query("UPDATE sessions_auth SET revoked_at=now() WHERE id=$1", [row.sessionId]);
      await db.query("DELETE FROM devices WHERE session_id=$1", [row.sessionId]);
      return undefined;
    }
    await db.query("UPDATE refresh_tokens SET rotated_at=now() WHERE digest=$1", [digest(raw)]);
    await db.query("DELETE FROM access_tokens WHERE session_id=$1", [row.sessionId]);
    const accessToken = await issueAccess(db, row.sessionId, "15 minutes");
    const refreshToken = await issueRefresh(db, row.sessionId);
    const { sessionId: _sessionId, rotated: _rotated, ...account } = row;
    return { accessToken, refreshToken, user: publicAccount(account) };
  });
  if (!result) throw unauthorized();
  return result;
}

interface RegistrationAttempt {
  attempt_digest: string;
  registration_password_hash: string;
  registration_name: string;
  registration_is_coach: boolean;
}

const attemptFields = "attempt_digest,registration_password_hash,registration_name,registration_is_coach";
const clearAttempt = `attempt_digest=NULL,registration_password_hash=NULL,registration_name=NULL,registration_is_coach=NULL`;

async function invalidateMail(db: DB, accountId: string, purpose: "verify" | "reset", tokenDigest?: string) {
  await db.query(`UPDATE auth_tokens SET used_at=now(),${clearAttempt}
    WHERE account_id=$1 AND purpose=$2 AND used_at IS NULL AND ($3::text IS NULL OR digest=$3)`,
  [accountId, purpose, tokenDigest]);
  await db.query(`UPDATE delivery_outbox SET discarded_at=now(),payload='{}'
    WHERE account_id=$1 AND channel='mail' AND payload->>'purpose'=$2
      AND ($3::text IS NULL OR payload->>'tokenDigest'=$3)
      AND delivered_at IS NULL AND discarded_at IS NULL`, [accountId, purpose, tokenDigest]);
}

async function queueMail(db: DB, config: Config, accountId: string, attempt?: RegistrationAttempt) {
  const raw = token();
  const tokenDigest = digest(raw);
  const purpose = attempt ? "verify" : "reset";
  const lifetime = attempt ? "24 hours" : "30 minutes";
  await db.query(`INSERT INTO auth_tokens (digest,account_id,purpose,expires_at,${attemptFields})
    VALUES ($1,$2,$3,now()+$4::interval,$5,$6,$7,$8)`,
  [tokenDigest, accountId, purpose, lifetime, attempt?.attempt_digest, attempt?.registration_password_hash,
    attempt?.registration_name, attempt?.registration_is_coach]);
  await db.query(`INSERT INTO delivery_outbox (channel,account_id,payload,expires_at)
    VALUES ('mail',$1,$2,now()+$3::interval)`,
  [accountId, JSON.stringify({ purpose, tokenDigest, sealedToken: seal(config.secret, raw) }), lifetime]);
}

const verificationBody = z.object({
  token: opaque, registrationAttempt: opaque.optional(), password: loginPassword.optional(),
});
type VerificationProof = z.infer<typeof verificationBody>;
type TokenAction = ({ purpose: "verify" } & VerificationProof) | { purpose: "reset"; token: string; password: string };

async function requireVerificationProof(pending: RegistrationAttempt, proof: VerificationProof) {
  if (proof.registrationAttempt && equal(digest(proof.registrationAttempt), pending.attempt_digest)) return;
  if (proof.password) {
    if (await verifyPassword(proof.password, pending.registration_password_hash)) return;
    throw new ApiError(403, "INVALID_VERIFICATION_PASSWORD",
      "Введите пароль, который указали при регистрации по этой ссылке");
  }
  if (proof.registrationAttempt) {
    throw new ApiError(403, "VERIFICATION_ATTEMPT_MISMATCH",
      "Ссылка относится к другой заявке. Откройте актуальное письмо или введите пароль из этой заявки");
  }
  throw new ApiError(428, "VERIFICATION_PROOF_REQUIRED",
    "Откройте ссылку в Matori на устройстве регистрации или введите пароль, указанный при регистрации");
}

const invalidLink = () => invalid("Срок действия ссылки истёк. Запросите новое письмо");
async function consume(pool: Pool, action: TokenAction) {
  const { purpose } = action;
  const hashed = action.purpose === "reset" ? await passwordHash(action.password) : undefined;
  const tokenDigest = digest(action.token);
  return transaction(pool, async db => {
    const reference = await one<{ accountId: string }>(db,
      'SELECT account_id AS "accountId" FROM auth_tokens WHERE digest=$1 AND purpose=$2', [tokenDigest, purpose]);
    if (!reference) throw invalidLink();
    const account = await one<{ email: string; disabled_at: Date | null; deleted_at: Date | null; verified_at: Date | null }>(db,
      "SELECT email,disabled_at,deleted_at,verified_at FROM accounts WHERE id=$1 FOR UPDATE", [reference.accountId]);
    if (!account || account.disabled_at || account.deleted_at ||
        (purpose === "verify" ? account.verified_at : !account.verified_at)) throw invalidLink();
    const pending = await one<RegistrationAttempt>(db, `SELECT ${attemptFields} FROM auth_tokens
      WHERE digest=$1 AND purpose=$2 AND used_at IS NULL AND expires_at>now() FOR UPDATE`, [tokenDigest, purpose]);
    if (!pending) throw invalidLink();

    if (action.purpose === "verify") {
      await requireVerificationProof(pending, action);
      await db.query(`UPDATE accounts SET verified_at=now(),password_hash=$2,name=$3,is_coach=$4,preferred_role=$5
        WHERE id=$1`, [reference.accountId, pending.registration_password_hash, pending.registration_name,
        pending.registration_is_coach, pending.registration_is_coach ? "coach" : "athlete"]);
    } else {
      await db.query("UPDATE accounts SET password_hash=$2 WHERE id=$1", [reference.accountId, hashed]);
      await revokeAccountSessions(db, reference.accountId);
    }
    await invalidateMail(db, reference.accountId, purpose);
    return account.email;
  });
}

export function registerAuth(app: FastifyInstance, pool: Pool, config: Config) {
  function assertMailAvailable() {
    if (config.environment === "production" && (!config.smtpUrl || !config.mailFrom)) {
      throw new ApiError(503, "EMAIL_DELIVERY_UNAVAILABLE", "Отправка писем временно недоступна. Повторите позже");
    }
  }
  app.post("/auth/register", mailThrottle, async req => {
    assertMailAvailable();
    const body = parse(z.object({ email, password, name: title, isCoach: z.boolean() }), req.body);
    const hash = await passwordHash(body.password);
    const registrationAttempt = token();
    await transaction(pool, async db => {
      await db.query(`INSERT INTO accounts (email,password_hash,name)
        VALUES ($1,'','Аккаунт ожидает подтверждения') ON CONFLICT (email) DO NOTHING`, [body.email]);
      const account = await accountByEmail(db, body.email, true);
      if (account && !account.verifiedAt && !account.disabledAt && !account.deletedAt) {
        await queueMail(db, config, account.id, {
          attempt_digest: digest(registrationAttempt),
          registration_password_hash: hash,
          registration_name: body.name,
          registration_is_coach: body.isCoach,
        });
      }
    });
    return { verificationRequired: true, email: body.email, registrationAttempt };
  });
  app.post("/auth/login", loginThrottle, async req =>
    issueSession(pool, await checkCredentials(pool, req.body, "native"), "native"));
  app.post("/auth/refresh", { config: { rateLimit: { max: 240, timeWindow: "1 minute" } } },
    async req => rotate(pool, parse(refreshBody, req.body).refreshToken));
  app.post("/auth/logout", async req => {
    const { refreshToken } = parse(refreshBody, req.body);
    await pool.query(`WITH revoked AS (UPDATE sessions_auth s SET revoked_at=now()
      FROM refresh_tokens t WHERE t.digest=$1 AND t.session_id=s.id AND s.revoked_at IS NULL RETURNING s.id)
      DELETE FROM devices d USING revoked r WHERE d.session_id=r.id`, [digest(refreshToken)]);
    return ok;
  });
  const limitVerificationPassword = app.createRateLimit({
    max: 8, timeWindow: "5 minutes",
    keyGenerator: req => digest((req.body as VerificationProof).token),
  });
  app.post("/auth/verify", loginThrottle, async (req, reply) => {
    const proof = parse(verificationBody, req.body);
    if (proof.password) {
      const rate = await limitVerificationPassword(req);
      if (!rate.isAllowed && rate.isExceeded) {
        reply.header("Retry-After", rate.ttlInSeconds);
        throw new ApiError(429, "RATE_LIMITED", "Слишком много попыток. Повторите позже");
      }
    }
    const email = await consume(pool, { purpose: "verify", ...proof });
    return { ...ok, email };
  });
  app.post("/auth/reset-password", loginThrottle, async req => {
    const body = parse(z.object({ token: opaque, password }), req.body);
    await consume(pool, { purpose: "reset", ...body });
    return ok;
  });
  app.post("/auth/resend-verification", mailThrottle, async req => {
    assertMailAvailable();
    const body = parse(z.object({ email, registrationAttempt: opaque.optional() }), req.body);
    if (!body.registrationAttempt) return ok;
    const attemptDigest = digest(body.registrationAttempt);
    await transaction(pool, async db => {
      const account = await accountByEmail(db, body.email, true);
      if (!account || account.verifiedAt || account.disabledAt || account.deletedAt) return;
      const attempt = await one<RegistrationAttempt & { digest: string }>(db, `SELECT digest,${attemptFields}
        FROM auth_tokens WHERE account_id=$1 AND attempt_digest=$2 AND used_at IS NULL AND expires_at>now()`,
      [account.id, attemptDigest]);
      if (!attempt) return;
      await invalidateMail(db, account.id, "verify", attempt.digest);
      await queueMail(db, config, account.id, attempt);
    });
    return ok;
  });
  app.post("/auth/forgot-password", mailThrottle, async req => {
    assertMailAvailable();
    const body = parse(z.object({ email }), req.body);
    await transaction(pool, async db => {
      const account = await accountByEmail(db, body.email, true);
      if (!account || !account.verifiedAt || account.disabledAt || account.deletedAt) return;
      await invalidateMail(db, account.id, "reset");
      await queueMail(db, config, account.id);
    });
    return ok;
  });

  app.get("/me", async req => {
    const { sessionId: _session, csrfToken: _csrf, ...account } = await nativeActor(pool, req);
    return account;
  });
  app.patch("/me", async req => {
    const actor = await nativeActor(pool, req);
    const body = parse(z.object({
      name: title.optional(), phone: z.union([z.string().trim().max(32), z.null()]).optional(),
      isCoach: z.boolean().optional(), preferredRole: role.optional(),
    }), req.body);
    return transaction(pool, async db => {
      const previous = await one<Account>(db, `SELECT ${accountFields} FROM accounts a WHERE a.id=$1 FOR UPDATE`, [actor.id]);
      if (!previous) throw unauthorized();
      const isCoach = body.isCoach ?? previous.isCoach;
      const preferredRole = body.preferredRole ?? (isCoach ? previous.preferredRole : "athlete");
      if (preferredRole === "coach" && !isCoach) throw forbidden();
      if (previous.isCoach && !isCoach) {
        const active = await one(db, `SELECT 1 FROM connections WHERE coach_id=$1 AND revoked_at IS NULL
          UNION ALL SELECT 1 FROM training_groups WHERE coach_id=$1 AND archived_at IS NULL LIMIT 1`, [actor.id]);
        if (active) throw conflict("Сначала завершите работу с действующими группами и спортсменами");
      }
      return one<Account>(db, `UPDATE accounts a SET name=$2, phone=$3, is_coach=$4, preferred_role=$5, club_id=CASE WHEN $4 THEN club_id END
        WHERE id=$1 RETURNING ${accountFields}`,
      [actor.id, body.name ?? previous.name, body.phone === undefined ? previous.phone : body.phone || null,
        isCoach, preferredRole]);
    });
  });
  app.delete("/me", async req => {
    const actor = await nativeActor(pool, req);
    const body = parse(z.object({ password: loginPassword }), req.body);
    await transaction(pool, async db => {
      const account = await accountByEmail(db, actor.email, true);
      if (!account || !await verifyPassword(body.password, account.passwordHash)) {
        throw new ApiError(403, "INVALID_CREDENTIALS", "Введите текущий пароль");
      }
      if (account.isSuperadmin) throw conflict("Сначала снимите права владельца через сервер");
      await db.query(`UPDATE accounts SET email=NULL,
        name='Удалённый аккаунт', phone=NULL, password_hash='', verified_at=NULL,
        is_coach=false, club_id=NULL, preferred_role='athlete', deleted_at=now() WHERE id=$1`, [actor.id]);
      await revokeAccountSessions(db, actor.id);
      await db.query("DELETE FROM auth_tokens WHERE account_id=$1", [actor.id]);
      await db.query("DELETE FROM notification_settings WHERE account_id=$1", [actor.id]);
      await db.query("DELETE FROM progress_entries WHERE account_id=$1", [actor.id]);
      await db.query("DELETE FROM announcement_reads WHERE account_id=$1", [actor.id]);
      await db.query(`UPDATE financial_keys SET response=jsonb_set(response,'{athleteName}',to_jsonb('Удалённый аккаунт'::text))
        WHERE response->>'athleteId'=$1`, [actor.id]);
      await db.query(`UPDATE financial_keys SET response=jsonb_set(response,'{coachName}',to_jsonb('Удалённый аккаунт'::text))
        WHERE coach_id=$1 AND response ? 'coachName'`, [actor.id]);
      await db.query("DELETE FROM materials WHERE coach_id=$1", [actor.id]);
      await db.query("DELETE FROM material_category_redirects WHERE coach_id=$1", [actor.id]);
      await db.query("DELETE FROM material_categories WHERE coach_id=$1", [actor.id]);
      await db.query("DELETE FROM announcements WHERE coach_id=$1", [actor.id]);
      await db.query(`UPDATE delivery_outbox SET discarded_at=now(),payload='{}'
        WHERE account_id=$1 AND delivered_at IS NULL AND discarded_at IS NULL`, [actor.id]);
      await db.query("UPDATE invitations SET revoked_at=now() WHERE coach_id=$1 AND revoked_at IS NULL", [actor.id]);
      await db.query(`UPDATE connections SET revoked_at=now()
        WHERE (coach_id=$1 OR athlete_id=$1) AND revoked_at IS NULL`, [actor.id]);
      await db.query("DELETE FROM group_members WHERE coach_id=$1 OR athlete_id=$1", [actor.id]);
      await db.query("UPDATE training_groups SET archived_at=now() WHERE coach_id=$1 AND archived_at IS NULL", [actor.id]);
    });
    return ok;
  });
}
