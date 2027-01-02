import { saveJoinProfile, applyRequestJoinProfile } from '../../database/repositories/join-profile';
import { familySqlScopeEnabled, requestPlace, setRequestPlace } from '../../common/family/request-place';
import { inFamilySql } from '../../database/repositories/families';
import { BadRequestException, ConflictException, ForbiddenException, HttpException, HttpStatus, Inject, Injectable, NotFoundException, Optional } from '@nestjs/common';
import { createHash, randomBytes } from 'crypto';
import type { PoolClient } from 'pg';
import {
  AdminLaterThroughDto, AdminRelativeInvitationDto, AdminRelativeInvitationPageDto, AnalyticsEventName, CloseRelation, InvitableRelativeDto, PersonNamesDto,
  RelativeInvitationIssuedDto, RelativeInvitationPreviewDto, RelativeInvitationProgressDto, RelativeInvitationReplyDto,
  RelativeInvitationsDto, RelativeInvitationState, Role,
} from '@kashyap/contracts';
import { isProtectedOrUnder } from '../../common/privacy/known-minor';
import { allowedFields, textField, uuid } from '../../common/validation/request-fields';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { laterThrough } from '../../database/repositories/later-joins';
import type { ClaimRecord } from '../../database/repositories/claim.repository';
import { GenealogyLinkRepository } from '../../database/repositories/genealogy-link.repository';
import { UserRepository } from '../../database/repositories/user.repository';
import { canReviewEvidenceContext } from '../../media/evidence-access.policy';
import { APP_CONFIG, AppConfig } from '../../platform/config/app-config';
import { joinLink } from '../../platform/config/relative-invites';
import { AnalyticsService, daysSince } from '../analytics';
import { AuthenticatedUser, hiddenIds, member } from '../auth';
import { closeRelationTo, closeRelatives, linkedAdultPersonId, LinkService, nptDayWindow, PersonPhotoService, tellCloseFamily } from '../genealogy';
import { MinorPolicyService } from '../profile';
import { ClaimsService } from './claims.service';
import {
  assertAccountCanJoin, assertNoOpenClaim, assertPersonAvailable, hasPersonalProfile, identityTransaction, JoiningPerson,
  joinAccountToPerson, lockAccountAndPerson, profileStartedAt,
} from './person-join';
import { maskedContact, RELATIVE_INVITE_DAYS, RELATIVE_INVITE_MAX_OPEN, RELATIVE_INVITE_MAX_PER_DAY, TOKEN_PATTERN } from './relative-invitations.policy';

interface InvitationRow {
  id: string;
  target_person_id: string;
  inviter_user_id: string;
  inviter_person_id: string;
  relation: CloseRelation;
  status: Exclude<RelativeInvitationState, 'EXPIRED'>;
  created_at: Date;
  expires_at: Date;
  opened_by: string | null;
  opened_at: Date | null;
  decided_at: Date | null;
  claim_id: string | null;
}

const hash = (token: string) => createHash('sha256').update(token).digest('hex');
const iso = (value: Date | string) => new Date(value).toISOString();
const expired = (row: { expires_at: Date }) => new Date(row.expires_at).getTime() <= Date.now();

/** One answer for a link that is unknown, used, expired, cancelled or no longer allowed. It says nothing about which. */
const unavailable = () => new NotFoundException({ errorCode: 'RELATIVE_INVITE_UNAVAILABLE', message: 'This invitation does not work any more. Ask your relative to send a new one.' });
/** The same answer for a person who does not exist, is hidden, or is not a close relative. */
const notYourRelative = () => new NotFoundException({ errorCode: 'RELATIVE_INVITE_NOT_ALLOWED', message: 'You cannot invite this person' });
const conflict = (errorCode: string, message: string) => new ConflictException({ errorCode, message });

const nameSql = (person: string, language: 'ne' | 'en') =>
  `(SELECT n.full_name FROM person_names n WHERE n.person_id = ${person} AND n.language = '${language}' ORDER BY n.is_primary DESC, n.id LIMIT 1)`;
const ACCOUNT_NAME = `COALESCE(NULLIF(BTRIM(a.unlinked_profile->'personalProfile'->>'fullName'), ''), '')`;
const ACCOUNT_EMAIL = `(SELECT e.email FROM account_email_identities e WHERE e.user_id = a.id AND e.verified_at IS NOT NULL LIMIT 1)`;

export class RelativeInviteDailyLimit extends HttpException {
  constructor(readonly retryAfterSeconds: number) {
    super({ statusCode: HttpStatus.TOO_MANY_REQUESTS, errorCode: 'RELATIVE_INVITE_DAILY_LIMIT', message: 'Too many invitations today. Try again tomorrow.' },
      HttpStatus.TOO_MANY_REQUESTS);
  }
}

/**
 * INVITE-LINK: a member invites one close relative who is in the tree but has not joined. Links get
 * forwarded, so opening one only asks: the inviter must say "yes, that is them" before anything opens.
 */
@Injectable()
export class RelativeInvitationsService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditOutboxRepository,
    private readonly users: UserRepository,
    private readonly graph: GenealogyLinkRepository,
    private readonly links: LinkService,
    private readonly photos: PersonPhotoService,
    private readonly minorPolicy: MinorPolicyService,
    private readonly claims: ClaimsService,
    @Inject(APP_CONFIG) private readonly config: AppConfig,
    @Optional() private readonly analytics?: AnalyticsService,
  ) {}

  /** The caller's close relatives who can be invited, and the answers waiting for the caller. */
  async mine(actor: AuthenticatedUser): Promise<RelativeInvitationsDto> {
    if (!actor.roles.some((role) => role !== Role.REGISTERED_USER && role !== Role.GUEST)) return { relatives: [], replies: [] };
    return this.db.transaction(async (tx) => {
      const inviterPersonId = await this.inviterPerson(tx, actor.id).catch((error: unknown) => {
        if (error instanceof ForbiddenException) return null; // Not linked, or not an adult: nobody to invite.
        throw error;
      });
      if (!inviterPersonId) return { relatives: [], replies: [] };
      const near = await closeRelatives(tx, inviterPersonId);
      const seen = await this.links.visiblePeople(tx, actor.id, near.map((relative) => relative.personId));
      const invitable = near.filter((relative) => seen.has(relative.personId));
      const people = await this.people(tx, invitable.map((relative) => relative.personId));
      const open = new Map((await tx.query<InvitationRow>(
        `SELECT * FROM relative_invitations WHERE inviter_user_id = $1 AND status IN ('OPEN', 'WAITING') AND expires_at > CURRENT_TIMESTAMP`, [actor.id])).rows
        .map((row) => [row.target_person_id, row] as const));
      const relatives: InvitableRelativeDto[] = [];
      for (const relative of invitable) {
        const person = people.get(relative.personId);
        if (!person || person.open_claim || !this.mayBeInvited(person)) continue;
        const row = open.get(relative.personId);
        relatives.push({
          personId: relative.personId, relation: relative.relation, nameNe: person.name_ne, nameEn: person.name_en,
          ...(row ? { invitation: { id: row.id, status: row.status as 'OPEN' | 'WAITING', createdAt: iso(row.created_at), expiresAt: iso(row.expires_at) } } : {}),
        });
      }
      const waitingFor = relatives.filter((relative) => relative.invitation?.status === 'WAITING');
      return { relatives, replies: await this.replies(tx, waitingFor) };
    });
  }

  private async replies(tx: PoolClient, waiting: InvitableRelativeDto[]): Promise<RelativeInvitationReplyDto[]> {
    if (!waiting.length) return [];
    const rows = (await tx.query<{ id: string; opened_at: Date; expires_at: Date; name: string; email: string | null; phone: string | null }>(
      `SELECT r.id, r.opened_at, r.expires_at, ${ACCOUNT_NAME} AS name, ${ACCOUNT_EMAIL} AS email,
              CASE WHEN a.is_phone_verified THEN a.phone_number END AS phone
         FROM relative_invitations r JOIN user_accounts a ON a.id = r.opened_by
        WHERE r.id = ANY($1::uuid[]) AND a.is_active AND NOT a.is_suspended AND a.deleted_at IS NULL AND a.person_id IS NULL
        ORDER BY r.opened_at, r.id`, [waiting.map((relative) => relative.invitation!.id)])).rows;
    return rows.map((row) => {
      const relative = waiting.find((candidate) => candidate.invitation!.id === row.id)!;
      return { id: row.id, personId: relative.personId, nameNe: relative.nameNe, nameEn: relative.nameEn,
        account: { name: row.name || null, contact: maskedContact(row.email, row.phone) }, openedAt: iso(row.opened_at), expiresAt: iso(row.expires_at) };
    });
  }

  async issue(actor: AuthenticatedUser, body: unknown): Promise<RelativeInvitationIssuedDto> {
    member(actor);
    allowedFields(body, ['personId']);
    const personId = uuid((body as { personId?: unknown }).personId, 'Person').toLowerCase();
    const token = randomBytes(32).toString('base64url');
    const issued = await identityTransaction(this.db, async (tx) => {
      await tx.query("SELECT pg_advisory_xact_lock(hashtextextended('relative-invitation:' || $1, 0))", [actor.id]);
      const { inviterPersonId, relation } = await this.assertMayInvite(tx, actor.id, personId);
      const person = (await tx.query<JoiningPerson>('SELECT *,birth_date_ad::text AS birth_date_ad_text FROM persons WHERE id = $1 FOR UPDATE', [personId])).rows[0];
      if (!person) throw notYourRelative();
      if (person.is_claimed || person.claimed_user_id) throw conflict('RELATIVE_INVITE_ALREADY_JOINED', 'This person has already joined');
      if (!this.mayBeInvited(person) || (await this.hasOpenClaim(tx, personId))) {
        throw conflict('RELATIVE_INVITE_NOT_POSSIBLE', 'This person cannot be invited now. Ask an administrator.');
      }

      const { start, nextStart } = nptDayWindow();
      const counts = (await tx.query<{ open: number; today: number }>(
        `SELECT count(*) FILTER (WHERE status IN ('OPEN', 'WAITING') AND expires_at > CURRENT_TIMESTAMP AND target_person_id <> $2)::int AS open,
                count(*) FILTER (WHERE created_at >= $3)::int AS today
           FROM relative_invitations WHERE inviter_user_id = $1`, [actor.id, personId, start])).rows[0];
      if (counts.open >= RELATIVE_INVITE_MAX_OPEN) throw conflict('RELATIVE_INVITE_LIMIT', 'Cancel an old invitation before sending a new one');
      if (counts.today >= RELATIVE_INVITE_MAX_PER_DAY) throw new RelativeInviteDailyLimit(Math.max(1, Math.ceil((nextStart.getTime() - Date.now()) / 1000)));

      await tx.query(`UPDATE relative_invitations SET status = 'REPLACED', decided_at = CURRENT_TIMESTAMP, decided_by = $1
        WHERE inviter_user_id = $1 AND target_person_id = $2 AND status IN ('OPEN', 'WAITING')`, [actor.id, personId]);
      const row = (await tx.query<InvitationRow>(
        `INSERT INTO relative_invitations (target_person_id, inviter_user_id, inviter_person_id, relation, token_hash, expires_at)
         VALUES ($1, $2, $3, $4, $5, CURRENT_TIMESTAMP + make_interval(days => $6)) RETURNING *`,
        [personId, actor.id, inviterPersonId, relation, hash(token), RELATIVE_INVITE_DAYS])).rows[0];
      await this.audit.recordAuditIntent({ action: 'RELATIVE_INVITE_ISSUED', entityType: 'RELATIVE_INVITATION', entityId: row.id, actorId: actor.id,
        newValue: { personId, relation, expiresAt: iso(row.expires_at) } }, tx);
      return { id: row.id, personId, createdAt: iso(row.created_at), expiresAt: iso(row.expires_at), ...(await this.names(tx, personId)) };
    });
    this.analytics?.record(AnalyticsEventName.LINK_PATH_STARTED, actor.id, { path: 'invitation' });
    return { ...issued, link: joinLink(token) };
  }

  async cancel(actor: AuthenticatedUser, invitationId: string): Promise<{ id: string; cancelled: true }> {
    const id = uuid(invitationId, 'invitation');
    return identityTransaction(this.db, async (tx) => {
      const row = await this.lockOwn(tx, id, actor.id);
      if (row.status === 'OPEN' || row.status === 'WAITING') {
        await tx.query("UPDATE relative_invitations SET status = 'CANCELLED', decided_by = $2, decided_at = CURRENT_TIMESTAMP WHERE id = $1", [id, actor.id]);
        await this.audit.recordAuditIntent({ action: 'RELATIVE_INVITE_CANCELLED', entityType: 'RELATIVE_INVITATION', entityId: id, actorId: actor.id }, tx);
      } else if (row.status !== 'CANCELLED') {
        throw conflict('RELATIVE_INVITE_CLOSED', 'This invitation is already finished');
      }
      return { id, cancelled: true as const };
    });
  }

  /** What the newcomer sees: the inviter and the name on the place. Nothing else of the tree. */
  async open(actor: AuthenticatedUser, body: unknown): Promise<RelativeInvitationPreviewDto> {
    const token = this.token(body, ['token']);
    const row = await this.db.transaction(async (tx) => {
      await this.assertNotJoined(tx, actor.id);
      const invitation = await this.usable(tx, token);
      if (familySqlScopeEnabled()) await this.assertTargetNotJoined(tx,actor.id,invitation.target_person_id);
      return invitation;
    });
    const [person, inviter, photo] = await Promise.all([
      this.names(this.db, row.target_person_id), this.names(this.db, row.inviter_person_id), this.photos.inviterPhoto(row.inviter_person_id, actor.id)]);
    return { person, inviter: { ...inviter, photo: photo ? photo.toString('base64') : null } };
  }

  /** "Yes, this is me" uses the link up and asks the inviter. "This is not me" leaves it for the right person. */
  async answer(actor: AuthenticatedUser, body: unknown): Promise<RelativeInvitationProgressDto> {
    const token = this.token(body, ['token', 'isMe', ...(familySqlScopeEnabled() ? ['joinProfile'] : [])]);
    const isMe = (body as { isMe?: unknown }).isMe;
    if (typeof isMe !== 'boolean') throw new BadRequestException('Choose yes or no');
    if (!isMe) return { status: 'CLOSED' };
    return identityTransaction(this.db, async (tx) => {
      await this.assertNotJoined(tx, actor.id);
      // Invitation first, then account: the order the inviter's yes takes them in.
      const found = (await tx.query<InvitationRow>('SELECT * FROM relative_invitations WHERE token_hash = $1 FOR UPDATE', [hash(token)])).rows[0];
      const account = await this.assertNotJoined(tx, actor.id, true);
      // A second tap by the same person is the same answer.
      if (found?.status === 'WAITING' && found.opened_by === actor.id && !expired(found)) return this.progress(tx, found);
      const row = await this.usable(tx, token);
      if (familySqlScopeEnabled()) await this.assertTargetNotJoined(tx,actor.id,row.target_person_id);
      if (!hasPersonalProfile(account.unlinked_profile)) throw conflict('PROFILE_NEEDED', 'Finish your own details first');
      if (!account.verified) throw new ForbiddenException('Verify your email or phone first');
      if (row.inviter_user_id === actor.id) throw unavailable();
      await tx.query(`UPDATE relative_invitations SET status = 'WITHDRAWN', decided_by = $1, decided_at = CURRENT_TIMESTAMP WHERE opened_by = $1 AND status = 'WAITING'${familySqlScopeEnabled() ? ' AND target_person_id IN (SELECT id FROM persons WHERE family_id=(SELECT family_id FROM persons WHERE id=$2::uuid))' : ''}`, [actor.id, ...(familySqlScopeEnabled() ? [row.target_person_id] : [])]);
      const waiting = (await tx.query<InvitationRow>(
        `UPDATE relative_invitations SET status = 'WAITING', opened_by = $2, opened_at = CURRENT_TIMESTAMP,
                expires_at = CURRENT_TIMESTAMP + make_interval(days => $3) WHERE id = $1 RETURNING *`,
        [row.id, actor.id, RELATIVE_INVITE_DAYS])).rows[0];
      await saveJoinProfile(tx, 'relative_invitations', row.id, actor.id, (body as { joinProfile?: unknown }).joinProfile);
      await this.audit.recordAuditIntent({ action: 'RELATIVE_INVITE_TO_CONFIRM', entityType: 'RELATIVE_INVITATION', entityId: row.id, actorId: actor.id,
        newValue: { personId: row.target_person_id } }, tx);
      return this.progress(tx, waiting);
    });
  }

  /** Where the caller's own latest "yes, this is me" stands; null when there is nothing to tell. */
  async progressOf(actor: AuthenticatedUser): Promise<RelativeInvitationProgressDto | null> {
    const row = (await this.db.query<InvitationRow>(
      `SELECT * FROM relative_invitations WHERE opened_by = $1 AND opened_at > CURRENT_TIMESTAMP - INTERVAL '30 days'
        ORDER BY opened_at DESC, id LIMIT 1`, [actor.id])).rows[0];
    return row && row.status !== 'WITHDRAWN' ? this.progress(this.db, row) : null;
  }

  /** The newcomer tapped the wrong button, or does not want to wait. */
  async withdraw(actor: AuthenticatedUser, body?: unknown): Promise<{ withdrawn: true }> {
    let family = requestPlace()?.familyId;
    if (familySqlScopeEnabled()) {
      allowedFields(body ?? {}, ['familyId']);
      const requested = (body as { familyId?: unknown } | undefined)?.familyId;
      if (requested !== undefined) family = uuid(requested, 'familyId');
      if (!family) throw new BadRequestException({ errorCode: 'FAMILY_NOT_CHOSEN', message: 'Choose the family of the invitation.' });
    }
    await identityTransaction(this.db, async (tx) => {
      const rows = (await tx.query<{ id: string }>(`UPDATE relative_invitations SET status = 'WITHDRAWN', decided_by = $1, decided_at = CURRENT_TIMESTAMP
        WHERE opened_by = $1 AND status = 'WAITING'${familySqlScopeEnabled() ? ' AND target_person_id IN (SELECT id FROM persons WHERE family_id=$2::uuid)' : ''} RETURNING id`, [actor.id, ...(familySqlScopeEnabled() ? [family ?? null] : [])])).rows;
      for (const row of rows) {
        await this.audit.recordAuditIntent({ action: 'RELATIVE_INVITE_WITHDRAWN', entityType: 'RELATIVE_INVITATION', entityId: row.id, actorId: actor.id }, tx);
      }
    });
    return { withdrawn: true };
  }

  /** The inviter's answer to "is this them?". Only a yes joins, and every rule is checked again here. */
  async confirm(actor: AuthenticatedUser, invitationId: string, body: unknown): Promise<{ status: 'JOINED' | 'DECLINED' }> {
    const id = uuid(invitationId, 'invitation');
    allowedFields(body, ['isThem']);
    const isThem = (body as { isThem?: unknown }).isThem;
    if (typeof isThem !== 'boolean') throw new BadRequestException('Choose yes or no');
    const outcome = await identityTransaction(this.db, async (tx) => {
      // The tree before any row, as every change of the tree takes them. It also keeps the right to invite
      // from being lost between the check and the join.
      if (isThem) await this.graph.acquireGraphMutationLock(tx);
      const row = await this.lockOwn(tx, id, actor.id);
      if (row.status === (isThem ? 'JOINED' : 'DECLINED')) return { status: row.status as 'JOINED' | 'DECLINED', joined: null };
      if (row.status !== 'WAITING' || expired(row) || !row.opened_by) throw conflict('RELATIVE_INVITE_CLOSED', 'This invitation is already finished');
      if (!isThem) {
        await tx.query("UPDATE relative_invitations SET status = 'DECLINED', decided_by = $2, decided_at = CURRENT_TIMESTAMP WHERE id = $1", [id, actor.id]);
        await this.audit.recordAuditIntent({ action: 'RELATIVE_INVITE_DECLINED', entityType: 'RELATIVE_INVITATION', entityId: id, actorId: actor.id }, tx);
        return { status: 'DECLINED' as const, joined: null };
      }

      const { user, person } = await lockAccountAndPerson(tx, row.opened_by, row.target_person_id);
      const { inviterPersonId } = await this.assertMayInvite(tx, actor.id, row.target_person_id);
      if (inviterPersonId !== row.inviter_person_id) throw notYourRelative();
      if (!user?.is_active || user.is_suspended || user.deleted_at || !(await this.verified(tx, user.id))) {
        throw conflict('RELATIVE_INVITE_ACCOUNT_UNAVAILABLE', 'This account cannot join now');
      }
      assertPersonAvailable(person);
      if (!this.mayBeInvited(person)) throw conflict('RELATIVE_INVITE_NOT_POSSIBLE', 'This person cannot be invited now. Ask an administrator.');
      assertAccountCanJoin(user);
      await assertNoOpenClaim(tx, person.id, user.id);
      const claimId = await this.joinInvited(tx, user.id, person, actor.id, 'Invited and confirmed by a close relative');
      await applyRequestJoinProfile(tx, 'relative_invitations', id, person.id);
      await tx.query("UPDATE relative_invitations SET status = 'JOINED', decided_by = $2, decided_at = CURRENT_TIMESTAMP, claim_id = $3 WHERE id = $1", [id, actor.id, claimId]);
      await this.audit.recordAuditIntent({ action: 'RELATIVE_INVITE_CONFIRMED', entityType: 'RELATIVE_INVITATION', entityId: id, actorId: actor.id,
        newValue: { personId: person.id, accountId: user.id, claimId, role: Role.VERIFIED_MEMBER, branchId: person.branch_id } }, tx);
      const joined = await this.audit.recordAuditIntent({ action: 'RELATIVE_JOINED', entityType: 'RELATIVE_INVITATION', entityId: id, actorId: actor.id,
        newValue: { personId: person.id } }, tx);
      await tellCloseFamily(tx, joined.id, person.id, [actor.id, user.id]);
      return { status: 'JOINED' as const, joined: { accountId: user.id, days: daysSince(await profileStartedAt(tx, user)) } };
    });
    if (outcome.joined) {
      this.analytics?.record(AnalyticsEventName.LINK_COMPLETED, outcome.joined.accountId, { path: 'invitation', days_since_profile: outcome.joined.days });
    }
    return { status: outcome.status };
  }

  /**
   * The join a close relative's invitation makes, by link or by QR code. The caller holds both rows and has
   * made every check. An approved claim, so the existing report and dispute path can question and undo it.
   */
  async joinInvited(tx: PoolClient, accountId: string, person: JoiningPerson, inviterId: string, how: string): Promise<string> {
    await joinAccountToPerson(tx, this.users, accountId, person, inviterId);
    return (await tx.query<{ id: string }>(
      `INSERT INTO profile_claims (target_person_id, claimant_user_id, status, via, relationship_description, statement_of_truth, reviewed_at)
       VALUES ($1, $2, 'APPROVED', 'invitation', $3, TRUE, CURRENT_TIMESTAMP) RETURNING id`,
      [person.id, accountId, how])).rows[0].id;
  }

  /** Every relative invitation, newest first, for a super administrator. */
  async adminList(actor: AuthenticatedUser, cursor?: string, status?: string): Promise<AdminRelativeInvitationPageDto> {
    this.assertSuperAdmin(actor);
    if (cursor !== undefined) uuid(cursor, 'cursor');
    if (status !== undefined && !['WAITING', 'JOINED', 'UNDONE'].includes(status)) throw new BadRequestException('Unknown status');
    // Joins by QR code stand in the same list; a code nobody joined with is not worth a line.
    const rows = (await this.db.query<InvitationRow & {
      way: 'LINK' | 'QR'; undone_at: Date | null; person_ne: string | null; person_en: string | null; inviter_ne: string | null; inviter_en: string | null;
      account_name: string | null; email: string | null; phone: string | null; still_joined: boolean;
    }>(
      `WITH every AS (
         SELECT 'LINK' AS way, id, target_person_id, inviter_user_id, inviter_person_id, relation, status, created_at, expires_at, opened_by, opened_at, decided_at, undone_at
           FROM relative_invitations
         UNION ALL
         SELECT 'QR', id, target_person_id, inviter_user_id, inviter_person_id, NULL, CASE status WHEN 'USED' THEN 'JOINED' ELSE status END, created_at, expires_at,
                used_by, requested_at, used_at, undone_at
           FROM qr_join_codes WHERE used_by IS NOT NULL)
       SELECT r.*, ${nameSql('r.target_person_id', 'ne')} AS person_ne, ${nameSql('r.target_person_id', 'en')} AS person_en,
              ${nameSql('r.inviter_person_id', 'ne')} AS inviter_ne, ${nameSql('r.inviter_person_id', 'en')} AS inviter_en,
              ${ACCOUNT_NAME} AS account_name, ${ACCOUNT_EMAIL} AS email, a.phone_number AS phone,
              COALESCE(a.person_id = r.target_person_id, FALSE) AS still_joined
         FROM every r LEFT JOIN user_accounts a ON a.id = r.opened_by
        WHERE ($1::text IS NULL OR r.status = $1)
          AND ${inFamilySql('$3::uuid', '(SELECT family_id FROM persons WHERE id = r.target_person_id)')}
          AND ($2::uuid IS NULL OR (r.created_at, r.id) < (SELECT created_at, id FROM every WHERE id = $2))
        ORDER BY r.created_at DESC, r.id DESC LIMIT 51`, [status ?? null, cursor ?? null, actor.id])).rows;
    const items: AdminRelativeInvitationDto[] = [];
    for (const row of rows.slice(0, 50)) {
      const later = row.status === 'UNDONE' && row.opened_by && row.decided_at && row.undone_at
        ? await this.later(actor.id, row.opened_by, row.decided_at, row.undone_at)
        : { items: [], truncated: false };
      items.push({
        id: row.id, way: row.way, relation: row.relation ?? await closeRelationTo(this.db, row.inviter_person_id, row.target_person_id),
        status: (row.status === 'OPEN' || row.status === 'WAITING') && expired(row) ? 'EXPIRED' : row.status,
        person: { id: row.target_person_id, nameNe: row.person_ne, nameEn: row.person_en },
        inviter: { userId: row.inviter_user_id, nameNe: row.inviter_ne, nameEn: row.inviter_en },
        account: row.opened_by ? { userId: row.opened_by, name: row.account_name || null, contact: maskedContact(row.email, row.phone) } : null,
        createdAt: iso(row.created_at), openedAt: row.opened_at ? iso(row.opened_at) : null, decidedAt: row.decided_at ? iso(row.decided_at) : null,
        undoneAt: row.undone_at ? iso(row.undone_at) : null, canUndo: row.status === 'JOINED' && row.still_joined,
        later: later.items,
        laterTruncated: later.truncated,
      });
    }
    return { items, nextCursor: rows.length > 50 ? items[49].id : null };
  }

  /** What touched another family is not this admin's to see. */
  private async later(viewerId: string, accountId: string, since: Date, until: Date): Promise<{ items: AdminLaterThroughDto[]; truncated: boolean }> {
    const found = await laterThrough(this.db, accountId, since, until);
    const hidden = new Set(await hiddenIds(this.db, viewerId, found.items.flatMap((one) => one.personId ?? [])));
    const items = await Promise.all(found.items.filter((one) => !one.personId || !hidden.has(one.personId)).map(async (one) => ({
      kind: one.kind, at: iso(one.at), standing: one.standing, person: one.personId ? { id: one.personId, ...(await this.names(this.db, one.personId)) } : null,
    })));
    return { items, truncated: found.truncated };
  }

  /** The same undo as an upheld dispute, with the same independence rule: not one's own join, nor close family's. */
  async undo(actor: AuthenticatedUser, invitationId: string, body: unknown): Promise<{ id: string; undone: true }> {
    this.assertSuperAdmin(actor);
    const id = uuid(invitationId, 'invitation');
    allowedFields(body, ['reason']);
    const reason = textField((body as { reason?: unknown }).reason, 'Reason', 1000);
    return identityTransaction(this.db, async (tx) => {
      const seen = (await tx.query<{ claim_id: string | null; qr: boolean }>(
        'SELECT claim_id, FALSE AS qr FROM relative_invitations WHERE id = $1 UNION ALL SELECT claim_id, TRUE FROM qr_join_codes WHERE id = $1', [id])).rows[0];
      if (!seen) throw new NotFoundException('Invitation not found');
      if (!seen.claim_id) throw conflict('RELATIVE_INVITE_NOT_JOINED', 'Nobody joined with this invitation');
      // The order of a dispute decision: dispute, claim, account and person, invitation.
      const disputes = (await tx.query<{ id: string }>("SELECT id FROM claim_disputes WHERE claim_id = $1 AND status IN ('OPEN', 'UNDER_REVIEW') FOR UPDATE", [seen.claim_id])).rows;
      const claim = (await tx.query<ClaimRecord>('SELECT * FROM profile_claims WHERE id = $1 FOR UPDATE', [seen.claim_id])).rows[0];
      const row = (await tx.query<{ status: string; inviter_user_id: string; target_person_id: string; branch_id: string | null }>(
        `SELECT r.status, r.inviter_user_id, r.target_person_id, p.branch_id FROM ${seen.qr ? 'qr_join_codes' : 'relative_invitations'} r JOIN persons p ON p.id = r.target_person_id WHERE r.id = $1`, [id])).rows[0];
      const independent = row.inviter_user_id !== actor.id && await canReviewEvidenceContext(tx,
        { kind: 'CLAIM', target_person_id: row.target_person_id, requester_user_id: claim.claimant_user_id, branch_id: row.branch_id }, actor);
      if (!independent) throw new ForbiddenException('Another administrator, who is not close family, must do this');
      if (row.status === 'UNDONE') return { id, undone: true as const };
      if (row.status !== (seen.qr ? 'USED' : 'JOINED') || !['APPROVED', 'DISPUTED'].includes(claim.status)) throw conflict('RELATIVE_INVITE_NOT_JOINED', 'This join was already changed');
      await this.claims.undoApprovedJoin(tx, claim, actor.id, `Invitation undone: ${reason}`);
      for (const dispute of disputes) {
        await tx.query("UPDATE claim_disputes SET status = 'RESOLVED', resolution_notes = $2, resolved_by = $3, resolved_at = NOW(), updated_at = NOW() WHERE id = $1", [dispute.id, reason, actor.id]);
      }
      await this.audit.recordAuditIntent({ action: seen.qr ? 'QR_JOIN_UNDONE' : 'RELATIVE_INVITE_UNDONE', entityType: seen.qr ? 'QR_JOIN_CODE' : 'RELATIVE_INVITATION', entityId: id, actorId: actor.id, actorRole: Role.SUPER_ADMIN,
        oldValue: { status: row.status }, newValue: { status: 'UNDONE', reason, claimId: claim.id } }, tx);
      return { id, undone: true as const };
    });
  }

  private assertSuperAdmin(actor: AuthenticatedUser): void {
    if (!actor.roles.includes(Role.SUPER_ADMIN)) throw new ForbiddenException('Only a super administrator can see relatives’ invitations');
  }

  private token(body: unknown, fields: string[]): string {
    allowedFields(body, fields);
    const token = (body as { token?: unknown }).token;
    if (typeof token !== 'string' || !TOKEN_PATTERN.test(token)) throw unavailable();
    return token;
  }

  /** An active, verified, linked adult whose Person is theirs. Locks both rows for the transaction. */
  private async inviterPerson(tx: PoolClient, accountId: string): Promise<string> {
    const personId = await linkedAdultPersonId(tx, this.minorPolicy, accountId);
    const own = await tx.query(
      `SELECT 1 FROM persons p WHERE p.id = $1 AND p.claimed_user_id = $2 AND p.is_claimed
         AND EXISTS (SELECT 1 FROM user_roles r WHERE r.user_id = $2 AND r.role NOT IN ('GUEST', 'REGISTERED_USER'))`, [personId, accountId]);
    if (!own.rows.length) throw new ForbiddenException('A linked member account is required');
    return personId;
  }

  /** The one rule for "may invite this person", used when sending, when the link is opened and again at the yes. */
  async assertMayInvite(tx: PoolClient, inviterId: string, personId: string): Promise<{ inviterPersonId: string; relation: CloseRelation }> {
    const inviterPersonId = await this.inviterPerson(tx, inviterId);
    const relation = await closeRelationTo(tx, inviterPersonId, personId);
    if (!relation || !(await this.links.visiblePeople(tx, inviterId, [personId])).has(personId)) throw notYourRelative();
    return { inviterPersonId, relation };
  }

  /** Living, not joined, and not a child by the record. A record without a birth date does not block. */
  mayBeInvited(person: JoiningPerson): boolean {
    return !person.is_archived && person.living_status === 'LIVING' && !!person.branch_id && !person.is_claimed && !person.claimed_user_id &&
      !isProtectedOrUnder({ ...person, birth_date_ad: person.birth_date_ad_text }, this.config.minAge.years);
  }

  async hasOpenClaim(tx: PoolClient, personId: string): Promise<boolean> {
    return assertNoOpenClaim(tx, personId).then(() => false, (error: unknown) => {
      if (error instanceof ConflictException) return true;
      throw error;
    });
  }

  /** An open link whose inviter may still invite this person; anything else is the one kind answer. */
  private async usable(tx: PoolClient, token: string): Promise<InvitationRow> {
    const row = (await tx.query<InvitationRow & { family_id?: string }>(familySqlScopeEnabled()
      ? 'SELECT r.*,p.family_id FROM relative_invitations r JOIN persons p ON p.id=r.target_person_id WHERE r.token_hash=$1'
      : 'SELECT * FROM relative_invitations WHERE token_hash = $1', [hash(token)])).rows[0];
    if (row?.family_id) setRequestPlace({accountId:row.inviter_user_id,familyId:row.family_id,personId:row.inviter_person_id});
    if (!row || row.status !== 'OPEN' || expired(row)) throw unavailable();
    const person = (await this.people(tx, [row.target_person_id])).get(row.target_person_id);
    if (!person || person.open_claim || !this.mayBeInvited(person)) throw unavailable();
    try {
      const { inviterPersonId } = await this.assertMayInvite(tx, row.inviter_user_id, row.target_person_id);
      if (inviterPersonId !== row.inviter_person_id) throw unavailable();
    } catch (error) {
      if (error instanceof ForbiddenException || error instanceof NotFoundException) throw unavailable();
      throw error;
    }
    return row;
  }

  /** Checked before the link is looked at, so a member learns nothing about somebody else's link. */
  private async assertNotJoined(tx: PoolClient, accountId: string, lock = false): Promise<{ unlinked_profile: unknown; verified: boolean }> {
    const account = (await tx.query<{ person_id: string | null; is_active: boolean; is_suspended: boolean; deleted_at: Date | null; unlinked_profile: unknown }>(
      `SELECT person_id, is_active, is_suspended, deleted_at, unlinked_profile FROM user_accounts WHERE id = $1${lock ? ' FOR UPDATE' : ''}`, [accountId])).rows[0];
    if (!account?.is_active || account.is_suspended || account.deleted_at) throw new ForbiddenException('Active account required');
    if (!familySqlScopeEnabled() && account.person_id) throw conflict('ALREADY_IN_FAMILY', 'You have already joined the family');
    return { unlinked_profile: account.unlinked_profile, verified: await this.verified(tx, accountId) };
  }

  private async assertTargetNotJoined(tx: PoolClient, accountId: string, personId: string): Promise<void> {
    const placed = await tx.query(`SELECT 1 FROM family_memberships m JOIN persons p ON p.family_id=m.family_id
      WHERE p.id=$1 AND m.account_id=$2 AND m.status='ACTIVE' AND m.person_id IS NOT NULL`,[personId,accountId]);
    if (placed.rows.length) throw conflict('ALREADY_IN_FAMILY','You have already joined the family');
  }

  private async verified(tx: PoolClient, accountId: string): Promise<boolean> {
    return (await tx.query(`SELECT 1 FROM user_accounts u WHERE u.id = $1 AND (u.is_phone_verified
      OR u.created_by_qr_at IS NOT NULL OR EXISTS (SELECT 1 FROM account_email_identities e WHERE e.user_id = u.id AND e.verified_at IS NOT NULL))`, [accountId])).rows.length > 0;
  }

  /** Somebody else's invitation is answered like one that does not exist. */
  private async lockOwn(tx: PoolClient, id: string, inviterId: string): Promise<InvitationRow> {
    const row = (await tx.query<InvitationRow>('SELECT * FROM relative_invitations WHERE id = $1 AND inviter_user_id = $2 FOR UPDATE', [id, inviterId])).rows[0];
    if (!row) throw new NotFoundException({ errorCode: 'RELATIVE_INVITE_NOT_FOUND', message: 'Invitation not found' });
    return row;
  }

  private async people(tx: PoolClient, ids: string[]) {
    const rows = ids.length ? (await tx.query<JoiningPerson & { name_ne: string | null; name_en: string | null; open_claim: boolean }>(
      `SELECT p.*, p.birth_date_ad::text AS birth_date_ad_text, ${nameSql('p.id', 'ne')} AS name_ne, ${nameSql('p.id', 'en')} AS name_en,
              EXISTS (SELECT 1 FROM profile_claims c WHERE c.target_person_id = p.id AND c.status IN
                ('PENDING_TIER1', 'PENDING_TIER2', 'CORRECTION_REQUESTED', 'RESUBMITTED', 'ESCALATED', 'DISPUTED')) AS open_claim
         FROM persons p WHERE p.id = ANY($1::uuid[])`, [ids])).rows : [];
    return new Map(rows.map((row) => [row.id, row] as const));
  }

  async names(runner: Pick<DatabaseService, 'query'> | PoolClient, personId: string): Promise<PersonNamesDto> {
    const row = (await (runner as PoolClient).query<{ ne: string | null; en: string | null }>(
      `SELECT ${nameSql('$1', 'ne')} AS ne, ${nameSql('$1', 'en')} AS en`, [personId])).rows[0];
    return { nameNe: row?.ne ?? null, nameEn: row?.en ?? null };
  }

  private async progress(runner: Pick<DatabaseService, 'query'> | PoolClient, row: InvitationRow): Promise<RelativeInvitationProgressDto> {
    const status = row.status === 'WAITING' ? (expired(row) ? 'EXPIRED' : 'WAITING') : row.status === 'JOINED' || row.status === 'DECLINED' ? row.status : 'CLOSED';
    if (status !== 'WAITING' && status !== 'JOINED') return { status };
    return { status, person: await this.names(runner, row.target_person_id), inviter: await this.names(runner, row.inviter_person_id) };
  }
}
