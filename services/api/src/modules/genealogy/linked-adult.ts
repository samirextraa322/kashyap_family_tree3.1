import { ForbiddenException } from '@nestjs/common';
import type { PoolClient } from 'pg';
import { MinorPolicyService, minorNotAllowed } from '../profile';

/**
 * The Person of an active, verified, linked, adult member; anyone else is refused. Family codes and
 * invitations to relatives share this. Both rows stay locked for the transaction.
 */
export async function linkedAdultPersonId(tx: PoolClient, minorPolicy: MinorPolicyService, accountId: string): Promise<string> {
  const row = (await tx.query<{ person_id: string | null; is_active: boolean; is_suspended: boolean; deleted_at: Date | null; verified: boolean }>(
    `SELECT u.person_id, u.is_active, u.is_suspended, u.deleted_at,
            (u.is_phone_verified OR u.created_by_qr_at IS NOT NULL OR EXISTS (SELECT 1 FROM account_email_identities e
               WHERE e.user_id = u.id AND e.verified_at IS NOT NULL)) AS verified
       FROM user_accounts u WHERE u.id = $1 FOR SHARE`,
    [accountId],
  )).rows[0];
  if (!row || !row.is_active || row.is_suspended || row.deleted_at || !row.verified) {
    throw new ForbiddenException('Active verified account required');
  }
  const person = row.person_id
    ? (await tx.query<{ id: string; is_minor_protected: boolean }>(
        "SELECT id, is_minor_protected FROM persons WHERE id = $1 AND is_archived = FALSE AND living_status = 'LIVING' FOR SHARE",
        [row.person_id],
      )).rows[0]
    : undefined;
  if (!person) throw new ForbiddenException('A linked member account is required');
  if (person.is_minor_protected || (await minorPolicy.isKnownMinor(accountId, tx))) throw minorNotAllowed();
  return person.id;
}
