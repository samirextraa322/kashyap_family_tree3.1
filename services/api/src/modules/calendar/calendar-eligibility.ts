import { connectedEventSql } from '../../database/repositories/connected-content';
import { accountPersonSql, selectedFamilySql, selectedContentFamilySql, selectedFamilyAdminSql } from '../../common/family/request-place';
import { hiddenPersonsSql, hiddenEventHostsSql } from '../../database/repositories/branch-wall';
import { accountFamiliesSql, firstFamilySql, inFamilySql } from '../../database/repositories/families';
import {
  SqlQueryExecutor,
  SyncLateClaimerRemindersOptions,
  syncLateClaimerCalendarInboxWithVisibility,
  syncLateClaimerRemindersWithVisibility,
} from './calendar-late-claimer';

export interface EligibilitySqlOptions {
  /** Overrides `inFamilySql(u.id, family)` when the caller hoisted `accountFamiliesSql($1)` into a CTE. */
  inFamily?: (family: string) => string;
  /** Overrides `EXISTS(SELECT 1 FROM family_branches WHERE status='ACTIVE' AND is_private)`. */
  hasPrivateBranch?: string;
  /** Overrides the `u.is_active ...` check when already enforced on the actor CTE. */
  actorActive?: string;
}

export function recurrenceVisibility(e = 'e', u = 'u'): string {
 return `(${e}.recurrence_rule_id IS NULL OR (${e}.host_user_id=${u}.id AND ${e}.audience_scope='PRIVATE' AND calendar_recurrence_current(${e}.recurrence_rule_id${selectedFamilySql() ? `,${selectedFamilySql()}` : ''})))`;
}
/** Apply the branch wall before counts, pages and delivery rosters are built. */
function eventBranchVisible(e: string, u: string, viewer?: string, event?: string, hasPrivateBranch?: string): string {
  const hasPrivate = hasPrivateBranch ?? `EXISTS(SELECT 1 FROM family_branches WHERE status='ACTIVE' AND is_private)`;
  const retainedWall = selectedFamilySql()
    ? ` AND (${e}.source_actor IS NULL OR NOT (${hasPrivate}) OR NOT EXISTS(SELECT 1 FROM (${hiddenPersonsSql(`${u}.id`)}) hidden_source
        WHERE hidden_source.person_id::text=${e}.source_actor->>'personId'))` : '';
  return `((TRUE${retainedWall}${selectedFamilySql() ? ` AND (${e}.family_id=${selectedFamilySql()} OR ${connectedEventSql(e,`${u}.id`)})` : ''}) AND (${e}.host_user_id=${u}.id OR CASE WHEN ${hasPrivate}
    THEN (${u}.id,${e}.host_user_id) NOT IN (${hiddenEventHostsSql(viewer,event)}) ELSE TRUE END))`;
}

// Alias arguments are internal SQL identifiers, never request values.
export function eventVisibility(e = 'e', u = 'u', viewer?: string, event?: string, opts?: EligibilitySqlOptions): string {
  return `${eventBranchVisible(e,u,viewer,event,opts?.hasPrivateBranch)} AND ${eventAudienceVisibility(e,u,opts)}`;
}

function eventAudienceVisibility(e: string, u: string, opts?: EligibilitySqlOptions): string {
  const hostPerson = selectedFamilySql()
    ? `(CASE WHEN ${e}.source_actor IS NULL THEN ${accountPersonSql('host')} ELSE
        (SELECT hp.id FROM persons hp WHERE hp.id::text=${e}.source_actor->>'personId' AND hp.family_id=${e}.family_id AND NOT hp.is_archived) END)`
    : accountPersonSql('host');
  const inFamily = opts?.inFamily ?? ((family: string) => inFamilySql(`${u}.id`, family));
  const active = opts?.actorActive ?? `${u}.is_active=TRUE AND ${u}.is_suspended=FALSE AND ${u}.deleted_at IS NULL`;
  return `${recurrenceVisibility(e,u)}${selectedFamilySql() ? ` AND (${inFamily(`${e}.family_id`)} OR ${connectedEventSql(e,`${u}.id`)})` : ''} AND ${active} AND (
    ${e}.host_user_id=${u}.id OR ${selectedFamilySql() ? connectedEventSql(e,`${u}.id`) + ' OR ' : ''}${inFamily(`${e}.family_id`)} AND (${e}.audience_scope='PUBLIC'
    OR (${e}.audience_scope='COMMUNITY' AND EXISTS(SELECT 1 FROM user_roles cr WHERE cr.user_id=${u}.id AND cr.role NOT IN ('GUEST','REGISTERED_USER')))
    OR (${e}.audience_scope='BRANCH' AND EXISTS(SELECT 1 FROM user_roles br WHERE br.user_id=${u}.id
      AND br.branch_id=${e}.branch_id AND br.role NOT IN ('GUEST','REGISTERED_USER')))
    OR (${e}.audience_scope IN ('PRIVATE','INVITED_ONLY','FAMILY','IMMEDIATE_FAMILY','COMMUNITY') AND EXISTS(
      SELECT 1 FROM event_invitations i WHERE i.event_id=${e}.id AND i.revoked_at IS NULL
        AND (i.invited_user_id=${u}.id OR i.invited_person_id=${accountPersonSql(u)})))
    OR (${e}.audience_scope IN ('FAMILY','IMMEDIATE_FAMILY') AND EXISTS(
      SELECT 1 FROM user_accounts host WHERE host.id=${e}.host_user_id AND (
        EXISTS(SELECT 1 FROM parent_links pl WHERE pl.confidence='VERIFIED' AND
          ((pl.parent_id=${hostPerson} AND pl.child_id=${accountPersonSql(u)}) OR (pl.child_id=${hostPerson} AND pl.parent_id=${accountPersonSql(u)})))
        OR EXISTS(SELECT 1 FROM spouse_links sl WHERE sl.confidence='VERIFIED' AND sl.status='CURRENT' AND
          ((sl.person_id=${hostPerson} AND sl.spouse_id=${accountPersonSql(u)}) OR (sl.spouse_id=${hostPerson} AND sl.person_id=${accountPersonSql(u)})))
      ))))
  )`;
}

/** A Super Admin's reach past an event's audience: in the first family only. */
export function superAdminSql(e = 'e', u = 'u', viewer?: string, event?: string): string {
  return `(${eventBranchVisible(e,u,viewer,event)} AND ${superAdminAudienceSql(e,u)})`;
}

function superAdminAudienceSql(e: string, u: string): string {
  return `(${firstFamilySql(`${e}.family_id`)} AND EXISTS(SELECT 1 FROM user_roles sr WHERE sr.user_id=${u}.id AND sr.role='SUPER_ADMIN'))`;
}

/** The branch wall applies once to both audience and Super Admin list access. */
export function eventListVisibility(e = 'e', u = 'u', viewer?: string, event?: string, opts?: EligibilitySqlOptions): string {
  return `${eventBranchVisible(e,u,viewer,event,opts?.hasPrivateBranch)} AND (${eventAudienceVisibility(e,u,opts)} OR ${superAdminAudienceSql(e,u)})`;
}

/** SQL predicate matching accounts that can view a calendar event (including SUPER_ADMIN for non-recurring events). */
export function eventViewableOrSuperAdmin(e = 'e', u = 'u'): string {
  return `(${eventBranchVisible(e,u)} AND (${eventAudienceVisibility(e,u)} OR (${e}.recurrence_rule_id IS NULL AND ${u}.is_active=TRUE AND ${u}.is_suspended=FALSE AND ${u}.deleted_at IS NULL AND ${superAdminAudienceSql(e,u)})))`;
}

/** SQL predicate matching organizers and calendar-recognized event managers for non-recurring events. */
export function eventManageability(e = 'e', u = 'u', actorActive?: string): string {
  const active = actorActive ?? `${u}.is_active=TRUE AND ${u}.is_suspended=FALSE AND ${u}.deleted_at IS NULL`;
  return `(${e}.recurrence_rule_id IS NULL${selectedContentFamilySql(`${e}.family_id`)} AND ${active} AND (
    ${e}.host_user_id=${u}.id${selectedFamilyAdminSql(`${u}.id`)}
    OR EXISTS(SELECT 1 FROM user_roles mr WHERE mr.user_id=${u}.id AND (
      (mr.role='SUPER_ADMIN' AND ${firstFamilySql(`${e}.family_id`)})
      OR (${e}.branch_id IS NOT NULL AND mr.role='BRANCH_ADMIN' AND mr.branch_id=${e}.branch_id)
    ))
  ))`;
}

export function calendarNoticeEligibility(nr = 'nr', o = 'o', e = 'e', u = 'u', opts?: EligibilitySqlOptions): string {
  return `${nr}.event_version=${e}.version AND ${eventVisibility(e,u,undefined,undefined,opts)}
    AND (${o}.action<>'CALENDAR_EVENT_RSVP_CHANGED' OR ${u}.id=${e}.host_user_id)
    AND (${o}.action<>'CALENDAR_EVENT_RSVP_REMINDER' OR NOT EXISTS(SELECT 1 FROM event_invitations answered
      WHERE answered.event_id=${e}.id AND answered.revoked_at IS NULL AND answered.rsvp_status<>'INVITED'
        AND (answered.invited_user_id=${u}.id OR answered.invited_person_id=${accountPersonSql(u)})))
    AND (${u}.id=${e}.host_user_id OR EXISTS(SELECT 1 FROM event_invitations ci
      WHERE ci.event_id=${e}.id AND ci.revoked_at IS NULL
        AND (ci.invited_user_id=${u}.id OR ci.invited_person_id=${accountPersonSql(u)})))
    AND ((${o}.action='CALENDAR_EVENT_CANCELLED' AND ${e}.lifecycle_state='CANCELLED')
      OR (${o}.action<>'CALENDAR_EVENT_CANCELLED' AND ${e}.lifecycle_state='ACTIVE'))
    AND (${o}.action NOT IN ('CALENDAR_EVENT_REMINDER_DUE','CALENDAR_EVENT_DAY_REMINDER') OR
      ((${o}.action<>'CALENDAR_EVENT_REMINDER_DUE' OR ${e}.starts_at>NOW()) AND NOT EXISTS(
      SELECT 1 FROM event_invitations declined WHERE declined.event_id=${e}.id
        AND (declined.invited_user_id=${u}.id OR declined.invited_person_id=${accountPersonSql(u)})
        AND declined.rsvp_status='DECLINED' AND declined.revoked_at IS NULL)))`;
}
export function verifiedCalendarIdentity(alias = 'u'): string {
  return `(${alias}.is_phone_verified OR ${alias}.created_by_qr_at IS NOT NULL OR EXISTS(SELECT 1 FROM account_email_identities email_identity
    WHERE email_identity.user_id=${alias}.id AND email_identity.verified_at IS NOT NULL))`;
}

/** Syncs catch-up inbox announcements (without push) for a late claimer. */
export async function syncLateClaimerCalendarInbox(
  executor: SqlQueryExecutor,
  userId: string,
): Promise<void> {
  await syncLateClaimerCalendarInboxWithVisibility(
    executor,
    userId,
    eventVisibility('e', 'u', undefined, undefined, {
      inFamily: (family) => `${family} = ANY(a.families)`,
      hasPrivateBranch: 'a.has_private_branch',
      actorActive: 'TRUE',
    }),
    accountFamiliesSql('$1::uuid'),
  );
}

/** Syncs remaining future event-day and offset reminders for late claimers. */
export async function syncLateClaimerReminders(
  executor: SqlQueryExecutor,
  onlyUserId?: string,
  options?: SyncLateClaimerRemindersOptions,
): Promise<void> {
  await syncLateClaimerRemindersWithVisibility(executor, eventVisibility('e', 'u'), onlyUserId, options);
}
