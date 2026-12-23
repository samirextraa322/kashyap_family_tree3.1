import { ForbiddenException } from '@nestjs/common';

interface Queryable {
  query(text: string, values?: unknown[]): Promise<{ rows: unknown[] }>;
}

/**
 * Requires a current, active Super Admin with a verified phone or a verified email (sign-in is by email in the pilot).
 * Holds the account and role rows for the transaction, so a revocation cannot race the write.
 */
export async function requireCurrentSuperAdmin(tx: Queryable, userId: string): Promise<void> {
  const { rows } = await tx.query(`SELECT u.id FROM user_accounts u JOIN user_roles r ON r.user_id=u.id AND r.role='SUPER_ADMIN'
   WHERE u.id=$1 AND u.is_active=TRUE AND u.is_suspended=FALSE AND u.deleted_at IS NULL
     AND (u.is_phone_verified=TRUE OR EXISTS(SELECT 1 FROM account_email_identities e WHERE e.user_id=u.id AND e.verified_at IS NOT NULL))
   FOR SHARE OF u,r`, [userId]);
  if (!rows.length) throw new ForbiddenException('Current verified Super Admin authority required');
}
