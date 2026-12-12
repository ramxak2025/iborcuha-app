import type { FastifyInstance } from "fastify";
import { z } from "zod";
import { coach, nativeActor } from "./auth.js";
import { type DB, one, type Pool, transaction } from "./db.js";
import { ownedGroup } from "./groups.js";
import { date, invalid, note, ok, param, parse, readRole, requireRow, title, uuid } from "./http.js";
import { lockCoachLibrary, materialFields, visibleMaterial } from "./material-access.js";
import { resolveMaterialCategory, uncategorized } from "./material-categories.js";
import { requireMaterialVideoURL } from "./material-video.js";
import { enqueuePush } from "./notifications.js";

const groupIds = z.array(uuid.transform(id => id.toLowerCase())).max(100).transform(ids => [...new Set(ids)].sort());
const materialInput = z.object({
  title, url: z.string().trim().min(1).max(2048), groupIds,
  category: z.string().trim().min(1).max(323).optional(), categoryId: uuid.nullable().optional(),
});
const announcementInput = z.object({ title, body: z.string().trim().min(1).max(4_000), groupIds });
const progressInput = z.object({
  kind: z.enum(["weight", "rank", "achievement"]), value: title, sport: title.optional(), occurredOn: date, note,
});
const progressSelect = `id,kind,value,sport,occurred_on::text AS "occurredOn",note,created_at AS "createdAt"`;

const materials = { table: "materials", targets: "material_groups", key: "material_id" } as const;
const announcements = { table: "announcements", targets: "announcement_groups", key: "announcement_id" } as const;
type Content = typeof materials | typeof announcements;

function announcementScope(accountId: string) {
  return `EXISTS (
    SELECT 1 FROM connections c JOIN accounts a ON a.id=c.coach_id
    WHERE c.coach_id=r.coach_id AND c.athlete_id=${accountId} AND c.revoked_at IS NULL
      AND a.is_coach AND a.deleted_at IS NULL AND a.disabled_at IS NULL
  ) AND (NOT EXISTS (SELECT 1 FROM announcement_groups g WHERE g.announcement_id=r.id)
    OR EXISTS (SELECT 1 FROM announcement_groups g
      JOIN training_groups t ON t.id=g.group_id AND t.archived_at IS NULL
      JOIN group_members m ON m.group_id=g.group_id AND m.athlete_id=${accountId}
      WHERE g.announcement_id=r.id))`;
}

function contentSelect(content: Content, athlete?: string) {
  if (content === materials) return `SELECT ${materialFields("a.name", athlete)}
    FROM materials r JOIN accounts a ON a.id=r.coach_id`;
  const fields = `r.body,
    (SELECT n.read_at FROM announcement_reads n WHERE n.announcement_id=r.id AND n.account_id=$1) AS "readAt"`;
  return `SELECT r.id,r.coach_id AS "coachId",a.name AS "coachName",r.title,${fields},r.created_at AS "createdAt",
    ARRAY (SELECT group_id FROM ${content.targets} g WHERE g.${content.key}=r.id ORDER BY group_id) AS "groupIds"
    FROM ${content.table} r JOIN accounts a ON a.id=r.coach_id`;
}

async function replaceGroups(db: DB, content: Content, coachId: string, id: string, groups: string[]) {
  for (const groupId of groups) await ownedGroup(db, groupId, coachId, true);
  await db.query(`DELETE FROM ${content.targets} WHERE ${content.key}=$1 AND coach_id=$2`, [id, coachId]);
  await db.query(`INSERT INTO ${content.targets} (${content.key},coach_id,group_id)
    SELECT $1,$2,unnest($3::uuid[])`, [id, coachId, groups]);
}

function contentForCoach(db: DB, content: Content, coachId: string, id: string) {
  return one(db, `${contentSelect(content)} WHERE r.id=$2 AND r.coach_id=$1`, [coachId, id]);
}

export function registerContent(app: FastifyInstance, pool: Pool) {
  for (const content of [materials, announcements]) {
    app.get(`/${content.table}`, async req => {
      const actor = await nativeActor(pool, req);
      const role = readRole(req);
      if (role === "coach") coach(actor);
      const athlete = role === "athlete" ? "$1" : undefined;
      const visible = athlete ? (content === materials ? visibleMaterial(athlete) : announcementScope(athlete)) : "r.coach_id=$1";
      const { rows } = await pool.query(`${contentSelect(content, athlete)} WHERE ${visible} ORDER BY r.created_at DESC,r.id`, [actor.id]);
      return { items: rows };
    });

    app.delete(`/${content.table}/:id`, async req => {
      const coachId = coach(await nativeActor(pool, req));
      const id = param(req, "id");
      const remove = async (db: DB) => requireRow(await one(db,
        `DELETE FROM ${content.table} WHERE id=$1 AND coach_id=$2 RETURNING id`, [id, coachId]));
      if (content === materials) {
        await transaction(pool, async db => {
          await lockCoachLibrary(db, coachId);
          await remove(db);
        });
      } else {
        await remove(pool);
      }
      return ok;
    });
  }

  app.get("/materials/:id", async req => {
    const actor = await nativeActor(pool, req);
    const id = param(req, "id");
    const role = readRole(req);
    if (role === "coach") coach(actor);
    const athlete = role === "athlete" ? "$1" : undefined;
    const visible = athlete ? visibleMaterial(athlete) : "r.coach_id=$1";
    return requireRow(await one(pool, `${contentSelect(materials, athlete)} WHERE r.id=$2 AND ${visible}`, [actor.id, id]));
  });

  app.post("/materials", async req => {
    const coachId = coach(await nativeActor(pool, req));
    const input = parse(materialInput, req.body);
    requireMaterialVideoURL(input.url);
    return transaction(pool, async db => {
      await lockCoachLibrary(db, coachId);
      const category = await resolveMaterialCategory(db, coachId, input) ?? uncategorized;
      const { id } = requireRow(await one<{ id: string }>(db, `INSERT INTO materials (coach_id,title,url,category,category_id)
        VALUES ($1,$2,$3,$4,$5) RETURNING id`, [coachId, input.title, input.url, category.label, category.id]));
      await replaceGroups(db, materials, coachId, id, input.groupIds);
      return contentForCoach(db, materials, coachId, id);
    });
  });

  app.patch("/materials/:id", async req => {
    const coachId = coach(await nativeActor(pool, req));
    const id = param(req, "id");
    const input = parse(materialInput.partial(), req.body);
    return transaction(pool, async db => {
      await lockCoachLibrary(db, coachId);
      const current = requireRow(await one<{ url: string }>(db, `SELECT url FROM materials
        WHERE id=$1 AND coach_id=$2 FOR UPDATE`, [id, coachId]));
      // Older clients send the URL even when they only edit the title or category.
      const newURL = input.url === current.url.trim() ? undefined : input.url;
      if (newURL !== undefined) requireMaterialVideoURL(newURL);
      const category = await resolveMaterialCategory(db, coachId, input);
      await db.query(`UPDATE materials SET title=COALESCE($3,title),url=COALESCE($4,url),
        category=COALESCE($5,category),category_id=CASE WHEN $5::text IS NULL THEN category_id ELSE $6::uuid END
        WHERE id=$1 AND coach_id=$2`, [id, coachId, input.title, newURL, category?.label, category?.id]);
      if (input.groupIds !== undefined) await replaceGroups(db, materials, coachId, id, input.groupIds);
      return contentForCoach(db, materials, coachId, id);
    });
  });

  app.post("/announcements", async req => {
    const coachId = coach(await nativeActor(pool, req));
    const input = parse(announcementInput, req.body);
    return transaction(pool, async db => {
      const { id } = requireRow(await one<{ id: string }>(db, `INSERT INTO announcements (coach_id,title,body)
        VALUES ($1,$2,$3) RETURNING id`, [coachId, input.title, input.body]));
      await replaceGroups(db, announcements, coachId, id, input.groupIds);
      // Lock-screen text stays generic. The API rechecks group access when opening the item.
      await enqueuePush(db, "announcements", {
        title: "Объявление тренера", body: "Откройте Matori, чтобы прочитать", resourceId: id,
      }, `SELECT c.athlete_id AS account_id FROM connections c JOIN announcements r ON r.coach_id=c.coach_id
        WHERE r.id=$1 AND c.revoked_at IS NULL AND ${announcementScope("c.athlete_id")}`, [id]);
      return contentForCoach(db, announcements, coachId, id);
    });
  });

  app.post("/announcements/:id/read", async req => {
    const actor = await nativeActor(pool, req);
    const id = param(req, "id");
    const result = await pool.query(`WITH visible AS (SELECT r.id FROM announcements r
        WHERE r.id=$2 AND ${announcementScope("$1")}),
      inserted AS (INSERT INTO announcement_reads (announcement_id,account_id)
        SELECT id,$1 FROM visible ON CONFLICT DO NOTHING)
      SELECT id FROM visible`, [actor.id, id]);
    requireRow(result.rows[0]);
    return ok;
  });

  app.get("/progress", async req => {
    const actor = await nativeActor(pool, req);
    const { rows } = await pool.query(`SELECT ${progressSelect} FROM progress_entries WHERE account_id=$1
      ORDER BY occurred_on DESC,created_at DESC,id`, [actor.id]);
    return { items: rows };
  });

  app.post("/progress", async req => {
    const actor = await nativeActor(pool, req);
    const input = parse(progressInput, req.body);
    let value = input.value;
    if (input.kind === "weight") {
      value = value.replace(",", ".");
      if (!/^\d{1,3}(\.\d{1,2})?$/.test(value) || +value <= 0 || +value > 700) {
        throw invalid("Укажите вес в килограммах");
      }
    }
    if (input.kind === "rank" && !input.sport) throw invalid("Укажите вид спорта");
    return one(pool, `INSERT INTO progress_entries (account_id,kind,value,sport,occurred_on,note)
      VALUES ($1,$2,$3,$4,$5,$6) RETURNING ${progressSelect}`,
    [actor.id, input.kind, value, input.sport, input.occurredOn, input.note]);
  });

  app.delete("/progress/:id", async req => {
    const actor = await nativeActor(pool, req);
    const id = param(req, "id");
    const deletion = await pool.query("DELETE FROM progress_entries WHERE id=$1 AND account_id=$2 RETURNING id", [id, actor.id]);
    requireRow(deletion.rows[0]);
    return ok;
  });
}
