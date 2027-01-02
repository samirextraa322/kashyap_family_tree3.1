import { trackedInterval, stopInterval } from '../../platform/runtime/drain';
import { requestFamilySql } from '../../database/repositories/families';
import { confirmationEdgesSql, confirmationCandidatesSql, confirmationBranchCandidatesSql } from './confirmation-sql';
import { runFamilyJob } from '../../common/family/family-job';
import { selectedContentFamilySql, selectedFamilySql, accountPersonSql, familySqlScopeEnabled } from '../../common/family/request-place';
import { branchHidden } from '../../database/repositories/branch-wall';
import {
  BadRequestException, ConflictException, Inject, Injectable, Logger, NotFoundException, OnModuleDestroy, OnModuleInit, forwardRef,
} from '@nestjs/common';
import { allowedFields, isUuid } from '../../common/validation/request-fields';
import type { PoolClient } from 'pg';
import { Gender, Role } from '@kashyap/contracts';
import { ALONE_NOTE } from '../../database/repositories/second-person';
import { BS_CALENDAR_YEARS, getCurrentBsDate } from '@kashyap/localization';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { ADDITION_FOR_ADMIN, ADDITION_FOR_BRANCH, ADDITION_NOT_CHECKED, additionReviewers, CLAIM_NOT_CHECKED, tellAdditionReviewers, nobodyCanDecide, nobodyCanCheck } from '../../database/repositories/addition-reviewers';
import { anyPrivateBranch, requestBranch } from '../../database/repositories/branch-wall';
import { notIndependentSql } from '../../database/repositories/brought-in';
import { onTrialSql } from '../../database/repositories/qr-trial';
import { familiesStartEnabled } from '../../platform/config/families-start';
import { FIRST_FAMILY_ID } from '../../database/repositories/families';
import { closeAdditionsWaitingFor } from '../../database/repositories/waiting-additions';
import { GenealogyLinkRepository } from '../../database/repositories/genealogy-link.repository';
import { accountBirthRange, DuplicateService, isMinorProtectedOnCreate, LinkService, minorFromBirthFacts } from '../genealogy';
import { runsBackgroundJobs } from '../../platform/runtime/process-role';
import { selfReportedAdBirthDate, todayInNepal } from '../profile';
import { applyAddition, finalizeApproval, type AdditionChanges } from './apply-addition';
import { secondParentUnavailable } from './second-parent';
import { personSnapshot } from './person-snapshot';
import type { ChangeRequestRecord } from './change-requests.service';

/**
 * FAMILY-ADD: a new relative (no account) may be added once a second close relative confirms it.
 * Nobody changes the tree alone. Everything doubtful stays with an admin, which is always open.
 */
export const OPEN_ADDITION_LIMIT = 20;
/** How far a founder gets alone; after that additions wait, as anybody's do. */
export const FOUNDING_PEOPLE_LIMIT = 200;
export const CONFIRMATION_DAYS = 30;
export const NOTICE_LIMIT = 10;
/** Past this, further additions by one member go to an admin: two friendly accounts cannot fill the tree. */
export const CONFIRMED_PER_MONTH = 30;
/** Sending and withdrawing again and again does not keep buzzing the relatives. */
export const NOTICES_PER_DAY = 20;
/** A newcomer may confirm the account that brought them in by a link only after this, or after review. */
const NEW_MEMBER_DAYS = 7;
/** How often, and how far back, unanswered additions are passed to the family admins. */
const EXPIRED_TICK_MS = 60 * 60_000;
const EXPIRED_LOOK_BACK_DAYS = 7;
const DAY_MS = 24 * 3_600_000;

const CONFIRMABLE_TYPES = ['ADD_PARENT', 'ADD_CHILD', 'ADD_SPOUSE'];
const FACT_KEYS = new Set([
  'primaryNameNepali', 'primaryNameEnglish', 'gender', 'livingStatus',
  'birthDateBs', 'birthYearBs', 'birthDateAd', 'deathDateBs', 'deathYearBs',
]);

interface Member {
  userId: string;
  personId: string;
}

/** A verified member in the tree, with whatever is known about when they were born. */
interface MemberRow {
  id: string;
  person_id: string;
  unlinked_profile: unknown;
  birth_date_ad_text: string | null;
  birth_year_bs: number | null;
  birth_date_bs: string | null;
}

/** A fixed code: an admin has this one only because the requester's own birth date is not recorded. */
export const BIRTH_DATE_MISSING = 'REQUESTER_BIRTH_DATE_MISSING';

/** A full BS day is read with the approved calendar table; nothing is stored converted. */
const recordedDay = (row: MemberRow): string | null =>
  row.birth_date_ad_text ?? selfReportedAdBirthDate({ calendar: 'BS', value: row.birth_date_bs });

export interface Proposal {
  id: string;
  type: string;
  requesterUserId: string;
  targetPersonId: string | null;
  changes: AdditionChanges;
}

type Query = Pick<PoolClient, 'query'>;

type Route = { confirmation: 'RELATIVE' | 'ADMIN'; similarPersonExists: boolean; reason?: typeof BIRTH_DATE_MISSING };

const nameKey = (name: unknown) => String(name ?? '').normalize('NFC').trim().toLowerCase().split(/\s+/)[0] ?? '';
const bsYear = (date: unknown, year: unknown): number | null => {
  const value = Number(year ?? (typeof date === 'string' ? date.slice(0, 4) : NaN));
  return Number.isInteger(value) && value > 0 ? value : null;
};
/** For age bounds only. It is never stored or shown. */
const roughBsYear = (facts: { birthDateBs?: unknown; birthYearBs?: unknown; birthDateAd?: unknown }): number | null =>
  bsYear(facts.birthDateBs, facts.birthYearBs) ??
  (typeof facts.birthDateAd === 'string' ? Number(facts.birthDateAd.slice(0, 4)) + 57 : null);

@Injectable()
export class FamilyAddService implements OnModuleInit, OnModuleDestroy {
  private readonly logger = new Logger(FamilyAddService.name);
  private timer?: NodeJS.Timeout;

  constructor(
    private readonly db: DatabaseService,
    private readonly linkRepo: GenealogyLinkRepository,
    private readonly audit: AuditOutboxRepository,
    @Inject(forwardRef(() => DuplicateService))
    private readonly duplicates: DuplicateService,
    @Inject(forwardRef(() => LinkService))
    private readonly links: LinkService,
  ) {}

  onModuleInit(): void {
    if (process.env.NODE_ENV === 'test' || !runsBackgroundJobs()) return;
    this.timer = trackedInterval(() => {
      return this.tellAdminsOfExpired().catch(() => this.logger.warn('Unanswered additions could not be passed to an admin'));
    }, EXPIRED_TICK_MS);
    this.timer.unref();
  }

  async onModuleDestroy(): Promise<void> {
    if (this.timer) await stopInterval(this.timer);
  }

  /** Nobody answered in time, so the addition is now the admins' to decide: they are told, once. */
  async tellAdminsOfExpired(): Promise<void> {
    await this.db.transaction(async (client) => {
      const rows = (await client.query<{ id: string }>(
        `SELECT id FROM genealogy_change_requests r
          WHERE status = 'PENDING' AND relative_state = 'OPEN' AND relative_expires_at <= NOW()
            AND relative_expires_at > NOW() - make_interval(days => $1)
            AND NOT EXISTS (SELECT 1 FROM audit_outbox o WHERE o.action = $2 AND o.entity_id = r.id::text)
          ORDER BY relative_expires_at LIMIT 100 FOR UPDATE SKIP LOCKED`,
        [EXPIRED_LOOK_BACK_DAYS, ADDITION_FOR_ADMIN],
      )).rows;
      for (const { id } of rows) await this.inFamilyOf(client, 'change', id, () => this.tellAdmins(client, id));
      await this.lookAtStuck(client);
    });
  }

  /** A timed job chooses no family: with several families on, each record is handled inside its own. */
  private async inFamilyOf(client: PoolClient, kind: 'change' | 'claim', id: string, work: () => Promise<unknown>): Promise<void> {
    if (!familySqlScopeEnabled()) { await work(); return; }
    const family = (await client.query<{ family: string | null }>(kind === 'change'
      // Migration 190's reading of a saved request's family; it needs no family chosen.
      ? "SELECT notice_source_family('CHANGE_REQUEST', $1::text, NULL) AS family"
      : 'SELECT p.family_id AS family FROM profile_claims c JOIN persons p ON p.id = c.target_person_id WHERE c.id = $1', [id])).rows[0]?.family;
    // A record whose family cannot be worked out is left for somebody to open by hand.
    if (family) await runFamilyJob(family, work);
  }

  private async tellAdmins(client: PoolClient, requestId: string): Promise<void> {
    if (await this.closeIfStuck(client, requestId)) return;
    if (await anyPrivateBranch(client)) {
      // A private branch's own admins have no records queue: they are asked where a relative is asked.
      const { admins } = await requestBranch(client, 'change', requestId);
      const theirs = admins.length ? (await additionReviewers(client, requestId)).filter((id) => admins.includes(id)) : [];
      if (theirs.length && !(await client.query('SELECT 1 FROM audit_outbox WHERE action = $1 AND entity_id = $2', [ADDITION_FOR_BRANCH, requestId])).rowCount) {
        const asker = (await client.query('SELECT requester_user_id AS id FROM genealogy_change_requests WHERE id = $1', [requestId])).rows[0];
        await this.audit.recordAuditIntent({
          action: ADDITION_FOR_BRANCH, entityType: 'CHANGE_REQUEST', entityId: requestId, actorId: asker.id, actorRole: 'MEMBER',
          oldValue: null, newValue: { recipientIds: theirs },
        }, client);
      }
    }
    await tellAdditionReviewers(client, this.audit, requestId, NOTICES_PER_DAY);
  }

  /** The requests waiting inside private branches, looked at again: admins come and go. */
  private async lookAtStuck(client: PoolClient): Promise<void> {
    if (!(await anyPrivateBranch(client))) return;
    const waiting = (await client.query<{ id: string }>(
      `SELECT id FROM genealogy_change_requests WHERE status IN ('PENDING', 'RESUBMITTED', 'ESCALATED')
          AND NOT COALESCE(relative_state = 'OPEN' AND relative_expires_at > NOW(), FALSE)
        ORDER BY updated_at LIMIT 200 FOR UPDATE SKIP LOCKED`)).rows;
    for (const { id } of waiting) await this.inFamilyOf(client, 'change', id, () => this.closeIfStuck(client, id));
    const claims = (await client.query<{ id: string; claimant: string; status: string }>(
      `SELECT id, claimant_user_id AS claimant, status FROM profile_claims
        WHERE status IN ('PENDING_TIER1', 'PENDING_TIER2', 'RESUBMITTED', 'ESCALATED')
        ORDER BY updated_at LIMIT 200 FOR UPDATE SKIP LOCKED`)).rows;
    for (const claim of claims) await this.inFamilyOf(client, 'claim', claim.id, async () => {
      if (!(await nobodyCanDecide(client, 'claim', claim.id))) return;
      await client.query("UPDATE profile_claims SET status = 'WITHDRAWN', version = version + 1, updated_at = NOW() WHERE id = $1", [claim.id]);
      await client.query(
        `INSERT INTO workflow_state_transitions (entity_type, entity_id, from_state, to_state, actor_user_id, reason_notes)
         VALUES ('PROFILE_CLAIM', $1, $2, 'WITHDRAWN', $3, 'Nobody could check it')`, [claim.id, claim.status, claim.claimant]);
      await this.audit.recordAuditIntent({
        action: CLAIM_NOT_CHECKED, entityType: 'PROFILE_CLAIM', entityId: claim.id, actorId: claim.claimant,
        actorRole: 'MEMBER', oldValue: null, newValue: null,
      }, client);
    });
  }

  /** Does this member look after the private branch the addition is inside, and may they decide it now? */
  private async decidesForBranch(client: PoolClient, userId: string, requestId: string): Promise<boolean> {
    if (!(await anyPrivateBranch(client))) return false;
    return (await requestBranch(client, 'change', requestId)).admins.includes(userId) && (await additionReviewers(client, requestId)).includes(userId);
  }

  /**
   * The owner of a family of their own in which nobody else has an account yet: there is nobody who could check
   * an addition, so it counts at once. Once somebody joins, the ordinary rules hold.
   */
  async foundingAlone(client: Query, userId: string): Promise<boolean> {
    if (!familiesStartEnabled()) return false;
    const found = await client.query(
      `SELECT 1 FROM family_memberships mine
        WHERE mine.account_id = $1 AND mine.role = 'OWNER' AND mine.status = 'ACTIVE' AND mine.family_id <> $2
          AND (SELECT count(*) FROM persons p WHERE p.family_id = mine.family_id) < $3
          AND NOT EXISTS (SELECT 1 FROM family_memberships other
                WHERE other.family_id = mine.family_id AND other.account_id <> $1 AND other.status = 'ACTIVE')`,
      [userId, FIRST_FAMILY_ID, FOUNDING_PEOPLE_LIMIT],
    );
    return !!found.rowCount;
  }

  /** One member's additions are taken one at a time. */
  async lockRequester(client: PoolClient, requesterUserId: string): Promise<void> {
    await client.query("SELECT pg_advisory_xact_lock(hashtext('family-add:' || $1))", [requesterUserId]);
  }

  /** Held while a submit counts and inserts, so two at once cannot pass the limit. */
  async assertUnderLimit(client: PoolClient, requesterUserId: string): Promise<void> {
    await this.lockRequester(client, requesterUserId);
    const open = await client.query(
      `SELECT count(*)::int AS n FROM genealogy_change_requests r
        WHERE requester_user_id = $1${selectedContentFamilySql(requestFamilySql('r'))} AND request_type LIKE 'ADD%'
          AND status IN ('PENDING', 'CORRECTION_REQUESTED', 'RESUBMITTED', 'ESCALATED', 'ON_HOLD')`,
      [requesterUserId],
    );
    if (open.rows[0].n >= OPEN_ADDITION_LIMIT) {
      throw new ConflictException({
        errorCode: 'TOO_MANY_OPEN_ADDITIONS',
        message: 'Too many additions are waiting. Withdraw one or wait for them to be checked.',
      });
    }
  }

  /** The same person asked for twice would be added twice. Runs under the lock taken by assertUnderLimit. */
  async assertNotWaiting(
    client: PoolClient, requesterUserId: string, type: string, targetPersonId: string | undefined, changes: Record<string, unknown>,
    waitsForId?: string,
  ): Promise<void> {
    if (await this.findWaiting(client, requesterUserId, type, targetPersonId, changes, waitsForId)) {
      throw new ConflictException({
        errorCode: 'ADDITION_ALREADY_WAITING',
        message: 'You already asked to add this person. It is waiting to be confirmed.',
      });
    }
  }

  /** The member's own undecided request for the same new name in the same place, if there is one. */
  async findWaiting(
    client: PoolClient, requesterUserId: string, type: string, targetPersonId: string | undefined, changes: Record<string, unknown>,
    waitsForId?: string,
  ): Promise<string | null> {
    const name = (key: string) => String(changes[key] ?? '').trim().replace(/\s+/g, ' ').toLowerCase();
    const wanted = [name('primaryNameNepali'), name('primaryNameEnglish')];
    if (!wanted.some(Boolean)) return null;
    const waiting = await client.query(
      `SELECT id, proposed_changes FROM genealogy_change_requests
        WHERE requester_user_id = $1 AND request_type = $2
          AND ((target_person_id = $3 AND status IN ('PENDING', 'CORRECTION_REQUESTED', 'RESUBMITTED', 'ESCALATED'))
            OR (waits_for_id = $4 AND status = 'ON_HOLD')
            -- The same child asked under the other parent.
            OR ((proposed_changes->>'secondParentPersonId' = $5 OR target_person_id = $6)
                AND status IN ('PENDING', 'CORRECTION_REQUESTED', 'RESUBMITTED', 'ESCALATED')))`,
      [requesterUserId, type, targetPersonId ?? null, waitsForId ?? null, targetPersonId ?? null,
        type === 'ADD_CHILD' ? changes.secondParentPersonId ?? null : null],
    );
    const same = waiting.rows.find(({ proposed_changes: old }) =>
      ['primaryNameNepali', 'primaryNameEnglish'].every((key, index) =>
        String(old?.[key] ?? '').trim().replace(/\s+/g, ' ').toLowerCase() === wanted[index]));
    return same?.id ?? null;
  }

  /**
   * Decides who can finish a new request, and tells the relatives who can, or else the family admins.
   * A similar person the requester cannot see is never mentioned here; it is checked at confirmation.
   */
  async route(client: PoolClient, proposal: Proposal): Promise<Route> {
    const route = await this.askRelatives(client, proposal);
    if (route.confirmation !== 'ADMIN') return route;
    // Nobody could ever decide it: said now, and nothing is kept. The words name no branch and nobody.
    if (await nobodyCanDecide(client, 'change', proposal.id)) throw nobodyCanCheck();
    await this.tellAdmins(client, proposal.id);
    return route;
  }

  /** A waiting request inside a private branch that nobody can decide any more is ended, and its sender told. */
  private async closeIfStuck(client: PoolClient, requestId: string): Promise<boolean> {
    if (!(await nobodyCanDecide(client, 'change', requestId))) return false;
    const row = (await client.query(
      `UPDATE genealogy_change_requests r SET status = 'WITHDRAWN', relative_state = NULL, relative_expires_at = NULL,
              version = r.version + 1, updated_at = NOW()
         FROM (SELECT id, status FROM genealogy_change_requests WHERE id = $1) was
        WHERE r.id = was.id AND r.status IN ('PENDING', 'RESUBMITTED', 'ESCALATED')
      RETURNING r.requester_user_id, was.status AS was`, [requestId])).rows[0];
    if (!row) return false;
    await client.query(
      `INSERT INTO workflow_state_transitions (entity_type, entity_id, from_state, to_state, actor_user_id, reason_notes)
       VALUES ('CHANGE_REQUEST', $1, $3, 'WITHDRAWN', $2, 'Nobody could check it')`, [requestId, row.requester_user_id, row.was]);
    await this.audit.recordAuditIntent({
      action: ADDITION_NOT_CHECKED, entityType: 'CHANGE_REQUEST', entityId: requestId, actorId: row.requester_user_id,
      actorRole: 'MEMBER', oldValue: null, newValue: { recipientIds: [row.requester_user_id] },
    }, client);
    await closeAdditionsWaitingFor(client, this.audit, [requestId], 'NOT_POSSIBLE', row.requester_user_id);
    return true;
  }

  private async askRelatives(client: PoolClient, proposal: Proposal): Promise<Route> {
    const admin = { confirmation: 'ADMIN' as const, similarPersonExists: false };
    if (!this.confirmableShape(proposal)) return admin;
    const requester = await this.adultMember(client, proposal.requesterUserId);
    if (!requester) {
      return (await this.onlyBirthDateMissing(client, proposal)) ? { ...admin, reason: BIRTH_DATE_MISSING } : admin;
    }
    if (!(await this.requesterMayPropose(client, requester, proposal.targetPersonId!))) return admin;
    const visibleSimilar = (await this.visibleSimilar(client, proposal)).length > 0;
    if (visibleSimilar || !(await this.allowedInTree(client, proposal))) {
      await client.query("UPDATE genealogy_change_requests SET relative_state = 'ADMIN' WHERE id = $1", [proposal.id]);
      return { confirmation: 'ADMIN', similarPersonExists: visibleSimilar };
    }
    const recipients = await this.confirmers(client, proposal, NOTICE_LIMIT);
    if (recipients.length === 0) return admin;
    await client.query(
      `UPDATE genealogy_change_requests
          SET relative_state = 'OPEN', relative_expires_at = NOW() + make_interval(days => $2) WHERE id = $1`,
      [proposal.id, CONFIRMATION_DAYS],
    );
    const sent = await client.query(
      "SELECT count(*)::int AS n FROM audit_outbox WHERE actor_id = $1 AND action = 'FAMILY_ADD_TO_CONFIRM' AND created_at > NOW() - INTERVAL '1 day'",
      [proposal.requesterUserId],
    );
    // It still waits in the relatives' list; only the notice is left out.
    if (sent.rows[0].n >= NOTICES_PER_DAY) return { confirmation: 'RELATIVE', similarPersonExists: false };
    await this.audit.recordAuditIntent(
      {
        action: 'FAMILY_ADD_TO_CONFIRM',
        entityType: 'CHANGE_REQUEST',
        entityId: proposal.id,
        actorId: proposal.requesterUserId,
        actorRole: 'MEMBER',
        oldValue: null,
        newValue: { recipientIds: recipients },
      },
      client,
    );
    return { confirmation: 'RELATIVE', similarPersonExists: false };
  }

  /** People who look like the one proposed, only those this requester may see. */
  async visibleSimilar(client: PoolClient, proposal: Proposal): Promise<string[]> {
    const seen: string[] = [];
    for (const id of await this.similarPeople(client, proposal)) {
      if (await this.links.canSeePerson(client, proposal.requesterUserId, id)) seen.push(id);
    }
    return seen;
  }

  /**
   * Would relatives be able to confirm this, were the requester's birth date recorded as an adult's?
   * Only the requester's own missing date is reported, never anything about another person.
   */
  private async onlyBirthDateMissing(client: PoolClient, proposal: Proposal): Promise<boolean> {
    const row = await this.memberRow(client, proposal.requesterUserId);
    if (!row || row.birth_date_ad_text || row.birth_date_bs || row.birth_year_bs ||
        accountBirthRange(row.unlinked_profile, null)) return false;
    const requester = { userId: row.id, personId: row.person_id };
    if (!(await this.requesterMayPropose(client, requester, proposal.targetPersonId!))) return false;
    for (const id of await this.similarPeople(client, proposal)) {
      if (await this.links.canSeePerson(client, proposal.requesterUserId, id)) return false;
    }
    return (await this.allowedInTree(client, proposal)) &&
      (await this.confirmers(client, proposal, 1, requester)).length > 0;
  }

  /**
   * A member's first birth date on their own record, saved at once as self-reported. Changing a
   * recorded date stays with the normal request. Under 18, or not certainly 18, protects the record;
   * nothing here ever lifts protection. Additions waiting only for this go to relatives.
   */
  async addMyBirthDate(userId: string, body: unknown): Promise<{ status: 'SAVED'; sentToRelatives: number }> {
    const date = ownBirthDate(body);
    return this.db.transaction(async (client) => {
      // The same order of locks as a confirmation, so the two cannot deadlock.
      await client.query("SELECT pg_advisory_xact_lock(hashtext('kashyap_lineage_graph'))");
      const user = (await client.query(
        `SELECT ${accountPersonSql('local_account')} AS person_id, unlinked_profile FROM user_accounts local_account
          WHERE id = $1 AND is_active = TRUE AND is_suspended = FALSE AND deleted_at IS NULL FOR UPDATE`,
        [userId],
      )).rows[0];
      const person = user?.person_id ? (await client.query(
        `SELECT id, version, birth_date_ad::text AS birth_date_ad, birth_date_bs, birth_year_bs, is_minor_protected
           FROM persons WHERE id = $1 AND claimed_user_id = $2 AND is_archived = FALSE AND living_status <> 'DECEASED'
           FOR UPDATE`,
        [user.person_id, userId],
      )).rows[0] : undefined;
      if (!person) {
        throw new ConflictException({ errorCode: 'NOT_IN_TREE', message: 'Join your family record first.' });
      }
      if (person.birth_date_ad || person.birth_date_bs || person.birth_year_bs) {
        const same = (person.birth_date_ad ?? null) === date.ad && (person.birth_date_bs ?? null) === date.bs &&
          (date.ad !== null || Number(person.birth_year_bs) === date.yearBs);
        if (same) return { status: 'SAVED' as const, sentToRelatives: 0 };
        throw new ConflictException({
          errorCode: 'BIRTH_DATE_ALREADY_SET',
          message: 'A birth date is already recorded. Ask for a change instead.',
        });
      }
      const adultNow = minorFromBirthFacts(
        {}, date.ad ?? selfReportedAdBirthDate({ calendar: 'BS', value: date.bs }), date.yearBs) === false;
      const saidMinorBefore = minorFromBirthFacts(user.unlinked_profile, null, null) === true;
      if (adultNow && (person.is_minor_protected || saidMinorBefore)) {
        throw new ConflictException({
          errorCode: 'BIRTH_DATE_NEEDS_REVIEW',
          message: 'This record is protected. A family admin must check the birth date.',
        });
      }
      await client.query(
        `UPDATE persons SET birth_date_ad = $2, birth_date_bs = $3, birth_year_bs = $4, birth_source = 'self_reported',
                is_minor_protected = is_minor_protected OR $5, version = version + 1, updated_at = NOW()
          WHERE id = $1`,
        [person.id, date.ad, date.bs, date.yearBs, !adultNow],
      );
      // Only the birth date changed, so additions waiting on this record are not stale.
      await client.query(
        `UPDATE genealogy_change_requests SET base_version = base_version + 1
          WHERE target_person_id = $1 AND base_version = $2 AND request_type IN ('ADD_PARENT', 'ADD_CHILD', 'ADD_SPOUSE')
            AND status = 'PENDING'`,
        [person.id, person.version],
      );
      await this.audit.recordAuditIntent(
        {
          action: 'SELF_BIRTH_DATE_ADDED',
          entityType: 'PERSON_PROFILE',
          entityId: person.id,
          actorId: userId,
          actorRole: 'MEMBER',
          oldValue: null,
          newValue: { calendar: date.ad ? 'AD' : 'BS', yearOnly: !date.ad && !date.bs, protected: !adultNow },
        },
        client,
      );
      let sentToRelatives = 0;
      const waiting = (await client.query<ChangeRequestRecord>(
        `SELECT * FROM genealogy_change_requests r
          WHERE requester_user_id = $1${selectedContentFamilySql(requestFamilySql('r'))} AND status = 'PENDING' AND relative_state IS NULL
            AND request_type IN ('ADD_PARENT', 'ADD_CHILD', 'ADD_SPOUSE')
          ORDER BY created_at LIMIT ${OPEN_ADDITION_LIMIT} FOR UPDATE`,
        [userId],
      )).rows;
      for (const row of adultNow ? waiting : []) {
        if ((await this.route(client, toProposal(row))).confirmation === 'RELATIVE') sentToRelatives++;
      }
      return { status: 'SAVED' as const, sentToRelatives };
    });
  }

  /**
   * A member saying man or woman on their own record for the first time, saved at once like the first birth
   * date. A recorded one is changed only by asking. A second birth parent of the same kind goes to an admin.
   */
  async addMyGender(userId: string, body: unknown): Promise<{ status: 'SAVED' }> {
    allowedFields(body, ['gender']);
    const gender = (body as { gender?: unknown }).gender;
    if (gender !== Gender.MALE && gender !== Gender.FEMALE) throw new BadRequestException('Choose man or woman');
    return this.db.transaction(async (client) => {
      await client.query("SELECT pg_advisory_xact_lock(hashtext('kashyap_lineage_graph'))");
      const user = (await client.query(
        `SELECT ${accountPersonSql('local_account')} AS person_id FROM user_accounts local_account
          WHERE id = $1 AND is_active = TRUE AND is_suspended = FALSE AND deleted_at IS NULL FOR UPDATE`, [userId])).rows[0];
      const person = user?.person_id ? (await client.query(
        `SELECT id, version, gender FROM persons
          WHERE id = $1 AND claimed_user_id = $2 AND is_archived = FALSE AND living_status <> 'DECEASED' FOR UPDATE`,
        [user.person_id, userId])).rows[0] : undefined;
      if (!person) throw new ConflictException({ errorCode: 'NOT_IN_TREE', message: 'Join your family record first.' });
      if (person.gender === gender) return { status: 'SAVED' as const };
      if (person.gender !== Gender.UNKNOWN) {
        throw new ConflictException({ errorCode: 'GENDER_ALREADY_SET', message: 'This is already recorded. Ask for a change instead.' });
      }
      const sameKindParent = await client.query(
        `SELECT 1 FROM parent_links mine
           JOIN parent_links other ON other.child_id = mine.child_id AND other.parent_id <> mine.parent_id AND other.parent_type = 'BIOLOGICAL'
           JOIN persons p ON p.id = other.parent_id AND p.is_archived = FALSE
          WHERE mine.parent_id = $1 AND mine.parent_type = 'BIOLOGICAL' AND p.gender = $2 LIMIT 1`, [person.id, gender]);
      if (sameKindParent.rowCount) {
        throw new ConflictException({ errorCode: 'GENDER_NEEDS_REVIEW', message: 'This does not fit the family record. A family admin must check it.' });
      }
      await client.query('UPDATE persons SET gender = $2, version = version + 1, updated_at = NOW() WHERE id = $1', [person.id, gender]);
      // Only this changed, so additions waiting on this record are not stale.
      await client.query(
        `UPDATE genealogy_change_requests SET base_version = base_version + 1
          WHERE target_person_id = $1 AND base_version = $2 AND request_type IN ('ADD_PARENT', 'ADD_CHILD', 'ADD_SPOUSE')
            AND status = 'PENDING'`, [person.id, person.version]);
      await this.audit.recordAuditIntent({
        action: 'SELF_GENDER_ADDED', entityType: 'PERSON_PROFILE', entityId: person.id, actorId: userId, actorRole: 'MEMBER',
        oldValue: null, newValue: { gender },
      }, client);
      return { status: 'SAVED' as const };
    });
  }

  /**
   * A chain of missing relatives that nobody else could check: added as an approval would, first to last, and
   * written down as applied without a second admin. The caller has found the sender may decide alone and holds the
   * lineage lock. The last record is the waiting adult themself: it takes the birth date on their own account, without
   * which a new child record counts as a child and could never be theirs. Returns the records made.
   */
  async applyDecidedAlone(client: PoolClient, requestIds: readonly string[], actorId: string, ownerAccountId: string): Promise<string[]> {
    const made: string[] = [];
    for (const requestId of requestIds) {
      let row = (await client.query<ChangeRequestRecord>('SELECT * FROM genealogy_change_requests WHERE id = $1 FOR UPDATE', [requestId])).rows[0];
      const previous = made[made.length - 1];
      const target = (await client.query('SELECT * FROM persons WHERE id = $1 FOR UPDATE', [previous ?? row.target_person_id])).rows[0];
      if (previous) {
        row = (await client.query<ChangeRequestRecord>(
          `UPDATE genealogy_change_requests SET status = 'PENDING', target_person_id = $2, base_version = $3,
                  current_snapshot = $4, version = version + 1, updated_at = NOW() WHERE id = $1 RETURNING *`,
          [requestId, target.id, target.version, JSON.stringify(await personSnapshot(client, target))],
        )).rows[0];
      }
      const type = row.request_type as string;
      const changes = row.proposed_changes as AdditionChanges;
      if (!(await this.allowedInTree(client, { id: row.id, type, requesterUserId: actorId, targetPersonId: target.id, changes }))) {
        throw new ConflictException({
          errorCode: 'ADDITION_DOES_NOT_FIT',
          message: 'This does not fit what is already in the tree. Please check the details.',
          messageNepali: 'यो वृक्षमा भएको विवरणसँग मिलेन। कृपया विवरण जाँच्नुहोस्।',
        });
      }
      const own = requestId === requestIds[requestIds.length - 1] ? await this.ownDate(client, ownerAccountId) : null;
      if (changes.secondParentPersonId && !(await this.canSee(client, row.requester_user_id, changes.secondParentPersonId))) throw secondParentUnavailable();
      const addedId = await applyAddition(client, this.linkRepo, {
        requestType: type, changes: { ...changes, ...own }, targetPerson: target, changeRequestId: row.id,
        actor: { id: actorId, roles: [Role.BRANCH_ADMIN], roleAssignments: [{ role: Role.BRANCH_ADMIN, branchId: target.branch_id }] },
        notes: ALONE_NOTE,
        ...(own ? { origin: { createdVia: 'proposal', birthSource: 'self_reported', trust: 'verifier', minorProtected: false } } : {}),
      });
      // Written as the account's own date, so that undoing takes it off a record that is kept.
      if (own) {
        await this.audit.recordAuditIntent({
          action: 'SELF_BIRTH_DATE_ADDED', entityType: 'PERSON_PROFILE', entityId: addedId!, actorId: ownerAccountId,
          actorRole: 'MEMBER', oldValue: null, newValue: { protected: false },
        }, client);
      }
      await finalizeApproval(client, this.audit, {
        gcr: row, requestType: type, reviewerId: actorId, actorId, actorRole: 'MEMBER',
        reviewNotes: null, transitionNote: ALONE_NOTE, action: 'CHANGE_REQUEST_APPLIED_WITHOUT_SECOND_ADMIN',
      });
      made.push(addedId!);
    }
    return made;
  }

  /** The birth date an account gave as its own, in the calendar it was typed in. */
  private async ownDate(client: PoolClient, accountId: string): Promise<AdditionChanges | null> {
    const born = (await client.query(
      "SELECT unlinked_profile->'personalProfile'->'birthDate' AS born FROM user_accounts WHERE id = $1", [accountId],
    )).rows[0]?.born as { calendar?: string; value?: string } | null;
    if (born?.calendar === 'AD' && born.value) return { birthDateAd: born.value };
    if (born?.calendar === 'BS' && born.value) return { birthDateBs: born.value, birthYearBs: Number(born.value.slice(0, 4)) };
    return null;
  }

  /**
   * A person just added is in the tree: what the same member hung on them now takes the ordinary way, as if it
   * were asked at this moment. Runs in the transaction that added them, with the lineage lock held.
   */
  async releaseWaiting(client: PoolClient, first: ChangeRequestRecord, personId: string | null, actorId: string): Promise<void> {
    const held = (await client.query<ChangeRequestRecord>(
      "SELECT * FROM genealogy_change_requests WHERE waits_for_id = $1 AND status = 'ON_HOLD' ORDER BY created_at, id FOR UPDATE",
      [first.id],
    )).rows;
    if (!held.length) return;
    const requester = (await client.query(
      `SELECT 1 FROM user_accounts local_account WHERE id = $1 AND ${accountPersonSql('local_account')} IS NOT NULL
          AND is_active = TRUE AND is_suspended = FALSE AND deleted_at IS NULL`,
      [first.requester_user_id],
    )).rowCount;
    const person = personId
      ? (await client.query('SELECT * FROM persons WHERE id = $1 AND is_archived = FALSE', [personId])).rows[0]
      : undefined;
    if (!requester || !person || !(await this.links.canSeePerson(client, first.requester_user_id, person.id))) {
      await closeAdditionsWaitingFor(client, this.audit, [first.id], 'NOT_POSSIBLE', actorId);
      return;
    }
    const snapshot = JSON.stringify(await personSnapshot(client, person));
    for (const { id } of held) {
      const row = (await client.query<ChangeRequestRecord>(
        `UPDATE genealogy_change_requests
            SET status = 'PENDING', target_person_id = $2, base_version = $3, current_snapshot = $4,
                version = version + 1, updated_at = NOW()
          WHERE id = $1 RETURNING *`,
        [id, person.id, person.version, snapshot],
      )).rows[0];
      await client.query(
        `INSERT INTO workflow_state_transitions (entity_type, entity_id, from_state, to_state, actor_user_id, reason_notes)
         VALUES ('CHANGE_REQUEST', $1, 'ON_HOLD', 'PENDING', $2, 'The person it waited for was added')`,
        [id, actorId],
      );
      await this.route(client, toProposal(row));
    }
  }

  /** Who could confirm this now, for the member who asked: never somebody that member may not see. */
  async visibleConfirmers(client: PoolClient, proposal: Proposal, limit: number) {
    return this.visibleNames(client, await this.confirmers(client, proposal, NOTICE_LIMIT), proposal.requesterUserId, limit);
  }

  /**
   * For an addition that no relative was ever asked about: whom the rule for a new one would ask now.
   * Accounts, closest first; empty when it is a family admin's to decide. Changes nothing.
   */
  async couldAsk(client: PoolClient, proposal: Proposal): Promise<string[]> {
    return (await this.olderRulesHold(client, proposal)) ? this.confirmers(client, proposal, NOTICE_LIMIT) : [];
  }

  /** Whether an addition that was never sent to anybody is still one a relative may decide. */
  private async olderRulesHold(client: PoolClient, proposal: Proposal): Promise<boolean> {
    if (!this.confirmableShape(proposal)) return false;
    const requester = await this.adultMember(client, proposal.requesterUserId);
    if (!requester || !(await this.requesterMayPropose(client, requester, proposal.targetPersonId!))) return false;
    return !(await this.visibleSimilar(client, proposal)).length && this.allowedInTree(client, proposal);
  }

  /**
   * The one rule behind "who can also say yes" in the sender's list and what those relatives see in theirs:
   * an addition older than the asking of relatives is theirs to answer too, without a reminder first.
   */
  private async neverAsked(client: PoolClient, row: ChangeRequestRecord): Promise<boolean> {
    return row.status === 'PENDING' && row.relative_state === null && this.olderRulesHold(client, toProposal(row));
  }

  /**
   * The member asks, or reminds, the relatives about an addition of their own. One person hears of one addition
   * once in a day, the first sending included; a repeat is refused as REMIND_TOO_SOON with `after`, the same as
   * a newcomer's reminder. `personId` chooses one relative, else all who can say yes. Never done without the
   * member pressing for it.
   */
  async askRelativesAbout(
    id: string, userId: string, body?: unknown, now = new Date(),
  ): Promise<{ status: 'ASKED'; sent: boolean; after?: string }> {
    if (!isUuid(id)) throw unknownRequest();
    if (body !== undefined && body !== null) allowedFields(body, ['personId']);
    const personId = (body as { personId?: unknown } | null | undefined)?.personId;
    if (personId !== undefined && !isUuid(personId)) throw new BadRequestException('Say which relative');
    return this.db.transaction(async (client) => {
      // Two taps at the same moment take turns here, so the second sees the first one's notice.
      await this.lockRequester(client, userId);
      const row = (await client.query('SELECT * FROM genealogy_change_requests WHERE id = $1 AND requester_user_id = $2 FOR UPDATE', [id, userId]))
        .rows[0] as ChangeRequestRecord | undefined;
      if (!row) throw unknownRequest();
      const older = row.status === 'PENDING' && row.relative_state === null;
      if (!older && !isOpen(row)) throw unknownRequest();
      const proposal = toProposal(row);
      let chosen = older ? await this.couldAsk(client, proposal) : await this.confirmers(client, proposal, NOTICE_LIMIT);
      if (older && !chosen.length) throw unknownRequest();
      if (personId !== undefined) {
        const account = (await client.query(`SELECT id FROM user_accounts local_account WHERE ${accountPersonSql('local_account')} = $1 AND id = ANY($2::uuid[])`,
          [personId, chosen])).rows[0]?.id as string | undefined;
        if (!account || !(await this.links.canSeePerson(client, userId, personId as string))) throw unknownRequest();
        chosen = [account];
      }
      if (older) {
        // Every rule was checked against the record as it is now, so the yes is checked against this too.
        await client.query(
          `UPDATE genealogy_change_requests r SET base_version = p.version, updated_at = NOW(),
                  relative_state = 'OPEN', relative_expires_at = NOW() + make_interval(days => $2)
             FROM persons p WHERE r.id = $1 AND p.id = r.target_person_id`, [id, CONFIRMATION_DAYS]);
      }
      const told = await this.toldToday(client, id, now);
      let due = chosen.filter((account) => !told.has(account));
      if (due.length) {
        const sent = await client.query(
          "SELECT count(*)::int AS n FROM audit_outbox WHERE actor_id = $1 AND action = 'FAMILY_ADD_TO_CONFIRM' AND created_at > $2::timestamptz - INTERVAL '1 day'",
          [userId, now.toISOString()]);
        if (sent.rows[0].n >= NOTICES_PER_DAY) due = [];
      }
      if (due.length) {
        await this.audit.recordAuditIntent({
          action: 'FAMILY_ADD_TO_CONFIRM', entityType: 'CHANGE_REQUEST', entityId: id, actorId: userId, actorRole: 'MEMBER',
          oldValue: null, newValue: { recipientIds: due },
        }, client);
        return { status: 'ASKED' as const, sent: true, after: new Date(now.getTime() + DAY_MS).toISOString() };
      }
      const next = chosen.map((account) => told.get(account)).filter((at): at is Date => !!at)
        .sort((a, b) => a.getTime() - b.getTime())[0];
      // An older one is in their lists from now on, so that much was done even with no notice to send.
      if (older) return { status: 'ASKED' as const, sent: false };
      if (!chosen.length) throw new NotFoundException({ errorCode: 'NOTHING_TO_REMIND', message: 'This request is no longer waiting' });
      throw new ConflictException({
        errorCode: 'REMIND_TOO_SOON', message: 'You can remind them once a day',
        ...(next ? { after: new Date(next.getTime() + DAY_MS).toISOString() } : {}),
      });
    });
  }

  /** Which accounts had a notice about this addition in the last day, and when. */
  private async toldToday(client: Query, requestId: string, now: Date): Promise<Map<string, Date>> {
    const rows = (await client.query(
      `SELECT sent.id, max(o.created_at) AS at FROM audit_outbox o
         CROSS JOIN LATERAL jsonb_array_elements_text(o.new_value->'recipientIds') AS sent(id)
        WHERE o.action = 'FAMILY_ADD_TO_CONFIRM' AND o.entity_id = $1 AND o.created_at > $2::timestamptz - INTERVAL '1 day'
        GROUP BY sent.id`, [requestId, now.toISOString()])).rows;
    return new Map(rows.map((row) => [row.id as string, new Date(row.at as string)]));
  }

  /** For the sender's own list: by person, from when they may be reminded again. Absent means now. */
  async remindAfter(client: Query, requestId: string, now = new Date()): Promise<Map<string, string>> {
    const told = await this.toldToday(client, requestId, now);
    if (!told.size) return new Map();
    const people = (await client.query(`SELECT id, ${accountPersonSql('local_account')} AS person_id FROM user_accounts local_account WHERE id::text = ANY($1::text[])`, [[...told.keys()]])).rows;
    return new Map(people.map((row) => [row.person_id as string, new Date(told.get(row.id)!.getTime() + DAY_MS).toISOString()]));
  }

  /** The names of those accounts the requester may see. */
  async visibleNames(client: PoolClient, accounts: string[], requesterUserId: string, limit: number) {
    if (!accounts.length) return [];
    const people = (await client.query<{ person_id: string }>(
      `SELECT ${accountPersonSql('local_account')} AS person_id FROM user_accounts local_account WHERE id = ANY($1::uuid[]) ORDER BY array_position($1::uuid[], id)`, [accounts],
    )).rows.map((row) => row.person_id);
    const seen = await this.links.visiblePeople(client, requesterUserId, people);
    const found = [];
    for (const personId of people.filter((id) => seen.has(id)).slice(0, limit)) {
      found.push({ personId, name: await this.names(client, personId) });
    }
    return found;
  }

  /** Only what the viewer may confirm now, and only what they need to recognise it. */
  async toConfirm(userId: string) {
    return this.db.reading(async (client) => {
      const viewer = await this.adultMember(client, userId);
      if (!viewer) return [];
      const rows = (await client.query<ChangeRequestRecord>(
        confirmationCandidatesSql('$1', '$2'),
        [viewer.personId, userId],
      )).rows;
      // And, for an admin of a private branch, everything that waits inside it.
      const branchRows = new Set<string>();
      const looksAfter = (await anyPrivateBranch(client)) && (await client.query(
        `SELECT 1 FROM family_branch_admins a JOIN family_branches b ON b.id = a.branch_id AND b.is_private WHERE a.account_id = $1 LIMIT 1`,
        [userId])).rowCount;
      if (looksAfter) {
        const inside = (await client.query<ChangeRequestRecord>(
          confirmationBranchCandidatesSql('$1'), [userId])).rows;
        for (const row of inside) {
          if (!(await this.decidesForBranch(client, userId, row.id))) continue;
          branchRows.add(row.id);
          if (!rows.some((each) => each.id === row.id)) rows.push(row);
        }
      }
      const items = [];
      // One number for each person asking, so the list can be shown together without saying who they are.
      const groups = new Map<string, number>();
      for (const row of rows) {
        const proposal = toProposal(row);
        const asBranchAdmin = branchRows.has(row.id);
        if (!asBranchAdmin) {
          if (!(await this.mayConfirm(client, viewer, proposal))) continue;
          if (row.relative_state === null && !(await this.neverAsked(client, row))) continue;
        }
        const requester = await this.adultMember(client, proposal.requesterUserId);
        if (!requester) continue;
        const changes = proposal.changes;
        const group = groups.get(proposal.requesterUserId) ?? groups.size + 1;
        groups.set(proposal.requesterUserId, group);
        items.push({
          id: proposal.id,
          group,
          type: proposal.type,
          requesterName: await this.names(client, requester.personId),
          personName: {
            ...(changes.primaryNameNepali ? { ne: changes.primaryNameNepali } : {}),
            ...(changes.primaryNameEnglish ? { en: changes.primaryNameEnglish } : {}),
          },
          // Whom the new person is added to: named only if this viewer can see that person.
          targetName: (await this.links.canSeePerson(client, userId, proposal.targetPersonId!))
            ? await this.names(client, proposal.targetPersonId!)
            : null,
          targetIsYou: proposal.targetPersonId === viewer.personId,
          birthYearBs: bsYear(changes.birthDateBs, changes.birthYearBs),
          livingStatus: changes.livingStatus ?? 'UNKNOWN',
        });
      }
      return items;
    });
  }

  async confirm(id: string, userId: string): Promise<{ status: 'CONFIRMED' | 'ALREADY_DONE' | 'NEEDS_ADMIN' }> {
    if (!isUuid(id)) throw unknownRequest();
    return this.db.transaction(async (client) => {
      await client.query("SELECT pg_advisory_xact_lock(hashtext('kashyap_lineage_graph'))");
      const row = (await client.query('SELECT * FROM genealogy_change_requests WHERE id = $1 FOR UPDATE', [id])).rows[0] as
        ChangeRequestRecord & { relative_decided_by?: string | null } | undefined;
      if (!row) throw unknownRequest();
      const viewer = await this.adultMember(client, userId, true);
      if (!viewer) throw unknownRequest();
      const proposal = toProposal(row);
      const branchAdmin = row.status === 'PENDING' && await this.decidesForBranch(client, userId, id);
      if (row.status === 'APPROVED' && row.relative_decided_by === userId) return { status: 'ALREADY_DONE' as const };
      if (!branchAdmin && !(await this.mayConfirm(client, viewer, proposal))) throw unknownRequest();
      if (row.status === 'APPROVED' && row.relative_state !== null) return { status: 'ALREADY_DONE' as const };
      const older = !branchAdmin && await this.neverAsked(client, row);
      if (!branchAdmin && !older && !isOpen(row)) throw unknownRequest();

      const target = (await client.query('SELECT * FROM persons WHERE id = $1 AND is_archived = FALSE FOR UPDATE', [proposal.targetPersonId])).rows[0];
      // Checked again now: the tree may have changed since it was sent, and hidden records count here.
      const recent = await client.query(
        `SELECT count(*)::int AS n FROM genealogy_change_requests r
          WHERE requester_user_id = $1${selectedContentFamilySql(requestFamilySql('r'))} AND relative_state = 'CONFIRMED' AND relative_decided_at > NOW() - INTERVAL '30 days'`,
        [proposal.requesterUserId],
      );
      // A branch admin's yes is an admin's decision: the limits on relatives do not apply to it.
      if (!target || (!branchAdmin && (recent.rows[0].n >= CONFIRMED_PER_MONTH || (!older && target.version !== row.base_version) ||
          !(await this.allowedInTree(client, proposal)) || (await this.similarPeople(client, proposal)).length > 0))) {
        await client.query("UPDATE genealogy_change_requests SET relative_state = 'ADMIN', updated_at = NOW() WHERE id = $1", [id]);
        await this.record(client, 'FAMILY_ADD_REFERRED', id, userId);
        await this.tellAdmins(client, id);
        return { status: 'NEEDS_ADMIN' as const };
      }

      const changes = proposal.changes;
      if (changes.secondParentPersonId && !(await this.canSee(client, row.requester_user_id, changes.secondParentPersonId))) throw secondParentUnavailable();
      const addedId = await applyAddition(client, this.linkRepo, {
        requestType: proposal.type,
        changes,
        targetPerson: target,
        changeRequestId: id,
        actor: { id: userId, roles: [], roleAssignments: [] },
        notes: 'Confirmed by a relative',
        origin: {
          createdVia: 'proposal',
          birthSource: 'self_reported',
          trust: branchAdmin ? 'verifier' : 'mutual_consent',
          minorProtected:
            proposal.type !== 'ADD_PARENT' &&
            isMinorProtectedOnCreate({
              livingStatus: changes.livingStatus,
              birthDateAd: changes.birthDateAd,
              birthDateBs: changes.birthDateBs,
              birthYearBs: bsYear(changes.birthDateBs, changes.birthYearBs),
            }),
        },
      });
      await client.query(
        "UPDATE genealogy_change_requests SET relative_state = 'CONFIRMED', relative_decided_by = $2, relative_decided_at = NOW() WHERE id = $1",
        [id, userId],
      );
      await finalizeApproval(client, this.audit, {
        gcr: row,
        requestType: proposal.type,
        reviewerId: null,
        actorId: userId,
        actorRole: 'MEMBER',
        reviewNotes: null,
        transitionNote: 'Confirmed by a relative',
        action: 'CHANGE_REQUEST_CONFIRMED_BY_RELATIVE',
      });
      await this.releaseWaiting(client, row, addedId, userId);
      return { status: 'CONFIRMED' as const };
    });
  }

  /** "This is not right": it waits for an admin. The sender is not told who said so. */
  async object(id: string, userId: string): Promise<{ status: 'SENT_TO_ADMIN' | 'REFUSED' }> {
    if (!isUuid(id)) throw unknownRequest();
    return this.db.transaction(async (client) => {
      const row = (await client.query('SELECT * FROM genealogy_change_requests WHERE id = $1 FOR UPDATE', [id])).rows[0] as
        ChangeRequestRecord & { relative_decided_by?: string | null } | undefined;
      const viewer = row ? await this.adultMember(client, userId, true) : null;
      if (!row || !viewer) throw unknownRequest();
      if (row.status === 'PENDING' && await this.decidesForBranch(client, userId, id)) {
        await client.query(
          `UPDATE genealogy_change_requests SET status = 'REJECTED', relative_state = 'OBJECTED', relative_decided_by = $2,
                  relative_decided_at = NOW(), version = version + 1, updated_at = NOW() WHERE id = $1`, [id, userId]);
        await client.query(
          `INSERT INTO workflow_state_transitions (entity_type, entity_id, from_state, to_state, actor_user_id, reason_notes)
           VALUES ('CHANGE_REQUEST', $1, 'PENDING', 'REJECTED', $2, 'Refused by a branch admin')`, [id, userId]);
        await this.record(client, 'CHANGE_REQUEST_REJECTED', id, userId);
        await closeAdditionsWaitingFor(client, this.audit, [id], 'NOT_POSSIBLE', userId);
        return { status: 'REFUSED' as const };
      }
      if (row.status === 'REJECTED' && row.relative_decided_by === userId) return { status: 'REFUSED' as const };
      if (!(await this.mayConfirm(client, viewer, toProposal(row)))) throw unknownRequest();
      if (row.relative_state === 'OBJECTED' && row.relative_decided_by === userId) return { status: 'SENT_TO_ADMIN' as const };
      if (!isOpen(row) && !(await this.neverAsked(client, row))) throw unknownRequest();
      await client.query(
        `UPDATE genealogy_change_requests
            SET relative_state = 'OBJECTED', relative_decided_by = $2, relative_decided_at = NOW(), updated_at = NOW() WHERE id = $1`,
        [id, userId],
      );
      await this.record(client, 'FAMILY_ADD_OBJECTED', id, userId);
      await this.tellAdmins(client, id);
      return { status: 'SENT_TO_ADMIN' as const };
    });
  }

  private record(client: PoolClient, action: string, id: string, actorId: string) {
    return this.audit.recordAuditIntent(
      { action, entityType: 'CHANGE_REQUEST', entityId: id, actorId, actorRole: 'MEMBER', oldValue: null, newValue: null },
      client,
    );
  }

  private confirmableShape(p: Proposal): boolean {
    return CONFIRMABLE_TYPES.includes(p.type) && !!p.targetPersonId &&
      // Only a new record with plain facts: naming an existing person, or anything else, is an admin's job.
      Object.entries(p.changes).every(([key, value]) => FACT_KEYS.has(key) || value === undefined || value === null || value === '');
  }

  /** An active, verified member in the tree who is certainly an adult. */
  private async adultMember(client: Query, userId: string, lock = false): Promise<Member | null> {
    const row = await this.memberRow(client, userId, lock);
    if (!row) return null;
    const year = bsYear(row.birth_date_bs, row.birth_year_bs);
    const day = recordedDay(row);
    // The record's own date must say adult too: an older account date cannot overrule it.
    if ((day || year) && minorFromBirthFacts({}, day, year) !== false) return null;
    return minorFromBirthFacts(row.unlinked_profile, day, year) === false
      ? { userId: row.id, personId: row.person_id }
      : null;
  }

  private async memberRow(client: Query, userId: string, lock = false): Promise<MemberRow | null> {
    const row = (await client.query(
      `SELECT u.id, u.unlinked_profile, p.id AS person_id, p.birth_date_ad::text AS birth_date_ad_text, p.birth_year_bs, p.birth_date_bs
         FROM user_accounts u
         JOIN persons p ON p.id = ${accountPersonSql('u')} AND p.claimed_user_id = u.id
        WHERE u.id = $1 AND u.is_active = TRUE AND u.is_suspended = FALSE AND u.deleted_at IS NULL
          AND (u.is_phone_verified OR u.created_by_qr_at IS NOT NULL OR EXISTS (SELECT 1 FROM account_email_identities e
                                           WHERE e.user_id = u.id AND e.verified_at IS NOT NULL))
          AND p.is_claimed = TRUE AND p.is_archived = FALSE AND p.living_status <> 'DECEASED'
        ${lock ? 'FOR SHARE OF u, p' : ''}`,
      [userId],
    )).rows[0];
    return (row as MemberRow | undefined) ?? null;
  }

  /** The requester is the person added to, or their parent, child, spouse or sibling. */
  private async requesterMayPropose(client: Query, requester: Member, targetPersonId: string): Promise<boolean> {
    if (requester.personId === targetPersonId) return true;
    const found = await client.query(
      `WITH edges AS (${confirmationEdgesSql})
       SELECT 1 FROM edges WHERE a = $1 AND b = $2
       UNION SELECT 1 FROM edges x JOIN edges y ON y.a = x.b AND y.rel = 'CHILD'
              WHERE x.a = $1 AND x.rel = 'PARENT' AND y.b = $2
       LIMIT 1`,
      [targetPersonId, requester.personId],
    );
    return (found.rowCount ?? 0) > 0;
  }

  private async mayConfirm(client: Query, viewer: Member, p: Proposal, known?: Member): Promise<boolean> {
    if (viewer.userId === p.requesterUserId || !this.confirmableShape(p)) return false;
    // Nobody confirms about somebody a private branch hides from them.
    const behind = await branchHidden(client, viewer.userId);
    if (behind.accounts.includes(p.requesterUserId) || behind.persons.includes(p.targetPersonId!)) return false;
    const requester = known ?? await this.adultMember(client, p.requesterUserId);
    if (!requester || !(await this.requesterMayPropose(client, requester, p.targetPersonId!))) return false;
    const found = await client.query(
      `WITH edges AS (${confirmationEdgesSql}), near AS (SELECT b AS id FROM edges WHERE a = $1)
       SELECT 1 WHERE $2::uuid IN (SELECT $1::uuid UNION SELECT id FROM near UNION SELECT e.b FROM edges e JOIN near n ON e.a = n.id)`,
      [p.targetPersonId, viewer.personId],
    );
    if (!found.rowCount) return false;
    // Nobody is given a child or spouse over their head: a member someone else names must confirm it.
    // A parent may be confirmed by a sibling or child, who know that person too.
    if (p.type !== 'ADD_PARENT' && viewer.personId !== p.targetPersonId) {
      const spoken = await client.query(
        'SELECT 1 FROM persons WHERE id = $1 AND claimed_user_id IS NOT NULL AND claimed_user_id <> $2',
        [p.targetPersonId, p.requesterUserId],
      );
      if (spoken.rowCount) return false;
    }
    return this.independent(client, p.requesterUserId, viewer.userId);
  }

  /**
   * Not blocked either way, and the viewer is not an account the requester has only just brought into the tree.
   * The other way round is allowed: who brought a newcomer in may confirm that newcomer's additions at once.
   * The newcomer is the account that stands on the record the join made; when that is not so for the requester
   * (the record was merged, say), both ways stay blocked.
   * An invitation or a QR code is stricter, and reaches further than one step: see notIndependentSql.
   * Whoever joined by a QR code a short time ago confirms for nobody yet.
   */
  private async independent(client: Query, requesterUserId: string, viewerUserId: string): Promise<boolean> {
    const found = await client.query(
      `SELECT 1 FROM chat_blocks
        WHERE (blocker_id = $1 AND blocked_id = $2) OR (blocker_id = $2 AND blocked_id = $1)
       UNION ALL
       SELECT 1 FROM link_requests lr
        WHERE lr.status = 'committed' AND lr.created_person_id IS NOT NULL
          AND ((lr.parent_account_id = $1 AND lr.child_account_id = $2) OR (lr.parent_account_id = $2 AND lr.child_account_id = $1))
          AND lr.updated_at > NOW() - make_interval(days => $3)
          AND lr.created_person_id IS DISTINCT FROM (SELECT ${accountPersonSql('local_account')} FROM user_accounts local_account WHERE id = $1)
          AND NOT EXISTS (SELECT 1 FROM link_samples s WHERE s.link_request_id = lr.id AND s.status = 'kept')
       UNION ALL
       SELECT 1 WHERE ${notIndependentSql('$1::uuid', '$2::uuid')} OR ${onTrialSql('$2::uuid')}
       LIMIT 1`,
      [requesterUserId, viewerUserId, NEW_MEMBER_DAYS],
    );
    return !found.rowCount;
  }

  /** The closest eligible relatives first. */
  private async confirmers(client: PoolClient, p: Proposal, limit: number, requester?: Member): Promise<string[]> {
    const rows = (await client.query(
      `WITH edges AS (${confirmationEdgesSql}),
            near AS (SELECT b AS id FROM edges WHERE a = $1),
            all_near AS (
              SELECT $1::uuid AS id, 0 AS d
              UNION ALL SELECT id, 1 FROM near
              UNION ALL SELECT e.b, 2 FROM edges e JOIN near n ON e.a = n.id)
       SELECT u.id FROM (SELECT id, min(d) AS d FROM all_near GROUP BY id) x
         JOIN persons p ON p.id = x.id AND p.claimed_user_id IS NOT NULL
         JOIN user_accounts u ON u.id = p.claimed_user_id AND ${accountPersonSql('u')} = p.id
        WHERE u.id <> $2
        ORDER BY x.d, u.id`,
      [p.targetPersonId, p.requesterUserId],
    )).rows;
    const out: string[] = [];
    for (const row of rows) {
      if (out.length >= limit) break;
      const member = await this.adultMember(client, row.id);
      if (member && (await this.mayConfirm(client, member, p, requester))) out.push(row.id);
    }
    return out;
  }

  /** Rules that send an addition to an admin: a second birth parent, ages, spouses, repeats. */
  async allowedInTree(client: PoolClient, p: Proposal): Promise<boolean> {
    const changes = p.changes;
    const target = (await client.query(
      `SELECT p.gender, p.living_status, p.birth_date_bs, p.birth_year_bs, p.birth_date_ad::text AS birth_date_ad,
              u.unlinked_profile
         FROM persons p LEFT JOIN user_accounts u ON u.id = p.claimed_user_id
        WHERE p.id = $1 AND p.is_archived = FALSE`,
      [p.targetPersonId],
    )).rows[0];
    if (!target) return false;

    const born = roughBsYear(changes);
    const died = bsYear(changes.deathDateBs, changes.deathYearBs);
    const thisYear = getCurrentBsDate()?.year ?? Number(todayInNepal().slice(0, 4)) + 57;
    if ((born && born > thisYear) || (died && died > thisYear) || (born && died && died < born)) return false;
    if (born && changes.livingStatus !== 'DECEASED' && thisYear - born > 120) return false;

    const targetBorn = roughBsYear({
      birthDateBs: target.birth_date_bs, birthYearBs: target.birth_year_bs, birthDateAd: target.birth_date_ad,
    });
    if (born && targetBorn && p.type !== 'ADD_SPOUSE') {
      const gap = p.type === 'ADD_CHILD' ? born - targetBorn : targetBorn - born;
      if (gap < 15 || gap > 60) return false;
    }

    if (p.type === 'ADD_PARENT') {
      const parents = (await client.query(
        `SELECT p.gender FROM parent_links l JOIN persons p ON p.id = l.parent_id
          WHERE l.child_id = $1 AND l.parent_type = 'BIOLOGICAL'`,
        [p.targetPersonId],
      )).rows;
      const known = [Gender.MALE, Gender.FEMALE] as string[];
      // A second birth parent is clear only when one is known to be of the other kind.
      if (parents.length > 1 || (parents.length === 1 &&
          (!known.includes(parents[0].gender) || !known.includes(changes.gender) || parents[0].gender === changes.gender))) {
        return false;
      }
    }

    if (p.type === 'ADD_SPOUSE') {
      const married = await client.query(
        "SELECT 1 FROM spouse_links WHERE (person_id = $1 OR spouse_id = $1) AND status = 'CURRENT' LIMIT 1",
        [p.targetPersonId],
      );
      if (married.rowCount) return false;
      const targetMinor = minorFromBirthFacts(
        target.unlinked_profile, target.birth_date_ad, bsYear(target.birth_date_bs, target.birth_year_bs));
      const newMinor = minorFromBirthFacts({}, changes.birthDateAd ?? null, bsYear(changes.birthDateBs, changes.birthYearBs));
      if (targetMinor === true || newMinor === true) return false;
    }

    // The same first name already close to them in the same role is probably the same person.
    const role = p.type === 'ADD_PARENT' ? 'PARENT' : p.type === 'ADD_CHILD' ? 'CHILD' : 'SPOUSE';
    const wanted = new Set([changes.primaryNameNepali, changes.primaryNameEnglish].map(nameKey).filter(Boolean));
    const close = (await client.query(
      `WITH edges AS (${confirmationEdgesSql})
       SELECT n.full_name FROM edges e JOIN person_names n ON n.person_id = e.b WHERE e.a = $1 AND e.rel = $2`,
      [p.targetPersonId, role],
    )).rows;
    if (close.some((row) => wanted.has(nameKey(row.full_name)))) return false;

    // The other parent's link is held to the same rules as the first one's.
    if (p.type === 'ADD_CHILD' && changes.secondParentPersonId && !(await this.allowedInTree(client, {
      ...p, targetPersonId: changes.secondParentPersonId, changes: { ...changes, secondParentPersonId: undefined },
    }))) return false;

    // Refused or objected to before: sending it again does not go round that.
    const earlier = (await client.query(
      `SELECT proposed_changes, target_person_id, requester_user_id FROM genealogy_change_requests
        WHERE id <> $1 AND request_type = $2
          ${selectedFamilySql() ? `AND EXISTS(SELECT 1 FROM persons earlier_target JOIN persons current_target ON current_target.family_id=earlier_target.family_id
            WHERE earlier_target.id=genealogy_change_requests.target_person_id AND current_target.id=$3)` : ''}
          AND (relative_state IN ('OBJECTED', 'ADMIN') OR status = 'REJECTED')
          AND (target_person_id = $3 OR requester_user_id = $4)`,
      [p.id, p.type, p.targetPersonId, p.requesterUserId],
    )).rows;
    return !earlier.some((row) =>
      [row.proposed_changes?.primaryNameNepali, row.proposed_changes?.primaryNameEnglish]
        .map(nameKey).some((key) => key && wanted.has(key)));
  }

  async similarPeople(client: PoolClient, p: Proposal): Promise<string[]> {
    const changes = p.changes;
    const names = ([['ne', changes.primaryNameNepali], ['en', changes.primaryNameEnglish]] as const)
      .filter(([, fullName]) => !!fullName)
      .map(([language, fullName], index) => ({ language, fullName: String(fullName), isPrimary: index === 0 }));
    const target = (await client.query('SELECT branch_id, family_id FROM persons WHERE id = $1', [p.targetPersonId])).rows[0];
    const found = await this.duplicates.evaluateProposedPerson(
      {
        names,
        gender: changes.gender || Gender.UNKNOWN,
        branchId: target?.branch_id,
        birthYearBs: bsYear(changes.birthDateBs, changes.birthYearBs) ?? undefined,
        birthDateAd: changes.birthDateAd,
      } as unknown as Parameters<DuplicateService['evaluateProposedPerson']>[0],
      undefined,
      client,
      { scope: 'system', crossBranch: true, familyId: target?.family_id },
    );
    return found
      .filter((candidate) => candidate.score >= 0.7)
      .map((candidate) => candidate.person.id)
      .filter((id) => id !== p.targetPersonId);
  }

  /** The single-addition visibility rule, for a person named by a family sending. */
  canSee(client: PoolClient, userId: string, personId: string): Promise<boolean> {
    return this.links.canSeePerson(client, userId, personId);
  }

  /** Each language's best name, as the tree and search choose it: a primary one first, else the oldest. */
  async names(client: Query, personId: string): Promise<{ ne?: string; en?: string }> {
    const rows = (await client.query(
      `SELECT DISTINCT ON (language) language, full_name FROM person_names
        WHERE person_id = $1 ORDER BY language, is_primary DESC, created_at, id`, [personId],
    )).rows;
    return Object.fromEntries(rows.map((row) => [row.language, row.full_name]));
  }
}

/** BS: a whole date or the year alone. AD: a whole date (an AD year cannot be kept without guessing). */
function ownBirthDate(body: unknown): { ad: string | null; bs: string | null; yearBs: number | null } {
  allowedFields(body, ['calendar', 'value']);
  const { calendar, value } = body as { calendar?: unknown; value?: unknown };
  const invalid = () => new BadRequestException({ errorCode: 'INVALID_BIRTH_DATE', message: 'Enter a real birth date.' });
  if (typeof value !== 'string') throw invalid();
  const today = todayInNepal();
  const thisBsYear = getCurrentBsDate()?.year ?? Number(today.slice(0, 4)) + 57;
  if (calendar === 'AD') {
    const day = new Date(`${value}T00:00:00.000Z`);
    if (!/^\d{4}-\d{2}-\d{2}$/.test(value) || !Number.isFinite(day.getTime()) || day.toISOString().slice(0, 10) !== value ||
        value > today || Number(today.slice(0, 4)) - Number(value.slice(0, 4)) > 120) throw invalid();
    return { ad: value, bs: null, yearBs: null };
  }
  const parts = /^(\d{4})(?:-(\d{2})-(\d{2}))?$/.exec(value);
  if (calendar !== 'BS' || !parts) throw invalid();
  const year = Number(parts[1]);
  if (year > thisBsYear || thisBsYear - year > 120) throw invalid();
  if (parts[2] === undefined) return { ad: null, bs: null, yearBs: year };
  const month = Number(parts[2]);
  const day = Number(parts[3]);
  const longest = BS_CALENDAR_YEARS[year]?.months[month - 1] ?? 32;
  if (month < 1 || month > 12 || day < 1 || day > longest) throw invalid();
  const converted = selfReportedAdBirthDate({ calendar: 'BS', value });
  if (converted && converted > today) throw invalid();
  return { ad: null, bs: value, yearBs: year };
}

export function toProposal(row: ChangeRequestRecord): Proposal {
  return {
    id: row.id,
    type: row.request_type as string,
    requesterUserId: row.requester_user_id,
    targetPersonId: row.target_person_id ?? null,
    changes: row.proposed_changes ?? {},
  };
}

function isOpen(row: ChangeRequestRecord): boolean {
  return row.status === 'PENDING' && row.relative_state === 'OPEN' && new Date(row.relative_expires_at ?? 0) > new Date();
}

/** Plain, and the same whatever the reason: it says nothing about who is in the family. */
/** The same answer for an unknown request and one the viewer may not decide. */
function unknownRequest(): NotFoundException {
  return new NotFoundException({ errorCode: 'CHANGE_REQUEST_NOT_FOUND', message: 'Change request not found' });
}
