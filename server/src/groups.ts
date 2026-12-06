import type { FastifyInstance } from "fastify";
import { z } from "zod";
import { coach, nativeActor } from "./auth.js";
import { digest, token } from "./crypto.js";
import { type DB, one, type Pool, transaction } from "./db.js";
import { detail, forbidden, invalid, missing, ok, param, parse, readRole, requireRow, title, uuid } from "./http.js";

const groupInput = z.object({ name: title, sport: title, location: detail, scheduleText: detail });
const codeInput = z.string().trim().regex(/^[A-Za-z0-9_-]{43}$/);
const groupFields = `g.id,g.coach_id AS "coachId",g.name,g.sport,g.location,g.schedule_text AS "scheduleText",
  (SELECT count(*)::int FROM group_members m JOIN accounts a ON a.id=m.athlete_id
   JOIN connections c ON c.coach_id=m.coach_id AND c.athlete_id=m.athlete_id
   WHERE m.group_id=g.id AND c.revoked_at IS NULL AND a.disabled_at IS NULL AND a.deleted_at IS NULL) AS "memberCount"`;
const connectionClub = "LEFT JOIN clubs b ON b.id=a.club_id AND b.archived_at IS NULL";
const connectionFields = `c.id,c.coach_id AS "coachId",a.name AS "coachName",c.created_at AS "createdAt",b.name AS "clubName"`;

export async function activeConnection(db: DB, coachId: string, athleteId: string, lock = false) {
  return requireRow(await one(db, `SELECT c.id FROM connections c JOIN accounts a ON a.id=c.athlete_id
    WHERE c.coach_id=$1 AND c.athlete_id=$2 AND c.revoked_at IS NULL
      AND a.disabled_at IS NULL AND a.deleted_at IS NULL ${lock ? "FOR UPDATE OF c" : ""}`, [coachId, athleteId]));
}

// A row lock keeps archive, roster and other group mutations ordered.
export async function ownedGroup(db: DB, id: string, coachId: string, lock = false) {
  return requireRow(await one(db, `SELECT g.* FROM training_groups g WHERE g.id=$1 AND g.coach_id=$2
     AND g.archived_at IS NULL ${lock ? "FOR UPDATE" : ""}`, [id, coachId]));
}

export function registerGroups(app: FastifyInstance, pool: Pool) {
  app.get("/connections", async req => {
    const actor = await nativeActor(pool, req);
    const { rows } = await pool.query(`SELECT ${connectionFields} FROM connections c JOIN accounts a ON a.id=c.coach_id ${connectionClub}
      WHERE c.athlete_id=$1 AND c.revoked_at IS NULL AND a.disabled_at IS NULL AND a.deleted_at IS NULL
      ORDER BY a.name,c.id`, [actor.id]);
    return { items: rows };
  });

  app.delete("/connections/:coachId", async req => {
    const actor = await nativeActor(pool, req);
    const coachId = param(req, "coachId");
    await transaction(pool, async db => {
      await db.query("UPDATE connections SET revoked_at=now() WHERE coach_id=$1 AND athlete_id=$2 AND revoked_at IS NULL",
        [coachId, actor.id]);
      await db.query("DELETE FROM group_members WHERE coach_id=$1 AND athlete_id=$2", [coachId, actor.id]);
    });
    return ok;
  });

  app.post("/invitations", async req => {
    const actor = await nativeActor(pool, req);
    const coachId = coach(actor);
    const { groupId } = parse(z.object({ groupId: uuid.optional() }), req.body ?? {});
    const code = token();
    const record = await transaction(pool, async db => {
      if (groupId) await ownedGroup(db, groupId, coachId, true);
      return requireRow(await one(db, `INSERT INTO invitations (digest,coach_id,group_id,expires_at)
        VALUES ($1,$2,$3,now()+interval '7 days') RETURNING expires_at AS "expiresAt",group_id AS "groupId"`,
      [digest(code), coachId, groupId]));
    });
    return { code, coachName: actor.name, ...record };
  });

  app.delete("/invitations/:code", async req => {
    const coachId = coach(await nativeActor(pool, req));
    const { code } = req.params as { code: string };
    await pool.query(`UPDATE invitations SET revoked_at=now() WHERE digest=$1 AND coach_id=$2 AND revoked_at IS NULL`,
      [digest(parse(codeInput, code)), coachId]);
    return ok;
  });

  app.post("/connections/join", { config: { rateLimit: { max: 30, timeWindow: "1 minute" } } }, async req => {
    const actor = await nativeActor(pool, req);
    const { code } = parse(z.object({ code: codeInput }), req.body);
    const codeDigest = digest(code);
    return transaction(pool, async db => {
      const badInvite = () => invalid("Приглашение недействительно или просрочено");
      const invite = await one<{ coachId: string; groupId: string | null }>(db, `SELECT coach_id AS "coachId",
        group_id AS "groupId" FROM invitations WHERE digest=$1 AND revoked_at IS NULL AND expires_at>now()`, [codeDigest]);
      if (!invite) throw badInvite();
      if (invite.coachId === actor.id) throw forbidden();
      const { coachId, groupId } = invite;
      const accounts = await db.query<{ id: string }>(`SELECT id FROM accounts
        WHERE id=ANY($1::uuid[]) AND deleted_at IS NULL AND disabled_at IS NULL
          AND (id=$2 OR is_coach) ORDER BY id FOR SHARE`, [[coachId, actor.id], actor.id]);
      if (accounts.rowCount !== 2) throw badInvite();
      if (groupId) await ownedGroup(db, groupId, coachId, true);
      const current = await one(db, `SELECT digest FROM invitations
        WHERE digest=$1 AND revoked_at IS NULL AND expires_at>now() FOR UPDATE`, [codeDigest]);
      if (!current) throw badInvite();

      const connection = requireRow(await one<{ id: string }>(db, `INSERT INTO connections (coach_id,athlete_id)
        VALUES ($1,$2) ON CONFLICT (coach_id,athlete_id) DO UPDATE SET revoked_at=NULL RETURNING id`, [coachId, actor.id]));
      if (groupId) {
        await db.query(`INSERT INTO group_members (group_id,coach_id,athlete_id) VALUES ($1,$2,$3)
          ON CONFLICT DO NOTHING`, [groupId, coachId, actor.id]);
      }
      return one(db, `SELECT ${connectionFields} FROM connections c JOIN accounts a ON a.id=c.coach_id ${connectionClub}
        WHERE c.id=$1`, [connection.id]);
    });
  });

  app.get("/groups", async req => {
    const actor = await nativeActor(pool, req);
    const role = readRole(req);
    if (role === "coach") coach(actor);
    const scope = role === "coach" ? "g.coach_id=$1" : `EXISTS (
      SELECT 1 FROM group_members m JOIN connections c ON c.coach_id=m.coach_id AND c.athlete_id=m.athlete_id
      JOIN accounts a ON a.id=c.coach_id WHERE m.group_id=g.id AND m.athlete_id=$1 AND c.revoked_at IS NULL
        AND a.disabled_at IS NULL AND a.deleted_at IS NULL AND a.is_coach)`;
    const { rows } = await pool.query(`SELECT ${groupFields} FROM training_groups g
      WHERE g.archived_at IS NULL AND ${scope} ORDER BY g.name,g.id`, [actor.id]);
    return { items: rows };
  });

  app.post("/groups", async req => {
    const coachId = coach(await nativeActor(pool, req));
    const body = parse(groupInput, req.body);
    return one(pool, `INSERT INTO training_groups (coach_id,name,sport,location,schedule_text)
      VALUES ($1,$2,$3,$4,$5) RETURNING id,coach_id AS "coachId",name,sport,location,schedule_text AS "scheduleText",
        0 AS "memberCount"`, [coachId, body.name, body.sport, body.location, body.scheduleText]);
  });

  app.patch("/groups/:id", async req => {
    const coachId = coach(await nativeActor(pool, req));
    const id = param(req, "id");
    const body = parse(groupInput.partial(), req.body);
    return requireRow(await one(pool, `UPDATE training_groups g SET name=COALESCE($3,name),sport=COALESCE($4,sport),
      location=COALESCE($5,location),schedule_text=COALESCE($6,schedule_text)
      WHERE id=$1 AND coach_id=$2 AND archived_at IS NULL RETURNING ${groupFields}`,
    [id, coachId, body.name, body.sport, body.location, body.scheduleText]));
  });

  app.delete("/groups/:id", async req => {
    const coachId = coach(await nativeActor(pool, req));
    const id = param(req, "id");
    await transaction(pool, async db => {
      const deleted = await db.query(`UPDATE training_groups SET archived_at=COALESCE(archived_at,now())
        WHERE id=$1 AND coach_id=$2`, [id, coachId]);
      if (!deleted.rowCount) throw missing();
      await db.query("DELETE FROM group_members WHERE group_id=$1", [id]);
      await db.query("UPDATE invitations SET revoked_at=now() WHERE group_id=$1 AND revoked_at IS NULL", [id]);
    });
    return ok;
  });

  app.get("/athletes", async req => {
    const coachId = coach(await nativeActor(pool, req));
    const { groupId } = parse(z.object({ groupId: uuid.optional() }), req.query);
    if (groupId) await ownedGroup(pool, groupId, coachId);
    const { rows } = await pool.query(`SELECT a.id,a.name,a.email,a.phone,ARRAY(
        SELECT g.id FROM group_members m JOIN training_groups g ON g.id=m.group_id
        WHERE m.coach_id=c.coach_id AND m.athlete_id=c.athlete_id AND g.archived_at IS NULL ORDER BY g.name,g.id
      ) AS "groupIds"
      FROM connections c JOIN accounts a ON a.id=c.athlete_id
      WHERE c.coach_id=$1 AND c.revoked_at IS NULL AND a.disabled_at IS NULL AND a.deleted_at IS NULL
      AND ($2::uuid IS NULL OR EXISTS (SELECT 1 FROM group_members m WHERE m.group_id=$2 AND m.athlete_id=c.athlete_id))
      ORDER BY a.name,a.id`, [coachId, groupId]);
    return { items: rows };
  });

  app.put("/groups/:id/members/:athleteId", async req => {
    const coachId = coach(await nativeActor(pool, req));
    const id = param(req, "id");
    const athleteId = param(req, "athleteId");
    await transaction(pool, async db => {
      await ownedGroup(db, id, coachId, true);
      await activeConnection(db, coachId, athleteId, true);
      await db.query(`INSERT INTO group_members (group_id,coach_id,athlete_id) VALUES ($1,$2,$3)
        ON CONFLICT DO NOTHING`, [id, coachId, athleteId]);
    });
    return ok;
  });

  app.delete("/groups/:id/members/:athleteId", async req => {
    const coachId = coach(await nativeActor(pool, req));
    const id = param(req, "id");
    const athleteId = param(req, "athleteId");
    await transaction(pool, async db => {
      await ownedGroup(db, id, coachId, true);
      await db.query("DELETE FROM group_members WHERE group_id=$1 AND athlete_id=$2", [id, athleteId]);
    });
    return ok;
  });
}
