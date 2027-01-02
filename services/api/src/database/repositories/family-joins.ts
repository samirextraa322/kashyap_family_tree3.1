/** The notices of joined families (docs/22), and what a change of owner does to a join that is waiting. */
import { familyCommonAncestorEnabled } from '../../common/family/common-ancestor';
type Queryable = { query(sql: string, params?: unknown[]): Promise<unknown> };

export const TREE_LOCK_SQL = "SELECT pg_advisory_xact_lock(hashtext('kashyap_lineage_graph'))";

export interface JoinNotice {
  action: string;
  entityType?: 'FAMILY_JOIN' | 'FAMILY_GROUP_PROPOSAL';
  entityId: string;
  /** The family whose people are told; each family gets its own record, so it is found in that family. */
  familyId: string;
  ownersOnly?: boolean;
  status: string;
  version?: number;
}

/**
 * One statement, however many families: the audit record of what happened, addressed to the owners and admins of
 * each family named. It holds ids, a status and a version, never a name.
 */
export async function tellFamilies(db: Queryable, actorId: string | null, notices: readonly JoinNotice[]): Promise<void> {
  if (!notices.length) return;
  await db.query(
    `INSERT INTO audit_outbox (action, entity_type, entity_id, actor_id, actor_role, new_value, status, family_id)
     SELECT n.action, COALESCE(n."entityType", 'FAMILY_JOIN'), n."entityId", $1::uuid, CASE WHEN $1::uuid IS NULL THEN 'SYSTEM' ELSE 'MEMBER' END,
            jsonb_build_object('status', n.status, 'version', n.version, 'recipientIds', COALESCE((
              SELECT jsonb_agg(m.account_id ORDER BY m.account_id) FROM family_memberships m
                JOIN user_accounts u ON u.id = m.account_id AND u.is_active AND NOT u.is_suspended AND u.deleted_at IS NULL
               WHERE m.family_id = n."familyId" AND m.status = 'ACTIVE' AND m.account_id IS DISTINCT FROM $1::uuid
                 AND (m.role = 'OWNER' OR (m.role = 'ADMIN' AND NOT COALESCE(n."ownersOnly", FALSE)))), '[]'::jsonb)),
            'PENDING', n."familyId"
       FROM jsonb_to_recordset($2::jsonb) AS n(action text, "entityType" text, "entityId" text, "familyId" uuid, "ownersOnly" boolean, status text, version int)`,
    [actorId, JSON.stringify(notices)]);
}

/** Clears both approvals and any objection days: the join goes back to "compared". */
export const CLEAR_APPROVALS_SQL = `approved_a_by = NULL, approved_a_at = NULL, approved_b_by = NULL, approved_b_at = NULL,
  constituent_family_ids = NULL, constituent_snapshot_hash = NULL, objection_deadline = NULL`;

/**
 * The owner of the inviting family changed: an approval given before does not carry over to somebody who never saw
 * the join. The caller holds the tree lock.
 */
export async function resetApprovalsOfFamily(db: Queryable, familyId: string, actorId: string): Promise<void> {
  const reset = (await db.query(
    `UPDATE family_joins SET status = 'COMPARED', ${CLEAR_APPROVALS_SQL}, version = version + 1
      WHERE side_a_family_id = $1 AND status IN ('WAITING_B', 'OBJECTING') RETURNING id, side_b_family_id, version`,
    [familyId])) as { rows: Array<{ id: string; side_b_family_id: string; version: number }> };
  await tellFamilies(db, actorId, reset.rows.flatMap((row) => [familyId, row.side_b_family_id].map((family) =>
    ({ action: 'FAMILY_JOIN_RESET', entityId: row.id, familyId: family, status: 'COMPARED', version: row.version }))));
}

export const isAncestorNotice = (action: string): boolean => action.startsWith('FAMILY_JOIN_') || action.startsWith('FAMILY_GROUP_');

/** An objection and a shared name or picture are for owners only; the rest for owners and admins. */
const ownersOnly = (action: string): boolean => action === 'FAMILY_JOIN_TO_OBJECT' || action.startsWith('FAMILY_GROUP_');

/**
 * The wall of these notices, as it stands now: asked at every sending and again at the tap. The receiver still runs
 * the family the notice belongs to, and the switch is on.
 */
export async function ancestorNoticeReceivers(
  db: { query(sql: string, params?: unknown[]): Promise<{ rows: Array<{ id: string }> }> }, outboxId: string, action: string, accountIds: string[],
): Promise<string[]> {
  if (!familyCommonAncestorEnabled()) return [];
  const may = new Set((await db.query(
    `SELECT m.account_id AS id FROM audit_outbox o
       JOIN family_memberships m ON m.family_id = o.family_id AND m.status = 'ACTIVE' AND m.role = ANY($3::text[])
      WHERE o.id = $1 AND m.account_id = ANY($2::uuid[])`, [outboxId, accountIds, ownersOnly(action) ? ['OWNER'] : ['OWNER', 'ADMIN']])).rows.map((r) => r.id));
  return accountIds.filter((id) => may.has(id));
}
