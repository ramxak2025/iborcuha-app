import { readFile } from "node:fs/promises";
import type { FastifyInstance, FastifyRequest } from "fastify";
import { z } from "zod";
import { accountFields, authenticate, checkCredentials, issueSession, revokeAccountSessions } from "./auth.js";
import { registerAdminClubs } from "./clubs.js";
import type { Config } from "./config.js";
import { equal } from "./crypto.js";
import { type Pool, one, transaction } from "./db.js";
import { conflict, forbidden, ok, param, parse, requireRow } from "./http.js";

const cookieName = "__Host-iborcuha_admin";
const paging = z.object({
  page: z.coerce.number().int().min(1).max(10_000).default(1),
  limit: z.coerce.number().int().min(1).max(100).default(25),
  search: z.string().trim().max(120).optional(),
});
const html = new URL("../../admin/", import.meta.url);

export function registerAdmin(app: FastifyInstance, pool: Pool, config: Config) {
  function assertOrigin(req: FastifyRequest) {
    if (req.headers.origin !== config.publicOrigin.origin) throw forbidden();
  }
  async function admin(req: FastifyRequest, mutation = false) {
    const actor = await authenticate(pool, req.cookies[cookieName], "admin");
    if (mutation) {
      assertOrigin(req);
      const submitted = req.headers["x-csrf-token"];
      if (!actor.csrfToken || typeof submitted !== "string" || !equal(submitted, actor.csrfToken)) throw forbidden();
    }
    return actor;
  }
  for (const asset of [
    { path: "/admin", file: "index.html", type: "text/html; charset=utf-8" },
    { path: "/admin/ui.js", file: "ui.js", type: "text/javascript; charset=utf-8" },
    { path: "/admin/ui.css", file: "ui.css", type: "text/css; charset=utf-8" },
    { path: "/admin/brand/logo-primary.svg", file: "brand/logo-primary.svg", type: "image/svg+xml" },
    { path: "/admin/brand/logo-reverse.svg", file: "brand/logo-reverse.svg", type: "image/svg+xml" },
    { path: "/admin/brand/favicon.ico", file: "brand/favicon.ico", type: "image/x-icon" },
    { path: "/admin/brand/golos-text.woff2", file: "brand/golos-text.woff2", type: "font/woff2" },
    { path: "/support", file: "support.html", type: "text/html; charset=utf-8" },
    { path: "/privacy", file: "privacy.html", type: "text/html; charset=utf-8" },
    { path: "/verify", file: "verify.html", type: "text/html; charset=utf-8" },
    { path: "/reset-password", file: "reset.html", type: "text/html; charset=utf-8" },
    { path: "/account-action.js", file: "account-action.js", type: "text/javascript; charset=utf-8" },
  ]) {
    app.get(asset.path, async (_req, reply) => reply.type(asset.type).send(await readFile(new URL(asset.file, html))));
  }

  app.post("/admin/login", { config: { rateLimit: { max: 8, timeWindow: "5 minutes" } } }, async (req, reply) => {
    assertOrigin(req);
    const user = await checkCredentials(pool, req.body, "admin");
    const { accessToken } = await issueSession(pool, user, "admin");
    const actor = await authenticate(pool, accessToken, "admin");
    await pool.query("INSERT INTO admin_audit (actor_id,action) VALUES ($1,'owner_login')", [actor.id]);
    return reply.setCookie(cookieName, accessToken, {
      path: "/", secure: true, httpOnly: true, sameSite: "strict", maxAge: 8 * 60 * 60,
    }).send({ name: actor.name, csrfToken: actor.csrfToken });
  });
  app.get("/admin/session", async req => {
    const actor = await admin(req);
    return { name: actor.name, csrfToken: actor.csrfToken };
  });
  app.post("/admin/logout", async (req, reply) => {
    const actor = await admin(req, true);
    await transaction(pool, async db => {
      await db.query("UPDATE sessions_auth SET revoked_at=now() WHERE id=$1", [actor.sessionId]);
      await db.query("INSERT INTO admin_audit (actor_id,action) VALUES ($1,'owner_logout')", [actor.id]);
    });
    return reply.clearCookie(cookieName, { path: "/", secure: true, httpOnly: true, sameSite: "strict" }).send(ok);
  });
  app.get("/admin/summary", async req => {
    await admin(req);
    const counters = await one(pool, `SELECT
      (SELECT count(*)::int FROM accounts WHERE deleted_at IS NULL) AS accounts,
      (SELECT count(*)::int FROM accounts WHERE is_coach AND verified_at IS NOT NULL AND disabled_at IS NULL AND deleted_at IS NULL) AS coaches,
      (SELECT count(*)::int FROM accounts WHERE disabled_at IS NOT NULL AND deleted_at IS NULL) AS disabled,
      (SELECT count(*)::int FROM accounts WHERE verified_at IS NULL AND deleted_at IS NULL) AS unverified,
      (SELECT count(*)::int FROM training_groups WHERE archived_at IS NULL) AS groups,
      (SELECT count(*)::int FROM clubs WHERE archived_at IS NULL) AS clubs,
      (SELECT count(*)::int FROM training_sessions WHERE status='scheduled') AS sessions,
      (SELECT count(*)::int FROM delivery_outbox WHERE channel='mail' AND delivered_at IS NULL AND discarded_at IS NULL) AS "mailPending",
      (SELECT count(*)::int FROM delivery_outbox WHERE channel='push' AND delivered_at IS NULL AND discarded_at IS NULL) AS "pushPending",
      (SELECT count(*)::int FROM delivery_outbox WHERE last_error IS NOT NULL
        AND created_at>=now()-interval '1 day' AND delivered_at IS NULL) AS "deliveryErrors"`);
    return { ...counters, smtpConfigured: Boolean(config.smtpUrl && config.mailFrom), apnsConfigured: Boolean(config.apns) };
  });
  app.get("/admin/users", async req => {
    await admin(req);
    const { page, limit, search } = parse(paging, req.query);
    const { rows } = await pool.query(`SELECT ${accountFields},a.disabled_at AS "disabledAt",a.deleted_at AS "deletedAt"
      FROM accounts a WHERE ($3::text IS NULL OR strpos(lower(a.email),lower($3))>0 OR strpos(lower(a.name),lower($3))>0)
      ORDER BY a.created_at DESC,a.id LIMIT $1 OFFSET $2`, [limit + 1, (page - 1) * limit, search || null]);
    return { items: rows.slice(0, limit), page, hasMore: rows.length > limit };
  });
  app.patch("/admin/users/:id", async req => {
    const actor = await admin(req, true);
    const targetId = param(req, "id");
    const { disabled } = parse(z.object({ disabled: z.boolean() }), req.body);
    return transaction(pool, async db => {
      const current = requireRow(await one(db, "SELECT is_superadmin,disabled_at FROM accounts WHERE id=$1 AND deleted_at IS NULL FOR UPDATE", [targetId]));
      if (current.is_superadmin) throw conflict("Аккаунт владельца управляется через сервер");
      if (Boolean(current.disabled_at) !== disabled) {
        await db.query("UPDATE accounts SET disabled_at=CASE WHEN $2 THEN now() END WHERE id=$1", [targetId, disabled]);
        if (disabled) await revokeAccountSessions(db, targetId);
        await db.query("INSERT INTO admin_audit (actor_id,target_id,action) VALUES ($1,$2,$3)",
          [actor.id, targetId, disabled ? "account_disabled" : "account_enabled"]);
      }
      return one(db, `SELECT ${accountFields},a.disabled_at AS "disabledAt" FROM accounts a WHERE a.id=$1`, [targetId]);
    });
  });
  app.get("/admin/audit", async req => {
    await admin(req);
    const { page, limit } = parse(paging, req.query);
    const { rows } = await pool.query(`SELECT t.id,t.action,t.created_at AS "createdAt",
      actor.name AS "actorName",target.name AS "targetName",target.id AS "targetId",c.name AS "clubName"
      FROM admin_audit t JOIN accounts actor ON actor.id=t.actor_id LEFT JOIN accounts target ON target.id=t.target_id
      LEFT JOIN clubs c ON c.id=t.club_id
      ORDER BY t.id DESC LIMIT $1 OFFSET $2`, [limit + 1, (page - 1) * limit]);
    return { items: rows.slice(0, limit), page, hasMore: rows.length > limit };
  });
  registerAdminClubs(app, pool, admin);
}
