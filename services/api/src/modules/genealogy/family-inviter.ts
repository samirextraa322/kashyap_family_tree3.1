import type { QueryResultRow } from 'pg';
import { FAMILY_CODE_SCOPE_DAYS } from './family-code.policy';

interface Runner {
  query<T extends QueryResultRow>(sql: string, params?: unknown[]): Promise<{ rows: T[] }>;
}

/**
 * Whose family may this account look in: the Person who invited it, taken from the newest of a used
 * access invite or a redeemed family code. An access invite counts as it always did. A family code counts
 * only while the account is not yet in the tree, the code is not cancelled, it was redeemed in the last
 * FAMILY_CODE_SCOPE_DAYS, and its issuer is still an active account linked to that Person.
 */
export async function familyInviterPersonId(runner: Runner, accountId: string): Promise<string | null> {
  const res = await runner.query<{ issuer_person_id: string | null }>(
    `SELECT issuer_person_id FROM (
       SELECT issuer_person_id, used_at, created_at
         FROM access_invites
        WHERE used_by = $1 AND status = 'used'
       UNION ALL
       SELECT c.issuer_person_id, u.used_at, c.created_at
         FROM family_code_uses u
         JOIN family_codes c ON c.id = u.code_id AND c.revoked_at IS NULL
         JOIN user_accounts me ON me.id = u.account_id AND me.person_id IS NULL
         JOIN user_accounts i ON i.id = c.issuer_account_id AND i.is_active = TRUE AND i.is_suspended = FALSE
              AND i.deleted_at IS NULL AND i.person_id = c.issuer_person_id
         JOIN persons p ON p.id = c.issuer_person_id AND p.is_archived = FALSE
        WHERE u.account_id = $1 AND u.used_at > CURRENT_TIMESTAMP - ($2::int * INTERVAL '1 day')
     ) invited
     ORDER BY used_at DESC NULLS LAST, created_at DESC
     LIMIT 1`,
    [accountId, FAMILY_CODE_SCOPE_DAYS],
  );
  return res.rows[0]?.issuer_person_id ?? null;
}
