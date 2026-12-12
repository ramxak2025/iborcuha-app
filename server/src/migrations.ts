import { readdir, readFile } from "node:fs/promises";
import { digest } from "./crypto.js";
import { type Pool, one } from "./db.js";

export async function migrate(pool: Pool) {
  const root = new URL("../../migrations/", import.meta.url);
  const files = (await readdir(root)).filter(name => /^\d{3}_[a-z0-9_]+\.sql$/.test(name)).sort();
  const client = await pool.connect();
  try {
    await client.query("SELECT pg_advisory_lock(7924906315108)");
    await client.query(`CREATE TABLE IF NOT EXISTS schema_migrations (
      name text PRIMARY KEY, digest text NOT NULL, applied_at timestamptz NOT NULL DEFAULT now())`);
    for (const name of files) {
      const sql = await readFile(new URL(name, root), "utf8");
      const hash = digest(sql);
      const old = await one<{ digest: string }>(client, "SELECT digest FROM schema_migrations WHERE name=$1", [name]);
      if (old) {
        if (old.digest !== hash) throw new Error(`Applied migration was changed: ${name}`);
        continue;
      }
      await client.query("BEGIN");
      try {
        await client.query(sql);
        await client.query("INSERT INTO schema_migrations (name,digest) VALUES ($1,$2)", [name, hash]);
        await client.query("COMMIT");
      } catch (error) {
        await client.query("ROLLBACK");
        throw error;
      }
    }
  } finally {
    await client.query("SELECT pg_advisory_unlock(7924906315108)");
    client.release();
  }
}
