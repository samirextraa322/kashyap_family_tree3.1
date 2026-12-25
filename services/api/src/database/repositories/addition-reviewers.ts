import type { PoolClient } from 'pg';
import type { AuditOutboxRepository } from './audit-outbox.repository';

/** The notice to the family admins that an addition waits for them. */
export const ADDITION_FOR_ADMIN = 'FAMILY_ADD_FOR_ADMIN';

type Query = { query(text: string, params?: unknown[]): Promise<{ rows: { id: string }[] }> };

/**
 * Who may decide this addition in the admin review queue now, by the rules of the review itself: a family admin
 * of the branch of the person added to (or the main admin), never the sender, the person added to, or that
 * person's parent, child or spouse. Without a branch only the main admin can open it. Nobody while it still waits for a relative or once it is decided.
 */
export async function additionReviewers(db: Query, requestId: string): Promise<string[]> {
  const found = await db.query(
    `SELECT u.id
       FROM genealogy_change_requests r
       LEFT JOIN persons t ON t.id = r.target_person_id
       JOIN user_accounts u ON u.id <> r.requester_user_id
        AND u.is_active = TRUE AND u.is_suspended = FALSE AND u.deleted_at IS NULL
      WHERE r.id = $1 AND r.status = 'PENDING'
        AND COALESCE(r.relative_state = 'OPEN' AND r.relative_expires_at > NOW(), FALSE) = FALSE
        AND EXISTS (SELECT 1 FROM user_roles a WHERE a.user_id = u.id
              AND (a.role = 'SUPER_ADMIN' OR (a.role IN ('BRANCH_ADMIN', 'BRANCH_VERIFIER')
                    AND a.branch_id = t.branch_id)))
        AND u.person_id IS DISTINCT FROM r.target_person_id
        AND NOT EXISTS (SELECT 1 FROM parent_links l
              WHERE (l.parent_id = u.person_id AND l.child_id = r.target_person_id)
                 OR (l.parent_id = r.target_person_id AND l.child_id = u.person_id))
        AND NOT EXISTS (SELECT 1 FROM spouse_links s
              WHERE (s.person_id = u.person_id AND s.spouse_id = r.target_person_id)
                 OR (s.person_id = r.target_person_id AND s.spouse_id = u.person_id))
      ORDER BY u.id`,
    [requestId],
  );
  return found.rows.map((row) => row.id);
}

/**
 * Tells them, once for each request, in the caller's transaction. `dailyLimit` holds both for what one member
 * can set off and for what one admin receives; past it the request still waits in the review list.
 */
export async function tellAdditionReviewers(
  client: PoolClient, audit: AuditOutboxRepository, requestId: string, dailyLimit: number,
): Promise<void> {
  const request = (await client.query(
    `SELECT requester_user_id FROM genealogy_change_requests r
      WHERE id = $1
        AND NOT EXISTS (SELECT 1 FROM audit_outbox o WHERE o.action = $2 AND o.entity_id = r.id::text)
        AND (SELECT count(*) FROM audit_outbox o WHERE o.action = $2 AND o.actor_id = r.requester_user_id::text
                AND o.created_at > NOW() - INTERVAL '1 day') < $3`,
    [requestId, ADDITION_FOR_ADMIN, dailyLimit],
  )).rows[0];
  if (!request) return;
  const reviewers = await additionReviewers(client, requestId);
  if (!reviewers.length) return;
  const recipients = (await client.query(
    `SELECT chosen.id FROM unnest($1::text[]) AS chosen(id)
      WHERE (SELECT count(*) FROM audit_outbox o WHERE o.action = $2 AND o.created_at > NOW() - INTERVAL '1 day'
               AND o.new_value->'recipientIds' ? chosen.id) < $3`,
    [reviewers, ADDITION_FOR_ADMIN, dailyLimit],
  )).rows.map((row: { id: string }) => row.id);
  if (!recipients.length) return;
  await audit.recordAuditIntent(
    {
      action: ADDITION_FOR_ADMIN, entityType: 'CHANGE_REQUEST', entityId: requestId,
      actorId: request.requester_user_id, actorRole: 'MEMBER', oldValue: null, newValue: { recipientIds: recipients },
    },
    client,
  );
}
