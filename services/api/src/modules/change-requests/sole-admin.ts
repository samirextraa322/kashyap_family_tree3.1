import { Role } from '@kashyap/contracts';
import type { PoolClient } from 'pg';
import type { DatabaseService } from '../../database/database.service';
import { mayAdminister } from '../../common/authority/may-administer';
import { FIRST_FAMILY_ID, inFamilySql } from '../../database/repositories/families';
import { familiesStartEnabled } from '../../platform/config/families-start';
import type { AuthenticatedUser } from '../auth';
import type { ChangeRequestRecord } from './change-requests.service';

/**
 * A correction by the only person who could check one would wait for ever. It counts at once, as that person's
 * additions do, and only then: any doubt leaves it waiting as before.
 */

/** Asks the review's own rules whether this account may decide this request. */
export type Decides = (client: PoolClient | DatabaseService, actor: AuthenticatedUser, req: ChangeRequestRecord) => Promise<boolean>;

/** What a correction may hold and still count at once: what an approval writes, without anything about a death. */
const PLAIN_FACTS = new Set([
  'primaryNameNepali', 'primaryNameEnglish', 'gender', 'livingStatus', 'birthDateBs', 'birthDateAd', 'birthYearBs',
  'birthPlace', 'occupation', 'education', 'biography', 'currentAddress', 'gotra',
]);

/** Is the account an owner or admin of the family (not the first one) this person belongs to? */
export async function administersOwnFamily(client: PoolClient, userId: string, personId: string): Promise<boolean> {
  if (!familiesStartEnabled()) return false;
  const found = await client.query(
    `SELECT 1 FROM persons p JOIN family_memberships m ON m.family_id = p.family_id
      WHERE p.id = $2 AND p.family_id <> $3 AND m.account_id = $1 AND m.status = 'ACTIVE' AND m.role IN ('OWNER', 'ADMIN')`,
    [userId, personId, FIRST_FAMILY_ID],
  );
  return !!found.rowCount;
}

/** The account with its roles as they are now, for the review's rules. */
async function actorOf(client: PoolClient, id: string): Promise<AuthenticatedUser> {
  const rows = (await client.query<{ role: Role; branch_id: string | null }>(
    'SELECT role, branch_id FROM user_roles WHERE user_id = $1', [id])).rows;
  return {
    id, roles: rows.map((r) => r.role), roleAssignments: rows.map((r) => ({ role: r.role, branchId: r.branch_id })),
  } as AuthenticatedUser;
}

/** The caller has found the sender an owner or admin of the person's family, and holds the person row. */
export async function appliesWithoutSecondAdmin(
  client: PoolClient, req: ChangeRequestRecord, changes: Record<string, unknown>, decides: Decides,
): Promise<boolean> {
  const userId = req.requester_user_id;
  if (!Object.keys(changes).every((key) => PLAIN_FACTS.has(key))) return false;

  const person = (await client.query<{ family_id: string; branch_id: string | null; living_status: string }>(
    'SELECT family_id, branch_id, living_status FROM persons WHERE id = $1 AND is_archived = FALSE', [req.target_person_id])).rows[0];
  // Saying somebody has died, or has not, is never one person's word.
  if (!person || (changes.livingStatus && changes.livingStatus !== person.living_status)) return false;

  // Somebody else's own record, or a child somebody else looks after: their say stays required.
  const theirs = await client.query(
    `SELECT 1 FROM user_accounts u
      WHERE u.id <> $1 AND u.deleted_at IS NULL AND (
            u.id = (SELECT claimed_user_id FROM persons WHERE id = $2)
         OR u.person_id = $2
         OR EXISTS (SELECT 1 FROM family_memberships m WHERE m.account_id = u.id AND m.person_id = $2 AND m.status = 'ACTIVE')
         OR EXISTS (SELECT 1 FROM person_guardians g WHERE g.guardian_account_id = u.id AND g.minor_person_id = $2 AND g.status = 'active'))
      LIMIT 1`,
    [userId, req.target_person_id],
  );
  if (theirs.rowCount) return false;

  // The sender must hold this record's branch. Standing aside is for checking somebody's proposal, not for sending one.
  if (!mayAdminister(await actorOf(client, userId), person.branch_id)) return false;

  // Everybody else who could open the review queue for it: the roles the review route lets in, in this family.
  const others = (await client.query<{ id: string }>(
    `SELECT u.id FROM user_accounts u
      WHERE u.id <> $1 AND u.is_active = TRUE AND u.is_suspended = FALSE AND u.deleted_at IS NULL
        AND u.deletion_effective_at IS NULL
        AND EXISTS (SELECT 1 FROM user_roles a WHERE a.user_id = u.id AND a.role IN ($3, $4, $5))
        AND ${inFamilySql('u.id', '$2::uuid')}`,
    [userId, person.family_id, Role.SUPER_ADMIN, Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER],
  )).rows;
  for (const { id } of others) {
    if (await decides(client, await actorOf(client, id), req)) return false;
  }
  return true;
}
