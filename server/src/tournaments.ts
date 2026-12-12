import type { FastifyInstance } from "fastify";
import { z } from "zod";
import { nativeActor } from "./auth.js";
import type { Config } from "./config.js";
import { digest } from "./crypto.js";
import { one, type Pool, transaction } from "./db.js";
import { date, requireRow } from "./http.js";
import { createTournamentPageReader, TournamentFetchError } from "./tournament-fetch.js";
import { tournamentSources } from "./tournament-sources.js";
import { tournamentSports, type TournamentPage, type TournamentSource } from "./tournament-types.js";

const refreshIntervalSeconds = 6 * 60 * 60;
const staleAfterSeconds = 2 * refreshIntervalSeconds;
const failedRetrySeconds = 60 * 60;
const cleanText = (limit: number) => z.string().trim().min(1).max(limit).transform(value => value.replace(/\s+/gu, " "));
const sourceKey = z.string().trim().min(1).max(240);
const candidate = z.object({
  sourceKey, title: cleanText(500), sports: z.array(z.enum(tournamentSports)).min(1).max(tournamentSports.length)
    .transform(sports => [...new Set(sports)].sort()),
  startsOn: date, endsOn: date.nullable(), location: cleanText(700).nullable(), organizer: cleanText(500).nullable(),
  sourceURL: z.url().max(2048),
}).refine(row => !row.startsOn.startsWith("0000") && (row.endsOn === null || row.endsOn >= row.startsOn));

function verifiedPage(source: TournamentSource, page: TournamentPage) {
  if ((!page.items.length && !page.cancelledKeys?.length) || page.items.length > 1500) throw new Error("Unusable tournament listing");
  const items = new Map<string, z.output<typeof candidate>>();
  for (const raw of page.items) {
    const item = candidate.parse(raw);
    const url = new URL(item.sourceURL);
    if (url.protocol !== "https:" || url.port || url.username || url.password || !source.linkHosts.includes(url.hostname)) {
      throw new Error("Unrelated source link");
    }
    for (const parameter of [...url.searchParams.keys()]) {
      if (/^(?:utm_.*|fbclid|yclid|gclid)$/i.test(parameter)) url.searchParams.delete(parameter);
    }
    item.sourceURL = url.href;
    const previous = items.get(item.sourceKey);
    if (previous && JSON.stringify(previous) !== JSON.stringify(item)) throw new Error("Conflicting tournament records");
    items.set(item.sourceKey, item);
  }
  const cancelledKeys = z.array(sourceKey).max(1500).parse(page.cancelledKeys ?? []);
  for (const key of cancelledKeys) items.delete(key);
  return { items: [...items.values()], cancelledKeys };
}

async function syncSource(pool: Pool, source: TournamentSource, today: string, signal: AbortSignal,
                          request: typeof fetch, onFailure: (id: string, reason: string) => void) {
  const claim = await one<{ attempt_id: string }>(pool, `UPDATE tournament_sources SET
      attempt_id=gen_random_uuid(),name=$2,next_attempt_at=now()+interval '3 minutes'
    WHERE id=$1 AND next_attempt_at<=now() RETURNING attempt_id`, [source.id, source.name]);
  if (!claim) return;
  const { attempt_id: attempt } = claim;

  try {
    const page = verifiedPage(source, await source.load(createTournamentPageReader(source.entryURL, signal, request), today));
    signal.throwIfAborted();
    await transaction(pool, async db => {
      const current = await one(db, "SELECT id FROM tournament_sources WHERE id=$1 AND attempt_id=$2 FOR UPDATE",
        [source.id, attempt]);
      if (!current) return;
      await db.query(`INSERT INTO tournaments (id,source_id,source_key,title,sports,starts_on,ends_on,location,source_url,organizer)
        SELECT v.id,$1,v."sourceKey",v.title,v.sports,v."startsOn",v."endsOn",v.location,v."sourceURL",v.organizer
        FROM jsonb_to_recordset($2::jsonb) AS v(id text,"sourceKey" text,title text,sports text[],"startsOn" date,
          "endsOn" date,location text,"sourceURL" text,organizer text)
        ON CONFLICT (source_id,source_key) DO UPDATE SET title=EXCLUDED.title,sports=EXCLUDED.sports,
          starts_on=EXCLUDED.starts_on,ends_on=EXCLUDED.ends_on,location=EXCLUDED.location,
          source_url=EXCLUDED.source_url,organizer=EXCLUDED.organizer`, [source.id, JSON.stringify(page.items.map(row => ({
        ...row, id: `${source.id}:${digest(row.sourceKey)}`,
      })))]);
      // Some official calendars paginate or remove entries after registration closes. Only explicit cancellations override a stored event.
      await db.query("DELETE FROM tournaments WHERE source_id=$1 AND source_key=ANY($2::text[])", [source.id, page.cancelledKeys]);
      await db.query(`UPDATE tournament_sources SET attempt_id=NULL,last_success_at=now(),last_attempt_failed=false,
        next_attempt_at=now()+$2*interval '1 second' WHERE id=$1`, [source.id, refreshIntervalSeconds]);
    });
  } catch (error) {
    if (signal.aborted) {
      await pool.query(`UPDATE tournament_sources SET attempt_id=NULL,next_attempt_at=now()
        WHERE id=$1 AND attempt_id=$2`, [source.id, attempt]);
      return;
    }
    const retrySeconds = error instanceof TournamentFetchError ? Math.max(failedRetrySeconds, error.retryAfterSeconds) : failedRetrySeconds;
    await pool.query(`UPDATE tournament_sources SET attempt_id=NULL,last_attempt_failed=true,
      next_attempt_at=now()+$3*interval '1 second' WHERE id=$1 AND attempt_id=$2`, [source.id, attempt, retrySeconds]);
    onFailure(source.id, error instanceof TournamentFetchError ? error.message : "Unable to read or save event listing");
  }
}

export async function synchronizeTournaments(pool: Pool, options: {
  timezone: string;
  signal: AbortSignal;
  request?: typeof fetch;
  sources?: readonly TournamentSource[];
  onFailure?: (id: string, reason: string) => void;
}) {
  options.signal.throwIfAborted();
  const { today } = requireRow(await one<{ today: string }>(pool,
    "SELECT (CURRENT_TIMESTAMP AT TIME ZONE $1::text)::date::text AS today", [options.timezone]));
  const sources = options.sources ?? tournamentSources;
  const onFailure = options.onFailure ?? (() => undefined);
  const results = await Promise.allSettled(sources.map(source =>
    syncSource(pool, source, today, options.signal, options.request ?? fetch, onFailure)));
  for (const [index, result] of results.entries()) {
    if (result.status === "rejected" && !options.signal.aborted) onFailure(sources[index]!.id, "Calendar database unavailable");
  }
}

export function registerTournaments(app: FastifyInstance, pool: Pool, config: Config) {
  app.get("/tournaments", async req => {
    await nativeActor(pool, req);
    const timezone = config.businessTimeZone ?? "Europe/Moscow";
    return requireRow(await one(pool, `WITH active AS (
        SELECT t.id,t.title,t.sports,t.starts_on::text AS "startsOn",t.ends_on::text AS "endsOn",t.location,
          s.name AS "sourceName",t.source_url AS "sourceURL",t.organizer,
          row_number() OVER (PARTITION BY t.source_url,lower(t.title),t.sports,t.starts_on,t.ends_on,lower(t.location)
            ORDER BY t.created_at,t.id) AS duplicate_rank
        FROM tournaments t JOIN tournament_sources s ON s.id=t.source_id
        WHERE COALESCE(t.ends_on,t.starts_on)>=(CURRENT_TIMESTAMP AT TIME ZONE $1::text)::date
      ), items AS (
        SELECT id,title,sports,"startsOn","endsOn",location,"sourceName","sourceURL",organizer
        FROM active WHERE duplicate_rank=1
      ), sources AS (
        SELECT id,name,to_char(last_success_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') AS "lastUpdatedAt",
          (last_success_at IS NULL OR last_attempt_failed OR last_success_at<now()-$2*interval '1 second') AS "isStale"
        FROM tournament_sources
      ) SELECT COALESCE((SELECT json_agg(items ORDER BY "startsOn",title,id) FROM items),'[]') AS items,
          COALESCE((SELECT json_agg(sources ORDER BY id) FROM sources),'[]') AS sources`, [timezone, staleAfterSeconds]));
  });
}
