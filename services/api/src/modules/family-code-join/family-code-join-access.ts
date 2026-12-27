import { ForbiddenException } from '@nestjs/common';
import type { PoolClient } from 'pg';
import { branchHidden, branchMembershipCtes, requestBranch } from '../../database/repositories/branch-wall';
import { endSessions } from '../../database/repositories/end-sessions';
import { FIRST_FAMILY_ID } from '../../database/repositories/families';

export interface ActiveCodeUseRow {
  code_id: string;
  family_id: string;
  issuer_account_id: string;
  issuer_person_id: string;
  issuer_first_name: string | null;
}

export interface JoinRequestRow {
  id: string;
  first_approval_by: string | null;
  first_approval_at: Date | null;
  first_approval_key: string | null;
  first_approval_target_person_id: string | null;
  first_approval_relative_person_id: string | null;
  first_approval_details: { decision: 'APPROVE' | 'OTHER_PLACE'; relationToRelative: 'CHILD' | 'PARENT' | 'SIBLING' | 'SPOUSE' | null;
    proposedName: string | null; proposedNameLanguage: 'en' | 'ne' | null } | null;
  family_id: string;
  code_id: string;
  account_id: string;
  issuer_account_id: string | null;
  issuer_person_id: string | null;
  kind: 'CLAIM_EXISTING' | 'ADD_SELF';
  status:
    | 'WAITING'
    | 'APPROVED'
    | 'DECLINED'
    | 'WITHDRAWN'
    | 'ENDED_CODE_REVOKED'
    | 'ENDED_PLACE_TAKEN'
    | 'ENDED_ACCOUNT_CLOSED';
  target_person_id: string | null;
  relative_person_id: string | null;
  relation_to_relative: 'CHILD' | 'PARENT' | 'SIBLING' | 'SPOUSE' | null;
  proposed_name: string | null;
  proposed_name_language: 'ne' | 'en' | null;
  note: string | null;
  placed_person_id: string | null;
  placed_by_other_place: boolean;
  decided_by: string | null;
  decided_at: Date | null;
  decision_reason: string | null;
  claim_id: string | null;
  change_request_id: string | null;
  undo_until: Date | null;
  reminded_day3_at: Date | null;
  reminded_day7_at: Date | null;
  last_manual_reminder_at: Date | null;
  created_at: Date;
  updated_at: Date;
  ended_at: Date | null;
}

/**
 * Returns the newest valid, unrevoked, unexpired, un-ended family_code_use for this account
 * (optionally filtered to one family).
 */
export async function findActiveCodeUse(
  tx: PoolClient,
  accountId: string,
  familyId?: string | null,
  codeId?: string | null,
): Promise<ActiveCodeUseRow | null> {
  const res = await tx.query<ActiveCodeUseRow>(
    `SELECT c.id AS code_id,
            ip.family_id,
            c.issuer_account_id,
            c.issuer_person_id,
            (SELECT NULLIF(BTRIM(n.first_name), '')
               FROM person_names n
              WHERE n.person_id = ip.id
              ORDER BY n.is_primary DESC, CASE WHEN n.language = 'en' THEN 0 ELSE 1 END, n.id
              LIMIT 1) AS issuer_first_name
       FROM family_code_uses u
       JOIN family_codes c ON c.id = u.code_id
       JOIN user_accounts me ON me.id = u.account_id
            AND me.is_active = TRUE AND me.is_suspended = FALSE AND me.deleted_at IS NULL
       JOIN user_accounts i ON i.id = c.issuer_account_id
            AND i.is_active = TRUE AND i.is_suspended = FALSE AND i.deleted_at IS NULL
            AND i.person_id = c.issuer_person_id
       JOIN persons ip ON ip.id = c.issuer_person_id AND ip.is_archived = FALSE
       JOIN families f ON f.id = ip.family_id AND f.status = 'ACTIVE'
      WHERE u.account_id = $1
        AND u.ended_at IS NULL
        AND c.revoked_at IS NULL
        AND c.expires_at > CURRENT_TIMESTAMP
        AND ($2::uuid IS NULL OR ip.family_id = $2::uuid)
        AND ($3::uuid IS NULL OR c.id = $3::uuid)
      ORDER BY u.used_at DESC, c.created_at DESC
      LIMIT 1
      FOR SHARE OF c, u, me, i, ip, f`,
    [accountId, familyId ?? null, codeId ?? null],
  );
  return res.rows[0] ?? null;
}

/** Ensures the account is active, not suspended, and not deleted. */
export async function assertAccountActive(tx: PoolClient, accountId: string, lock = false): Promise<{
  id: string;
  person_id: string | null;
}> {
  const row = (await tx.query<{
    id: string;
    person_id: string | null;
    is_active: boolean;
    is_suspended: boolean;
    deleted_at: Date | null;
  }>(
    `SELECT id, person_id, is_active, is_suspended, deleted_at
       FROM user_accounts
      WHERE id = $1${lock ? ' FOR SHARE' : ''}`,
    [accountId],
  )).rows[0];
  if (!row || !row.is_active || row.is_suspended || row.deleted_at) {
    throw new ForbiddenException({ errorCode: 'ACCOUNT_INACTIVE', message: 'Active account required' });
  }
  return { id: row.id, person_id: row.person_id };
}

/**
 * Finds active admins of the family (OWNER/ADMIN in family_memberships, or SUPER_ADMIN/CENTRAL_ADMIN
 * for the first family) plus active admins of `targetBranchId` when provided.
 * The inviter alone is NOT an admin unless they hold one of those roles.
 */
export async function activeFamilyAdmins(
  tx: PoolClient,
  familyId: string,
  options: { targetPersonId?: string | null; excludeAccountId?: string | null } = {},
): Promise<string[]> {
  let recordsBranchId: string | null = null;
  let privateBranchAdmins: string[] = [];
  if (options.targetPersonId) {
    const p = (await tx.query<{ branch_id: string | null }>(
      'SELECT branch_id FROM persons WHERE id = $1 AND family_id = $2',
      [options.targetPersonId, familyId],
    )).rows[0];
    recordsBranchId = p?.branch_id ?? null;

    // Check private branch admins for this person if any branch is private.
    const pb = await tx.query<{ account_id: string }>(
      `WITH RECURSIVE ${branchMembershipCtes('$1::uuid')}
       SELECT DISTINCT a.account_id
         FROM family_branch_admins a
         JOIN family_branches b ON b.id = a.branch_id AND b.family_id = $1 AND b.status = 'ACTIVE'
         JOIN family_memberships m ON m.account_id = a.account_id AND m.family_id = $1 AND m.status = 'ACTIVE'
         JOIN user_accounts u ON u.id = a.account_id AND u.is_active = TRUE AND u.is_suspended = FALSE AND u.deleted_at IS NULL
        WHERE EXISTS (
          SELECT 1 FROM bmembers m WHERE m.branch_id = b.id AND m.person_id = $2 AND m.sure = TRUE
        )`,
      [familyId, options.targetPersonId],
    );
    privateBranchAdmins = pb.rows.map((r) => r.account_id);
  }

  const res = await tx.query<{ id: string }>(
    `SELECT DISTINCT u.id
       FROM user_accounts u
      WHERE u.is_active = TRUE AND u.is_suspended = FALSE AND u.deleted_at IS NULL
        AND ($2::uuid IS NULL OR u.id <> $2::uuid)
        AND (
          EXISTS (
            SELECT 1 FROM family_memberships fm
             WHERE fm.account_id = u.id AND fm.family_id = $1
               AND fm.status = 'ACTIVE' AND fm.role IN ('OWNER', 'ADMIN')
          )
          OR ($1 = '${FIRST_FAMILY_ID}'::uuid AND EXISTS (
            SELECT 1 FROM user_roles r
             WHERE r.user_id = u.id AND r.role IN ('SUPER_ADMIN', 'CENTRAL_ADMIN')
          ))
          OR ($3::uuid IS NOT NULL AND EXISTS (
            SELECT 1 FROM user_roles r
             WHERE r.user_id = u.id AND r.role = 'BRANCH_ADMIN' AND r.branch_id = $3::uuid
          ))
          OR u.id = ANY($4::uuid[])
        )
      ORDER BY u.id`,
    [familyId, options.excludeAccountId ?? null, recordsBranchId, privateBranchAdmins],
  );

  // Respect private branch wall: an admin who cannot see the target/relative person is excluded.
  if (options.targetPersonId) {
    const out: string[] = [];
    for (const row of res.rows) {
      const behind = await branchHidden(tx, row.id);
      if (!behind.persons.includes(options.targetPersonId)) out.push(row.id);
    }
    return out;
  }
  return res.rows.map((r) => r.id);
}

/**
 * Checks whether `actorId` is an active admin who may administer this family-code join request
 * (or the family / branch of `placePersonId`).
 * The inviter alone is NOT enough unless they are an active admin.
 */
export async function canAdministerJoinRequest(
  tx: PoolClient,
  actorId: string,
  familyId: string,
  options: { targetPersonId?: string | null; excludeAccountId?: string | null } = {},
): Promise<boolean> {
  if (options.excludeAccountId && actorId === options.excludeAccountId) return false;
  const admins = await activeFamilyAdmins(tx, familyId, {
    targetPersonId: options.targetPersonId ?? null,
    excludeAccountId: options.excludeAccountId ?? null,
  });
  return admins.includes(actorId);
}

/** True if actor is an active family admin (OWNER/ADMIN, or SUPER_ADMIN/CENTRAL_ADMIN on family 1). */
export async function isFamilyAdmin(
  tx: PoolClient,
  actorId: string,
  familyId: string,
): Promise<boolean> {
  const res = await tx.query<{ ok: boolean }>(
    `SELECT EXISTS (
       SELECT 1 FROM user_accounts u
        WHERE u.id = $1 AND u.is_active = TRUE AND u.is_suspended = FALSE AND u.deleted_at IS NULL
          AND (
            EXISTS (
              SELECT 1 FROM family_memberships fm
               WHERE fm.account_id = u.id AND fm.family_id = $2
                 AND fm.status = 'ACTIVE' AND fm.role IN ('OWNER', 'ADMIN')
            )
            OR ($2 = '${FIRST_FAMILY_ID}'::uuid AND EXISTS (
              SELECT 1 FROM user_roles r
               WHERE r.user_id = u.id AND r.role IN ('SUPER_ADMIN', 'CENTRAL_ADMIN')
            ))
          )
     ) AS ok`,
    [actorId, familyId],
  );
  return res.rows[0]?.ok === true;
}

/**
 * Ends all sessions and push tokens for `accountId` IF it has no active full family membership,
 * no other WAITING family-code join request, no active unplaced membership, and no member/admin role.
 */
export async function revokeHalfApprovedSessionsIfUnbound(
  tx: PoolClient,
  accountId: string,
): Promise<boolean> {
  const check = (await tx.query<{ keep: boolean }>(
    `SELECT (
       EXISTS (SELECT 1 FROM user_accounts u WHERE u.id = $1 AND u.person_id IS NOT NULL)
       OR EXISTS (SELECT 1 FROM family_memberships fm WHERE fm.account_id = $1 AND fm.status = 'ACTIVE')
       OR EXISTS (SELECT 1 FROM user_roles r WHERE r.user_id = $1 AND r.role NOT IN ('GUEST', 'REGISTERED_USER'))
       OR EXISTS (SELECT 1 FROM family_code_join_requests r WHERE r.account_id = $1 AND r.status = 'WAITING')
       OR EXISTS (SELECT 1 FROM unplaced_memberships um WHERE um.account_id = $1 AND um.status IN ('WAITING', 'MIT_FRIEND'))
     ) AS keep`,
    [accountId],
  )).rows[0];
  if (check?.keep) return false;
  await endSessions(tx, accountId);
  return true;
}

/**
 * Ends matching WAITING join requests, optionally ends their family_code_uses rows,
 * and revokes sessions/push tokens for any pure half-approved accounts affected.
 * Returns the ended request rows.
 */
export async function endWaitingRequests(
  tx: PoolClient,
  rows: ReadonlyArray<{ id: string; account_id: string; code_id: string }>,
  status: 'DECLINED' | 'WITHDRAWN' | 'ENDED_CODE_REVOKED' | 'ENDED_PLACE_TAKEN' | 'ENDED_ACCOUNT_CLOSED',
  options: {
    decidedBy?: string | null;
    reason?: string | null;
    endCodeUse?: boolean;
    undoUntil?: Date | null;
  } = {},
): Promise<void> {
  if (!rows.length) return;
  const ids = rows.map((r) => r.id);
  await tx.query(
    `UPDATE family_code_join_requests
        SET status = $2,
            decided_by = COALESCE($3::uuid, decided_by),
            decided_at = CASE WHEN $3::uuid IS NOT NULL THEN CURRENT_TIMESTAMP ELSE decided_at END,
            decision_reason = COALESCE($4::text, decision_reason),
            undo_until = COALESCE($5::timestamptz, undo_until),
            ended_at = CURRENT_TIMESTAMP,
            updated_at = CURRENT_TIMESTAMP
      WHERE id = ANY($1::uuid[]) AND status = 'WAITING'`,
    [ids, status, options.decidedBy ?? null, options.reason ?? null, options.undoUntil ?? null],
  );
  if (options.endCodeUse !== false) {
    for (const row of rows) {
      await tx.query(
        `UPDATE family_code_uses
            SET ended_at = COALESCE(ended_at, CURRENT_TIMESTAMP)
          WHERE code_id = $1 AND account_id = $2 AND ended_at IS NULL`,
        [row.code_id, row.account_id],
      );
    }
  }
  const uniqueAccounts = [...new Set(rows.map((r) => r.account_id))];
  for (const accountId of uniqueAccounts) {
    await revokeHalfApprovedSessionsIfUnbound(tx, accountId);
  }
}

/**
 * Helper used by `joinAccountToPerson` when ANY path claims a person: ends every waiting
 * family-code join request targeting that person immediately with ENDED_PLACE_TAKEN.
 */
export async function checkRequestHiddenFromAdmin(
  tx: PoolClient,
  adminId: string,
  req: JoinRequestRow,
): Promise<boolean> {
  const anchor = req.kind === 'CLAIM_EXISTING' ? req.target_person_id : req.relative_person_id;
  if (!anchor) return false;
  const behind = await branchHidden(tx, adminId);
  if (behind.persons.includes(anchor)) return true;
  if (req.claim_id) {
    const rb = await requestBranch(tx, 'claim', req.claim_id);
    if (rb.inside && !rb.admins.includes(adminId)) return true;
  }
  return false;
}
