import type { PoolClient } from 'pg';
import type { AdditionClosedBecause } from '@kashyap/contracts';
import type { AuditOutboxRepository } from './audit-outbox.repository';

/**
 * Closes every addition that hangs, directly or further down, on additions that will not be in the tree.
 * They are taken back, not refused: asking for the same people again later starts afresh.
 * The caller holds the rows of [firstIds]; everything is locked from the first one downwards.
 */
export async function closeAdditionsWaitingFor(
  client: PoolClient,
  audit: AuditOutboxRepository,
  firstIds: readonly string[],
  because: AdditionClosedBecause,
  actorId: string,
): Promise<number> {
  let level = [...firstIds];
  let closed = 0;
  while (level.length) {
    const rows = (await client.query<{ id: string }>(
      `UPDATE genealogy_change_requests
          SET status = 'WITHDRAWN', closed_because = $2, version = version + 1, updated_at = NOW()
        WHERE waits_for_id = ANY($1::uuid[]) AND status = 'ON_HOLD' RETURNING id`,
      [level, because],
    )).rows;
    level = rows.map((row) => row.id);
    closed += level.length;
    for (const id of level) {
      await client.query(
        `INSERT INTO workflow_state_transitions (entity_type, entity_id, from_state, to_state, actor_user_id, reason_notes)
         VALUES ('CHANGE_REQUEST', $1, 'ON_HOLD', 'WITHDRAWN', $2, $3)`,
        [id, actorId, because],
      );
      await audit.recordAuditIntent(
        {
          action: 'FAMILY_ADD_CLOSED', entityType: 'CHANGE_REQUEST', entityId: id, actorId, actorRole: 'SYSTEM',
          oldValue: { status: 'ON_HOLD' }, newValue: { status: 'WITHDRAWN', because },
        },
        client,
      );
    }
  }
  return closed;
}
