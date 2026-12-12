import type { FastifyInstance } from "fastify";
import { z } from "zod";
import { coach, nativeActor } from "./auth.js";
import { type DB, one, type Pool, transaction } from "./db.js";
import { conflict, invalid, missing, ok, param, parse, readRole, requireRow, title, uuid } from "./http.js";
import { lockCoachLibrary, visibleMaterial } from "./material-access.js";

const categoryInput = z.object({ name: title, parentId: uuid.nullable().optional() });
const categoryRename = categoryInput.pick({ name: true });
const categoryOrder = z.object({
  parentId: uuid.nullable(),
  categoryIds: z.array(uuid.transform(id => id.toLowerCase()))
    .refine(ids => new Set(ids).size === ids.length),
});

type CategoryPath = { id: string; path: string; parentId: string | null; name: string };
type MaterialCategory = { id: string | null; label: string };
export const uncategorized: MaterialCategory = { id: null, label: "Без категории" };

const categoryProjection = `c.id,c.coach_id AS "coachId",a.name AS "coachName",
  c.name,c.parent_id AS "parentId",c.position`;
const pathProjection = `id,path,parent_id AS "parentId",name`;

function categoryPath(db: DB, coachId: string, id: string) {
  return one<CategoryPath>(db, `SELECT ${pathProjection} FROM material_category_paths WHERE coach_id=$1 AND id=$2`,
    [coachId, id]);
}

function categoryByNames(db: DB, coachId: string, parts: string[]) {
  return one<CategoryPath>(db, `SELECT c.id,c.path,c.parent_id AS "parentId",c.name
    FROM material_category_paths c LEFT JOIN material_categories p ON p.id=c.parent_id AND p.coach_id=c.coach_id
    WHERE c.coach_id=$1 AND (($3::text IS NULL AND c.parent_id IS NULL AND material_category_key(c.name)=material_category_key($2))
      OR (material_category_key(p.name)=material_category_key($2) AND material_category_key(c.name)=material_category_key($3)))`,
  [coachId, parts[0], parts[1] ?? null]);
}

async function createCategory(db: DB, coachId: string, name: string, parentId: string | null) {
  const { id } = requireRow(await one<{ id: string }>(db, `INSERT INTO material_categories (coach_id,parent_id,name,position)
    SELECT $1,$2,$3,COALESCE(max(position)+1,0) FROM material_categories
    WHERE coach_id=$1 AND parent_id IS NOT DISTINCT FROM $2::uuid
    ON CONFLICT DO NOTHING RETURNING id`, [coachId, parentId, name]));
  return requireRow(await categoryPath(db, coachId, id));
}

async function ensureCategoryName(db: DB, coachId: string, parentId: string | null, name: string, id?: string) {
  if (parentId === null && await one(db, `SELECT 1 WHERE legacy_material_category_parts($1) IS NULL`, [name])) {
    throw invalid("Выберите другое название категории");
  }
  if (await one(db, `SELECT 1 FROM material_categories WHERE coach_id=$1 AND parent_id IS NOT DISTINCT FROM $2::uuid
    AND material_category_key(name)=material_category_key($3) AND id IS DISTINCT FROM $4::uuid`,
  [coachId, parentId, name, id ?? null])) throw conflict("Категория с таким названием уже есть");
}

async function redirectedCategory(db: DB, coachId: string, labels: string[]): Promise<MaterialCategory | undefined> {
  const redirect = await one<{ id: string | null; path: string | null }>(db, `SELECT c.id,c.path
    FROM unnest($2::text[]) WITH ORDINALITY AS l(label,preference)
    JOIN material_category_redirects r ON r.coach_id=$1 AND r.label_key=material_category_key(l.label)
    LEFT JOIN material_category_paths c ON c.id=r.category_id AND c.coach_id=r.coach_id
    ORDER BY l.preference LIMIT 1`, [coachId, labels]);
  if (redirect) return redirect.path === null ? uncategorized : { id: redirect.id, label: redirect.path };
}

/** Old clients can still write their text category. Redirects keep stale edits from recreating retired names. */
export async function resolveMaterialCategory(db: DB, coachId: string, input: {
  categoryId?: string | null; category?: string;
}): Promise<MaterialCategory | undefined> {
  if (input.categoryId === null) return uncategorized;
  if (input.categoryId !== undefined) {
    const category = requireRow(await categoryPath(db, coachId, input.categoryId));
    return { id: category.id, label: category.path };
  }
  if (input.category === undefined) return;

  const label = input.category;
  const exact = await one<CategoryPath>(db, `SELECT ${pathProjection} FROM material_category_paths
    WHERE coach_id=$1 AND material_category_key(path)=material_category_key($2)
    ORDER BY parent_id NULLS FIRST,id LIMIT 1`, [coachId, label]);
  if (exact) return { id: exact.id, label };

  const { parts } = requireRow(await one<{ parts: string[] | null }>(db,
    `SELECT legacy_material_category_parts($1) AS parts`, [label]));
  if (!parts) return uncategorized;

  const redirected = await redirectedCategory(db, coachId, [label, parts.join(" / ")]);
  if (redirected) return redirected;

  const known = await categoryByNames(db, coachId, parts);
  if (known) return { id: known.id, label };

  let parentId = null;
  if (parts.length === 2) {
    const root = await categoryByNames(db, coachId, [parts[0]!]);
    if (root) {
      parentId = root.id;
    } else {
      const redirectedParent = await redirectedCategory(db, coachId, [parts[0]!]);
      if (redirectedParent) return redirectedParent;
      parentId = (await createCategory(db, coachId, parts[0]!, null)).id;
    }
  }
  const category = await createCategory(db, coachId, parse(title, parts.at(-1)), parentId);
  return { id: category.id, label };
}

async function rememberCategoryPaths(db: DB, coachId: string, id: string, deleting: boolean, parentId: string | null) {
  await db.query(`WITH prior AS (
      SELECT id,path AS label,0 AS priority FROM material_category_paths WHERE coach_id=$1 AND (id=$2 OR parent_id=$2)
      UNION ALL
      SELECT m.category_id,m.category,1 FROM materials m JOIN material_categories c
        ON c.id=m.category_id AND c.coach_id=m.coach_id WHERE m.coach_id=$1 AND (c.id=$2 OR c.parent_id=$2)
    ), labels AS (
      SELECT DISTINCT ON (label_key) material_category_key(label) AS label_key,id
      FROM prior ORDER BY label_key,priority,id
    )
    INSERT INTO material_category_redirects (coach_id,label_key,category_id)
    SELECT $1,label_key,CASE WHEN $3 THEN $4::uuid ELSE id END FROM labels
    ON CONFLICT (coach_id,label_key) DO UPDATE SET category_id=EXCLUDED.category_id`, [coachId, id, deleting, parentId]);
}

function categoryResponse(db: DB, coachId: string, id: string) {
  return one(db, `SELECT ${categoryProjection} FROM material_categories c
    JOIN accounts a ON a.id=c.coach_id WHERE c.coach_id=$1 AND c.id=$2`, [coachId, id]);
}

export function registerMaterialCategories(app: FastifyInstance, pool: Pool) {
  app.get("/material-categories", async req => {
    const actor = await nativeActor(pool, req);
    const role = readRole(req);
    if (role === "coach") coach(actor);
    const forAthlete = `WITH direct AS (
      SELECT DISTINCT r.category_id AS id FROM materials r WHERE r.category_id IS NOT NULL AND ${visibleMaterial("$1")}
    ), visible AS (
      SELECT id FROM direct UNION SELECT parent_id FROM material_categories WHERE id IN (SELECT id FROM direct)
    )`;
    const { rows } = await pool.query(`${role === "athlete" ? forAthlete : ""}
      SELECT ${categoryProjection} FROM material_categories c JOIN accounts a ON a.id=c.coach_id
      WHERE ${role === "coach" ? "c.coach_id=$1" : "c.id IN (SELECT id FROM visible)"}
      ORDER BY a.name,c.coach_id,c.parent_id NULLS FIRST,c.position,c.id`, [actor.id]);
    return { items: rows };
  });

  app.post("/material-categories", async req => {
    const coachId = coach(await nativeActor(pool, req));
    const { name, parentId = null } = parse(categoryInput, req.body);
    return transaction(pool, async db => {
      await lockCoachLibrary(db, coachId);
      if (parentId !== null) {
        const parent = requireRow(await categoryPath(db, coachId, parentId));
        if (parent.parentId !== null) throw invalid("Можно создать два уровня категорий");
      }
      await ensureCategoryName(db, coachId, parentId, name);
      const created = await createCategory(db, coachId, name, parentId);
      return categoryResponse(db, coachId, created.id);
    });
  });

  app.patch("/material-categories/:id", async req => {
    const coachId = coach(await nativeActor(pool, req));
    const id = param(req, "id");
    const { name } = parse(categoryRename, req.body);
    return transaction(pool, async db => {
      await lockCoachLibrary(db, coachId);
      const category = requireRow(await categoryPath(db, coachId, id));
      if (category.name === name) return categoryResponse(db, coachId, id);
      await ensureCategoryName(db, coachId, category.parentId, name, id);
      await rememberCategoryPaths(db, coachId, id, false, null);
      await db.query("UPDATE material_categories SET name=$3 WHERE coach_id=$1 AND id=$2", [coachId, id, name]);
      await db.query(`UPDATE materials m SET category=c.path FROM material_category_paths c
        WHERE m.coach_id=$1 AND c.coach_id=m.coach_id AND m.category_id=c.id AND (c.id=$2 OR c.parent_id=$2)`, [coachId, id]);
      return categoryResponse(db, coachId, id);
    });
  });

  app.put("/material-categories/order", async req => {
    const coachId = coach(await nativeActor(pool, req));
    const { parentId, categoryIds } = parse(categoryOrder, req.body);
    return transaction(pool, async db => {
      await lockCoachLibrary(db, coachId);
      if (parentId !== null) requireRow(await categoryPath(db, coachId, parentId));
      const { rows } = await db.query<{ id: string }>(`SELECT id FROM material_categories
        WHERE coach_id=$1 AND parent_id IS NOT DISTINCT FROM $2::uuid`, [coachId, parentId]);
      const siblings = new Set(rows.map(row => row.id));
      if (categoryIds.some(id => !siblings.has(id))) throw missing();
      if (siblings.size !== categoryIds.length) throw conflict("Список категорий изменился. Обновите его и повторите");
      await db.query(`UPDATE material_categories c SET position=o.position-1
        FROM unnest($2::uuid[]) WITH ORDINALITY AS o(id,position) WHERE c.coach_id=$1 AND c.id=o.id`, [coachId, categoryIds]);
      return ok;
    });
  });

  app.delete("/material-categories/:id", async req => {
    const coachId = coach(await nativeActor(pool, req));
    const id = param(req, "id");
    return transaction(pool, async db => {
      await lockCoachLibrary(db, coachId);
      const { parentId } = requireRow(await categoryPath(db, coachId, id));
      const parent = parentId !== null ? requireRow(await categoryPath(db, coachId, parentId)) : null;
      await rememberCategoryPaths(db, coachId, id, true, parentId);
      await db.query(`UPDATE material_category_redirects r SET category_id=$3 FROM material_categories c
        WHERE r.coach_id=$1 AND c.coach_id=r.coach_id AND r.category_id=c.id AND (c.id=$2 OR c.parent_id=$2)`,
      [coachId, id, parentId]);
      await db.query(`UPDATE materials m SET category_id=$3,category=$4 FROM material_categories c
        WHERE m.coach_id=$1 AND c.coach_id=m.coach_id AND m.category_id=c.id AND (c.id=$2 OR c.parent_id=$2)`,
      [coachId, id, parentId, parent?.path ?? uncategorized.label]);
      await db.query("DELETE FROM material_categories WHERE coach_id=$1 AND id=$2", [coachId, id]);
      return ok;
    });
  });
}
