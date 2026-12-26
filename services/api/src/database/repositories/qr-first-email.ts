import type { PoolClient } from 'pg';
import type { AuditOutboxRepository } from './audit-outbox.repository';
import { tellAccountKeepers } from './safety-notices';

/** How long a first email waits when it is added long after the sign-in. */
export const FIRST_EMAIL_WAIT_HOURS = 48;
/** How long the family can still take a first email back, counted from the day it was asked for. */
export const FIRST_EMAIL_REVERSE_DAYS = 7;

/**
 * SQL, true for an account made by a QR code that has no email or phone: it has nothing to sign in again with.
 * `account` is a SQL expression, never a request value.
 */
export function noWayBackSql(account: string): string {
  return `EXISTS (SELECT 1 FROM user_accounts nb WHERE nb.id = ${account} AND nb.created_by_qr_at IS NOT NULL AND nb.phone_number IS NULL
    AND NOT EXISTS (SELECT 1 FROM account_email_identities e WHERE e.user_id = nb.id))`;
}

type Transact = { transaction<T>(run: (tx: PoolClient) => Promise<T>): Promise<T> };
type Query = { query(text: string, params?: unknown[]): Promise<{ rows: { email: string; user_id: string }[] }> };

/** Turns waiting first emails whose time has come into real ones, for one account or one address. */
export async function applyDueFirstEmails(db: Query & Transact, audit: AuditOutboxRepository, by: { userId: string } | { email: string }): Promise<void> {
  const [column, value] = 'userId' in by ? ['user_id', by.userId] : ['email', by.email];
  const due = (await db.query(`SELECT email, user_id FROM qr_first_emails WHERE ${column} = $1 AND status = 'WAITING' AND effective_at <= CURRENT_TIMESTAMP`, [value])).rows;
  for (const { email, user_id: userId } of due) {
    await db.transaction(async (tx) => {
      // The order email sign-in takes them in: the address, the account, then this row.
      await tx.query('SELECT pg_advisory_xact_lock(hashtextextended($1, 0))', [email]);
      const open = (await tx.query('SELECT 1 FROM user_accounts WHERE id = $1 AND is_active AND NOT is_suspended AND deleted_at IS NULL FOR UPDATE', [userId])).rows.length;
      const row = (await tx.query<{ id: string }>(
        "SELECT id FROM qr_first_emails WHERE user_id = $1 AND email = $2 AND status = 'WAITING' AND effective_at <= CURRENT_TIMESTAMP FOR UPDATE", [userId, email])).rows[0];
      if (!row || !open) return;
      const added = (await tx.query(
        `INSERT INTO account_email_identities(email, user_id) SELECT $1, $2 WHERE ${noWayBackSql('$2::uuid')} ON CONFLICT DO NOTHING RETURNING email`, [email, userId])).rows.length;
      if (!added) return void (await endFirstEmail(tx, row.id, 'STOPPED', null));
      await tx.query("UPDATE qr_first_emails SET status = 'ADDED' WHERE id = $1", [row.id]);
      await audit.recordAuditIntent({ action: 'EMAIL_IDENTITY_LINKED', entityType: 'user_accounts', entityId: userId, actorId: userId, newValue: { waited: true } }, tx);
    });
  }
}

/** Notes a first email whose code was right, and tells the inviter and close family. The caller holds the account. */
export async function noteFirstEmail(tx: PoolClient, audit: AuditOutboxRepository, accountId: string, email: string, fresh: boolean): Promise<Date> {
  await tx.query(
    "UPDATE qr_first_emails SET status = 'STOPPED', email = NULL, decided_by = $1, decided_at = CURRENT_TIMESTAMP WHERE user_id = $1 AND status = 'WAITING'", [accountId]);
  const row = (await tx.query<{ id: string; effective_at: Date }>(
    `INSERT INTO qr_first_emails (user_id, email, status, effective_at)
     VALUES ($1, $2, $3, CURRENT_TIMESTAMP + make_interval(hours => $4)) RETURNING id, effective_at`,
    [accountId, email, fresh ? 'ADDED' : 'WAITING', fresh ? 0 : FIRST_EMAIL_WAIT_HOURS])).rows[0];
  await tellAccountKeepers(tx, audit, accountId, { action: 'FAMILY_SAFETY_EMAIL', entityType: 'QR_FIRST_EMAIL', entityId: row.id });
  return new Date(row.effective_at);
}

export async function endFirstEmail(tx: PoolClient, id: string, status: 'STOPPED' | 'REVERSED', by: string | null): Promise<void> {
  await tx.query('UPDATE qr_first_emails SET status = $2, email = NULL, decided_by = $3, decided_at = CURRENT_TIMESTAMP WHERE id = $1', [id, status, by]);
}
