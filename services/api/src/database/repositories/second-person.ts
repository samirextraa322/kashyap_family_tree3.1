import { Role } from '@kashyap/contracts';
import type { PoolClient } from 'pg';
import { FIRST_FAMILY_ID } from './families';
import { onTrialSql } from './qr-trial';

/**
 * The one rule for "could anybody else confirm right now?". A single admin decides alone only while the answer is
 * no; as soon as a second admin or a closer relative can confirm, two people are needed again. Who counts as that
 * second person is each request's own review rule: the caller hands in those accounts.
 */

export const ALONE_UNDO_DAYS = 7;
/** Written in the history of everything decided this way. */
export const ALONE_NOTE = 'Applied without a second admin: nobody else could check it';

type Query = { query(text: string, params?: unknown[]): Promise<{ rows: unknown[] }> };

const ABLE = `u.is_active = TRUE AND u.is_suspended = FALSE AND u.deleted_at IS NULL AND u.deletion_effective_at IS NULL`;

/** Those of these accounts that can act now: active, and not new by a QR code. */
export async function ableAccounts(db: Query, ids: readonly string[]): Promise<string[]> {
  if (!ids.length) return [];
  return (await db.query(
    `SELECT u.id FROM user_accounts u WHERE u.id = ANY($1::uuid[]) AND ${ABLE} AND NOT ${onTrialSql('u.id')}`, [ids],
  )).rows.map((row) => (row as { id: string }).id);
}

/** An owner or admin of the family whose account works. The first family's main admins are its admins too. */
export async function runsFamily(db: Query, accountId: string, familyId: string): Promise<boolean> {
  return !!(await db.query(
    `SELECT 1 FROM user_accounts u WHERE u.id = $1 AND ${ABLE} AND (
        EXISTS (SELECT 1 FROM family_memberships m WHERE m.account_id = u.id AND m.family_id = $2
                  AND m.status = 'ACTIVE' AND m.role IN ('OWNER', 'ADMIN'))
        OR ($2::uuid = $3::uuid AND EXISTS (SELECT 1 FROM user_roles r WHERE r.user_id = u.id
                  AND r.role IN ($4, $5))))`,
    [accountId, familyId, FIRST_FAMILY_ID, Role.SUPER_ADMIN, Role.CENTRAL_ADMIN],
  )).rows.length;
}

/**
 * Held before asking, in the transaction that then decides. Naming an admin of the family or of a branch holds the
 * same row, so one appearing at the same moment is either seen here or waits until the decision is made.
 */
export async function holdFamilyAdmins(tx: PoolClient, familyId: string): Promise<void> {
  await tx.query('SELECT 1 FROM families WHERE id = $1 FOR NO KEY UPDATE', [familyId]);
}

/**
 * May this account decide the request without a second person? Only an admin of the family (or, for a request
 * inside a private branch, an admin of that branch), never the applicant, and only while none of `others` can act.
 * The caller has checked that the account may see the people in the request.
 */
export async function mayDecideAlone(
  db: Query,
  request: { actorId: string; applicantId: string | null; familyId: string; branchAdmins?: readonly string[]; others: readonly string[] },
): Promise<boolean> {
  const { actorId, applicantId, familyId } = request;
  if (actorId === applicantId || !(await ableAccounts(db, [actorId])).length) return false;
  if (!(await runsFamily(db, actorId, familyId)) && !request.branchAdmins?.includes(actorId)) return false;
  return (await ableAccounts(db, request.others.filter((id) => id !== actorId && id !== applicantId))).length === 0;
}

/** Keeps what was decided alone, so that it can be undone. */
export async function recordAloneDecision(
  tx: PoolClient,
  decision: {
    familyId: string; claimId: string; accountId: string; personId: string; decidedBy: string;
    unplaced?: { id: string; status: string } | null; createdPersonIds?: readonly string[];
  },
): Promise<void> {
  // Versions as the decision left them: a later change to such a record keeps it.
  const created: Array<{ id: string; version: number }> = [];
  for (const id of decision.createdPersonIds ?? []) {
    const found = (await tx.query<{ version: number }>('SELECT version FROM persons WHERE id = $1', [id])).rows[0];
    if (found) created.push({ id, version: found.version });
  }
  await tx.query(
    `INSERT INTO sole_admin_decisions (family_id, claim_id, account_id, person_id, decided_by, unplaced_id, unplaced_status, created_persons)
     VALUES ($1, $2, $3, $4, $5, $6, $7, $8::jsonb)`,
    [decision.familyId, decision.claimId, decision.accountId, decision.personId, decision.decidedBy,
      decision.unplaced?.id ?? null, decision.unplaced?.status ?? null, JSON.stringify(created)],
  );
}
