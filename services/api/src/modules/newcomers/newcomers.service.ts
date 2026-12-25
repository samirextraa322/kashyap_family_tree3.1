import {
  BadRequestException, ConflictException, ForbiddenException, HttpException, HttpStatus, Injectable, Logger,
  NotFoundException, OnModuleDestroy, OnModuleInit,
} from '@nestjs/common';
import type { PoolClient } from 'pg';
import { Gender, Role } from '@kashyap/contracts';
import { highestRole, type AuthenticatedUser } from '../auth';
import { allowedFields, textField, uuid } from '../../common/validation/request-fields';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { GenealogyLinkRepository } from '../../database/repositories/genealogy-link.repository';
import { UserRepository } from '../../database/repositories/user.repository';
import { canReviewEvidenceContext } from '../../media/evidence-access.policy';
import { runsBackgroundJobs } from '../../platform/runtime/process-role';
import { DuplicateService, isMinorProtectedOnCreate, LinkService, minorFromBirthFacts, nptDayWindow } from '../genealogy';
import { applyAddition, finalizeApproval, type AdditionChanges, type ChangeRequestRecord } from '../change-requests';
import { assertAccountCanJoin, assertNoOpenClaim, assertPersonAvailable, identityTransaction, joinAccountToPerson, lockAccountAndPerson } from '../claims';
import { readPersonalProfile, selfReportedAdBirthDate } from '../profile';

/**
 * START-RIGHT: what a person who is not yet in the tree is waiting for, and the one thing they can ask when
 * they cannot find themself: "please add me". That is a change request of type ADD_ME, so an admin meets it
 * in the same queue as every other change. Only an admin who is not close family can carry it out.
 */

export const ASKS_PER_DAY = 5;
export const ADMIN_AFTER_DAYS = 3;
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
  /** The relative or record the request names; only one the newcomer already sees, and never after a refusal. */
  name?: Names;
  /** What was typed for ADD_ME, so it can be changed. */
  asked?: { relativePersonId?: string; fatherName?: string; motherName?: string };
}

type Asked = AdditionChanges & {
  fatherName?: string; motherName?: string; relativePersonId?: string; invitedPersonId?: string;
  linkRequestId?: string; invitationId?: string; relativeRelation?: string;
};

const iso = (value: Date | string) => new Date(value).toISOString();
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
    this.timer = setInterval(() => {
      void this.tellAdmins().catch(() => this.logger.warn('Waiting newcomers could not be passed to an admin'));
    }, TICK_MS);
    this.timer.unref();
  }

  onModuleDestroy(): void {
    if (this.timer) clearInterval(this.timer);
  }

  /** "Please add me", or a change to the one already waiting. Says nothing about who else is in the tree. */
  async ask(userId: string, body: unknown): Promise<{ id: string }> {
    allowedFields(body, ['relativePersonId', 'fatherName', 'motherName']);
    const input = body as { relativePersonId?: unknown; fatherName?: unknown; motherName?: unknown };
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
                (u.is_phone_verified OR EXISTS (SELECT 1 FROM account_email_identities e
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
        ...(relativePersonId ? { relativePersonId } : {}),
        ...(fatherName ? { fatherName } : {}),
        ...(motherName ? { motherName } : {}),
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

  /** Everything this account is waiting for, or was just told no about. Empty once in the tree. */
  async waiting(userId: string): Promise<{ items: WaitingToJoinItem[] }> {
    return this.db.transaction(async (tx) => {
      const user = (await tx.query('SELECT person_id FROM user_accounts WHERE id = $1', [userId])).rows[0];
      if (!user || user.person_id) return { items: [] };
      const items: WaitingToJoinItem[] = [];
      const recent = `NOW() - INTERVAL '${SHOW_CLOSED_DAYS} days'`;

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
            asked: { relativePersonId: asked.relativePersonId, fatherName: asked.fatherName, motherName: asked.motherName },
          } : {}),
        });
      }

      const links = (await tx.query<{ id: string; status: string; created_at: Date; expires_at: Date; escalated_at: Date | null; parent_person_id: string; parent_accepted_at: Date | null; visible: boolean }>(
        `SELECT lr.id, lr.status, lr.created_at, lr.expires_at, lr.escalated_at, lr.parent_person_id, lr.parent_accepted_at,
                (p.profile_visibility IN ('PUBLIC', 'VERIFIED_COMMUNITY') AND p.is_archived = FALSE AND p.privacy_redacted_at IS NULL) AS visible
           FROM link_requests lr JOIN persons p ON p.id = lr.parent_person_id
          WHERE lr.child_account_id = $1 AND (lr.status = ANY($2::text[]) OR (lr.status IN ('declined', 'expired') AND lr.updated_at > ${recent}))
          ORDER BY lr.created_at DESC LIMIT 3`, [userId, OPEN_LINK])).rows;
      for (const row of links) {
        const state = row.status === 'declined' ? 'REFUSED' : row.status === 'expired' ? 'EXPIRED' : 'WAITING';
        items.push({
          id: row.id, kind: 'LINK', state, since: iso(row.created_at), who: row.status === 'needs_review' ? 'ADMIN' : 'RELATIVE',
          ...(row.escalated_at && state === 'WAITING' ? { adminToo: true } : {}),
          ...(state !== 'REFUSED' && (row.visible || row.parent_accepted_at) ? { name: await this.names(tx, row.parent_person_id) } : {}),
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
           FROM relative_invitations
          WHERE opened_by = $1 AND (status = 'WAITING' OR (status = 'DECLINED' AND decided_at > ${recent}))
            AND opened_at > ${recent}
          ORDER BY opened_at DESC LIMIT 1`, [userId])).rows;
      for (const row of invites) {
        const state = row.status === 'DECLINED' ? 'REFUSED' : row.over ? 'EXPIRED' : 'WAITING';
        items.push({
          id: row.id, kind: 'INVITE', state, since: iso(row.opened_at), who: 'RELATIVE',
          ...(row.escalated_at && state === 'WAITING' ? { adminToo: true } : {}),
          // The inviter was shown when the link was opened.
          ...(state !== 'REFUSED' ? { name: await this.names(tx, row.inviter_person_id) } : {}),
        });
      }

      // What still waits comes first; an old refusal is only news while nothing newer is waiting.
      const live = items.filter((item) => item.state === 'WAITING' || item.state === 'MORE_NEEDED');
      return { items: live.length ? live : items.sort((a, b) => b.since.localeCompare(a.since)).slice(0, 1) };
    });
  }

  /**
   * A newcomer's request that a relative has not answered for three days also goes to an admin, once: the same
   * ADD_ME item. Items whose newcomer got in, or whose request was refused or taken back, are closed.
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
      const gcr = (await tx.query<ChangeRequestRecord>(
        "SELECT * FROM genealogy_change_requests WHERE id = $1 AND request_type = 'ADD_ME' FOR UPDATE", [id])).rows[0];
      if (!gcr) throw new NotFoundException('Request not found');
      if (gcr.requester_user_id === actor.id) throw new ForbiddenException('You cannot answer your own request');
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

      let personId = connectId;
      const user = (await tx.query('SELECT * FROM user_accounts WHERE id = $1 FOR UPDATE', [gcr.requester_user_id])).rows[0];
      if (!user?.is_active || user.is_suspended || user.deleted_at) throw new ConflictException('Their account is not active');
      assertAccountCanJoin(user);

      if (!personId) {
        const minor = minorFromBirthFacts(user.unlinked_profile,
          selfReportedAdBirthDate({ calendar: asked.birthDateBs ? 'BS' : 'AD', value: asked.birthDateBs ?? asked.birthDateAd }), null) !== false;
        if (minor && relation !== 'CHILD') throw new ConflictException('Someone who may be under 18 can only be added as a child');
        const changes: AdditionChanges = {
          primaryNameNepali: asked.primaryNameNepali, primaryNameEnglish: asked.primaryNameEnglish,
          birthDateBs: asked.birthDateBs, birthDateAd: asked.birthDateAd,
        };
        if (input.differentPerson !== true) await this.assertNobodyAlike(tx, changes);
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
      await joinAccountToPerson(tx, this.users, user.id, person, actor.id);
      // The record of the join, so a wrong one can be disputed and undone like any other.
      await tx.query(
        `INSERT INTO profile_claims (target_person_id, claimant_user_id, status, via, relationship_description, statement_of_truth, reviewed_by, reviewed_at)
         VALUES ($1, $2, 'APPROVED', 'verifier', 'Asked to be added', TRUE, $3, NOW())`, [person.id, user.id, actor.id]);
      await tx.query(
        `UPDATE link_requests SET status = 'withdrawn', decided_by = $2, decided_at = NOW(), updated_at = NOW()
          WHERE child_account_id = $1 AND status IN ('proposed', 'half_accepted', 'needs_review')`, [user.id, actor.id]);
      await tx.query(
        `UPDATE relative_invitations SET status = 'WITHDRAWN', decided_by = $2, decided_at = CURRENT_TIMESTAMP
          WHERE opened_by = $1 AND status = 'WAITING'`, [user.id, actor.id]);
      await finalizeApproval(tx, this.audit, {
        gcr, requestType: 'ADD_ME', reviewerId: actor.id, actorId: actor.id,
        actorRole: highestRole(actor.roles, Role.BRANCH_ADMIN), reviewNotes: null,
        transitionNote: 'Added to the family tree', action: 'CHANGE_REQUEST_APPROVED_AND_MERGED',
      });
      return { status: 'ADDED' as const, personId: person.id };
    });
  }

  private async assertNobodyAlike(tx: PoolClient, changes: AdditionChanges): Promise<void> {
    const found = await this.duplicates.evaluateProposedPerson({
      names: [
        ...(changes.primaryNameNepali ? [{ language: 'ne' as const, fullName: changes.primaryNameNepali, isPrimary: true }] : []),
        ...(changes.primaryNameEnglish ? [{ language: 'en' as const, fullName: changes.primaryNameEnglish, isPrimary: true }] : []),
      ],
      gender: Gender.UNKNOWN,
    } as Parameters<DuplicateService['evaluateProposedPerson']>[0], undefined, tx, { scope: 'system', crossBranch: true });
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
    return (await this.links.canSeePerson(tx, userId, personId)) ? this.names(tx, personId) : undefined;
  }

  private async names(tx: PoolClient, personId: string): Promise<Names> {
    const rows = (await tx.query<{ language: 'ne' | 'en'; full_name: string }>(
      `SELECT DISTINCT ON (language) language, full_name FROM person_names WHERE person_id = $1 AND language IN ('ne', 'en')
        ORDER BY language, is_primary DESC, created_at, id`, [personId])).rows;
    return Object.fromEntries(rows.map((row) => [row.language, row.full_name]));
  }
}
