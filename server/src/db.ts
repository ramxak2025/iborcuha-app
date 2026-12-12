import pg from "pg";
import type { PoolClient, QueryResultRow } from "pg";

export type DB = Pick<PoolClient, "query">;
export type Pool = pg.Pool;

export function createPool(connectionString: string) {
  return new pg.Pool({ connectionString, max: 12, statement_timeout: 15_000 });
}

export async function one<T extends QueryResultRow = QueryResultRow>(
  db: DB, sql: string, args: unknown[] = [],
): Promise<T | undefined> {
  return (await db.query<T>(sql, args)).rows[0];
}

export async function transaction<T>(pool: Pool, work: (db: DB) => Promise<T>): Promise<T> {
  const db = await pool.connect();
  try {
    await db.query("BEGIN");
    const result = await work(db);
    await db.query("COMMIT");
    return result;
  } catch (error) {
    await db.query("ROLLBACK");
    throw error;
  } finally {
    db.release();
  }
}
