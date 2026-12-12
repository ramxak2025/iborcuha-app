import type { FastifyInstance, FastifyRequest } from "fastify";
import { z } from "zod";
import { type Actor, email } from "./auth.js";
import { type DB, one, type Pool, transaction } from "./db.js";
import { conflict, invalid, ok, param, parse, requireRow, title } from "./http.js";

const clubFields = `c.id,c.name,c.city,c.archived_at AS "archivedAt",
  (SELECT count(*)::int FROM accounts a WHERE a.club_id=c.id AND a.is_coach AND a.deleted_at IS NULL) AS "coachCount"`;
const paging = z.object({
  page: z.coerce.number().int().min(1).max(10_000).default(1),
  limit: z.coerce.number().int().min(1).max(100).default(25),
});
const details = z.object({ name: title, city: title });

function auditClub(db: DB, actorId: string, clubId: string, action: string, coachId?: string) {
  return db.query("INSERT INTO admin_audit (actor_id,club_id,action,target_id) VALUES ($1,$2,$3,$4)",
    [actorId, clubId, action, coachId]);
}

function lockClub(db: DB, id: string) {
  return one<{ id: string; archived_at: Date | null }>(db, "SELECT id,archived_at FROM clubs WHERE id=$1 FOR NO KEY UPDATE", [id]);
}

export function registerAdminClubs(
  app: FastifyInstance, pool: Pool, authorize: (request: FastifyRequest, mutation?: boolean) => Promise<Actor>,
) {
  app.get("/admin/clubs", async req => {
    await authorize(req);
    const { page, limit } = parse(paging, req.query);
    const { rows } = await pool.query(`SELECT ${clubFields} FROM clubs c
      ORDER BY (c.archived_at IS NOT NULL),c.name,c.id LIMIT $1 OFFSET $2`, [limit + 1, (page - 1) * limit]);
    return { items: rows.slice(0, limit), page, hasMore: rows.length > limit };
  });

  app.post("/admin/clubs", async req => {
    const actor = await authorize(req, true);
    const { name, city } = parse(details, req.body);
    return transaction(pool, async db => {
      const club = requireRow(await one<{ id: string }>(db, `INSERT INTO clubs (name,city) VALUES ($1,$2)
        RETURNING id,name,city,archived_at AS "archivedAt",0 AS "coachCount"`, [name, city]));
      await auditClub(db, actor.id, club.id, "club_created");
      return club;
    });
  });

  app.patch("/admin/clubs/:id", async req => {
    const actor = await authorize(req, true);
    const id = param(req, "id");
    const { name, city } = parse(details.partial(), req.body);
    if (name === undefined && city === undefined) throw invalid("Укажите название или город клуба");
    return transaction(pool, async db => {
      const current = requireRow(await lockClub(db, id));
      if (current.archived_at) throw conflict("Клуб в архиве");
      const club = requireRow(await one(db, `UPDATE clubs c SET name=COALESCE($2,name),city=COALESCE($3,city)
        WHERE id=$1 RETURNING ${clubFields}`, [id, name, city]));
      await auditClub(db, actor.id, id, "club_updated");
      return club;
    });
  });

  app.delete("/admin/clubs/:id", async req => {
    const actor = await authorize(req, true);
    const id = param(req, "id");
    return transaction(pool, async db => {
      const current = requireRow(await lockClub(db, id));
      if (!current.archived_at) {
        await db.query("UPDATE clubs SET archived_at=now() WHERE id=$1", [id]);
        await auditClub(db, actor.id, id, "club_archived");
      }
      return ok;
    });
  });

  app.get("/admin/clubs/:id/coaches", async req => {
    await authorize(req);
    const id = param(req, "id");
    const { page, limit } = parse(paging, req.query);
    requireRow(await one(pool, "SELECT 1 FROM clubs WHERE id=$1", [id]));
    const { rows } = await pool.query(`SELECT a.id,a.name,a.email,a.disabled_at AS "disabledAt"
      FROM accounts a WHERE a.club_id=$1 AND a.is_coach AND a.deleted_at IS NULL
      ORDER BY a.name,a.id LIMIT $2 OFFSET $3`, [id, limit + 1, (page - 1) * limit]);
    return { items: rows.slice(0, limit), page, hasMore: rows.length > limit };
  });

  app.put("/admin/clubs/:id/coaches", async req => {
    const actor = await authorize(req, true);
    const id = param(req, "id");
    const input = parse(z.object({ email }), req.body);
    return transaction(pool, async db => {
      const club = requireRow(await lockClub(db, id));
      if (club.archived_at) throw conflict("Клуб в архиве");
      const coach = await one<{ id: string; club_id: string | null }>(db, `SELECT id,club_id FROM accounts
        WHERE email=$1 AND is_coach AND verified_at IS NOT NULL AND disabled_at IS NULL AND deleted_at IS NULL
        FOR UPDATE`, [input.email]);
      if (!coach) throw invalid("Укажите почту действующего тренера с подтверждённым аккаунтом");
      if (coach.club_id !== id) {
        await db.query("UPDATE accounts SET club_id=$2 WHERE id=$1", [coach.id, id]);
        if (coach.club_id) await auditClub(db, actor.id, coach.club_id, "club_coach_unassigned", coach.id);
        await auditClub(db, actor.id, id, "club_coach_assigned", coach.id);
      }
      return ok;
    });
  });

  app.delete("/admin/clubs/:id/coaches/:coachId", async req => {
    const actor = await authorize(req, true);
    const id = param(req, "id");
    const coachId = param(req, "coachId");
    return transaction(pool, async db => {
      requireRow(await lockClub(db, id));
      const removed = await db.query("UPDATE accounts SET club_id=NULL WHERE id=$1 AND club_id=$2", [coachId, id]);
      if (removed.rowCount) await auditClub(db, actor.id, id, "club_coach_unassigned", coachId);
      return ok;
    });
  });
}
