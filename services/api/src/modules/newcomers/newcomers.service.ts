import { trackedInterval, stopInterval } from '../../platform/runtime/drain';
import { notFormerCodeFamilySql } from '../../database/repositories/family-code-waiting';
import {
  BadRequestException, ConflictException, ForbiddenException, HttpException, HttpStatus, Injectable, Logger,
  NotFoundException, OnModuleDestroy, OnModuleInit,
} from '@nestjs/common';
import type { PoolClient } from 'pg';
import { Gender, Role } from '@kashyap/contracts';
import { highestRole, type AuthenticatedUser } from '../auth';
import { allowedFields, textField, uuid } from '../../common/validation/request-fields';
import { DatabaseService } from '../../database/database.service';
import { branchHidden } from '../../database/repositories/branch-wall';
import { familyOfBranchSql, firstFamilySql } from '../../database/repositories/families';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { GenealogyLinkRepository } from '../../database/repositories/genealogy-link.repository';
import { UserRepository } from '../../database/repositories/user.repository';
import { requireCurrentSuperAdmin } from '../../common/authority/super-admin';
import { canReviewEvidenceContext } from '../../media/evidence-access.policy';
import { runsBackgroundJobs } from '../../platform/runtime/process-role';
import {
  closeRelationTo, DuplicateService, familyInviterPersonId, isMinorProtectedOnCreate, LinkService, minorFromBirthFacts, nptDayWindow,
} from '../genealogy';
import { ADDITION_FOR_ADMIN, CLAIM_FOR_ADMIN, tellAdditionReviewers, tellClaimReviewers } from '../../database/repositories/addition-reviewers';
import {
  INVITE_REMINDER, LINK_REMINDER, reminderState, reminderTarget, type ReminderKind,
} from '../../database/repositories/request-reminders';
import { applyAddition, finalizeApproval, type AdditionChanges, type ChangeRequestRecord } from '../change-requests';
import {
  assertAccountCanJoin, assertNoOpenClaim, assertPersonAvailable, identityTransaction, joinAccountToPerson, lockAccountAndPerson,
  undoApprovedJoin, type ApprovedJoin, type JoiningAccount, type JoiningPerson,
} from '../claims';
import { readPersonalProfile, selfReportedAdBirthDate } from '../profile';

/**
 * START-RIGHT: what a person who is not yet in the tree is waiting for, and the one thing they can ask when
 * they cannot find themself: "please add me". That is a change request of type ADD_ME, so an admin meets it
 * in the same queue as every other change. Only an admin who is not close family can carry it out.
 *
 * LAST-GAPS: two answers only the main admin can give. The rules are written out in docs/architecture/JOINING_RULES.md.
 *  - addFirst: the tree is empty, so there is no relative to choose. The newcomer becomes its first person.
 *  - moveJoin: the newcomer's record is joined to another account of theirs (a new phone number or e-mail).
 *    The old join is undone and the new one approved, together or not at all.
 */

export const ASKS_PER_DAY = 5;
export const ADMIN_AFTER_DAYS = 2;
/** Admins are not told about what already waited longer than this when the telling began. */
const TELL_LOOK_BACK_DAYS = 9;
const ADMIN_NOTICES_PER_DAY = 20;
/** A refusal or an ended request stays on the newcomer's page this long. */
const SHOW_CLOSED_DAYS = 30;
const TICK_MS = 10 * 60_000;
const OPEN_LINK = ['proposed', 'half_accepted', 'committing', 'needs_review'];
const OPEN_CLAIM = ['PENDING_TIER1', 'PENDING_TIER2', 'CORRECTION_REQUESTED', 'RESUBMITTED', 'ESCALATED'];

export interface Names { ne?: string; en?: string }

export interface WaitingToJoinItem {
  id: string;
  kind: 'ADD_ME' | 'LINK' | 'CLAIM' | 'INVITE';
  state: 'WAITING' | 'MORE_NEEDED' | 'REFUSED' | 'EXPIRED';
  since: string;
  /** Who can answer. */
  who: 'RELATIVE' | 'ADMIN';
  /** A relative's request that has waited so long an admin was told too. */
  adminToo?: boolean;
  /** Only while a relative can be reminded: how many are left, and from when the next may go. */
  remind?: { left: number; after?: string };
  /** The relative or record the request names; only one the newcomer already sees, and never after a refusal. */
  name?: Names;
  /** What was typed for ADD_ME, so it can be changed. */
  asked?: { relativePersonId?: string; fatherName?: string; motherName?: string; usedBefore?: boolean };
}

type Asked = AdditionChanges & {
  fatherName?: string; motherName?: string; relativePersonId?: string; invitedPersonId?: string;
  linkRequestId?: string; invitationId?: string; relativeRelation?: string; usedBefore?: boolean;
};

const iso = (value: Date | string) => new Date(value).toISOString();
const conflict = (errorCode: string, message: string, more: Record<string, unknown> = {}) => new ConflictException({ errorCode, message, ...more });
/** Starts the note on an undone join that went to the person's new account; `waiting` reads it for the old one. */
const MOVED_NOTE = 'Moved to a new account';
const alreadyWaiting = () => new ConflictException({
  errorCode: 'ALREADY_WAITING', message: 'You already have a request waiting. Take it back to ask another way.',
});

@Injectable()
export class NewcomersService implements OnModuleInit, OnModuleDestroy {
  private readonly logger = new Logger(NewcomersService.name);
  private timer?: NodeJS.Timeout;

  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditOutboxRepository,
    private readonly users: UserRepository,
    private readonly linkRepo: GenealogyLinkRepository,
    private readonly links: LinkService,
    private readonly duplicates: DuplicateService,
  ) {}

  onModuleInit(): void {
    if (process.env.NODE_ENV === 'test' || !runsBackgroundJobs()) return;
    this.timer = trackedInterval(() => {
      return this.tellAdmins().catch(() => this.logger.warn('Waiting newcomers could not be passed to an admin'));
    }, TICK_MS);
    this.timer.unref();
  }

  async onModuleDestroy(): Promise<void> {
    if (this.timer) await stopInterval(this.timer);
  }

  /** "Please add me", or a change to the one already waiting. Says nothing about who else is in the tree. */
  async ask(userId: string, body: unknown): Promise<{ id: string }> {
    allowedFields(body, ['relativePersonId', 'fatherName', 'motherName', 'usedBefore']);
    const input = body as { relativePersonId?: unknown; fatherName?: unknown; motherName?: unknown; usedBefore?: unknown };
    if (input.usedBefore !== undefined && typeof input.usedBefore !== 'boolean') throw new BadRequestException('Say whether you used the app before');
    const relativePersonId = input.relativePersonId === undefined ? undefined : uuid(input.relativePersonId, 'Relative');
    const parent = (value: unknown, label: string) =>
      value === undefined || value === '' ? undefined : textField(value, label, 100);
    const fatherName = parent(input.fatherName, 'Father name');
    const motherName = parent(input.motherName, 'Mother name');
    if (!relativePersonId && !fatherName && !motherName) {
      throw new BadRequestException({ errorCode: 'RELATIVE_NEEDED', message: 'Name one relative, or your father and mother' });
    }

    return this.db.transaction(async (tx) => {
      await tx.query("SELECT pg_advisory_xact_lock(hashtextextended('ask-to-be-added:' || $1, 0))", [userId]);
      const user = (await tx.query(
        `SELECT u.person_id, u.unlinked_profile,
                (u.is_phone_verified OR u.created_by_qr_at IS NOT NULL OR EXISTS (SELECT 1 FROM account_email_identities e
                  WHERE e.user_id = u.id AND e.verified_at IS NOT NULL)) AS verified
           FROM user_accounts u WHERE u.id = $1 AND u.is_active = TRUE AND u.is_suspended = FALSE AND u.deleted_at IS NULL
            FOR SHARE OF u`, [userId])).rows[0];
      if (!user?.verified) throw new ForbiddenException('A verified, active account is required');
      if (user.person_id) throw new ConflictException({ errorCode: 'ALREADY_IN_FAMILY', message: 'You already have a place in the family tree' });
      const profile = readPersonalProfile(user.unlinked_profile?.personalProfile);
      if (!profile) throw new ConflictException({ errorCode: 'PROFILE_NEEDED', message: 'Save your name and birth date first' });
      // One the newcomer cannot see is answered like one who does not exist.
      if (relativePersonId && !(await this.links.canSeePerson(tx, userId, relativePersonId))) {
        throw new NotFoundException({ errorCode: 'PERSON_NOT_FOUND', message: 'Target person not found' });
      }
      const open = (await tx.query<{ id: string; proposed_changes: Asked }>(
        `SELECT id, proposed_changes FROM genealogy_change_requests
          WHERE requester_user_id = $1 AND request_type = 'ADD_ME' AND status = 'PENDING' FOR UPDATE`, [userId])).rows[0];
      const changes: Asked = {
        ...(profile.nameLanguage === 'ne' ? { primaryNameNepali: profile.fullName.slice(0, 100) } : { primaryNameEnglish: profile.fullName.slice(0, 100) }),
        ...(profile.birthDate.calendar === 'BS' ? { birthDateBs: profile.birthDate.value } : { birthDateAd: profile.birthDate.value }),
        ...(profile.gender && profile.gender !== 'UNKNOWN' ? { gender: profile.gender } : {}),
        ...(relativePersonId ? { relativePersonId } : {}),
        ...(fatherName ? { fatherName } : {}),
        ...(motherName ? { motherName } : {}),
        ...(input.usedBefore ? { usedBefore: true } : {}),
      };
      if (open) {
        // What an escalation filled in from the relative's request stays with it.
        const { linkRequestId, invitationId, invitedPersonId } = open.proposed_changes;
        await tx.query(
          `UPDATE genealogy_change_requests SET proposed_changes = $2, version = version + 1, updated_at = NOW() WHERE id = $1`,
          [open.id, JSON.stringify({ ...changes, linkRequestId, invitationId, invitedPersonId })]);
        return { id: open.id };
      }
      const busy = await tx.query(
        `SELECT 1 FROM profile_claims WHERE claimant_user_id = $1 AND status = ANY($2::text[])
         UNION ALL SELECT 1 FROM link_requests WHERE child_account_id = $1 AND status = ANY($3::text[])
         UNION ALL SELECT 1 FROM relative_invitations WHERE opened_by = $1 AND status = 'WAITING' AND expires_at > CURRENT_TIMESTAMP
         LIMIT 1`, [userId, OPEN_CLAIM, OPEN_LINK]);
      if (busy.rowCount) throw alreadyWaiting();
      const { start } = nptDayWindow();
      const today = (await tx.query<{ n: number }>(
        `SELECT count(*)::int AS n FROM genealogy_change_requests
          WHERE requester_user_id = $1 AND request_type = 'ADD_ME' AND created_at >= $2`, [userId, start])).rows[0];
      if (today.n >= ASKS_PER_DAY) {
        throw new HttpException({ errorCode: 'ASK_LIMIT', message: 'Too many requests today. Try again tomorrow.' }, HttpStatus.TOO_MANY_REQUESTS);
      }
      return { id: await this.insertAsk(tx, userId, changes, 'Please add me to the family tree') };
    });
  }

  /**
   * "Remind them". At most once a day and three times for each request. A relative who must not be told is not,
   * and the answer is the same, so a block is never shown.
   */
  async remind(userId: string, body: unknown, now = new Date()): Promise<{ left: number; after?: string }> {
    allowedFields(body, ['kind', 'id']);
    const input = body as { kind?: unknown; id?: unknown };
    if (input.kind !== 'LINK' && input.kind !== 'INVITE') throw new BadRequestException('Say which request');
    const kind: ReminderKind = input.kind;
    const id = uuid(input.id, 'Request');

    return this.db.transaction(async (tx) => {
      await tx.query("SELECT pg_advisory_xact_lock(hashtextextended('remind:' || $1, 0))", [userId]);
      const target = await reminderTarget(tx, userId, kind, id);
      if (!target) throw new NotFoundException({ errorCode: 'NOTHING_TO_REMIND', message: 'This request is no longer waiting' });
      const state = await reminderState(tx, id, target.since, now);
      if (!state.left) throw conflict('REMIND_LIMIT', 'This request has been reminded three times');
      if (state.after) throw conflict('REMIND_TOO_SOON', 'You can remind them once a day', { after: state.after });
      let recipient = target.recipient;
      // The right to say yes to an invitation hangs on the family link still being there.
      if (recipient && target.personId) {
        const inviter = (await tx.query('SELECT person_id FROM user_accounts WHERE id = $1', [recipient])).rows[0]?.person_id;
        if (!inviter || !(await closeRelationTo(tx, inviter, target.personId))) recipient = null;
      }
      // Taking a request back and sending it again does not buy another reminder today.
      if (recipient && (await tx.query(
        `SELECT 1 FROM audit_outbox WHERE action = ANY($1::text[]) AND actor_id = $2 AND new_value->'recipientIds' ? $3
            AND created_at > $4::timestamptz - INTERVAL '1 day' LIMIT 1`,
        [[LINK_REMINDER, INVITE_REMINDER], userId, recipient, now.toISOString()])).rowCount) recipient = null;
      await this.audit.recordAuditIntent({
        action: kind === 'LINK' ? LINK_REMINDER : INVITE_REMINDER, entityType: kind === 'LINK' ? 'LINK_REQUEST' : 'RELATIVE_INVITATION',
        entityId: id, actorId: userId, actorRole: 'MEMBER', oldValue: null, newValue: { recipientIds: recipient ? [recipient] : [] },
      }, tx);
      return reminderState(tx, id, target.since, now);
    });
  }

  /** Everything this account is waiting for, or was just told no about. Empty once in the tree. */
  async waiting(userId: string): Promise<{ items: WaitingToJoinItem[]; movedAt?: string; seesFamily?: boolean; adminAfterDays?: number }> {
    return this.db.transaction(async (tx) => {
      const user = (await tx.query('SELECT person_id FROM user_accounts WHERE id = $1', [userId])).rows[0];
      if (!user || user.person_id) return { items: [] };
      const items: WaitingToJoinItem[] = [];
      const recent = `NOW() - INTERVAL '${SHOW_CLOSED_DAYS} days'`;
      // Their place went to another account. Whoever still holds this one is told, so a wrong move is noticed.
      const moved = (await tx.query<{ created_at: Date }>(
        `SELECT t.created_at FROM workflow_state_transitions t JOIN profile_claims c ON c.id = t.entity_id
          WHERE t.entity_type = 'PROFILE_CLAIM' AND t.to_state = 'SUPERSEDED' AND t.reason_notes LIKE $2 AND t.created_at > ${recent}
            AND c.claimant_user_id = $1 ORDER BY t.created_at DESC LIMIT 1`, [userId, `${MOVED_NOTE}%`])).rows[0];

      const asks = (await tx.query<{ id: string; status: string; created_at: Date; proposed_changes: Asked }>(
        `SELECT id, status, created_at, proposed_changes FROM genealogy_change_requests
          WHERE requester_user_id = $1 AND request_type = 'ADD_ME'
            AND (status = 'PENDING' OR (status = 'REJECTED' AND updated_at > ${recent}))
          ORDER BY created_at DESC LIMIT 3`, [userId])).rows;
      for (const row of asks) {
        const asked = row.proposed_changes;
        const waiting = row.status === 'PENDING';
        items.push({
          id: row.id, kind: 'ADD_ME', state: waiting ? 'WAITING' : 'REFUSED', since: iso(row.created_at), who: 'ADMIN',
          ...(waiting ? {
            ...(asked.relativePersonId ? { name: await this.seenName(tx, userId, asked.relativePersonId) } : {}),
            asked: { relativePersonId: asked.relativePersonId, fatherName: asked.fatherName, motherName: asked.motherName, usedBefore: asked.usedBefore },
          } : {}),
        });
      }

      const links = (await tx.query<{ id: string; status: string; created_at: Date; expires_at: Date; escalated_at: Date | null; parent_person_id: string; parent_accepted_at: Date | null; visible: boolean }>(
        `SELECT lr.id, lr.status, lr.created_at, lr.expires_at, lr.escalated_at, lr.parent_person_id, lr.parent_accepted_at,
                (p.profile_visibility IN ('PUBLIC', 'VERIFIED_COMMUNITY') AND p.is_archived = FALSE AND p.privacy_redacted_at IS NULL) AS visible
           FROM link_requests lr JOIN persons p ON p.id = lr.parent_person_id
          WHERE lr.child_account_id = $1 AND ${notFormerCodeFamilySql('$1::uuid', 'p.family_id')} AND (lr.status = ANY($2::text[]) OR (lr.status IN ('declined', 'expired') AND lr.updated_at > ${recent}))
          ORDER BY lr.created_at DESC LIMIT 3`, [userId, OPEN_LINK])).rows;
      const hidden = links.length ? new Set((await branchHidden(tx, userId)).persons) : null;
      for (const row of links) {
        const state = row.status === 'declined' ? 'REFUSED' : row.status === 'expired' ? 'EXPIRED' : 'WAITING';
        const remind = state === 'WAITING' ? await this.reminderFor(tx, userId, 'LINK', row.id) : undefined;
        items.push({
          id: row.id, kind: 'LINK', state, since: iso(row.created_at), who: row.status === 'needs_review' ? 'ADMIN' : 'RELATIVE',
          ...(row.escalated_at && state === 'WAITING' ? { adminToo: true } : {}),
          ...(remind ? { remind } : {}),
          ...(state !== 'REFUSED' && (row.visible || row.parent_accepted_at) && !hidden!.has(row.parent_person_id) ? { name: await this.names(tx, row.parent_person_id) } : {}),
        });
      }

      const claims = (await tx.query<{ id: string; status: string; created_at: Date; target_person_id: string }>(
        `SELECT id, status, created_at, target_person_id FROM profile_claims
          WHERE claimant_user_id = $1 AND (status = ANY($2::text[]) OR (status = 'REJECTED' AND updated_at > ${recent}))
          ORDER BY created_at DESC LIMIT 3`, [userId, OPEN_CLAIM])).rows;
      for (const row of claims) {
        const state = row.status === 'REJECTED' ? 'REFUSED' : row.status === 'CORRECTION_REQUESTED' ? 'MORE_NEEDED' : 'WAITING';
        items.push({
          id: row.id, kind: 'CLAIM', state, since: iso(row.created_at), who: 'ADMIN',
          ...(state !== 'REFUSED' ? { name: await this.seenName(tx, userId, row.target_person_id) } : {}),
        });
      }

      const invites = (await tx.query<{ id: string; status: string; opened_at: Date; escalated_at: Date | null; over: boolean; inviter_person_id: string }>(
        `SELECT id, status, opened_at, escalated_at, inviter_person_id, expires_at <= CURRENT_TIMESTAMP AS over
           FROM relative_invitations ri
          WHERE opened_by = $1 AND ${notFormerCodeFamilySql('$1::uuid', '(SELECT family_id FROM persons WHERE id = ri.target_person_id)')} AND (status = 'WAITING' OR (status = 'DECLINED' AND decided_at > ${recent}))
            AND opened_at > ${recent}
          ORDER BY opened_at DESC LIMIT 1`, [userId])).rows;
      const hiddenForInvites = invites.length ? (hidden ?? new Set((await branchHidden(tx, userId)).persons)) : null;
      for (const row of invites) {
        const state = row.status === 'DECLINED' ? 'REFUSED' : row.over ? 'EXPIRED' : 'WAITING';
        const remind = state === 'WAITING' ? await this.reminderFor(tx, userId, 'INVITE', row.id) : undefined;
        items.push({
          id: row.id, kind: 'INVITE', state, since: iso(row.opened_at), who: 'RELATIVE',
          ...(row.escalated_at && state === 'WAITING' ? { adminToo: true } : {}),
          ...(remind ? { remind } : {}),
          // The inviter was shown when the link was opened.
          ...(state !== 'REFUSED' && !hiddenForInvites!.has(row.inviter_person_id) ? { name: await this.names(tx, row.inviter_person_id) } : {}),
        });
      }

      // What still waits comes first; an old refusal is only news while nothing newer is waiting.
      const live = items.filter((item) => item.state === 'WAITING' || item.state === 'MORE_NEEDED');
      return {
        items: live.length ? live : items.sort((a, b) => b.since.localeCompare(a.since)).slice(0, 1),
        ...(moved ? { movedAt: iso(moved.created_at) } : {}),
        // Only about this account: whether a family code or invitation lets it look in a family at all.
        seesFamily: (await familyInviterPersonId(tx, userId)) !== null,
        adminAfterDays: ADMIN_AFTER_DAYS,
      };
    });
  }

  private async reminderFor(tx: PoolClient, userId: string, kind: ReminderKind, id: string) {
    const target = await reminderTarget(tx, userId, kind, id);
    return target ? reminderState(tx, id, target.since, new Date()) : undefined;
  }

  /** What has waited two days with nobody answering: the family admins who may decide it are told, once. */
  private async tellWaiting(tx: PoolClient, now: Date): Promise<void> {
    const due = new Date(now.getTime() - ADMIN_AFTER_DAYS * 86_400_000).toISOString();
    const oldest = new Date(now.getTime() - TELL_LOOK_BACK_DAYS * 86_400_000).toISOString();
    // One passed on from a relative's request has already waited its two days.
    const asks = (await tx.query<{ id: string }>(
      `SELECT r.id FROM genealogy_change_requests r
        WHERE r.request_type = 'ADD_ME' AND r.status = 'PENDING' AND r.created_at > $2
          AND (r.created_at <= $1 OR r.proposed_changes->>'linkRequestId' IS NOT NULL OR r.proposed_changes->>'invitationId' IS NOT NULL)
          AND NOT EXISTS (SELECT 1 FROM audit_outbox o WHERE o.action = $3 AND o.entity_id = r.id::text)
        ORDER BY r.created_at LIMIT 50 FOR UPDATE SKIP LOCKED`, [due, oldest, ADDITION_FOR_ADMIN])).rows;
    for (const { id } of asks) await tellAdditionReviewers(tx, this.audit, id, ADMIN_NOTICES_PER_DAY);
    const claims = (await tx.query<{ id: string }>(
      `SELECT c.id FROM profile_claims c JOIN user_accounts u ON u.id = c.claimant_user_id AND u.person_id IS NULL
        WHERE c.status IN ('PENDING_TIER1', 'PENDING_TIER2', 'RESUBMITTED', 'ESCALATED') AND c.created_at <= $1 AND c.created_at > $2
          AND NOT EXISTS (SELECT 1 FROM audit_outbox o WHERE o.action = $3 AND o.entity_id = c.id::text)
        ORDER BY c.created_at LIMIT 50 FOR UPDATE OF c SKIP LOCKED`, [due, oldest, CLAIM_FOR_ADMIN])).rows;
    for (const { id } of claims) await tellClaimReviewers(tx, this.audit, id, ADMIN_NOTICES_PER_DAY);
  }

  /**
   * A newcomer's request that a relative has not answered for two days also goes to an admin, once: the same
   * ADD_ME item. Then the admins who may decide anything waiting that long are told. Items whose newcomer got in, or whose request was refused or taken back, are closed.
   */
  async tellAdmins(now = new Date()): Promise<number> {
    await this.db.transaction((tx) => this.closeSettled(tx));
    return this.db.transaction(async (tx) => {
      const before = new Date(now.getTime() - ADMIN_AFTER_DAYS * 86_400_000).toISOString();
      const links = (await tx.query<{ id: string; child_account_id: string; parent_person_id: string; proposer_relation: string }>(
        `SELECT id, child_account_id, parent_person_id, proposer_relation FROM link_requests
          WHERE status IN ('proposed', 'half_accepted') AND child_account_id IS NOT NULL AND child_person_id IS NULL
            AND proposer_account_id = child_account_id AND escalated_at IS NULL AND created_at <= $1 AND expires_at > $2
          ORDER BY created_at LIMIT 50 FOR UPDATE SKIP LOCKED`, [before, now.toISOString()])).rows;
      let told = 0;
      for (const row of links) {
        await tx.query('UPDATE link_requests SET escalated_at = $2 WHERE id = $1', [row.id, now.toISOString()]);
        told += await this.escalate(tx, row.child_account_id,
          { relativePersonId: row.parent_person_id, linkRequestId: row.id, relativeRelation: row.proposer_relation });
      }
      const invites = (await tx.query<{ id: string; opened_by: string; inviter_person_id: string; target_person_id: string }>(
        `SELECT id, opened_by, inviter_person_id, target_person_id FROM relative_invitations
          WHERE status = 'WAITING' AND escalated_at IS NULL AND opened_at <= $1 AND expires_at > $2
          ORDER BY opened_at LIMIT 50 FOR UPDATE SKIP LOCKED`, [before, now.toISOString()])).rows;
      for (const row of invites) {
        await tx.query('UPDATE relative_invitations SET escalated_at = $2 WHERE id = $1', [row.id, now.toISOString()]);
        told += await this.escalate(tx, row.opened_by,
          { relativePersonId: row.inviter_person_id, invitationId: row.id, invitedPersonId: row.target_person_id });
      }
      await this.tellWaiting(tx, now);
      return told;
    });
  }

  private async escalate(tx: PoolClient, userId: string, source: Asked): Promise<number> {
    await tx.query("SELECT pg_advisory_xact_lock(hashtextextended('ask-to-be-added:' || $1, 0))", [userId]);
    const user = (await tx.query(
      `SELECT unlinked_profile FROM user_accounts WHERE id = $1 AND person_id IS NULL AND is_active = TRUE
          AND is_suspended = FALSE AND deleted_at IS NULL`, [userId])).rows[0];
    const profile = readPersonalProfile(user?.unlinked_profile?.personalProfile);
    if (!profile) return 0;
    const has = await tx.query(
      "SELECT 1 FROM genealogy_change_requests WHERE requester_user_id = $1 AND request_type = 'ADD_ME' AND status = 'PENDING'", [userId]);
    if (has.rowCount) return 0;
    await this.insertAsk(tx, userId, {
      ...(profile.nameLanguage === 'ne' ? { primaryNameNepali: profile.fullName.slice(0, 100) } : { primaryNameEnglish: profile.fullName.slice(0, 100) }),
      ...(profile.birthDate.calendar === 'BS' ? { birthDateBs: profile.birthDate.value } : { birthDateAd: profile.birthDate.value }),
      ...(profile.fatherName ? { fatherName: profile.fatherName.slice(0, 100) } : {}),
      ...(profile.motherName ? { motherName: profile.motherName.slice(0, 100) } : {}),
      ...source,
    }, `A relative has not answered for ${ADMIN_AFTER_DAYS} days`);
    return 1;
  }

  private async closeSettled(tx: PoolClient): Promise<void> {
    const done = (await tx.query<{ id: string; requester_user_id: string }>(
      `UPDATE genealogy_change_requests r SET status = 'WITHDRAWN', closed_because = 'NOT_POSSIBLE', version = version + 1, updated_at = NOW()
        WHERE r.request_type = 'ADD_ME' AND r.status = 'PENDING' AND (
          EXISTS (SELECT 1 FROM user_accounts u WHERE u.id = r.requester_user_id AND (u.person_id IS NOT NULL OR u.deleted_at IS NOT NULL))
          OR EXISTS (SELECT 1 FROM link_requests l WHERE l.id::text = r.proposed_changes->>'linkRequestId' AND l.status IN ('declined', 'withdrawn'))
          OR EXISTS (SELECT 1 FROM relative_invitations i WHERE i.id::text = r.proposed_changes->>'invitationId' AND i.status IN ('DECLINED', 'WITHDRAWN')))
        RETURNING id, requester_user_id`)).rows;
    for (const row of done) {
      await tx.query(
        `INSERT INTO workflow_state_transitions (entity_type, entity_id, from_state, to_state, actor_user_id, reason_notes)
         VALUES ('CHANGE_REQUEST', $1, 'PENDING', 'WITHDRAWN', $2, 'Settled another way')`, [row.id, row.requester_user_id]);
    }
  }

  private async insertAsk(tx: PoolClient, userId: string, changes: Asked, reason: string): Promise<string> {
    const id = (await tx.query<{ id: string }>(
      `INSERT INTO genealogy_change_requests (requester_user_id, request_type, status, base_version, version, proposed_changes, reason, resubmission_count)
       VALUES ($1, 'ADD_ME', 'PENDING', 0, 1, $2, $3, 0) RETURNING id`, [userId, JSON.stringify(changes), reason])).rows[0].id;
    await tx.query(
      `INSERT INTO workflow_state_transitions (entity_type, entity_id, from_state, to_state, actor_user_id, reason_notes)
       VALUES ('CHANGE_REQUEST', $1, 'SUBMITTED', 'PENDING', $2, $3)`, [id, userId, reason]);
    await this.audit.recordAuditIntent({
      action: 'CHANGE_REQUEST_SUBMITTED', entityType: 'CHANGE_REQUEST', entityId: id, actorId: userId, actorRole: 'MEMBER',
      oldValue: null, newValue: { requestId: id, targetPersonId: null, type: 'ADD_ME' },
    }, tx);
    return id;
  }

  /**
   * The admin's one button. Either joins the account to a record already in the tree, or writes the newcomer in
   * as the child, spouse or parent of the chosen relative and joins them to it. The admin must be allowed to
   * review that branch and not be close family, as for a family invitation.
   */
  async add(actor: AuthenticatedUser, requestId: string, body: unknown): Promise<{ status: 'ADDED'; personId: string }> {
    const id = uuid(requestId, 'Request');
    allowedFields(body, ['connectPersonId', 'relativePersonId', 'relation', 'differentPerson']);
    const input = body as { connectPersonId?: unknown; relativePersonId?: unknown; relation?: unknown; differentPerson?: unknown };
    const connectId = input.connectPersonId === undefined ? undefined : uuid(input.connectPersonId, 'Person');
    const relativeId = connectId ? undefined : uuid(input.relativePersonId, 'Relative');
    const relation = input.relation as 'CHILD' | 'SPOUSE' | 'PARENT' | undefined;
    if (!connectId && !['CHILD', 'SPOUSE', 'PARENT'].includes(relation as string)) {
      throw new BadRequestException('Say whether they are a child, spouse or parent');
    }

    return identityTransaction(this.db, async (tx) => {
      await tx.query("SELECT pg_advisory_xact_lock(hashtext('kashyap_lineage_graph'))");
      const gcr = await this.lockAsk(tx, id, actor.id);
      const asked = gcr.proposed_changes as Asked;
      const subjectId = (connectId ?? relativeId)!;
      const subject = (await tx.query('SELECT * FROM persons WHERE id = $1 AND is_archived = FALSE FOR UPDATE', [subjectId])).rows[0];
      if (!subject) throw new NotFoundException('Person not found');
      const reviewer = await this.reviewer(tx, actor.id);
      if (!(await canReviewEvidenceContext(tx, { kind: 'CLAIM', target_person_id: subjectId, requester_user_id: gcr.requester_user_id, branch_id: subject.branch_id }, reviewer))) {
        throw new ForbiddenException('An admin for this branch who is not close family must answer');
      }
      if (gcr.status === 'APPROVED') {
        const joined = (await tx.query('SELECT person_id FROM user_accounts WHERE id = $1', [gcr.requester_user_id])).rows[0];
        if (joined?.person_id) return { status: 'ADDED' as const, personId: joined.person_id };
      }
      if (gcr.status !== 'PENDING') throw new ConflictException('This request is already closed');
      if (connectId && subject.claimed_user_id) throw await this.recordHasAccount(tx, subject.claimed_user_id, reviewer.roles);

      let personId = connectId;
      const user = (await tx.query('SELECT * FROM user_accounts WHERE id = $1 FOR UPDATE', [gcr.requester_user_id])).rows[0];
      if (!user?.is_active || user.is_suspended || user.deleted_at) throw new ConflictException('Their account is not active');
      assertAccountCanJoin(user);

      if (!personId) {
        const minor = this.mayBeMinor(user, asked);
        if (minor && relation !== 'CHILD') throw new ConflictException('Someone who may be under 18 can only be added as a child');
        const changes: AdditionChanges = {
          primaryNameNepali: asked.primaryNameNepali, primaryNameEnglish: asked.primaryNameEnglish,
          birthDateBs: asked.birthDateBs, birthDateAd: asked.birthDateAd, gender: asked.gender,
        };
        if (input.differentPerson !== true) await this.assertNobodyAlike(tx, changes, subject.family_id, actor.id);
        if (!subject.branch_id) throw new ConflictException('That record has no branch yet');
        personId = (await applyAddition(tx, this.linkRepo, {
          requestType: `ADD_${relation}`, changes, targetPerson: subject, changeRequestId: id, actor: reviewer,
          notes: 'Added at their own request',
          origin: {
            createdVia: 'admin_direct', birthSource: 'self_reported', trust: 'verifier',
            minorProtected: minor || isMinorProtectedOnCreate({ birthDateAd: asked.birthDateAd, birthDateBs: asked.birthDateBs }),
          },
        }))!;
      }
      const { person } = await lockAccountAndPerson(tx, user.id, personId);
      assertPersonAvailable(person);
      await assertNoOpenClaim(tx, person.id, user.id);
      await this.joinAndClose(tx, actor, gcr, user.id, person, 'Asked to be added', 'Added to the family tree');
      return { status: 'ADDED' as const, personId: person.id };
    });
  }

  /** Whether the tree has nobody in it yet, so the main admin is offered the first-person step. */
  async treeIsEmpty(actor: AuthenticatedUser): Promise<{ empty: boolean }> {
    return this.db.transaction(async (tx) => {
      await requireCurrentSuperAdmin(tx, actor.id);
      return { empty: await this.nobodyInTree(tx) };
    });
  }

  /** The first person of an empty tree, written from what they typed themself and joined to their account. */
  async addFirst(actor: AuthenticatedUser, requestId: string, body: unknown): Promise<{ status: 'ADDED'; personId: string }> {
    const id = uuid(requestId, 'Request');
    allowedFields(body, ['branchId']);
    const branchId = uuid((body as { branchId?: unknown }).branchId, 'Branch');

    return identityTransaction(this.db, async (tx) => {
      // Everything that writes a person takes this lock, so two first persons cannot both find the tree empty.
      await tx.query("SELECT pg_advisory_xact_lock(hashtext('kashyap_lineage_graph'))");
      await requireCurrentSuperAdmin(tx, actor.id);
      const gcr = await this.lockAsk(tx, id, actor.id);
      const user = (await tx.query('SELECT * FROM user_accounts WHERE id = $1 FOR UPDATE', [gcr.requester_user_id])).rows[0];
      if (gcr.status === 'APPROVED' && user?.person_id) return { status: 'ADDED' as const, personId: user.person_id };
      if (gcr.status !== 'PENDING') throw new ConflictException('This request is already closed');
      if (!(await this.nobodyInTree(tx))) {
        throw conflict('TREE_NOT_EMPTY', 'The family tree already has people in it. Choose a relative instead.');
      }
      await this.assertUsableAccount(tx, user);
      const asked = gcr.proposed_changes as Asked;
      if (this.mayBeMinor(user, asked)) throw new ConflictException('Someone who may be under 18 cannot be the first person. Add a parent first.');
      if (!(await tx.query('SELECT 1 FROM branches WHERE id = $1 FOR SHARE', [branchId])).rowCount) throw new NotFoundException('Branch not found');

      const personId = (await tx.query<{ id: string }>(
        `INSERT INTO persons (gender, living_status, branch_id, birth_date_bs, birth_year_bs, birth_date_ad, created_via, birth_source, is_minor_protected, family_id)
         VALUES ($5, 'LIVING', $1, $2, $3, $4, 'admin_direct', 'self_reported', FALSE, ${familyOfBranchSql('$1')}) RETURNING id`,
        [branchId, asked.birthDateBs ?? null, asked.birthDateBs ? Number(asked.birthDateBs.slice(0, 4)) : null, asked.birthDateAd ?? null,
          asked.gender ?? Gender.UNKNOWN])).rows[0].id;
      for (const [language, full] of [['ne', asked.primaryNameNepali], ['en', asked.primaryNameEnglish]] as const) {
        if (!full) continue;
        const parts = full.trim().split(/\s+/);
        await tx.query(
          `INSERT INTO person_names (person_id, language, first_name, last_name, full_name, is_primary) VALUES ($1, $2, $3, $4, $5, TRUE)`,
          [personId, language, parts[0], parts.slice(1).join(' '), full]);
      }
      const { person } = await lockAccountAndPerson(tx, user.id, personId);
      assertPersonAvailable(person);
      await assertNoOpenClaim(tx, person.id, user.id);
      await this.joinAndClose(tx, actor, gcr, user.id, person, 'First person of the family tree', 'Added as the first person of the family tree');
      return { status: 'ADDED' as const, personId: person.id };
    });
  }

  /**
   * The newcomer already has a record, joined to an account they can no longer use or have left. Makes both sets
   * of checks, undoing a join and approving one, then does the two in one transaction.
   */
  async moveJoin(actor: AuthenticatedUser, requestId: string, body: unknown): Promise<{ status: 'MOVED'; personId: string }> {
    const id = uuid(requestId, 'Request');
    allowedFields(body, ['personId', 'reason']);
    const input = body as { personId?: unknown; reason?: unknown };
    const personId = uuid(input.personId, 'Person').toLowerCase();
    const reason = textField(input.reason, 'Reason', 1000);
    if (reason.length < 5) throw new BadRequestException('Write how you know it is the same person');

    return identityTransaction(this.db, async (tx) => {
      await tx.query("SELECT pg_advisory_xact_lock(hashtext('kashyap_lineage_graph'))");
      await requireCurrentSuperAdmin(tx, actor.id);
      const gcr = await this.lockAsk(tx, id, actor.id);
      const newId = gcr.requester_user_id;
      const seen = (await tx.query<{ claimed_user_id: string | null; joined: string | null }>(
        `SELECT claimed_user_id, (SELECT person_id FROM user_accounts WHERE id = $2) AS joined FROM persons WHERE id = $1`, [personId, newId])).rows[0];
      if (!seen) throw new NotFoundException('Person not found');
      if (gcr.status === 'APPROVED' && seen.claimed_user_id === newId && seen.joined === personId) return { status: 'MOVED' as const, personId };
      if (gcr.status !== 'PENDING') throw new ConflictException('This request is already closed');
      const oldId = seen.claimed_user_id;
      if (!oldId) throw conflict('RECORD_HAS_NO_ACCOUNT', 'No account uses this record. Press "This record is them" instead.');
      if (oldId === actor.id) throw new ForbiddenException('Another main admin must move your own place');

      // The order of a dispute decision: the claim first, then accounts and person, each in id order.
      let claim = (await tx.query<ApprovedJoin>(
        `SELECT * FROM profile_claims WHERE target_person_id = $1 AND claimant_user_id = $2 AND status = 'APPROVED'
          ORDER BY updated_at DESC, id DESC LIMIT 1 FOR UPDATE`, [personId, oldId])).rows[0];
      const locks = [[oldId, 'user_accounts'], [newId, 'user_accounts'], [personId, 'persons']].sort((a, b) => (a[0] < b[0] ? -1 : 1));
      const accounts = new Map<string, JoiningAccount>();
      let record: JoiningPerson | undefined;
      for (const [key, table] of locks) {
        if (table === 'persons') record = (await tx.query<JoiningPerson>('SELECT * FROM persons WHERE id = $1 FOR UPDATE', [key])).rows[0];
        else accounts.set(key, (await tx.query<JoiningAccount>('SELECT * FROM user_accounts WHERE id = $1 FOR UPDATE', [key])).rows[0]);
      }
      const old = accounts.get(oldId), user = accounts.get(newId);
      if (record?.claimed_user_id !== oldId || old?.person_id !== personId) throw conflict('JOIN_CHANGED', 'This record has just changed. Press Refresh and look again.');

      // Undoing: not the admin's own join or close family's, nor one they confirmed as a relative; no open dispute.
      const reviewer = await this.reviewer(tx, actor.id);
      const context = { kind: 'CLAIM' as const, target_person_id: personId, branch_id: record.branch_id };
      const invitedByActor = claim && (await tx.query(
        `SELECT 1 FROM relative_invitations WHERE claim_id = $1 AND inviter_user_id = $2
         UNION ALL SELECT 1 FROM qr_join_codes WHERE claim_id = $1 AND inviter_user_id = $2`, [claim.id, actor.id])).rowCount;
      if (invitedByActor || !(await canReviewEvidenceContext(tx, { ...context, requester_user_id: oldId }, reviewer))
        || !(await canReviewEvidenceContext(tx, { ...context, requester_user_id: newId }, reviewer))) {
        throw new ForbiddenException('Another main admin, who is not close family, must answer');
      }
      await assertNoOpenClaim(tx, personId, newId);
      if ((await tx.query("SELECT 1 FROM user_roles WHERE user_id = $1 AND role NOT IN ('VERIFIED_MEMBER', 'REGISTERED_USER', 'GUEST') LIMIT 1", [oldId])).rowCount) {
        throw conflict('OLD_ACCOUNT_HAS_ROLE', 'The old account helps to run the app. Take away its admin role under Members first.');
      }
      await this.assertUsableAccount(tx, user);

      // A join made before claims were kept for every route gets its line now, so the history shows both accounts.
      const since = claim?.created_at ?? old.created_at;
      claim ??= (await tx.query<ApprovedJoin>(
        `INSERT INTO profile_claims (target_person_id, claimant_user_id, status, via, relationship_description, statement_of_truth)
         VALUES ($1, $2, 'APPROVED', 'invitation', 'Joined earlier; written down when the place was moved', TRUE) RETURNING *`, [personId, oldId])).rows[0];
      await undoApprovedJoin(tx, claim, actor.id, `${MOVED_NOTE}: ${reason}`, { samePerson: true, since });
      // Nobody stands behind the old account any more, whoever gave it access.
      await tx.query("DELETE FROM user_roles WHERE user_id = $1 AND role = 'VERIFIED_MEMBER'", [oldId]);
      await this.audit.recordAuditIntent({
        action: 'JOIN_UNDONE_FOR_NEW_ACCOUNT', entityType: 'PROFILE_CLAIM', entityId: claim.id, actorId: actor.id, actorRole: Role.SUPER_ADMIN,
        oldValue: { status: 'APPROVED', accountId: oldId, personId }, newValue: { status: 'SUPERSEDED', newAccountId: newId, requestId: id, reason },
      }, tx);

      const free = (await tx.query('SELECT * FROM persons WHERE id = $1', [personId])).rows[0];
      assertPersonAvailable(free);
      await this.joinAndClose(tx, actor, gcr, newId, free, 'Same person, new account', `${MOVED_NOTE}: ${reason}`);
      return { status: 'MOVED' as const, personId };
    });
  }

  private async lockAsk(tx: PoolClient, id: string, actorId: string): Promise<ChangeRequestRecord> {
    const gcr = (await tx.query<ChangeRequestRecord>(
      "SELECT * FROM genealogy_change_requests WHERE id = $1 AND request_type = 'ADD_ME' FOR UPDATE", [id])).rows[0];
    if (!gcr) throw new NotFoundException('Request not found');
    if (gcr.requester_user_id === actorId) throw new ForbiddenException('You cannot answer your own request');
    return gcr;
  }

  private async nobodyInTree(tx: PoolClient): Promise<boolean> {
    // The tree of the Super Admin who asks: the first family's.
    return !(await tx.query(`SELECT 1 FROM persons WHERE is_archived = FALSE AND ${firstFamilySql('family_id')} LIMIT 1`)).rowCount;
  }

  private async assertUsableAccount(tx: PoolClient, user: JoiningAccount | undefined): Promise<void> {
    const verified = user?.is_phone_verified || user?.created_by_qr_at || (user && (await tx.query(
      'SELECT 1 FROM account_email_identities WHERE user_id = $1 AND verified_at IS NOT NULL', [user.id])).rowCount);
    if (!user?.is_active || user.is_suspended || user.deleted_at || !verified) throw new ConflictException('Their account is not active');
    assertAccountCanJoin(user);
  }

  private mayBeMinor(user: { unlinked_profile: unknown }, asked: Asked): boolean {
    return minorFromBirthFacts(user.unlinked_profile,
      selfReportedAdBirthDate({ calendar: asked.birthDateBs ? 'BS' : 'AD', value: asked.birthDateBs ?? asked.birthDateAd }), null) !== false;
  }

  /** Tells the admin what to do. Only the main admin, who can move the place, learns when the other account was used. */
  private async recordHasAccount(tx: PoolClient, accountId: string, roles: Role[]): Promise<ConflictException> {
    if (!roles.includes(Role.SUPER_ADMIN)) {
      return conflict('RECORD_HAS_ACCOUNT', 'Another account already uses this record. If it is the same person with a new number or e-mail, ask the main admin.');
    }
    const last = (await tx.query<{ at: Date | null }>('SELECT max(created_at) AS at FROM user_sessions WHERE user_id = $1', [accountId])).rows[0].at;
    return conflict('RECORD_HAS_ACCOUNT', 'Another account already uses this record.', { canMove: true, lastSignInAt: last ? iso(last) : null });
  }

  /** Joins the account, keeps the record of it, and closes what the newcomer was waiting for. Every check is made before. */
  private async joinAndClose(
    tx: PoolClient, actor: AuthenticatedUser, gcr: ChangeRequestRecord, userId: string,
    person: { id: string; branch_id: string | null }, description: string, transitionNote: string,
  ): Promise<void> {
    await joinAccountToPerson(tx, this.users, userId, person, actor.id);
    // The record of the join, so a wrong one can be disputed and undone like any other.
    await tx.query(
      `INSERT INTO profile_claims (target_person_id, claimant_user_id, status, via, relationship_description, statement_of_truth, reviewed_by, reviewed_at)
       VALUES ($1, $2, 'APPROVED', 'verifier', $4, TRUE, $3, NOW())`, [person.id, userId, actor.id, description]);
    await tx.query(
      `UPDATE link_requests SET status = 'withdrawn', decided_by = $2, decided_at = NOW(), updated_at = NOW()
        WHERE child_account_id = $1 AND status IN ('proposed', 'half_accepted', 'needs_review')`, [userId, actor.id]);
    await tx.query(
      `UPDATE relative_invitations SET status = 'WITHDRAWN', decided_by = $2, decided_at = CURRENT_TIMESTAMP
        WHERE opened_by = $1 AND status = 'WAITING'`, [userId, actor.id]);
    await finalizeApproval(tx, this.audit, {
      gcr, requestType: 'ADD_ME', reviewerId: actor.id, actorId: actor.id,
      actorRole: highestRole(actor.roles, Role.BRANCH_ADMIN), reviewNotes: null,
      transitionNote, action: 'CHANGE_REQUEST_APPROVED_AND_MERGED',
    });
  }

  private async assertNobodyAlike(tx: PoolClient, changes: AdditionChanges, familyId: string, askedBy: string): Promise<void> {
    const found = await this.duplicates.evaluateProposedPerson({
      names: [
        ...(changes.primaryNameNepali ? [{ language: 'ne' as const, fullName: changes.primaryNameNepali, isPrimary: true }] : []),
        ...(changes.primaryNameEnglish ? [{ language: 'en' as const, fullName: changes.primaryNameEnglish, isPrimary: true }] : []),
      ],
      gender: Gender.UNKNOWN,
    } as Parameters<DuplicateService['evaluateProposedPerson']>[0], undefined, tx, { scope: 'system', crossBranch: true, familyId, askedBy });
    if (found.some((candidate) => candidate.score >= 0.7)) {
      throw new ConflictException({
        errorCode: 'DUPLICATE_CANDIDATE_DETECTED',
        message: 'Someone with this name may already be in the tree. Connect them, or confirm this is a different person.',
      });
    }
  }

  private async reviewer(tx: PoolClient, id: string) {
    const roles = (await tx.query<{ role: Role; branch_id: string | null }>(
      'SELECT role, branch_id FROM user_roles WHERE user_id = $1 FOR SHARE', [id])).rows;
    return {
      id,
      roles: roles.map((r) => r.role),
      branchIds: roles.map((r) => r.branch_id).filter((b): b is string => !!b),
      roleAssignments: roles.map((r) => ({ role: r.role, branchId: r.branch_id })),
    };
  }

  private async seenName(tx: PoolClient, userId: string, personId: string): Promise<Names | undefined> {
    const allowed = (await tx.query<{ visible: boolean }>(
      `SELECT ${notFormerCodeFamilySql('$1::uuid', 'p.family_id')} AS visible FROM persons p WHERE p.id = $2`, [userId, personId],
    )).rows[0]?.visible;
    return allowed && (await this.links.canSeePerson(tx, userId, personId)) ? this.names(tx, personId) : undefined;
  }

  private async names(tx: PoolClient, personId: string): Promise<Names> {
    const rows = (await tx.query<{ language: 'ne' | 'en'; full_name: string }>(
      `SELECT DISTINCT ON (language) language, full_name FROM person_names WHERE person_id = $1 AND language IN ('ne', 'en')
        ORDER BY language, is_primary DESC, created_at, id`, [personId])).rows;
    return Object.fromEntries(rows.map((row) => [row.language, row.full_name]));
  }
}
