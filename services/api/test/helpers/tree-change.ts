import type { DatabaseService } from '../../src/database/database.service';

/**
 * Runs `action` while a second connection changes the tree: that connection holds the tree, waits until the
 * action is queued behind it, and then takes the row a change of the tree takes. An action that already holds
 * that row makes a circle, and PostgreSQL ends one of the two.
 */
export async function duringTreeChange<T>(
  db: DatabaseService, rowSql: string, params: unknown[], action: () => Promise<T>,
): Promise<T> {
  let running: Promise<T> | undefined;
  await db.transaction(async (tree) => {
    await tree.query("SELECT pg_advisory_xact_lock(hashtext('kashyap_lineage_graph'))");
    running = action();
    running.catch(() => undefined);
    await queuedForALock(db);
    // Past deadlock_timeout, so that a circle ends this connection and never the action, which might try
    // again and so hide it.
    await new Promise((resolve) => setTimeout(resolve, 1200));
    await tree.query(rowSql, params);
  });
  return running!;
}

/** Waits until somebody in this database waits for a named (advisory) lock. */
export async function queuedForALock(db: DatabaseService): Promise<void> {
  for (let i = 0; i < 400; i++) {
    const waiting = await db.query(`SELECT 1 FROM pg_locks WHERE locktype = 'advisory' AND NOT granted
      AND database = (SELECT oid FROM pg_database WHERE datname = current_database())`);
    if (waiting.rows.length) return;
    await new Promise((resolve) => setTimeout(resolve, 10));
  }
  throw new Error('Nobody queued for the lock');
}
