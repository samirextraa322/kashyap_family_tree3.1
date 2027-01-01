import { familySqlScopeEnabled } from '../../common/family/request-place';
import { inFamilySql } from '../../database/repositories/families';
// The same current membership rule protects recipient selection, outbox delivery,
// notice detail, and old inbox entries after a role or person branch changes.
export interface BroadcastEligibilityOptions {
  inFamily?: (family: string) => string;
  actorActive?: string;
  hasMemberRole?: string;
}

export function broadcastEligibility(b = 'b', u = 'u', opts?: BroadcastEligibilityOptions): string {
  const person = familySqlScopeEnabled() ? `(SELECT m.person_id FROM family_memberships m WHERE m.account_id=${u}.id AND m.family_id=${b}.family_id AND m.status='ACTIVE')` : `${u}.person_id`;
  const branchMember = `(
    EXISTS(SELECT 1 FROM user_roles branch_role WHERE branch_role.user_id=${u}.id
      AND branch_role.branch_id=${b}.branch_id AND branch_role.role NOT IN ('GUEST','REGISTERED_USER'))
    OR EXISTS(SELECT 1 FROM persons bp WHERE bp.id=${person} AND bp.is_archived=FALSE
      AND bp.branch_id=${b}.branch_id)
  )`;
  const active = opts?.actorActive ?? `${u}.is_active=TRUE AND ${u}.is_suspended=FALSE AND ${u}.deleted_at IS NULL`;
  const inFamily = opts?.inFamily ?? ((family: string) => inFamilySql(`${u}.id`, family));
  const memberCheck = familySqlScopeEnabled()
    ? `${person} IS NOT NULL`
    : (opts?.hasMemberRole ?? `EXISTS(SELECT 1 FROM user_roles role WHERE role.user_id=${u}.id
      AND role.role NOT IN ('GUEST','REGISTERED_USER'))`);
  return `${active}
    AND ${inFamily(`${b}.family_id`)}
    AND ${memberCheck}
    AND (
      ${b}.scope='ALL' OR
      (${b}.scope='BRANCH' AND ${branchMember}) OR
      (${b}.scope='GENERATION' AND EXISTS(SELECT 1 FROM persons gp
        WHERE gp.id=${person} AND gp.is_archived=FALSE
          AND gp.generation=${b}.generation
          AND (${b}.branch_id IS NULL OR gp.branch_id=${b}.branch_id))) OR
      (${b}.scope='DEFINED' AND ${u}.id=ANY(${b}.target_user_ids)
        AND (${b}.branch_id IS NULL OR ${branchMember}))
    )`;
}
