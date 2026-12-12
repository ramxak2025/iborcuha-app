import { type DB, one } from "./db.js";
import { requireRow } from "./http.js";

export async function lockCoachLibrary(db: DB, coachId: string) {
  // Keep edits to a coach's catalog, audiences and practice in one transaction order.
  requireRow(await one(db, `SELECT id FROM accounts WHERE id=$1 AND is_coach
    AND disabled_at IS NULL AND deleted_at IS NULL FOR NO KEY UPDATE`, [coachId]));
}

export function activeCoachConnection(coach: string, athlete: string) {
  return `EXISTS (SELECT 1 FROM connections c JOIN accounts ca ON ca.id=c.coach_id
    WHERE c.coach_id=${coach} AND c.athlete_id=${athlete} AND c.revoked_at IS NULL
      AND ca.is_coach AND ca.deleted_at IS NULL AND ca.disabled_at IS NULL)`;
}

export function groupMembership(group: string, coach: string, athlete: string) {
  return `EXISTS (SELECT 1 FROM group_members m JOIN training_groups tg
    ON tg.id=m.group_id AND tg.coach_id=m.coach_id
    WHERE m.group_id=${group} AND m.coach_id=${coach} AND m.athlete_id=${athlete} AND tg.archived_at IS NULL)`;
}

const materialGroupTargets = `SELECT 1 FROM material_groups mt WHERE mt.material_id=r.id AND mt.coach_id=r.coach_id`;

export function materialAvailableToGroup(group: string) {
  return `(NOT EXISTS (${materialGroupTargets}) OR EXISTS (${materialGroupTargets} AND mt.group_id=${group}))`;
}

export function visibleMaterial(athlete: string) {
  return `${activeCoachConnection("r.coach_id", athlete)}
    AND (NOT EXISTS (${materialGroupTargets})
      OR EXISTS (${materialGroupTargets} AND ${groupMembership("mt.group_id", "mt.coach_id", athlete)}))`;
}

export function materialFields(coachName: string, athlete?: string) {
  const audience = athlete ? `AND ${groupMembership("mt.group_id", "mt.coach_id", athlete)}` : "";
  return `r.id,r.coach_id AS "coachId",${coachName} AS "coachName",r.title,r.url,r.category,
    r.category_id AS "categoryId",to_char(r.created_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') AS "createdAt",
    ARRAY(SELECT mt.group_id FROM material_groups mt WHERE mt.material_id=r.id
      AND mt.coach_id=r.coach_id ${audience} ORDER BY mt.group_id) AS "groupIds"`;
}
