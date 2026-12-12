import type { FastifyInstance } from "fastify";
import { z } from "zod";
import { nativeActor } from "./auth.js";
import { type DB, one, type Pool } from "./db.js";
import { ok, parse, unauthorized } from "./http.js";

type Kind = "announcements" | "schedule" | "payments";
interface PushMessage { title: string; body: string; resourceId: string; }
const settings = z.object({ announcements: z.boolean(), schedule: z.boolean(), payments: z.boolean() });
const defaults = { announcements: true, schedule: true, payments: true };
const deviceToken = z.string().regex(/^(?:[a-f0-9]{2}){16,256}$/i).toLowerCase();

export async function enqueuePush(
  db: DB, kind: Kind, message: PushMessage, recipientSQL: string, params: unknown[],
) {
  const payload = JSON.stringify({ kind, ...message });
  await db.query(`WITH recipients AS (${recipientSQL})
    INSERT INTO delivery_outbox (channel,account_id,payload,expires_at,device_token)
    SELECT 'push',r.account_id,$${params.length + 1}::jsonb,now()+interval '24 hours',d.token
    FROM (SELECT DISTINCT account_id FROM recipients) r
    JOIN accounts a ON a.id=r.account_id JOIN devices d ON d.account_id=r.account_id JOIN sessions_auth s ON s.id=d.session_id
    AND s.revoked_at IS NULL AND s.expires_at>now()
    LEFT JOIN notification_settings n ON n.account_id=r.account_id
    WHERE a.disabled_at IS NULL AND a.deleted_at IS NULL AND COALESCE(n.${kind},true)`, [...params, payload]);
}

export function registerNotifications(app: FastifyInstance, pool: Pool) {
  app.put("/devices", async req => {
    const actor = await nativeActor(pool, req);
    const { token, environment } = parse(z.object({
      token: deviceToken, environment: z.enum(["sandbox", "production"]),
    }), req.body);
    const registered = await pool.query(`INSERT INTO devices (token,account_id,environment,session_id)
      SELECT $1,$2,$3,id FROM sessions_auth WHERE id=$4 AND account_id=$2 AND revoked_at IS NULL AND expires_at>now()
      FOR UPDATE
      ON CONFLICT (token) DO UPDATE SET account_id=EXCLUDED.account_id,
      environment=EXCLUDED.environment,session_id=EXCLUDED.session_id,updated_at=now()`,
    [token, actor.id, environment, actor.sessionId]);
    if (!registered.rowCount) throw unauthorized();
    return ok;
  });
  app.delete("/devices/:token", async req => {
    const actor = await nativeActor(pool, req);
    const { token } = parse(z.object({ token: deviceToken }), req.params);
    await pool.query("DELETE FROM devices WHERE token=$1 AND account_id=$2 AND session_id=$3", [token, actor.id, actor.sessionId]);
    return ok;
  });
  app.get("/notification-settings", async req => {
    const actor = await nativeActor(pool, req);
    return await one(pool, "SELECT announcements,schedule,payments FROM notification_settings WHERE account_id=$1",
      [actor.id]) ?? defaults;
  });
  app.patch("/notification-settings", async req => {
    const actor = await nativeActor(pool, req);
    const input = parse(settings.partial(), req.body);
    return one(pool, `INSERT INTO notification_settings (account_id,announcements,schedule,payments)
      VALUES ($1,COALESCE($2,true),COALESCE($3,true),COALESCE($4,true))
      ON CONFLICT (account_id) DO UPDATE SET announcements=COALESCE($2,notification_settings.announcements),
        schedule=COALESCE($3,notification_settings.schedule), payments=COALESCE($4,notification_settings.payments)
      RETURNING announcements,schedule,payments`, [actor.id, input.announcements, input.schedule, input.payments]);
  });
}
