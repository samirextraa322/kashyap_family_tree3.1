import type { PoolClient } from 'pg';

/** Signs an account out everywhere, or only where it signed in at or after `since`. */
export async function endSessions(tx: PoolClient, accountId: string, since: Date | null = null): Promise<void> {
  const mine = 'user_id = $1 AND ($2::timestamptz IS NULL OR authenticated_at >= $2)';
  const families = await tx.query<{ session_family_id: string }>(
    `SELECT DISTINCT session_family_id FROM user_sessions WHERE ${mine} AND revoked_at IS NULL ORDER BY 1`, [accountId, since]);
  // The order session management and refresh take them in, so a refresh in flight leaves nothing alive.
  for (const row of families.rows) {
    await tx.query('SELECT pg_advisory_xact_lock(hashtextextended($1, 0))', ['session-family:' + row.session_family_id]);
  }
  await tx.query(`UPDATE user_sessions SET revoked_at = COALESCE(revoked_at, CURRENT_TIMESTAMP) WHERE ${mine}`, [accountId, since]);
  await tx.query('DELETE FROM push_token_registrations WHERE user_id = $1 AND ($2::timestamptz IS NULL OR session_family_id = ANY($3::uuid[]))',
    [accountId, since, families.rows.map((row) => row.session_family_id)]);
}

/**
 * A QR code made this account for a place that turned out to be wrong. It has nothing else, so it is closed: no
 * sign-in on any phone, and none by an email that was added to it since.
 */
export async function closeQrAccount(tx: PoolClient, accountId: string): Promise<void> {
  await endSessions(tx, accountId);
  await tx.query('DELETE FROM account_email_identities WHERE user_id = $1', [accountId]);
  await tx.query(
    `UPDATE qr_first_emails SET status = CASE status WHEN 'ADDED' THEN 'REVERSED' ELSE 'STOPPED' END, email = NULL, decided_at = CURRENT_TIMESTAMP
      WHERE user_id = $1 AND status IN ('WAITING', 'ADDED')`, [accountId]);
  await tx.query('UPDATE user_accounts SET is_active = FALSE, updated_at = NOW() WHERE id = $1', [accountId]);
}
