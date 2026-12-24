interface Queryable {
  query(text: string, values?: unknown[]): Promise<unknown>;
}

/**
 * Held for the transaction by anything that can take a Super Admin away (suspending an account,
 * removing the role). Taking it before re-reading the caller's own authority means two Super Admins
 * cannot remove each other at once, so one always remains.
 */
export async function lockSuperAdminRoster(tx: Queryable): Promise<void> {
  await tx.query("SELECT pg_advisory_xact_lock(hashtext('super-admin-roster'))");
}
