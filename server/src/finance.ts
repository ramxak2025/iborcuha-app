import type { FastifyInstance } from "fastify";
import { z } from "zod";
import { coach, nativeActor } from "./auth.js";
import type { Config } from "./config.js";
import { digest } from "./crypto.js";
import { type DB, one, type Pool, transaction } from "./db.js";
import { activeConnection, ownedGroup } from "./groups.js";
import { conflict, date, instant, invalid, nonnegativeMoney, note, parse, positiveMoney, readRole, requireRow, title, uuid } from "./http.js";
import { enqueuePush } from "./notifications.js";

const membershipInput = z.object({
  athleteId: uuid, groupId: uuid.optional(), title,
  type: z.enum(["period", "visits"]), priceMinor: nonnegativeMoney,
  startsOn: date, endsOn: date.optional(), visitsTotal: z.number().int().min(1).max(10_000).optional(),
  paymentAmountMinor: nonnegativeMoney, paidAt: instant.optional(), note: note.optional(),
});
const paymentInput = z.object({ membershipId: uuid, amountMinor: positiveMoney, paidAt: instant, note });
const membershipSelect = `SELECT m.id,m.athlete_id AS "athleteId",a.name AS "athleteName",
  m.coach_id AS "coachId",c.name AS "coachName",m.group_id AS "groupId",m.title,m.type,
  m.price_minor AS "priceMinor",'RUB' AS currency,m.starts_on::text AS "startsOn",m.ends_on::text AS "endsOn",
  m.visits_total AS "visitsTotal", m.visits_remaining AS "visitsRemaining",
  CASE
    WHEN m.ends_on < (now() AT TIME ZONE $2::text)::date THEN 'expired'
    WHEN m.starts_on > (now() AT TIME ZONE $2::text)::date THEN 'upcoming'
    WHEN m.visits_remaining = 0 THEN 'exhausted'
    ELSE 'active'
  END AS status
  FROM memberships m JOIN accounts a ON a.id=m.athlete_id JOIN accounts c ON c.id=m.coach_id`;
const paymentSelect = `SELECT p.id,p.membership_id AS "membershipId",p.athlete_id AS "athleteId",
  a.name AS "athleteName",p.amount_minor AS "amountMinor",'RUB' AS currency,p.paid_at AS "paidAt",p.note
  FROM payments p JOIN accounts a ON a.id=p.athlete_id`;

async function idempotent(
  db: DB, coachId: string, operation: string, key: string, request: unknown, run: () => Promise<object>,
) {
  const requestDigest = digest(JSON.stringify(request));
  await db.query(`INSERT INTO financial_keys (coach_id,operation,key,request_digest)
    VALUES ($1,$2,$3,$4) ON CONFLICT DO NOTHING`, [coachId, operation, key, requestDigest]);
  const existing = requireRow(await one<{ request_digest: string; response: object | null }>(db, `SELECT request_digest,response
    FROM financial_keys WHERE coach_id=$1 AND operation=$2 AND key=$3 FOR UPDATE`, [coachId, operation, key]));
  if (existing.request_digest !== requestDigest) throw conflict("Этот ключ операции уже использован для других данных");
  if (existing.response) return existing.response;
  const response = await run();
  await db.query(`UPDATE financial_keys SET response=$4::jsonb WHERE coach_id=$1 AND operation=$2 AND key=$3`,
    [coachId, operation, key, JSON.stringify(response)]);
  return response;
}

async function recordPayment(db: DB, coachId: string, athleteId: string, membershipId: string,
  amountMinor: number, paidAt: string | undefined, note: string) {
  const payment = requireRow(await one<{ id: string }>(db, `INSERT INTO payments
    (membership_id,coach_id,athlete_id,amount_minor,paid_at,note)
    VALUES ($1,$2,$3,$4,COALESCE($5::timestamptz,now()),$6) RETURNING id`,
  [membershipId, coachId, athleteId, amountMinor, paidAt, note]));
  if (amountMinor > 0) {
    await enqueuePush(db, "payments", {
      title: "Тренер записал оплату", body: "Запись об оплате доступна в приложении", resourceId: payment.id,
    }, "SELECT $1::uuid AS account_id", [athleteId]);
  }
  return payment.id;
}

export function registerFinance(app: FastifyInstance, pool: Pool, config: Config) {
  const timezone = config.businessTimeZone ?? "Europe/Moscow";
  for (const resource of ["memberships", "payments"] as const) {
    app.get(`/${resource}`, async req => {
      const actor = await nativeActor(pool, req);
      const role = readRole(req);
      if (role === "coach") coach(actor);
      const side = role === "coach" ? "coach_id" : "athlete_id";
      const query = resource === "memberships" ? `${membershipSelect} WHERE m.${side}=$1 ORDER BY m.starts_on DESC,m.id`
        : `${paymentSelect} WHERE p.${side}=$1 ORDER BY p.paid_at DESC,p.id`;
      const { rows } = await pool.query(query, resource === "memberships" ? [actor.id, timezone] : [actor.id]);
      return { items: rows };
    });
  }

  app.post("/memberships", async req => {
    const coachId = coach(await nativeActor(pool, req));
    const key = parse(uuid, req.headers["idempotency-key"]);
    const input = parse(membershipInput, req.body);
    if (input.endsOn && input.endsOn < input.startsOn) throw invalid("Окончание абонемента раньше начала");
    if (input.type === "period" && (!input.endsOn || input.visitsTotal !== undefined)) {
      throw invalid("Укажите дату окончания абонемента по сроку");
    }
    if (input.type === "visits" && input.visitsTotal === undefined) throw invalid("Укажите количество посещений");
    return transaction(pool, db => idempotent(db, coachId, "membership", key, input, async () => {
      if (input.groupId) await ownedGroup(db, input.groupId, coachId, true);
      await activeConnection(db, coachId, input.athleteId, true);
      if (input.groupId) {
        requireRow(await one(db, "SELECT 1 FROM group_members WHERE group_id=$1 AND athlete_id=$2",
          [input.groupId, input.athleteId]));
      }
      const membership = requireRow(await one<{ id: string }>(db, `INSERT INTO memberships
        (coach_id,athlete_id,group_id,title,type,price_minor,starts_on,ends_on,visits_total,visits_remaining)
        VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$9) RETURNING id`, [
        coachId, input.athleteId, input.groupId, input.title, input.type, input.priceMinor,
        input.startsOn, input.endsOn, input.visitsTotal,
      ]));
      await recordPayment(db, coachId, input.athleteId, membership.id, input.paymentAmountMinor, input.paidAt, input.note ?? "");
      return requireRow(await one(db, `${membershipSelect} WHERE m.id=$1 AND m.coach_id=$3`, [membership.id, timezone, coachId]));
    }));
  });

  app.post("/payments", async req => {
    const coachId = coach(await nativeActor(pool, req));
    const key = parse(uuid, req.headers["idempotency-key"]);
    const input = parse(paymentInput, req.body);
    return transaction(pool, db => idempotent(db, coachId, "payment", key, input, async () => {
      const membership = requireRow(await one<{ athlete_id: string }>(db,
        "SELECT athlete_id FROM memberships WHERE id=$1 AND coach_id=$2", [input.membershipId, coachId]));
      const id = await recordPayment(db, coachId, membership.athlete_id, input.membershipId,
        input.amountMinor, input.paidAt, input.note);
      return requireRow(await one(db, `${paymentSelect} WHERE p.id=$1 AND p.coach_id=$2`, [id, coachId]));
    }));
  });
}
