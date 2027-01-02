import type { DatabaseService } from '../../database/database.service';
import { childConfirmers } from './family-code-child-review';
import { activeFamilyAdmins, findActiveCodeUse, type JoinRequestRow } from './family-code-join-access';

const REVIEW = 'FAMILY_CODE_JOIN_WAITING';
const CHAT = 'FAMILY_CODE_JOIN_CHAT_MESSAGE';

/** Notices whose receivers hold them by a role in a request that is still waiting. */
export const isJoinReviewNotice = (action: string): boolean => action === REVIEW || action === CHAT;

/**
 * Of these chosen accounts, those who still are what they were chosen as: the request still waits, and they still
 * review it (or, for its chat, sent it), with no block between the two who write.
 * The code/use, issuer and family must still pass the request page's shared live-code check.
 */
export async function joinReviewReceivers(
  db: DatabaseService,
  notice: { action: string; entity_id: string; actor_id: string | null; new_value?: Record<string, unknown> | null },
  accountIds: readonly string[],
): Promise<string[]> {
  return db.transaction(async (tx) => {
    const req = (await tx.query<JoinRequestRow>(
      "SELECT * FROM family_code_join_requests WHERE id = $1 AND status = 'WAITING'", [notice.entity_id])).rows[0];
    if (!req || !(await findActiveCodeUse(tx, req.account_id, req.family_id, req.code_id))) return [];
    const anchor = req.kind === 'CLAIM_EXISTING' ? req.target_person_id : req.relative_person_id;
    const secondYes = notice.new_value?.reviewState === 'ONE_MORE_ADMIN_NEEDED';
    const holding = new Set(secondYes
      ? await childConfirmers(tx, req, req.first_approval_target_person_id ?? req.target_person_id)
      : await activeFamilyAdmins(tx, req.family_id, { targetPersonId: anchor, excludeAccountId: req.account_id }));
    if (secondYes || notice.action === CHAT) holding.add(req.account_id);
    if (notice.action === CHAT && notice.actor_id) {
      const blocked = (await tx.query<{ id: string }>(
        `SELECT CASE WHEN blocker_id = $1 THEN blocked_id ELSE blocker_id END AS id FROM chat_blocks
          WHERE blocker_id = $1 OR blocked_id = $1`, [notice.actor_id])).rows;
      for (const { id } of blocked) holding.delete(id);
    }
    return accountIds.filter((id) => holding.has(id));
  });
}
