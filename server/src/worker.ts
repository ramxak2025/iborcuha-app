import { setTimeout as pause } from "node:timers/promises";
import { configFromEnv } from "./config.js";
import { createPool } from "./db.js";
import { createDelivery } from "./delivery.js";
import { synchronizeTournaments } from "./tournaments.js";

const config = configFromEnv();
const pool = createPool(config.databaseUrl);
const stop = new AbortController();
for (const signal of ["SIGINT", "SIGTERM"] as const) {
  process.once(signal, () => stop.abort());
}
const worker = createDelivery(pool, config, code => process.stderr.write(`delivery=${code}\n`));
const calendar = (async () => {
  while (!stop.signal.aborted) {
    try {
      await synchronizeTournaments(pool, {
        timezone: config.businessTimeZone ?? "Europe/Moscow", signal: stop.signal,
        onFailure: (id, reason) => process.stderr.write(`tournaments=${id} ${reason}\n`),
      });
    } catch {
      if (!stop.signal.aborted) process.stderr.write("tournaments=database unavailable\n");
    }
    await pause(5 * 60_000, undefined, { signal: stop.signal }).catch(() => undefined);
  }
})();
let cleanedAt = 0;
try {
  while (!stop.signal.aborted) {
    if (Date.now() - cleanedAt > 60_000) {
      await worker.cleanExpired();
      cleanedAt = Date.now();
    }
    if (!await worker.sendOne()) await pause(1200, undefined, { signal: stop.signal });
  }
} catch (error) {
  if (!stop.signal.aborted) {
    process.stderr.write("worker stopped: database or runtime error\n");
    process.exitCode = 1;
  }
} finally {
  stop.abort();
  await calendar;
  await pool.end();
}
