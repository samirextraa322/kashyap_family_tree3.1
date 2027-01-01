import { accountPersonSql, selectedRoleSql, requestPlace, selectedFamilySql } from '../../common/family/request-place';

export const invitationSql = (event: string, user: string) => `SELECT i.rsvp_status,i.party_size,i.proxy_by,
         ${accountPersonSql('pu')} AS pp_id,pp.branch_id AS pp_branch_id,pp.living_status AS pp_living_status,
         pp.birth_date_ad AS pp_birth_date_ad,pp.birth_date_bs AS pp_birth_date_bs,pp.birth_year_bs AS pp_birth_year_bs,
         pp.is_minor_protected AS pp_is_minor_protected,pp.is_archived AS pp_is_archived,
         pp.profile_visibility AS pp_profile_visibility,pp.claimed_user_id AS pp_claimed_user_id
       FROM event_invitations i
       LEFT JOIN user_accounts pu ON pu.id=i.proxy_by
       LEFT JOIN persons pp ON pp.id=${accountPersonSql('pu')}
       WHERE i.event_id=${event} AND i.revoked_at IS NULL
         AND (i.invited_user_id=${user} OR i.invited_person_id=(SELECT ${accountPersonSql('self')} FROM user_accounts self WHERE self.id=${user}))
       ORDER BY (i.invited_user_id=${user}) DESC,i.updated_at DESC LIMIT 1`;

export const countsSql = (event: string, accounts: string, persons: string) => `SELECT count(*) FILTER(WHERE rsvp_status='GOING')::int AS going,
      count(*) FILTER(WHERE rsvp_status='MAYBE')::int AS maybe,count(*) FILTER(WHERE rsvp_status='DECLINED')::int AS declined,
      count(*) FILTER(WHERE rsvp_status='INVITED')::int AS awaiting
      FROM event_invitations WHERE event_id=${event} AND revoked_at IS NULL AND NOT COALESCE(invited_user_id=ANY(${accounts}::uuid[]),FALSE)
        AND NOT COALESCE(invited_person_id=ANY(${persons}::uuid[]),FALSE)`;

export const proxiesSql = (event: string) => `SELECT i.invited_person_id AS "personId",i.invited_user_id AS "userId",i.rsvp_status AS "response",i.proxy_by AS "proxyBy",
        COALESCE(pn.full_name,'Member') AS "proxyByName",${accountPersonSql('pu')} AS "byPersonId"
       FROM event_invitations i JOIN user_accounts pu ON pu.id=i.proxy_by
       LEFT JOIN LATERAL(SELECT full_name FROM person_names WHERE person_id=${accountPersonSql('pu')} ORDER BY is_primary DESC,id LIMIT 1)pn ON TRUE
       WHERE i.event_id=${event} AND i.revoked_at IS NULL AND i.proxy_by IS NOT NULL ORDER BY i.updated_at,i.id`;

/** Same grant as manageable(); host and selected-family checks stay at the caller. */
export function calendarManagementGrantSql(user: string, branch: string, family: string): string {
  return requestPlace()
    ? `EXISTS(SELECT 1 FROM family_memberships m WHERE m.account_id=${user} AND m.family_id=${family} AND m.status='ACTIVE'
        AND (m.role IN ('OWNER','ADMIN') OR EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=m.account_id
          AND r.role='BRANCH_ADMIN' AND r.branch_id=${branch})))`
    : `EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=${user}${selectedRoleSql('r')} AND
        (r.role='SUPER_ADMIN' OR (r.role='BRANCH_ADMIN' AND r.branch_id=${branch})
          OR (r.family_grant AND EXISTS(SELECT 1 FROM branches fb WHERE fb.id=r.branch_id AND fb.family_id=${family}))))`;
}
export function calendarCanManageSql(event: string, user: string): string {
  const family = selectedFamilySql();
  return `(${event}.recurrence_rule_id IS NULL AND ${family ? `${event}.family_id=${family} AND ` : ''}
    (${event}.host_user_id=${user} OR ${calendarManagementGrantSql(user, `${event}.branch_id`, `${event}.family_id`)}))`;
}

export const selectionSql = (preview: string) => `SELECT selection FROM calendar_audience_previews WHERE id=${preview}`;
export const invitedIdsSql = (event: string) => `SELECT invited_user_id FROM event_invitations WHERE event_id=${event} AND revoked_at IS NULL ORDER BY invited_user_id`;
