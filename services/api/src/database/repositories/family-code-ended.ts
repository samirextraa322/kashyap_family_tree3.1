import type { PoolClient } from 'pg';
import { familyCodeJoinEnabled } from '../../platform/config/family-code-join';
import { endSessions } from './end-sessions';

/**
 * A waiting family-code request that ends without its applicant doing it: they are told once, in the same
 * transaction as whatever ended it. Lock the tree first, as every caller that changes it already does.
 */

/** One FAMILY_CODE_JOIN_ENDED for each applicant, naming nobody. A code already revoked has told its own. */
export async function tellRequestsEnded(tx: PoolClient, requestIds: readonly string[], atRevocation = false): Promise<void> {
  if (!familyCodeJoinEnabled() || !requestIds.length) return;
  await tx.query(
    `INSERT INTO audit_outbox (action, entity_type, entity_id, actor_role, new_value, status, family_id)
     SELECT 'FAMILY_CODE_JOIN_ENDED', 'FAMILY_CODE_JOIN', r.id::text, 'SYSTEM',
            jsonb_build_object('recipientIds', jsonb_build_array(r.account_id)), 'PENDING', r.family_id
       FROM family_code_join_requests r
      WHERE r.id = ANY($1::uuid[])
        AND ($2::boolean OR NOT EXISTS (SELECT 1 FROM family_codes c WHERE c.id = r.code_id AND c.revoked_at IS NOT NULL))`,
    [requestIds, atRevocation]);
}

/** An account that came only to ask, and has nothing else, is signed out. */
export async function revokeHalfApprovedSessionsIfUnbound(tx: PoolClient, accountId: string): Promise<boolean> {
  const check = (await tx.query<{ keep: boolean }>(
    `SELECT (
       EXISTS (SELECT 1 FROM user_accounts u WHERE u.id = $1 AND u.person_id IS NOT NULL)
       OR EXISTS (SELECT 1 FROM family_memberships fm WHERE fm.account_id = $1 AND fm.status = 'ACTIVE')
       OR EXISTS (SELECT 1 FROM user_roles r WHERE r.user_id = $1 AND r.role NOT IN ('GUEST', 'REGISTERED_USER'))
       OR EXISTS (SELECT 1 FROM family_code_join_requests r WHERE r.account_id = $1 AND r.status = 'WAITING')
       OR EXISTS (SELECT 1 FROM unplaced_memberships um WHERE um.account_id = $1 AND um.status IN ('WAITING', 'MIT_FRIEND'))
     ) AS keep`,
    [accountId],
  )).rows[0];
  if (check?.keep) return false;
  await endSessions(tx, accountId);
  return true;
}

/** What follows for rows just ended: the code use closes, the applicant is told, a bare account is signed out. */
export async function closeEndedRequests(
  tx: PoolClient, rows: ReadonlyArray<{ id: string; account_id: string; code_id: string }>,
): Promise<void> {
  for (const row of rows) {
    await tx.query(
      'UPDATE family_code_uses SET ended_at = COALESCE(ended_at, CURRENT_TIMESTAMP) WHERE code_id = $1 AND account_id = $2 AND ended_at IS NULL',
      [row.code_id, row.account_id],
    );
  }
  await tellRequestsEnded(tx, rows.map((r) => r.id));
  for (const accountId of new Set(rows.map((r) => r.account_id))) await revokeHalfApprovedSessionsIfUnbound(tx, accountId);
}

/**
 * Ends the waiting requests about these records whose place is gone: somebody else has it, or the record is closed.
 * Call after the change that took the place.
 */
export async function endRequestsWithoutPlace(tx: PoolClient, personIds: readonly string[]): Promise<void> {
  if (!familyCodeJoinEnabled() || !personIds.length) return;
  const ended = (await tx.query<{ id: string; account_id: string; code_id: string }>(
    `UPDATE family_code_join_requests r
        SET status = 'ENDED_PLACE_TAKEN', ended_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
       FROM persons p
      WHERE r.status = 'WAITING'
        AND p.id = CASE WHEN r.kind = 'CLAIM_EXISTING' THEN r.target_person_id ELSE r.relative_person_id END
        AND p.id = ANY($1::uuid[])
        AND (p.is_archived OR (r.kind = 'CLAIM_EXISTING' AND p.claimed_user_id <> r.account_id))
      RETURNING r.id, r.account_id, r.code_id`,
    [personIds],
  )).rows;
  await closeEndedRequests(tx, ended);
}
