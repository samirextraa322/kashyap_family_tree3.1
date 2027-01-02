import { accountPersonSql } from '../../common/family/request-place';
import { ConflictException } from '@nestjs/common';
import { anyPrivateBranch, type RequestBranch, requestBranch, seesRequest } from './branch-wall';
import { inFamilySql, requestFamilySql } from './families';
import { mayDecideAlone } from './second-person';
import { accountMinorSql, livingMinorSql } from '../../common/privacy/known-minor';
import type { PoolClient } from 'pg';
import type { AuditOutboxRepository } from './audit-outbox.repository';

/** The notice to the family admins that an addition waits for them. */
export const ADDITION_FOR_ADMIN = 'FAMILY_ADD_FOR_ADMIN';
/** The same to the admins of a private branch, who answer it where a relative answers. */
export const ADDITION_FOR_BRANCH = 'FAMILY_ADD_FOR_BRANCH_ADMIN';
/** The sender's addition was ended: nobody could check it. */
export const ADDITION_NOT_CHECKED = 'FAMILY_ADD_NOT_CHECKED';
/** The same for a "this is me". */
export const CLAIM_NOT_CHECKED = 'CLAIM_CLOSED_NOT_CHECKED';

type Query = { query(text: string, params?: unknown[]): Promise<{ rows: { id: string }[] }> };

/**
 * Who may decide this addition in the admin review queue now, by the rules of the review itself: a family admin
 * of the branch of the person added to (or the main admin), never the sender, the person added to, or that
 * person's parent, child or spouse. Without a branch only the main admin can open it. Nobody while it still waits for a relative or once it is decided.
 */
export async function additionReviewers(db: Query, requestId: string): Promise<string[]> {
  // Inside a private branch its own admins decide too, and nobody who may not see the person or the sender.
  const walled = await anyPrivateBranch(db);
  const request = walled ? await requestBranch(db, 'change', requestId) : null;
  const branchAdmins = request?.admins ?? [];
  // A newcomer's "add me" has no target: the relative named (or who invited them) decides the branch, and
  // brothers and sisters are kept out too, as when it is carried out.
  const found = await db.query(
    `SELECT u.id
       FROM (SELECT r.*, CASE WHEN r.request_type = 'ADD_ME'
                    THEN COALESCE(r.proposed_changes->>'invitedPersonId', r.proposed_changes->>'relativePersonId')::uuid
                    ELSE r.target_person_id END AS decides_id
               FROM genealogy_change_requests r) r
       LEFT JOIN persons t ON t.id = r.decides_id
       JOIN user_accounts u ON u.id <> r.requester_user_id
        AND u.is_active = TRUE AND u.is_suspended = FALSE AND u.deleted_at IS NULL
      WHERE r.id = $1 AND r.status IN ('PENDING', 'RESUBMITTED', 'ESCALATED')
        AND ${inFamilySql('u.id', `COALESCE(t.family_id, ${requestFamilySql('r')})`)}
        AND COALESCE(r.relative_state = 'OPEN' AND r.relative_expires_at > NOW(), FALSE) = FALSE
        AND (u.id = ANY($2::uuid[]) OR EXISTS (SELECT 1 FROM user_roles a WHERE a.user_id = u.id
              AND (a.role = 'SUPER_ADMIN' OR (r.status <> 'ESCALATED' AND a.role IN ('BRANCH_ADMIN', 'BRANCH_VERIFIER')
                    AND a.branch_id = t.branch_id))))
        AND (${accountPersonSql('u')} IS NULL OR ${accountPersonSql('u')} IS DISTINCT FROM r.decides_id)
        AND NOT EXISTS (SELECT 1 FROM parent_links l
              WHERE (l.parent_id = ${accountPersonSql('u')} AND l.child_id = r.decides_id)
                 OR (l.parent_id = r.decides_id AND l.child_id = ${accountPersonSql('u')}))
        AND NOT EXISTS (SELECT 1 FROM spouse_links s
              WHERE (s.person_id = ${accountPersonSql('u')} AND s.spouse_id = r.decides_id)
                 OR (s.person_id = r.decides_id AND s.spouse_id = ${accountPersonSql('u')}))
        -- Nor the other parent of a child being added, nor that person's parent, child or spouse.
        AND COALESCE(${accountPersonSql('u')}::text <> r.proposed_changes->>'secondParentPersonId', TRUE)
        AND NOT EXISTS (SELECT 1 FROM parent_links l
              WHERE (l.parent_id = ${accountPersonSql('u')} AND l.child_id::text = r.proposed_changes->>'secondParentPersonId')
                 OR (l.parent_id::text = r.proposed_changes->>'secondParentPersonId' AND l.child_id = ${accountPersonSql('u')}))
        AND NOT EXISTS (SELECT 1 FROM spouse_links s
              WHERE (s.person_id = ${accountPersonSql('u')} AND s.spouse_id::text = r.proposed_changes->>'secondParentPersonId')
                 OR (s.person_id::text = r.proposed_changes->>'secondParentPersonId' AND s.spouse_id = ${accountPersonSql('u')}))
        AND NOT (r.request_type = 'ADD_ME' AND EXISTS (SELECT 1 FROM parent_links a JOIN parent_links b ON a.parent_id = b.parent_id
              WHERE a.child_id = ${accountPersonSql('u')} AND b.child_id = r.decides_id))
      ORDER BY u.id`,
    [requestId, branchAdmins],
  );
  return seeingOnly(db, found.rows.map((row) => row.id), request);
}

/** Of these accounts, those a private branch lets see the request. */
async function seeingOnly(db: Query, ids: string[], request: RequestBranch | null): Promise<string[]> {
  if (!request) return ids;
  const seeing: string[] = [];
  for (const id of ids) if (await seesRequest(db, id, request)) seeing.push(id);
  return seeing;
}

/** The notice to the family admins that somebody's "this is me" has waited for them. */
export const CLAIM_FOR_ADMIN = 'JOIN_CLAIM_FOR_ADMIN';

/**
 * Who may decide a newcomer's "this is me" now: the main admin, or a family admin of that record's branch, and
 * never the claimant, the record itself, or its parent, child, spouse, brother or sister.
 */
export async function claimReviewers(db: Query, claimId: string): Promise<string[]> {
  const request = (await anyPrivateBranch(db)) ? await requestBranch(db, 'claim', claimId) : null;
  const found = await db.query(
    `SELECT u.id
       FROM profile_claims c
       JOIN persons t ON t.id = c.target_person_id
       JOIN user_accounts u ON u.id <> c.claimant_user_id
        AND u.is_active = TRUE AND u.is_suspended = FALSE AND u.deleted_at IS NULL
      WHERE c.id = $1 AND c.status IN ('PENDING_TIER1', 'PENDING_TIER2', 'RESUBMITTED', 'ESCALATED')
        AND ${inFamilySql('u.id', 't.family_id')}
        AND (u.id = ANY($2::uuid[]) OR EXISTS (SELECT 1 FROM user_roles a WHERE a.user_id = u.id
              AND (a.role = 'SUPER_ADMIN' OR (a.role IN ('BRANCH_ADMIN', 'BRANCH_VERIFIER') AND a.branch_id = t.branch_id))))
        AND ${accountPersonSql('u')} IS DISTINCT FROM c.target_person_id
        AND NOT EXISTS (SELECT 1 FROM parent_links l
              WHERE (l.parent_id = ${accountPersonSql('u')} AND l.child_id = t.id) OR (l.parent_id = t.id AND l.child_id = ${accountPersonSql('u')}))
        AND NOT EXISTS (SELECT 1 FROM spouse_links s
              WHERE (s.person_id = ${accountPersonSql('u')} AND s.spouse_id = t.id) OR (s.person_id = t.id AND s.spouse_id = ${accountPersonSql('u')}))
        AND NOT EXISTS (SELECT 1 FROM parent_links a JOIN parent_links b ON a.parent_id = b.parent_id
              WHERE a.child_id = ${accountPersonSql('u')} AND b.child_id = t.id)
      ORDER BY u.id`,
    [claimId, request?.admins ?? []],
  );
  return seeingOnly(db, found.rows.map((row) => row.id), request);
}

/**
 * May this account answer the "this is me" without a second person? Never where a child is concerned: that keeps
 * its two different people. Whoever may decide it alone also may though a close relative of the record, since
 * nobody else could.
 */
export async function claimDecidableAlone(db: Query, claimId: string, actorId: string): Promise<boolean> {
  const claim = (await db.query(
    `SELECT t.family_id AS id, c.claimant_user_id AS claimant,
            (${livingMinorSql('t')} OR ${accountMinorSql('u')}) AS child
       FROM profile_claims c JOIN persons t ON t.id = c.target_person_id JOIN user_accounts u ON u.id = c.claimant_user_id
      WHERE c.id = $1 AND c.status IN ('PENDING_TIER1', 'PENDING_TIER2', 'RESUBMITTED', 'ESCALATED')`,
    [claimId],
  )).rows[0] as { id: string; claimant: string; child: boolean } | undefined;
  if (!claim || claim.child) return false;
  const request = (await anyPrivateBranch(db)) ? await requestBranch(db, 'claim', claimId) : null;
  if (request && !(await seesRequest(db, actorId, request))) return false;
  return mayDecideAlone(db, {
    actorId, applicantId: claim.claimant, familyId: claim.id, branchAdmins: request?.admins,
    others: await claimReviewers(db, claimId),
  });
}

/**
 * Tells them, once for each request, in the caller's transaction. `dailyLimit` holds both for what one member
 * can set off and for what one admin receives; past it the request still waits in the review list.
 */
export async function tellAdditionReviewers(
  client: PoolClient, audit: AuditOutboxRepository, requestId: string, dailyLimit: number,
): Promise<void> {
  const requester = (await client.query('SELECT requester_user_id AS id FROM genealogy_change_requests WHERE id = $1', [requestId])).rows[0];
  if (!requester) return;
  await tellOnce(client, audit, { action: ADDITION_FOR_ADMIN, entityType: 'CHANGE_REQUEST', entityId: requestId, actorId: requester.id },
    async () => {
      const reviewers = await additionReviewers(client, requestId);
      if (!(await anyPrivateBranch(client))) return reviewers;
      const type = (await client.query('SELECT request_type FROM genealogy_change_requests WHERE id = $1', [requestId])).rows[0]?.request_type;
      if (!['ADD_PARENT', 'ADD_CHILD', 'ADD_SPOUSE'].includes(type)) return reviewers;
      const { admins } = await requestBranch(client, 'change', requestId);
      return reviewers.filter((id) => !admins.includes(id));
    }, dailyLimit);
}

/** The same for a "this is me". */
export async function tellClaimReviewers(
  client: PoolClient, audit: AuditOutboxRepository, claimId: string, dailyLimit: number,
): Promise<void> {
  const claimant = (await client.query('SELECT claimant_user_id AS id FROM profile_claims WHERE id = $1', [claimId])).rows[0];
  if (!claimant) return;
  await tellOnce(client, audit, { action: CLAIM_FOR_ADMIN, entityType: 'PROFILE_CLAIM', entityId: claimId, actorId: claimant.id },
    () => claimReviewers(client, claimId), dailyLimit);
}

async function tellOnce(
  client: PoolClient, audit: AuditOutboxRepository,
  notice: { action: string; entityType: string; entityId: string; actorId: string },
  allowed: () => Promise<string[]>, dailyLimit: number,
): Promise<void> {
  const free = (await client.query(
    `SELECT 1 WHERE NOT EXISTS (SELECT 1 FROM audit_outbox o WHERE o.action = $1 AND o.entity_id = $2)
        AND (SELECT count(*) FROM audit_outbox o WHERE o.action = $1 AND o.actor_id = $3
                AND o.created_at > NOW() - INTERVAL '1 day') < $4`,
    [notice.action, notice.entityId, notice.actorId, dailyLimit],
  )).rows[0];
  if (!free) return;
  const reviewers = await allowed();
  if (!reviewers.length) return;
  const recipients = (await client.query(
    `SELECT chosen.id FROM unnest($1::text[]) AS chosen(id)
      WHERE (SELECT count(*) FROM audit_outbox o WHERE o.action = $2 AND o.created_at > NOW() - INTERVAL '1 day'
               AND o.new_value->'recipientIds' ? chosen.id) < $3`,
    [reviewers, notice.action, dailyLimit],
  )).rows.map((row: { id: string }) => row.id);
  if (!recipients.length) return;
  await audit.recordAuditIntent({ ...notice, actorRole: 'MEMBER', oldValue: null, newValue: { recipientIds: recipients } }, client);
}

/**
 * A request inside a private branch that not enough people could ever decide. A "this is me" needs two different
 * people for its two yeses, unless the first is given already or its one reviewer may decide it alone.
 */
export async function nobodyCanDecide(db: Query, kind: 'change' | 'claim', id: string): Promise<boolean> {
  if (!(await anyPrivateBranch(db)) || !(await requestBranch(db, kind, id)).inside) return false;
  if (kind === 'change') return (await additionReviewers(db, id)).length === 0;
  const claim = (await db.query('SELECT status, tier1_reviewed_by AS id FROM profile_claims WHERE id = $1', [id])).rows[0] as
    { status: string; id: string | null } | undefined;
  if (!claim) return false;
  const reviewers = await claimReviewers(db, id);
  if (reviewers.length === 1 && (await claimDecidableAlone(db, id, reviewers[0]))) return false;
  if (claim.status === 'PENDING_TIER1' || claim.status === 'RESUBMITTED') return reviewers.length < 2;
  return reviewers.filter((one) => one !== claim.id).length === 0;
}

/** Said instead of keeping a request nobody could ever answer. It names no branch and nobody. */
export function nobodyCanCheck(): ConflictException {
  return new ConflictException({
    errorCode: 'ADDITION_NOBODY_CAN_CHECK',
    message: 'Nobody can check this just now, so it was not sent. Please try again later.',
    messageNepali: 'अहिले यो हेर्न सक्ने कोही हुनुहुन्न, त्यसैले पठाइएन। कृपया पछि फेरि प्रयास गर्नुहोस्।',
  });
}

/** Run after a request is made or passed on, in its transaction: refused, it is not kept. */
export async function assertSomebodyCanDecide(db: Query, kind: 'change' | 'claim', id: string): Promise<void> {
  if (await nobodyCanDecide(db, kind, id)) throw nobodyCanCheck();
}
