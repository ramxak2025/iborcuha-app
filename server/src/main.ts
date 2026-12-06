import { buildApp } from "./app.js";
import { configFromEnv } from "./config.js";
import { createPool } from "./db.js";

const config = configFromEnv();
const pool = createPool(config.databaseUrl);
const app = await buildApp(config, pool);
app.addHook("onClose", async () => { await pool.end(); });
await pool.query("SELECT 1 FROM schema_migrations LIMIT 1");
await app.listen({ host: config.host, port: config.port });
for (const signal of ["SIGINT", "SIGTERM"] as const) {
  process.once(signal, () => { void app.close(); });
}
