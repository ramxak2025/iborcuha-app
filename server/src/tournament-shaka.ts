import { createHash } from "node:crypto";
import { setTimeout as pause } from "node:timers/promises";
import { one, type Pool, transaction } from "./db.js";
import { createTournamentPageReader, TournamentFetchError } from "./tournament-fetch.js";
import { parseShakaDetail } from "./tournament-promoters.js";
import { shakaPosterURL } from "./tournament-posters.js";
import type { ReadTournamentPage } from "./tournament-types.js";

const origin = "https://shakasports.com";
const minimumDelay = 61_000;

async function reserveRequest(pool: Pool, crawlDelay: number, signal: AbortSignal) {
  while (true) {
    signal.throwIfAborted();
    const claimed = await one(pool, `INSERT INTO tournament_origin_requests (origin,next_request_at)
      VALUES ($1,clock_timestamp()+$2*interval '1 millisecond')
      ON CONFLICT (origin) DO UPDATE SET next_request_at=clock_timestamp()+$2*interval '1 millisecond'
      WHERE tournament_origin_requests.next_request_at<=clock_timestamp() RETURNING origin`, [origin, crawlDelay]);
    if (claimed) return;
    const retry = await one<{ delay: number }>(pool, `SELECT extract(epoch FROM next_request_at-clock_timestamp())::float8*1000 AS delay
      FROM tournament_origin_requests WHERE origin=$1`, [origin]);
    if (retry && retry.delay > 122_000) throw new TournamentFetchError("Shaka Sports requested a later retry", Math.ceil(retry.delay / 1000));
    await pause(Math.max(50, Math.ceil(retry?.delay ?? 0)), undefined, { signal });
  }
}

export function shakaPageReader(entryURL: string, pool: Pool, signal: AbortSignal, request: typeof fetch) {
  return createTournamentPageReader(entryURL, signal, request,
    { minimumDelay, budget: 225_000, beforeRequest: (delay, deadline) => reserveRequest(pool, delay, deadline) });
}

export async function deferShakaRequests(pool: Pool, error: unknown) {
  if (error instanceof TournamentFetchError && error.retryAfterSeconds > 0) {
    await pool.query(`UPDATE tournament_origin_requests SET next_request_at=GREATEST(next_request_at,now()+$2*interval '1 second')
      WHERE origin=$1`, [origin, error.retryAfterSeconds]);
  }
}

interface PendingDetail {
  id: string;
  sourceKey: string;
  title: string;
  startsOn: string;
  attemptExpires: string;
}

export async function refreshShakaDetail(pool: Pool, read: ReadTournamentPage, today: string, signal: AbortSignal) {
  const pending = await transaction(pool, async db => {
    const slot = await one(db, `UPDATE tournament_sources SET detail_next_attempt_at=now()+interval '2 minutes'
      WHERE id='shaka' AND NOT last_attempt_failed AND detail_next_attempt_at<=now() RETURNING id`);
    if (!slot) return;
    return one<PendingDetail>(db, `WITH next AS (
      SELECT id FROM tournaments WHERE source_id='shaka' AND source_key ~ '^[0-9]{1,12}$'
        AND COALESCE(ends_on,starts_on)>=$1::date AND detail_next_attempt_at<=now()
      ORDER BY detail_priority_at DESC NULLS LAST,detail_checked_at ASC NULLS FIRST,starts_on,id LIMIT 1 FOR UPDATE SKIP LOCKED
    ) UPDATE tournaments t SET detail_next_attempt_at=now()+interval '5 minutes'
      FROM next WHERE t.id=next.id RETURNING t.id,t.source_key AS "sourceKey",t.title,t.starts_on::text AS "startsOn",
        t.detail_next_attempt_at::text AS "attemptExpires"`, [today]);
  });
  if (!pending) return;

  try {
    const item = parseShakaDetail(await read(`${origin}/event/${pending.sourceKey}`), pending);
    signal.throwIfAborted();
    await pool.query(`UPDATE tournaments SET detail_facts=$4,detail_registration_url=$5,
      detail_registration_ends_on=$6,detail_checked_at=now(),detail_next_attempt_at=now()+
        CASE WHEN $5::text IS NULL THEN interval '12 hours' ELSE interval '4 hours' END,detail_priority_at=NULL
      WHERE id=$1 AND detail_next_attempt_at=$2 AND starts_on=$3::date`, [pending.id, pending.attemptExpires,
      pending.startsOn, JSON.stringify(item.facts), item.registrationURL, item.registrationEndsOn]);
  } catch (error) {
    const seconds = signal.aborted ? 0 : error instanceof TournamentFetchError ? Math.max(1800, error.retryAfterSeconds) : 1800;
    await pool.query(`UPDATE tournaments SET detail_next_attempt_at=now()+$3*interval '1 second'
      WHERE id=$1 AND detail_next_attempt_at=$2`, [pending.id, pending.attemptExpires, seconds]);
    await deferShakaRequests(pool, error);
    if (!signal.aborted) throw error;
  }
}

export async function refreshShakaPoster(pool: Pool, read: ReturnType<typeof shakaPageReader>, today: string, signal: AbortSignal) {
  const pending = await one<{ id: string; url: string; attempt: string }>(pool, `WITH next AS (
      SELECT t.id FROM tournaments t JOIN tournament_sources s ON s.id=t.source_id
      WHERE t.source_id='shaka' AND NOT s.last_attempt_failed AND t.poster_url IS NOT NULL
        AND COALESCE(t.ends_on,t.starts_on)>=$1::date AND t.poster_next_attempt_at<=now()
        AND NOT EXISTS (SELECT 1 FROM tournament_poster_cache c WHERE c.tournament_id=t.id AND c.source_url=t.poster_url)
      ORDER BY t.poster_priority_at DESC NULLS LAST,t.starts_on,t.id LIMIT 1 FOR UPDATE OF t SKIP LOCKED
    ) UPDATE tournaments t SET poster_next_attempt_at=now()+interval '5 minutes'
      FROM next WHERE t.id=next.id RETURNING t.id,t.poster_url AS url,t.poster_next_attempt_at::text AS attempt`, [today]);
  if (!pending) return;

  try {
    const url = shakaPosterURL(pending.url);
    if (!url || url !== pending.url) throw new TournamentFetchError("Unverified Shaka poster URL");
    const poster = await read.readPoster(url, candidate => shakaPosterURL(candidate) === url);
    const version = createHash("sha256").update(poster.content).digest("hex");
    signal.throwIfAborted();
    await transaction(pool, async db => {
      const current = await one(db, `UPDATE tournaments SET poster_priority_at=NULL
        WHERE id=$1 AND poster_next_attempt_at=$2 AND poster_url=$3 RETURNING id`, [pending.id, pending.attempt, url]);
      if (!current) return;
      await db.query(`INSERT INTO tournament_poster_cache (tournament_id,source_url,version,content_type,content)
        VALUES ($1,$2,$3,$4,$5) ON CONFLICT (tournament_id) DO UPDATE SET
          source_url=EXCLUDED.source_url,version=EXCLUDED.version,content_type=EXCLUDED.content_type,content=EXCLUDED.content`,
      [pending.id, url, version, poster.contentType, poster.content]);
    });
  } catch (error) {
    const delay = signal.aborted ? 0 : error instanceof TournamentFetchError ? Math.max(900, error.retryAfterSeconds) : 900;
    await pool.query(`UPDATE tournaments SET poster_next_attempt_at=now()+$3*interval '1 second'
      WHERE id=$1 AND poster_next_attempt_at=$2`, [pending.id, pending.attempt, delay]);
    await deferShakaRequests(pool, error);
    if (!signal.aborted) throw error;
  }
}
