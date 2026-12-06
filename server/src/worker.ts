import { setTimeout as pause } from "node:timers/promises";
import { configFromEnv } from "./config.js";
import { createPool } from "./db.js";
import { createDelivery } from "./delivery.js";

const config = configFromEnv();
const pool = createPool(config.databaseUrl);
const stop = new AbortController();
for (const signal of ["SIGINT", "SIGTERM"] as const) {
  process.once(signal, () => stop.abort());
}
const worker = createDelivery(pool, config, code => process.stderr.write(`delivery=${code}\n`));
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
  await pool.end();
}
