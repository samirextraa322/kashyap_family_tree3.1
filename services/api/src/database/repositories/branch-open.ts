import { Role } from '@kashyap/contracts';
import { familyBranchesEnabled } from '../../platform/config/family-branches';
import { FAMILY_NOTICES } from './family-notices';

/** Where one notice about a household branch leads. */
export interface BranchTarget { kind: 'branch'; id: string; familyId: string }

/**
 * The branch a notice is about, as JSON, when the account may open its page now; NULL otherwise.
 * The same rule as GET /family-branches/:id (modules/families/branches.service.ts, `branch` and `member`):
 * a branch in use, of an active family the account is an active member of, and more than signed in.
 * A private branch counts: that route answers outsiders with the little it always shows. The id alone leaves here.
 * `action`, `outbox` and `account` are SQL expressions of the caller, never request text.
 */
export function noticeBranchSql(action: string, outbox: string, account: string): string {
  if (!familyBranchesEnabled()) return 'NULL::json';
  const actions = Object.keys(FAMILY_NOTICES).filter((name) => name.startsWith('FAMILY_BRANCH_'));
  return `CASE WHEN ${action} IN (${actions.map((name) => `'${name}'`).join(',')}) THEN (
    SELECT json_build_object('kind','branch','id',open_branch.id,'familyId',open_branch.family_id)
      FROM audit_outbox open_source
      JOIN family_branches open_branch ON open_branch.id::text=open_source.entity_id AND open_branch.status='ACTIVE'
      JOIN families open_family ON open_family.id=open_branch.family_id AND open_family.status='ACTIVE'
      JOIN family_memberships open_place ON open_place.family_id=open_branch.family_id
        AND open_place.account_id=${account} AND open_place.status='ACTIVE'
     WHERE open_source.id=${outbox} AND open_source.entity_type='FAMILY_BRANCH'
       AND EXISTS(SELECT 1 FROM user_roles open_role WHERE open_role.user_id=${account}
         AND open_role.role NOT IN ('${Role.GUEST}','${Role.REGISTERED_USER}'))
  ) END`;
}
