import type { FastifyInstance } from "fastify";
import { z } from "zod";
import { coach, nativeActor } from "./auth.js";
import type { Config } from "./config.js";
import { type DB, type Pool, transaction } from "./db.js";
import { ownedGroup } from "./groups.js";
import { date, missing, param, parse, type Role, readRole, requireRow, uuid } from "./http.js";
import { activeCoachConnection, groupMembership, lockCoachLibrary, materialAvailableToGroup, materialFields } from "./material-access.js";

const practiceDate = date.refine(day => !day.startsWith("0000"));
const practiceQuery = z.object({ date: practiceDate.optional(), groupId: uuid.optional() });
const practiceInput = z.object({
  materialIds: z.array(uuid.transform(id => id.toLowerCase())).max(100)
    .refine(ids => new Set(ids).size === ids.length),
});

async function practiceRows(db: DB, role: Role, actorId: string, day: string | null, groupId: string | null,
                            timezone: string, includeEmpty = false) {
  const athlete = role === "athlete" ? "$1" : undefined;
  const scope = athlete ? `${activeCoachConnection("g.coach_id", athlete)}
    AND ${groupMembership("g.id", "g.coach_id", athlete)}` : "g.coach_id=$1";
  const { rows } = await db.query(`WITH selected_day AS (
      SELECT COALESCE($2::date,(CURRENT_TIMESTAMP AT TIME ZONE $4::text)::date) AS day
    )
    SELECT g.id AS "groupId",g.name AS "groupName",g.coach_id AS "coachId",a.name AS "coachName",
      d.day::text AS date,COALESCE(p.materials,'[]'::json) AS materials
    FROM training_groups g JOIN accounts a ON a.id=g.coach_id CROSS JOIN selected_day d
    CROSS JOIN LATERAL (
      SELECT json_agg(mat ORDER BY gp.position) AS materials
      FROM group_practice_materials gp JOIN materials r ON r.id=gp.material_id AND r.coach_id=gp.coach_id
      CROSS JOIN LATERAL (SELECT ${materialFields("a.name", athlete)}) mat
      WHERE gp.group_id=g.id AND gp.coach_id=g.coach_id AND gp.practice_date=d.day AND ${materialAvailableToGroup("g.id")}
    ) p
    WHERE g.archived_at IS NULL AND ($3::uuid IS NULL OR g.id=$3) AND ${scope}
      ${includeEmpty ? "" : "AND p.materials IS NOT NULL"}
    ORDER BY a.name,g.coach_id,g.name,g.id`, [actorId, day, groupId, timezone]);
  return rows;
}

export function registerPractice(app: FastifyInstance, pool: Pool, config: Config) {
  const timezone = config.businessTimeZone ?? "Europe/Moscow";
  app.get("/practice", async req => {
    const actor = await nativeActor(pool, req);
    const role = readRole(req);
    if (role === "coach") coach(actor);
    const input = parse(practiceQuery, req.query);
    return { items: await practiceRows(pool, role, actor.id, input.date ?? null, input.groupId ?? null, timezone) };
  });

  app.put("/groups/:id/practice/:date", async req => {
    const coachId = coach(await nativeActor(pool, req));
    const groupId = param(req, "id");
    const day = parse(practiceDate, (req.params as { date: string }).date);
    const { materialIds } = parse(practiceInput, req.body);
    return transaction(pool, async db => {
      await lockCoachLibrary(db, coachId);
      await ownedGroup(db, groupId, coachId, true);
      const available = await db.query(`SELECT r.id FROM materials r WHERE r.coach_id=$1 AND r.id=ANY($3::uuid[])
        AND ${materialAvailableToGroup("$2")}`, [coachId, groupId, materialIds]);
      if (available.rowCount !== materialIds.length) throw missing();
      await db.query("DELETE FROM group_practice_materials WHERE group_id=$1 AND practice_date=$2", [groupId, day]);
      await db.query(`INSERT INTO group_practice_materials (group_id,coach_id,practice_date,material_id,position)
        SELECT $1,$2,$3,selection.id,selection.position-1
        FROM unnest($4::uuid[]) WITH ORDINALITY AS selection(id,position)`, [groupId, coachId, day, materialIds]);
      return requireRow((await practiceRows(db, "coach", coachId, day, groupId, timezone, true))[0]);
    });
  });
}
