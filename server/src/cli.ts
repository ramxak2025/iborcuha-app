import { configFromEnv } from "./config.js";
import { createPool, one, transaction } from "./db.js";
import { migrate } from "./migrations.js";

const command = process.argv[2];
const config = configFromEnv();
const pool = createPool(config.databaseUrl);
try {
  if (command === "migrate") {
    await migrate(pool);
    process.stdout.write("Database migrations applied.\n");
  } else if (command === "grant-admin" || command === "revoke-admin") {
    const email = process.argv[3]?.trim().toLowerCase();
    if (!email || !email.includes("@")) throw new Error("Provide the email of an existing account");
    const grant = command === "grant-admin";
    await transaction(pool, async db => {
      // Serialize grants so the system never bootstraps more than one owner.
      await db.query("SELECT pg_advisory_xact_lock(7924906315110)");
      if (grant && await one(db, "SELECT id FROM accounts WHERE is_superadmin AND email<>$1", [email])) {
        throw new Error("An owner already exists. Revoke that grant before transferring ownership.");
      }
      const result = await db.query(`UPDATE accounts SET is_superadmin=$2 WHERE email=$1
        AND verified_at IS NOT NULL AND deleted_at IS NULL AND disabled_at IS NULL RETURNING id`, [email, grant]);
      const actor = result.rows[0];
      if (!actor) throw new Error("No active verified account matched");
      await db.query(`UPDATE sessions_auth SET revoked_at=now()
        WHERE account_id=$1 AND channel='admin' AND revoked_at IS NULL`, [actor.id]);
      await db.query("INSERT INTO admin_audit (actor_id,target_id,action) VALUES ($1,$1,$2)",
        [actor.id, grant ? "owner_granted_cli" : "owner_revoked_cli"]);
    });
    process.stdout.write(grant ? "Owner grant recorded.\n" : "Owner grant revoked.\n");
  } else {
    throw new Error("Use migrate, grant-admin <email>, or revoke-admin <email>");
  }
} catch (error) {
  process.stderr.write((error instanceof Error ? error.message : "Command failed") + "\n");
  process.exitCode = 1;
} finally {
  await pool.end();
}
