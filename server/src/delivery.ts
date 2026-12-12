import { createPrivateKey, sign } from "node:crypto";
import { mkdir, readFile, writeFile } from "node:fs/promises";
import { connect } from "node:http2";
import { join } from "node:path";
import nodemailer from "nodemailer";
import type { Config } from "./config.js";
import { unseal } from "./crypto.js";
import { type DB, one, type Pool, transaction } from "./db.js";

export type PushKind = "announcements" | "schedule" | "payments";
interface PushPayload { kind: PushKind; title: string; body: string; resourceId: string; }
interface MailPayload { purpose: "verify" | "reset"; sealedToken: string; }
interface OutboxItem {
  id: string;
  channel: "mail" | "push";
  account_id: string;
  email: string;
  device_token: string | null;
  payload: PushPayload | MailPayload;
  attempts: number;
  disabled_at: Date | null;
  deleted_at: Date | null;
}
type DeliveryResult = "sent" | "discard";
class DeliveryError extends Error {}

function createMailSender(config: Config) {
  const address = config.smtpUrl && config.mailFrom ? new URL(config.smtpUrl) : undefined;
  const configuredFrom = config.mailFrom?.trim() ?? "";
  const from = { name: "Matori", address: configuredFrom.match(/<([^<>]+)>$/)?.[1].trim() ?? configuredFrom };
  const secure = address?.protocol === "smtps:";
  const smtp = address ? nodemailer.createTransport({
    host: address.hostname, port: address.port ? Number(address.port) : secure ? 465 : 587, secure,
    requireTLS: !secure, connectionTimeout: 8_000, greetingTimeout: 8_000, socketTimeout: 12_000,
    disableFileAccess: true, disableUrlAccess: true,
    auth: address.username
      ? { user: decodeURIComponent(address.username), pass: decodeURIComponent(address.password) }
      : undefined,
  }) : undefined;

  return async (item: OutboxItem, payload: MailPayload): Promise<DeliveryResult> => {
    const verify = payload.purpose === "verify";
    const url = new URL(verify ? "/verify" : "/reset-password", config.publicOrigin);
    url.hash = new URLSearchParams({ token: unseal(config.secret, payload.sealedToken) }).toString();
    const subject = verify ? "Подтвердите почту в Matori" : "Сброс пароля в Matori";
    const instructions = verify
      ? "Откройте ссылку в Matori на устройстве, где регистрировались. Если вы открыли её на другом устройстве, введите пароль, указанный при регистрации."
      : "Откройте ссылку, чтобы задать новый пароль.";
    const text = `${subject}\n\n${url.href}\n\n${instructions}\n\nЕсли вы не отправляли запрос, проигнорируйте это письмо.`;

    if (config.environment !== "production" && config.devMailDirectory) {
      await mkdir(config.devMailDirectory, { recursive: true, mode: 0o700 });
      await writeFile(join(config.devMailDirectory, `${item.id}.json`),
        JSON.stringify({ to: item.email, subject, url: url.href }, null, 2), { mode: 0o600 });
      return "sent";
    }
    if (!smtp) throw new DeliveryError("smtp_not_configured");
    try {
      const result = await smtp.sendMail({
        from, to: item.email, subject, text, messageId: `<${item.id}@${config.publicOrigin.hostname}>`,
      });
      if (!result.accepted.length) throw new DeliveryError("smtp_recipient_rejected");
      return "sent";
    } catch (error) {
      if (error instanceof DeliveryError) throw error;
      throw new DeliveryError("smtp_delivery_failed");
    }
  };
}

function encode(segment: unknown) {
  return Buffer.from(JSON.stringify(segment)).toString("base64url");
}

function createApnsSender(config: Config) {
  let currentJWT: { token: string; minted: number } | undefined;
  async function providerToken() {
    const apns = config.apns;
    if (!apns) throw new DeliveryError("apns_not_configured");
    const now = Math.floor(Date.now() / 1000);
    if (!currentJWT || now - currentJWT.minted >= 45 * 60) {
      try {
        const key = createPrivateKey(await readFile(apns.keyPath, "utf8"));
        const data = `${encode({ alg: "ES256", kid: apns.keyId })}.${encode({ iss: apns.teamId, iat: now })}`;
        const signature = sign("sha256", Buffer.from(data), { key, dsaEncoding: "ieee-p1363" });
        currentJWT = { token: `${data}.${signature.toString("base64url")}`, minted: now };
      } catch {
        throw new DeliveryError("apns_key_invalid");
      }
    }
    return currentJWT.token;
  }

  return async function send(token: string, environment: string, payload: PushPayload, id: string) {
    const jwt = await providerToken();
    const host = environment === "production" ? "https://api.push.apple.com" : "https://api.sandbox.push.apple.com";
    const client = connect(host);
    try {
      return await new Promise<{ status: number; reason: string }>((resolve, reject) => {
        client.once("error", reject);
        const timeout = setTimeout(() => {
          reject(new DeliveryError("apns_timeout"));
          client.destroy();
        }, 12_000);
        client.once("close", () => clearTimeout(timeout));
        const request = client.request({
          ":method": "POST", ":path": `/3/device/${token}`, authorization: `bearer ${jwt}`,
          "apns-topic": config.apns!.topic, "apns-push-type": "alert", "apns-priority": "10",
          "apns-id": id, "apns-expiration": String(Math.floor(Date.now() / 1000) + 3600),
        });
        let status = 0;
        let response = "";
        request.on("response", headers => { status = Number(headers[":status"]); });
        request.setEncoding("utf8");
        request.on("data", chunk => { if (response.length < 4096) response += chunk; });
        request.on("error", reject);
        request.on("end", () => {
          try {
            resolve({ status, reason: response ? String(JSON.parse(response).reason) : "" });
          } catch {
            reject(new DeliveryError("apns_invalid_response"));
          }
        });
        request.end(JSON.stringify({
          aps: { alert: { title: payload.title, body: payload.body }, sound: "default" },
          kind: payload.kind, resourceId: payload.resourceId,
        }));
      });
    } catch (error) {
      if (error instanceof DeliveryError) throw error;
      throw new DeliveryError("apns_connection_failed");
    } finally {
      client.destroy();
    }
  };
}

async function canReceive(db: DB, item: OutboxItem, payload: PushPayload) {
  const { kind, resourceId } = payload;
  if (kind === "payments") {
    return one(db, "SELECT 1 FROM payments WHERE id=$1 AND athlete_id=$2", [resourceId, item.account_id]);
  }
  if (kind === "schedule") {
    return one(db, `SELECT 1 FROM training_sessions t JOIN group_members m ON m.group_id=t.group_id
      JOIN connections c ON c.coach_id=t.coach_id AND c.athlete_id=m.athlete_id
      JOIN training_groups g ON g.id=t.group_id JOIN accounts a ON a.id=t.coach_id
      WHERE t.id=$1 AND m.athlete_id=$2 AND c.revoked_at IS NULL AND g.archived_at IS NULL
        AND a.disabled_at IS NULL AND a.deleted_at IS NULL AND a.is_coach`, [resourceId, item.account_id]);
  }
  return one(db, `SELECT 1 FROM announcements t JOIN connections c ON c.coach_id=t.coach_id
    JOIN accounts a ON a.id=t.coach_id
    WHERE t.id=$1 AND c.athlete_id=$2 AND c.revoked_at IS NULL
      AND a.disabled_at IS NULL AND a.deleted_at IS NULL AND a.is_coach
      AND (NOT EXISTS (SELECT 1 FROM announcement_groups g WHERE g.announcement_id=t.id)
         OR EXISTS (SELECT 1 FROM announcement_groups g JOIN group_members m ON m.group_id=g.group_id
           JOIN training_groups tg ON tg.id=m.group_id AND tg.archived_at IS NULL
           WHERE g.announcement_id=t.id AND m.athlete_id=$2))`, [resourceId, item.account_id]);
}

export function createDelivery(pool: Pool, config: Config, report: (code: string) => void = () => {}) {
  const mail = createMailSender(config);
  const apns = createApnsSender(config);
  async function push(db: DB, item: OutboxItem, payload: PushPayload): Promise<DeliveryResult> {
    const kind = payload.kind;
    if (kind !== "announcements" && kind !== "schedule" && kind !== "payments") return "discard";
    const device = await one<{ token: string; environment: string; session_id: string }>(db, `SELECT d.token,d.environment,d.session_id
      FROM devices d JOIN sessions_auth s ON s.id=d.session_id
      LEFT JOIN notification_settings n ON n.account_id=d.account_id WHERE d.token=$1 AND d.account_id=$2
      AND s.revoked_at IS NULL AND s.expires_at>now() AND COALESCE(n.${kind},true)`,
    [item.device_token, item.account_id]);
    if (!device || !await canReceive(db, item, payload)) return "discard";
    // Jobs queued before the rename may still contain the former announcement text.
    const notification = kind === "announcements" && payload.body === "Откройте iBorcuha, чтобы прочитать"
      ? { ...payload, body: "Откройте Matori, чтобы прочитать" }
      : payload;
    const result = await apns(device.token, device.environment, notification, item.id);
    if (result.status === 200) return "sent";
    if (result.status === 410 || result.reason === "BadDeviceToken") {
      await db.query("DELETE FROM devices WHERE token=$1 AND account_id=$2 AND session_id=$3",
        [device.token, item.account_id, device.session_id]);
      return "discard";
    }
    throw new DeliveryError(`apns_http_${result.status}`);
  }

  async function sendOne() {
    return transaction(pool, async db => {
      const item = await one<OutboxItem>(db, `SELECT o.id,o.channel,o.account_id,o.payload,o.attempts,o.device_token,
        a.email,a.disabled_at,a.deleted_at FROM delivery_outbox o JOIN accounts a ON a.id=o.account_id
        WHERE o.delivered_at IS NULL AND o.discarded_at IS NULL AND o.next_attempt_at<=now() AND o.expires_at>now()
        ORDER BY o.next_attempt_at,o.id LIMIT 1 FOR UPDATE OF o SKIP LOCKED`);
      if (!item) return false;
      try {
        const result = item.disabled_at || item.deleted_at ? "discard"
          : item.channel === "mail" ? await mail(item, item.payload as MailPayload) : await push(db, item, item.payload as PushPayload);
        await db.query(`UPDATE delivery_outbox SET attempts=attempts+1,payload='{}',last_error=NULL,
          delivered_at=CASE WHEN $2='sent' THEN now() END, discarded_at=CASE WHEN $2='discard' THEN now() END WHERE id=$1`,
        [item.id, result]);
      } catch (error) {
        const code = error instanceof DeliveryError ? error.message : "delivery_internal_error";
        report(code);
        const seconds = Math.min(3600, 15 * 2 ** Math.min(item.attempts, 8));
        await db.query(`UPDATE delivery_outbox SET attempts=attempts+1,last_error=$2,
          next_attempt_at=now()+make_interval(secs=>$3) WHERE id=$1`, [item.id, code, seconds]);
      }
      return true;
    });
  }

  async function cleanExpired() {
    await pool.query(`UPDATE delivery_outbox SET discarded_at=now(),payload='{}',last_error=COALESCE(last_error,'delivery_expired')
      WHERE delivered_at IS NULL AND discarded_at IS NULL AND expires_at<=now()`);
    await pool.query("DELETE FROM delivery_outbox WHERE created_at<now()-interval '30 days'");
    await pool.query("DELETE FROM auth_tokens WHERE expires_at<now()-interval '1 day'");
    await pool.query("DELETE FROM access_tokens WHERE expires_at<now()");
    await pool.query(`DELETE FROM sessions_auth WHERE expires_at<now()-interval '1 day'
      OR revoked_at<now()-interval '1 day'`);
  }

  return { sendOne, cleanExpired };
}
