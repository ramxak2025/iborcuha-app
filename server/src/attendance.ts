import type { FastifyInstance } from "fastify";
import { z } from "zod";
import { coach, nativeActor } from "./auth.js";
import type { Config } from "./config.js";
import { equal, hmac } from "./crypto.js";
import { type DB, one, type Pool, transaction } from "./db.js";
import { activeConnection, ownedGroup } from "./groups.js";
import { conflict, detail, forbidden, instant, invalid, missing, param, parse, readRole, requireRow, uuid } from "./http.js";
import { enqueuePush } from "./notifications.js";

const sessionInput = z.object({ groupId: uuid, startsAt: instant, endsAt: instant, location: detail });
const statusInput = z.enum(["scheduled", "cancelled"]);
const dateRange = z.object({ from: instant.optional(), to: instant.optional() });
const rosterRecipients = `SELECT m.athlete_id AS account_id FROM group_members m JOIN connections c
  ON c.coach_id=m.coach_id AND c.athlete_id=m.athlete_id
  WHERE m.group_id=$1 AND c.revoked_at IS NULL`;
const day = 86_400_000;
interface TrainingRecord {
  id: string;
  coach_id: string;
  group_id: string;
  location: string;
  starts_at: Date;
  ends_at: Date;
  status: "scheduled" | "cancelled";
}
interface Mark { present: boolean; charged_membership_id: string | null; accounting: string; }

const sessionSelect = `SELECT s.id,s.group_id AS "groupId",g.name AS "groupName",s.coach_id AS "coachId",
  a.name AS "coachName",g.sport,s.starts_at AS "startsAt",s.ends_at AS "endsAt",s.location,s.status,
  (SELECT count(*)::int FROM attendance t WHERE t.session_id=s.id AND t.present) AS "attendanceCount",
  EXISTS (SELECT 1 FROM attendance t WHERE t.session_id=s.id AND t.athlete_id=$1 AND t.present) AS "isPresent"
  FROM training_sessions s JOIN training_groups g ON g.id=s.group_id JOIN accounts a ON a.id=s.coach_id`;

async function lockedSession(db: DB, id: string, coachId?: string) {
  return requireRow(await one<TrainingRecord>(db, `SELECT * FROM training_sessions
    WHERE id=$1 AND ($2::uuid IS NULL OR coach_id=$2) FOR UPDATE`, [id, coachId]));
}

async function reverse(db: DB, session: TrainingRecord, athleteId: string, mark: Mark) {
  if (!mark.present) return;
  await db.query(`UPDATE attendance SET present=false,accounting='absent',charged_membership_id=NULL,updated_at=now()
    WHERE session_id=$1 AND athlete_id=$2`, [session.id, athleteId]);
  if (mark.charged_membership_id) {
    await db.query("UPDATE memberships SET visits_remaining=visits_remaining+1 WHERE id=$1", [mark.charged_membership_id]);
    await db.query(`INSERT INTO visit_ledger (session_id,coach_id,athlete_id,membership_id,delta)
      VALUES ($1,$2,$3,$4,1)`, [session.id, session.coach_id, athleteId, mark.charged_membership_id]);
  }
}

async function eligibleMembership(db: DB, session: TrainingRecord, athleteId: string, timezone: string) {
  return one<{ id: string; type: "period" | "visits" }>(db, `SELECT id,type FROM memberships
    WHERE coach_id=$1 AND athlete_id=$2 AND (group_id=$3 OR group_id IS NULL)
    AND starts_on<=($4::timestamptz AT TIME ZONE $5::text)::date
    AND (ends_on IS NULL OR ends_on>=($4::timestamptz AT TIME ZONE $5::text)::date)
    AND (type='period' OR visits_remaining>0)
    ORDER BY (type='period') DESC,(group_id IS NOT NULL) DESC,ends_on ASC NULLS LAST,starts_on ASC,id
    LIMIT 1 FOR UPDATE`, [session.coach_id, athleteId, session.group_id, session.starts_at, timezone]);
}

async function setMark(db: DB, session: TrainingRecord, athleteId: string, present: boolean, timezone: string) {
  if (athleteId === session.coach_id) throw forbidden();
  const previous = await one<Mark>(db, "SELECT * FROM attendance WHERE session_id=$1 AND athlete_id=$2",
    [session.id, athleteId]);
  if (!present && previous) {
    await reverse(db, session, athleteId, previous);
    return;
  }
  if (present && session.status === "cancelled") throw conflict("Занятие отменено");
  // Group mutations acquire the group row before updating roster; disconnect acquires the connection.
  const group = await one(db, "SELECT id FROM training_groups WHERE id=$1 AND archived_at IS NULL FOR SHARE",
    [session.group_id]);
  if (!group) throw missing();
  await activeConnection(db, session.coach_id, athleteId, true);
  requireRow(await one(db, "SELECT 1 FROM group_members WHERE group_id=$1 AND athlete_id=$2",
    [session.group_id, athleteId]));
  if (!present || previous?.present) return;

  const membership = await eligibleMembership(db, session, athleteId, timezone);
  const chargedId = membership?.type === "visits" ? membership.id : null;
  await db.query(`INSERT INTO attendance (session_id,coach_id,athlete_id,present,accounting,charged_membership_id)
    VALUES ($1,$2,$3,true,$4,$5) ON CONFLICT (session_id,athlete_id) DO UPDATE
    SET present=true,accounting=EXCLUDED.accounting,charged_membership_id=EXCLUDED.charged_membership_id,updated_at=now()`,
  [session.id, session.coach_id, athleteId, chargedId ? "visit" : membership ? "period" : "uncharged", chargedId]);
  if (chargedId) {
    await db.query("UPDATE memberships SET visits_remaining=visits_remaining-1 WHERE id=$1", [chargedId]);
    await db.query(`INSERT INTO visit_ledger (session_id,coach_id,athlete_id,membership_id,delta)
      VALUES ($1,$2,$3,$4,-1)`, [session.id, session.coach_id, athleteId, chargedId]);
  }
}

const membersSelect = `SELECT a.id AS "athleteId",a.name,COALESCE(t.present,false) AS present,
  COALESCE(t.accounting,'absent') AS accounting,COALESCE(charged.visits_remaining,available.visits_remaining) AS "remainingVisits"
  FROM accounts a
  LEFT JOIN attendance t ON t.athlete_id=a.id AND t.session_id=$1
  LEFT JOIN memberships charged ON charged.id=t.charged_membership_id
  LEFT JOIN LATERAL (
     SELECT m.visits_remaining FROM memberships m WHERE m.coach_id=$2 AND m.athlete_id=a.id
       AND m.type='visits' AND (m.group_id IS NULL OR m.group_id=$3)
       AND m.starts_on<=($4::timestamptz AT TIME ZONE $5::text)::date
       AND (m.ends_on IS NULL OR m.ends_on>=($4::timestamptz AT TIME ZONE $5::text)::date)
     ORDER BY (m.group_id IS NOT NULL) DESC,(m.visits_remaining>0) DESC,m.ends_on ASC NULLS LAST,m.starts_on,m.id LIMIT 1
  ) available ON true`;

function memberArgs(session: TrainingRecord, timezone: string) {
  return [session.id, session.coach_id, session.group_id, session.starts_at, timezone];
}

function assertSchedule(startsAt: string | Date, endsAt: string | Date) {
  if (new Date(endsAt).getTime() <= new Date(startsAt).getTime()) {
    throw invalid("Окончание должно быть позже начала занятия");
  }
}

function qrToken(config: Config, id: string, expiry: number) {
  const payload = `attendance-v1.${id}.${expiry}`;
  return `${payload}.${hmac(config.secret, payload)}`;
}

function qrSession(config: Config, raw: string) {
  const parts = raw.split(".");
  const [, id, expiresAt] = parts;
  const expiry = Number(expiresAt);
  if (parts.length !== 4 || !uuid.safeParse(id).success ||
      !Number.isSafeInteger(expiry) || expiry * 1000 <= Date.now() ||
      !equal(raw, qrToken(config, id, expiry))) {
    throw invalid("QR-код недействителен или просрочен. Попросите тренера обновить его");
  }
  return { id, expiry };
}

export function registerAttendance(app: FastifyInstance, pool: Pool, config: Config) {
  const timezone = config.businessTimeZone ?? "Europe/Moscow";
  app.get("/sessions", async req => {
    const actor = await nativeActor(pool, req);
    const role = readRole(req);
    if (role === "coach") coach(actor);
    const body = parse(dateRange, req.query);
    const from = body.from ? new Date(body.from) : new Date(Date.now() - 7 * day);
    const to = body.to ? new Date(body.to) : new Date(from.getTime() + 38 * day);
    if (+to <= +from || +to - +from > 120 * day) throw invalid("Выберите период не более 120 дней");
    const scope = role === "coach" ? "s.coach_id=$1" : `(
      EXISTS (SELECT 1 FROM attendance t WHERE t.session_id=s.id AND t.athlete_id=$1)
      OR (g.archived_at IS NULL AND a.disabled_at IS NULL AND a.deleted_at IS NULL AND a.is_coach AND EXISTS (
        SELECT 1 FROM group_members m JOIN connections c ON c.coach_id=m.coach_id AND c.athlete_id=m.athlete_id
        WHERE m.group_id=s.group_id AND m.athlete_id=$1 AND c.revoked_at IS NULL)))`;
    const { rows } = await pool.query(`${sessionSelect} WHERE s.starts_at>=$2 AND s.starts_at<$3 AND ${scope}
      ORDER BY s.starts_at,s.id`, [actor.id, from, to]);
    return { items: rows };
  });

  app.post("/sessions", async req => {
    const coachId = coach(await nativeActor(pool, req));
    const input = parse(sessionInput, req.body);
    assertSchedule(input.startsAt, input.endsAt);
    return transaction(pool, async db => {
      await ownedGroup(db, input.groupId, coachId, true);
      const entry = requireRow(await one<{ id: string }>(db, `INSERT INTO training_sessions
        (coach_id,group_id,starts_at,ends_at,location) VALUES ($1,$2,$3,$4,$5) RETURNING id`,
      [coachId, input.groupId, input.startsAt, input.endsAt, input.location]));
      await enqueuePush(db, "schedule", {
        title: "Новое занятие", body: "Загляните в расписание", resourceId: entry.id,
      }, rosterRecipients, [input.groupId]);
      return one(db, `${sessionSelect} WHERE s.id=$2 AND s.coach_id=$1`, [coachId, entry.id]);
    });
  });

  app.patch("/sessions/:id", async req => {
    const coachId = coach(await nativeActor(pool, req));
    const id = param(req, "id");
    const input = parse(sessionInput.omit({ groupId: true }).partial().extend({ status: statusInput.optional() }), req.body);
    return transaction(pool, async db => {
      const session = await lockedSession(db, id, coachId);
      const start = input.startsAt ?? session.starts_at;
      const end = input.endsAt ?? session.ends_at;
      assertSchedule(start, end);
      const timeChanged = +new Date(start) !== +session.starts_at || +new Date(end) !== +session.ends_at;
      const status = input.status ?? session.status;
      if (session.status === "cancelled" && status === "scheduled") await ownedGroup(db, session.group_id, coachId, true);
      if (status === "cancelled") {
        const { rows } = await db.query<Mark & { athlete_id: string }>(
          "SELECT * FROM attendance WHERE session_id=$1 AND present ORDER BY athlete_id", [id]);
        for (const mark of rows) await reverse(db, session, mark.athlete_id, mark);
      } else if (timeChanged && await one(db, "SELECT 1 FROM attendance WHERE session_id=$1 AND present LIMIT 1", [id])) {
        throw conflict("Снимите отметки о посещении перед изменением времени занятия");
      }
      const location = input.location ?? session.location;
      await db.query(`UPDATE training_sessions SET starts_at=$3,ends_at=$4,location=$5,status=$6
        WHERE id=$1 AND coach_id=$2`, [id, coachId, start, end, location, status]);
      if (timeChanged || location !== session.location || status !== session.status) {
        await enqueuePush(db, "schedule", {
          title: status === "cancelled" ? "Занятие отменено" : "Занятие обновлено",
          body: "Проверьте расписание", resourceId: id,
        }, rosterRecipients, [session.group_id]);
      }
      return one(db, `${sessionSelect} WHERE s.id=$2 AND s.coach_id=$1`, [coachId, id]);
    });
  });

  app.get("/sessions/:id/attendance", async req => {
    const coachId = coach(await nativeActor(pool, req));
    const id = param(req, "id");
    const session = requireRow(await one<TrainingRecord>(pool,
      "SELECT * FROM training_sessions WHERE id=$1 AND coach_id=$2", [id, coachId]));
    const { rows } = await pool.query(`${membersSelect} WHERE t.athlete_id IS NOT NULL OR EXISTS (
      SELECT 1 FROM group_members m JOIN connections c ON c.coach_id=m.coach_id AND c.athlete_id=m.athlete_id
      WHERE m.group_id=$3 AND m.athlete_id=a.id AND c.revoked_at IS NULL AND a.deleted_at IS NULL AND a.disabled_at IS NULL)
      ORDER BY a.name,a.id`, memberArgs(session, timezone));
    return { items: rows };
  });

  app.put("/sessions/:id/attendance/:athleteId", async req => {
    const coachId = coach(await nativeActor(pool, req));
    const id = param(req, "id");
    const athleteId = param(req, "athleteId");
    const { present } = parse(z.object({ present: z.boolean() }), req.body);
    return transaction(pool, async db => {
      const session = await lockedSession(db, id, coachId);
      await setMark(db, session, athleteId, present, timezone);
      return requireRow(await one(db, `${membersSelect} WHERE a.id=$6`, [...memberArgs(session, timezone), athleteId]));
    });
  });

  app.post("/sessions/:id/qr", async req => {
    const coachId = coach(await nativeActor(pool, req));
    const id = param(req, "id");
    requireRow(await one(pool, `SELECT s.id FROM training_sessions s JOIN training_groups g ON g.id=s.group_id
      WHERE s.id=$1 AND s.coach_id=$2 AND g.archived_at IS NULL AND s.status='scheduled'`, [id, coachId]));
    const expiry = Math.floor(Date.now() / 1000) + 180;
    return { token: qrToken(config, id, expiry), expiresAt: new Date(expiry * 1000) };
  });

  app.post("/attendance/check-in", async req => {
    const actor = await nativeActor(pool, req);
    const { token } = parse(z.object({ token: z.string().max(200) }), req.body);
    const { id, expiry } = qrSession(config, token);
    return transaction(pool, async db => {
      const session = await lockedSession(db, id);
      if (expiry * 1000 <= Date.now()) throw invalid("QR-код просрочен. Попросите тренера обновить его");
      const activeCoach = await one(db, "SELECT id FROM accounts WHERE id=$1 AND is_coach AND disabled_at IS NULL AND deleted_at IS NULL",
        [session.coach_id]);
      if (!activeCoach) throw forbidden();
      await setMark(db, session, actor.id, true, timezone);
      return { ok: true, sessionId: id };
    });
  });
}
