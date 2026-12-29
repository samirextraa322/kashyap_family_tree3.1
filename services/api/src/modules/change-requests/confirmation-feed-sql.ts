import { connectedPeopleSql } from '../../database/repositories/family-door';
import { familiesConnectEnabled } from '../../platform/config/families-connect';
import { confirmationCalendarSql, confirmationAdultSql } from './confirmation-birth-sql';
import { confirmationOlderSql, confirmationOlderCtesSql } from './confirmation-older-sql';
import { accountPersonSql } from '../../common/family/request-place';
import { notIndependentSql } from '../../database/repositories/brought-in';
import { onTrialSql } from '../../database/repositories/qr-trial';
import { branchMembershipCtes, hiddenChangeSql } from '../../database/repositories/branch-wall';
import { confirmationCandidatesSql, confirmationBranchCandidatesSql, confirmationEdgesSql } from './confirmation-sql';

/** The relative list's final mayConfirm checks, evaluated before the aggregate keyset. */
export function confirmationFeedSql(family: string, account: string, rawHiddenPeople: string, rawHiddenAccounts: string): string {
  const person = `(SELECT ${accountPersonSql('viewer')} FROM user_accounts viewer WHERE viewer.id=${account})`;
  const requester = accountPersonSql('requester');
  const hiddenPeople='confirmation_hidden_people',hiddenAccounts='confirmation_hidden_accounts';
  const connected=familiesConnectEnabled()?connectedPeopleSql(account):'SELECT NULL::uuid AS person_id WHERE FALSE';
  return `WITH RECURSIVE
    confirmation_connected AS MATERIALIZED (${connected}),
    ${hiddenPeople} AS MATERIALIZED (SELECT person_id FROM ${rawHiddenPeople} WHERE person_id NOT IN (SELECT person_id FROM confirmation_connected)),
    ${hiddenAccounts} AS MATERIALIZED (SELECT id FROM ${rawHiddenAccounts} WHERE id<>${account}
      AND id NOT IN (SELECT claimed_user_id FROM persons WHERE id IN (SELECT person_id FROM confirmation_connected) AND claimed_user_id IS NOT NULL
        UNION SELECT account_id FROM family_memberships WHERE person_id IN (SELECT person_id FROM confirmation_connected))),
    ${confirmationCalendarSql()},
    ${branchMembershipCtes(`SELECT ${family}`)},
    edges AS MATERIALIZED (${confirmationEdgesSql}),
    relatives AS MATERIALIZED (${confirmationCandidatesSql(person, account, family)}),
    branch_candidates AS MATERIALIZED (${confirmationBranchCandidatesSql(account, family)}),
    branch_requests AS MATERIALIZED (
      SELECT r.id FROM branch_candidates r JOIN persons target ON target.id=r.target_person_id
      WHERE EXISTS(SELECT 1 FROM bmembers b JOIN family_branch_admins a ON a.branch_id=b.branch_id
        JOIN family_memberships m ON m.account_id=a.account_id AND m.status='ACTIVE'
        JOIN bmembers own ON own.branch_id=b.branch_id AND own.person_id=m.person_id AND own.sure
        WHERE b.person_id=target.id AND b.private AND a.account_id=${account})
      AND target.branch_id IS NOT NULL
      AND NOT COALESCE(r.relative_state='OPEN' AND r.relative_expires_at>NOW(),FALSE)
      AND ${person} IS DISTINCT FROM target.id
      AND NOT EXISTS(SELECT 1 FROM parent_links l WHERE (l.parent_id=${person} AND l.child_id=target.id) OR (l.child_id=${person} AND l.parent_id=target.id))
      AND NOT EXISTS(SELECT 1 FROM spouse_links s WHERE (s.person_id=${person} AND s.spouse_id=target.id) OR (s.spouse_id=${person} AND s.person_id=target.id))
      AND NOT ${hiddenChangeSql('r',`ARRAY(SELECT person_id FROM ${hiddenPeople})`,`ARRAY(SELECT id FROM ${hiddenAccounts})`)}
      AND r.requester_user_id NOT IN (SELECT id FROM ${hiddenAccounts})
    ),
    candidates AS MATERIALIZED (SELECT * FROM relatives UNION SELECT r.* FROM branch_candidates r JOIN branch_requests b ON b.id=r.id),
    ${confirmationOlderCtesSql(family)}
    SELECT r.*,${family} AS family_id FROM candidates r
    JOIN user_accounts viewer ON viewer.id=${account}
    JOIN persons vp ON vp.id=${person} AND vp.claimed_user_id=viewer.id
    JOIN user_accounts requester ON requester.id=r.requester_user_id
    JOIN persons rp ON rp.id=${requester} AND rp.claimed_user_id=requester.id
    WHERE ${confirmationAdultSql('viewer','vp')} AND ${confirmationAdultSql('requester','rp')}
    AND (r.id IN (SELECT id FROM branch_requests) OR (
      NOT EXISTS(SELECT 1 FROM jsonb_each(COALESCE(r.proposed_changes,'{}')) fact
        WHERE fact.key NOT IN ('primaryNameNepali','primaryNameEnglish','gender','livingStatus','birthDateBs','birthYearBs','birthDateAd','deathDateBs','deathYearBs')
          AND fact.value NOT IN ('null'::jsonb,'""'::jsonb))
      AND r.target_person_id NOT IN (SELECT person_id FROM ${hiddenPeople})
      AND r.requester_user_id NOT IN (SELECT id FROM ${hiddenAccounts})
      AND (rp.id=r.target_person_id OR EXISTS(SELECT 1 FROM edges e WHERE e.a=r.target_person_id AND e.b=rp.id)
        OR EXISTS(SELECT 1 FROM edges x JOIN edges y ON y.a=x.b AND y.rel='CHILD' WHERE x.a=r.target_person_id AND x.rel='PARENT' AND y.b=rp.id))
      AND (r.request_type='ADD_PARENT' OR vp.id=r.target_person_id OR NOT EXISTS(
        SELECT 1 FROM persons spoken WHERE spoken.id=r.target_person_id AND spoken.claimed_user_id IS NOT NULL AND spoken.claimed_user_id<>r.requester_user_id))
      AND NOT EXISTS(SELECT 1 FROM chat_blocks b WHERE (b.blocker_id=${account} AND b.blocked_id=r.requester_user_id) OR (b.blocked_id=${account} AND b.blocker_id=r.requester_user_id))
      AND NOT EXISTS(SELECT 1 FROM link_requests lr WHERE lr.status='committed' AND lr.created_person_id IS NOT NULL
        AND ((lr.parent_account_id=r.requester_user_id AND lr.child_account_id=${account}) OR (lr.child_account_id=r.requester_user_id AND lr.parent_account_id=${account}))
        AND lr.updated_at>NOW()-INTERVAL '7 days' AND lr.created_person_id IS DISTINCT FROM rp.id
        AND NOT EXISTS(SELECT 1 FROM link_samples s WHERE s.link_request_id=lr.id AND s.status='kept'))
      AND NOT ${notIndependentSql('r.requester_user_id',account)} AND NOT ${onTrialSql(account)}
      AND (r.relative_state IS NOT NULL OR ${confirmationOlderSql()})
    ))`;
}

