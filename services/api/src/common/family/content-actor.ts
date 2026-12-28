import { ForbiddenException } from '@nestjs/common';
import type { PoolClient } from 'pg';
import { requestPlace } from './request-place';

/**
 * Enabled content transactions lock the membership and its local role rows before using request authority.
 * A demotion since authentication refuses the operation; it never borrows authority from another place.
 */
export async function lockContentActor(client: PoolClient): Promise<void> {
  const place = requestPlace();
  if (!place) return;
  const row = (await client.query<{
    version: number; person_id: string | null; role: string;
    assignments: Array<{role:string;branchId:string|null;familyId:string|null}>;
  }>(`WITH member AS MATERIALIZED (
      SELECT m.* FROM family_memberships m JOIN user_accounts u ON u.id=m.account_id
       WHERE m.account_id=$1 AND m.family_id=$2 AND m.status='ACTIVE'
         AND u.is_active AND NOT u.is_suspended AND u.deleted_at IS NULL
       FOR SHARE OF m, u),
    locked_person AS MATERIALIZED (
      SELECT p.id,p.branch_id FROM persons p CROSS JOIN member m
       WHERE p.id=m.person_id AND p.family_id=m.family_id FOR SHARE OF p),
    locked_roles AS MATERIALIZED (
      SELECT r.role, r.branch_id, CASE WHEN r.family_grant THEN b.family_id END AS family_id
        FROM user_roles r JOIN branches b ON b.id=r.branch_id CROSS JOIN member m
       WHERE r.user_id=m.account_id AND b.family_id=m.family_id
         AND (NOT r.family_grant OR m.role IN ('OWNER','ADMIN'))
         AND r.role IN ('VERIFIED_MEMBER','BRANCH_ADMIN','BRANCH_VERIFIER','COMMUNITY_MODERATOR','CULTURAL_HISTORIAN')
         AND (r.role <> 'VERIFIED_MEMBER' OR r.branch_id=(SELECT branch_id FROM locked_person))
       ORDER BY r.id FOR SHARE OF r)
    SELECT m.version,m.person_id,m.role,
      COALESCE((SELECT jsonb_agg(jsonb_build_object('role',r.role,'branchId',r.branch_id,'familyId',r.family_id)) FROM locked_roles r),'[]'::jsonb) AS assignments
      FROM member m`,[place.accountId,place.familyId])).rows[0];
  const signature=(rows:ReadonlyArray<{role:string;branchId?:string|null;familyId?:string|null}>)=>
    rows.map(r=>`${r.role}:${r.branchId??''}:${r.familyId??''}`).sort().join('|');
  const assignments=row?.assignments ?? [];
  if(row && row.role!=='MEMBER')assignments.push({role:'BRANCH_ADMIN',branchId:null,familyId:place.familyId});
  if(!row || row.person_id!==place.personId || (place.membershipVersion!==undefined && row.version!==place.membershipVersion)
    || (place.roleAssignments && signature(assignments)!==signature(place.roleAssignments))) {
    throw new ForbiddenException('Content unavailable');
  }
}
