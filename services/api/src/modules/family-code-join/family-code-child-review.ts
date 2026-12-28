import { accountPersonSql } from '../../common/family/request-place';
import { ConflictException } from '@nestjs/common';
import { createHash } from 'crypto';
import type { PoolClient } from 'pg';
import { ableAccounts } from '../../database/repositories/second-person';
import { branchHidden } from '../../database/repositories/branch-wall';
import { activeFamilyAdmins, type JoinRequestRow } from './family-code-join-access';

/** Parents count only through a verified record edge, and only with an active account. */
export async function childConfirmers(tx: PoolClient, req: JoinRequestRow, targetId: string | null): Promise<string[]> {
  const admins = await activeFamilyAdmins(tx, req.family_id, { targetPersonId: targetId, excludeAccountId: req.account_id });
  const parents = (await tx.query<{ id: string }>(
    `SELECT u.id FROM parent_links l JOIN persons p ON p.id = l.parent_id AND p.is_archived = FALSE
       JOIN user_accounts u ON ${accountPersonSql('u')} = p.id AND p.claimed_user_id = u.id AND p.is_claimed = TRUE
      WHERE l.child_id = $1 AND l.family_id = $2 AND p.family_id = $2 AND l.confidence = 'VERIFIED'
        AND u.id <> $3 FOR SHARE OF l, p, u`, [targetId, req.family_id, req.account_id],
  )).rows.map((r) => r.id);
  const candidates = [...new Set([...admins, ...parents])];
  if (candidates.length) await tx.query('SELECT id FROM user_accounts WHERE id = ANY($1::uuid[]) ORDER BY id FOR SHARE', [candidates]);
  const visible: string[] = [];
  for (const id of await ableAccounts(tx, candidates)) {
    if (!targetId || !(await branchHidden(tx, id)).persons.includes(targetId)) visible.push(id);
  }
  return visible;
}

/** Saves a first yes without granting anything. Both reviewers must approve exactly the same placement. */
export async function childApproval(
  tx: PoolClient, req: JoinRequestRow, actorId: string, placement: {
    decision: 'APPROVE' | 'OTHER_PLACE'; existingPersonId: string | null; relativePersonId: string | null;
    relationToRelative: 'CHILD' | 'PARENT' | 'SIBLING' | 'SPOUSE' | null; proposedName: string | null; proposedNameLanguage: 'en' | 'ne' | null;
  }, confirmers: readonly string[],
): Promise<'WAITING' | 'APPROVED'> {
  const key = createHash('sha256').update(JSON.stringify(placement)).digest('hex');
  if (actorId === req.account_id || !confirmers.includes(actorId)) throw new ConflictException({
    errorCode: 'CHILD_REVIEW_REQUIRED', reason: 'REVIEWER_NOT_ELIGIBLE', message: 'An active admin or the recorded parent must confirm.',
  });
  const others = confirmers.filter((id) => id !== actorId && id !== req.account_id);
  if (!others.length) throw new ConflictException({
    errorCode: 'CHILD_REVIEW_REQUIRED', reason: 'NO_OTHER_CONFIRMING_ACCOUNT',
    message: 'A child needs a second active admin or a parent with an account. Nobody else can confirm right now.',
  });
  if (req.first_approval_by === actorId) throw new ConflictException({
    errorCode: 'SECOND_REVIEWER_MUST_DIFFER', message: 'Another admin or parent must give the second yes.',
  });
  if (req.first_approval_by && confirmers.includes(req.first_approval_by)) {
    if (req.first_approval_key !== key) throw new ConflictException({ errorCode: 'CHILD_PLACEMENT_CHANGED', message: 'Both reviewers must approve the same placement. Withdraw and submit a new request to change it.' });
    return 'APPROVED';
  }
  await tx.query(`UPDATE family_code_join_requests SET first_approval_by = $2, first_approval_at = CURRENT_TIMESTAMP,
    first_approval_key = $3, first_approval_target_person_id = $4, first_approval_relative_person_id = $5,
    first_approval_details = $6::jsonb, updated_at = CURRENT_TIMESTAMP WHERE id = $1`,
    [req.id, actorId, key, placement.existingPersonId, placement.relativePersonId,
      JSON.stringify({ decision: placement.decision, relationToRelative: placement.relationToRelative,
        proposedName: placement.proposedName, proposedNameLanguage: placement.proposedNameLanguage })]);
  return 'WAITING';
}
