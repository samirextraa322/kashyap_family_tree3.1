import { familySqlScopeEnabled } from '../../common/family/request-place';
import { liveFamilyCodeWaitingSql } from '../../database/repositories/family-code-waiting';
import { closeQrAccount, endSessions } from '../../database/repositories/end-sessions';
import { clearAfterSeparation } from '../../database/repositories/separate-account';
import { familyCodeJoinEnabled } from '../../platform/config/family-code-join';
import { ConflictException, ServiceUnavailableException } from '@nestjs/common';
import type { PoolClient } from 'pg';
import { Role } from '@kashyap/contracts';
import type { DatabaseService } from '../../database/database.service';
import { allowSeveralFamiliesInTx, endMembership, rethrowSeveralFamiliesGuardError, startMembership } from '../../database/repositories/families';
import type { UserRepository } from '../../database/repositories/user.repository';
import { readPersonalProfile } from '../profile';

/**
 * Joining one account to one Person, shared by a reviewer's invitation, a relative's invitation and an
 * approved claim. No new Person, parent or spouse is ever made here.
 */

const ACTIVE_CLAIMS = ['PENDING_TIER1', 'PENDING_TIER2', 'CORRECTION_REQUESTED', 'RESUBMITTED', 'ESCALATED', 'DISPUTED'];

export interface JoiningAccount {
  id: string;
  person_id: string | null;
  is_active: boolean;
  is_suspended: boolean;
  deleted_at: Date | null;
  is_phone_verified: boolean;
  created_by_qr_at?: Date | null;
  phone_number: string | null;
  unlinked_profile: unknown;
  min_age_attested_at: Date | null;
  created_at: Date;
}
export interface JoiningPerson {
  id: string;
  family_id: string;
  branch_id: string | null;
  living_status: string;
  is_archived: boolean;
  is_claimed: boolean;
  claimed_user_id: string | null;
  is_minor_protected: boolean;
  birth_date_ad_text: string | null;
  birth_date_bs: string | null;
  birth_year_bs: number | null;
}

/** Retries a deadlock once; a busy row is a plain "try again". */
export async function identityTransaction<T>(db: DatabaseService, run: (tx: PoolClient) => Promise<T>): Promise<T> {
  for (let attempt = 0; ; attempt++) {
    try {
      return await db.transaction(async (tx) => { await tx.query("SET LOCAL lock_timeout='5s'"); return run(tx); });
    } catch (error) {
      const code = (error as { code?: string } | null)?.code ?? '';
      if (['40P01', '40001'].includes(code) && attempt < 1) continue;
      if (['40P01', '40001', '55P03'].includes(code)) throw new ServiceUnavailableException('Identity operation is busy; retry the same request');
      throw error;
    }
  }
}

/** Everyone who joins or separates the two locks them in this one order. */
export async function lockAccountAndPerson(tx: PoolClient, accountId: string, personId: string): Promise<{ user?: JoiningAccount; person?: JoiningPerson }> {
  const found: { user?: JoiningAccount; person?: JoiningPerson } = {};
  const lockAccount = async () => {
    found.user = (await tx.query<JoiningAccount>('SELECT * FROM user_accounts WHERE id=$1 FOR UPDATE', [accountId])).rows[0];
  };
  const lockPerson = async () => {
    // Every caller's child check reads birth_date_ad_text: never leave it out.
    found.person = (await tx.query<JoiningPerson>('SELECT *,birth_date_ad::text AS birth_date_ad_text FROM persons WHERE id=$1 FOR UPDATE', [personId])).rows[0];
  };
  if (accountId < personId) { await lockAccount(); await lockPerson(); } else { await lockPerson(); await lockAccount(); }
  if (familySqlScopeEnabled() && found.user && found.person) {
    found.user.person_id = await accountPersonInFamily(tx, accountId, found.person.family_id);
  }
  return found;
}

/** Caller holds the account row; do not use the legacy pin to decide a target-family join. */
export async function accountPersonInFamily(tx: PoolClient, accountId: string, familyId: string): Promise<string | null> {
  return (await tx.query<{ person_id: string | null }>(
    "SELECT person_id FROM family_memberships WHERE account_id=$1 AND family_id=$2 AND status='ACTIVE' FOR UPDATE",
    [accountId,familyId])).rows[0]?.person_id ?? null;
}

export function assertPersonAvailable(person: JoiningPerson | undefined): asserts person is JoiningPerson {
  if (!person || person.is_archived || person.living_status !== 'LIVING' || !person.branch_id) throw new ConflictException('Person requires governed review');
  if (person.is_claimed || person.claimed_user_id) throw new ConflictException('Person is already claimed');
}

export async function assertNoOpenClaim(tx: PoolClient, personId: string, accountId?: string): Promise<void> {
  const open = await tx.query(`SELECT id FROM profile_claims WHERE status=ANY($1::text[])
    AND (target_person_id=$2 OR claimant_user_id=$3${familySqlScopeEnabled() ? ' AND target_person_id IN (SELECT id FROM persons WHERE family_id=(SELECT family_id FROM persons WHERE id=$2))' : ''}) LIMIT 1`, [ACTIVE_CLAIMS, personId, accountId || null]);
  if (open.rows.length) throw new ConflictException('An existing claim requires governed review');
}

export function hasPersonalProfile(unlinkedProfile: unknown): boolean {
  const saved = (typeof unlinkedProfile === 'string' ? JSON.parse(unlinkedProfile) : unlinkedProfile) as { personalProfile?: unknown } | null;
  return !!readPersonalProfile(saved?.personalProfile);
}

export function assertAccountCanJoin(user: JoiningAccount): void {
  if (user.person_id) throw new ConflictException('Account is already linked; governed review is required');
  if (!hasPersonalProfile(user.unlinked_profile)) throw new ConflictException('Complete your personal profile before connecting family');
}

/** The caller holds both rows and has made every check. Grants member access in this branch, never an authority role. */
export async function joinAccountToPerson(tx: PoolClient, users: UserRepository, userId: string, person: { id: string; branch_id: string | null }, grantedBy: string, familyCodeRequestId?: string): Promise<void> {
  // A disabled entry-point switch must not bypass an existing waiting review.
  const pending = await tx.query(
    `${liveFamilyCodeWaitingSql()}
        AND r.family_id = (SELECT family_id FROM persons WHERE id = $2)
        AND ($3::uuid IS NULL OR r.id <> $3::uuid)
      LIMIT 1 FOR UPDATE OF r`,
    [userId, person.id, familyCodeRequestId ?? null],
  );
  if (pending.rows.length) {
    throw new ConflictException({ errorCode: 'FAMILY_CODE_REVIEW_REQUIRED', message: 'A family admin must decide the waiting family-code request' });
  }
  if (familySqlScopeEnabled()) {
    const target = (await tx.query<{ family_id: string; claimed_user_id: string | null }>(
      'SELECT family_id,claimed_user_id FROM persons WHERE id=$1 FOR UPDATE', [person.id])).rows[0];
    if (!target || (target.claimed_user_id && target.claimed_user_id !== userId)) throw new ConflictException('Person is already claimed');
    const current = await accountPersonInFamily(tx,userId,target.family_id);
    if (current && current !== person.id) throw new ConflictException('Account already has a place in this family');
    await tx.query('UPDATE user_accounts SET person_id=COALESCE(person_id,$1),updated_at=NOW() WHERE id=$2 AND (legacy_family_id IS NULL OR legacy_family_id=$3)', [person.id,userId,target.family_id]);
  } else {
    await tx.query('UPDATE user_accounts SET person_id=$1,updated_at=NOW() WHERE id=$2', [person.id, userId]);
  }
  await allowSeveralFamiliesInTx(tx);
  try {
    await tx.query('UPDATE persons SET claimed_user_id=$1,is_claimed=true,version=version+1,updated_at=NOW() WHERE id=$2', [userId, person.id]);
    await startMembership(tx, userId, person.id);
  } catch (error) {
    rethrowSeveralFamiliesGuardError(error);
  }
  await users.assignRole(userId, Role.VERIFIED_MEMBER, person.branch_id, grantedBy, tx);
  if (familyCodeJoinEnabled()) {
    const taken = (await tx.query<{ id: string; account_id: string; code_id: string }>(
      `UPDATE family_code_join_requests
          SET status = 'ENDED_PLACE_TAKEN', ended_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
        WHERE target_person_id = $1 AND kind = 'CLAIM_EXISTING' AND status = 'WAITING' AND account_id <> $2
        RETURNING id, account_id, code_id`,
      [person.id, userId],
    )).rows;
    for (const row of taken) {
      await tx.query(
        'UPDATE family_code_uses SET ended_at = COALESCE(ended_at, CURRENT_TIMESTAMP) WHERE code_id = $1 AND account_id = $2 AND ended_at IS NULL',
        [row.code_id, row.account_id],
      );
      const keep = (await tx.query<{ keep: boolean }>(
        `SELECT (
           EXISTS (SELECT 1 FROM user_accounts u WHERE u.id = $1 AND u.person_id IS NOT NULL)
           OR EXISTS (SELECT 1 FROM family_memberships fm WHERE fm.account_id = $1 AND fm.status = 'ACTIVE')
           OR EXISTS (SELECT 1 FROM user_roles r WHERE r.user_id = $1 AND r.role NOT IN ('GUEST', 'REGISTERED_USER'))
           OR EXISTS (SELECT 1 FROM family_code_join_requests r WHERE r.account_id = $1 AND r.status = 'WAITING')
           OR EXISTS (SELECT 1 FROM unplaced_memberships um WHERE um.account_id = $1 AND um.status IN ('WAITING', 'MIT_FRIEND'))
         ) AS keep`,
        [row.account_id],
      )).rows[0]?.keep === true;
      if (!keep) await endSessions(tx, row.account_id);
    }
  }
}

/** The parts of an approved claim that undoing its join needs. */
export interface ApprovedJoin {
  id: string;
  claimant_user_id: string;
  target_person_id: string;
  status: string;
  tier2_reviewed_by?: string | null;
  /** The admin who added a newcomer in one step. */
  reviewed_by?: string | null;
  created_at: Date | string;
}

/**
 * Takes an account off the Person an approved claim joined it to. The caller holds the claim row and has made
 * the authority and recusal checks. `samePerson`: the right person, who goes on with another account.
 */
export async function undoApprovedJoin(
  client: PoolClient, claim: ApprovedJoin, actorId: string, notes: string, options: { samePerson?: boolean; since?: Date | string } = {},
): Promise<void> {
  await lockAccountAndPerson(client, claim.claimant_user_id, claim.target_person_id);
  await client.query(
    `UPDATE profile_claims SET status = 'SUPERSEDED', version = version + 1, updated_at = NOW() WHERE id = $1`,
    [claim.id],
  );

  // Safe unlinking: ONLY unlink if the claimant user is currently linked to THIS target person
  await client.query(
    'UPDATE user_accounts SET person_id = NULL, updated_at = NOW() WHERE id = $1 AND person_id = $2',
    [claim.claimant_user_id, claim.target_person_id],
  );
  await endMembership(client, claim.claimant_user_id, claim.target_person_id);

  // ONLY clear person claimed_user_id if currently claimed by this specific claimant
  await client.query(
    'UPDATE persons SET claimed_user_id = NULL, is_claimed = FALSE, version = version + 1, updated_at = NOW() WHERE id = $1 AND claimed_user_id = $2',
    [claim.target_person_id, claim.claimant_user_id],
  );

  // The member access that came with this claim goes with it, unless the account is linked elsewhere. It was
  // given by the second reviewer, the admin who added a newcomer, the admin whose invitation was used, the
  // relative who confirmed the invitation, or the relative who was asked.
  await client.query(
    `DELETE FROM user_roles r USING persons p
      WHERE p.id = $2 AND r.user_id = $1 AND r.role = 'VERIFIED_MEMBER' AND r.branch_id IS NOT DISTINCT FROM p.branch_id
        AND r.granted_by IN (
          SELECT $3::uuid WHERE $3::uuid IS NOT NULL
          UNION SELECT $5::uuid WHERE $5::uuid IS NOT NULL
          UNION SELECT issuer_user_id FROM person_link_invitations WHERE target_person_id = $2 AND consumed_by = $1
          UNION SELECT inviter_user_id FROM relative_invitations WHERE claim_id = $4 AND status = 'JOINED'
          UNION SELECT inviter_user_id FROM qr_join_codes WHERE claim_id = $4 AND status = 'USED'
          UNION SELECT parent_account_id FROM link_requests WHERE created_person_id = $2 AND child_account_id = $1 AND status = 'committed')
        AND NOT EXISTS (${familySqlScopeEnabled() ? "SELECT 1 FROM family_memberships m WHERE m.account_id=$1 AND m.status='ACTIVE' AND m.person_id IS NOT NULL AND m.family_id=p.family_id" : 'SELECT 1 FROM user_accounts u WHERE u.id = $1 AND u.person_id IS NOT NULL'})`,
    [claim.claimant_user_id, claim.target_person_id, claim.tier2_reviewed_by ?? null, claim.id, claim.reviewed_by ?? null],
  );
  await client.query(
    `UPDATE relative_invitations SET status = 'UNDONE', undone_by = $2, undone_at = CURRENT_TIMESTAMP WHERE claim_id = $1 AND status = 'JOINED'`,
    [claim.id, actorId],
  );
  const madeByCode = (await client.query("SELECT 1 FROM qr_join_codes WHERE claim_id = $1 AND used_by = $2 AND status = 'USED' AND new_account",
    [claim.id, claim.claimant_user_id])).rows.length > 0;
  // A join by QR code that is undone also loses "seen in person": the account proved nothing else.
  await client.query(
    `UPDATE user_accounts SET created_by_qr_at = NULL WHERE id = $1
       ${familySqlScopeEnabled() ? "AND NOT EXISTS (SELECT 1 FROM family_memberships m WHERE m.account_id=$1 AND m.status='ACTIVE')" : ''}
       AND EXISTS (SELECT 1 FROM qr_join_codes q WHERE q.claim_id = $2 AND q.used_by = $1 AND q.status = 'USED')`,
    [claim.claimant_user_id, claim.id],
  );
  await client.query(
    `UPDATE qr_join_codes SET status = 'UNDONE', undone_by = $2, undone_at = CURRENT_TIMESTAMP WHERE claim_id = $1 AND status = 'USED'`,
    [claim.id, actorId],
  );
  // Unused invites issued while joined stop with the join; used ones stay listed for a main admin.
  await client.query(
    `UPDATE access_invites SET status = 'revoked', revoked_at = CURRENT_TIMESTAMP, revoked_by = $2
      WHERE issuer_account_id = $1 AND status = 'issued' AND created_at >= $3${familySqlScopeEnabled() ? ' AND family_id=(SELECT family_id FROM persons WHERE id=$4::uuid)' : ''}`,
    [claim.claimant_user_id, actorId, options.since ?? claim.created_at, ...(familySqlScopeEnabled() ? [claim.target_person_id] : [])],
  );

  await client.query(
    `INSERT INTO workflow_state_transitions (entity_type, entity_id, from_state, to_state, actor_user_id, reason_notes)
     VALUES ('PROFILE_CLAIM', $1, $2, 'SUPERSEDED', $3, $4)`,
    [claim.id, claim.status, actorId, notes],
  );
  await clearAfterSeparation(client, {
    accountId: claim.claimant_user_id, personId: claim.target_person_id, since: options.since ?? claim.created_at, samePerson: options.samePerson,
  });
  // Whichever way it was undone. Somebody who already had an account keeps it.
  if (madeByCode) {
    const keep = familySqlScopeEnabled() && (await client.query(
      "SELECT 1 FROM family_memberships WHERE account_id=$1 AND status='ACTIVE'", [claim.claimant_user_id])).rows.length > 0;
    if (!keep) await closeQrAccount(client, claim.claimant_user_id);
  }
}

/** When the account's personal details were finished, for the joining-time measure. */
export async function profileStartedAt(tx: PoolClient, user: JoiningAccount): Promise<Date> {
  const audit = (await tx.query<{ created_at: Date }>(
    `SELECT created_at FROM audit_outbox WHERE entity_type = 'USER_ACCOUNT' AND entity_id = $1 AND action = 'PERSONAL_PROFILE_COMPLETED' ORDER BY created_at ASC LIMIT 1`,
    [user.id])).rows[0];
  return audit?.created_at ?? user.min_age_attested_at ?? user.created_at;
}
