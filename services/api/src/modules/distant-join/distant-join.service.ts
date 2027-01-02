import { accountPersonSql } from '../../common/family/request-place';
import { additionReviewers } from '../../database/repositories/addition-reviewers';
import { ALONE_NOTE, holdFamilyAdmins, mayDecideAlone, recordAloneDecision, runsFamily } from '../../database/repositories/second-person';
import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { createHash, randomBytes } from 'crypto';
import type { PoolClient } from 'pg';
import {
  DistantJoinStatus,
  DistantJoinSummaryDto,
  DistantJoinWay,
  IssueDistantJoinResultDto,
  RelationPathDraftDto,
  RelationPathStepDto,
  Role,
  SecondYesDecision,
  UnplacedChatCounterpartRole,
  UnplacedChatDetailDto,
  UnplacedChatMessageDto,
  UnplacedChatThreadDto,
  UnplacedInviteKind,
  UnplacedInvitedItemDto,
  UnplacedListAdminDto,
  UnplacedMeDto,
  UnplacedMemberAdminDto,
  UnplacedStatus,
} from '@kashyap/contracts';
import { allowedFields, textField, uuid } from '../../common/validation/request-fields';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { branchHidden, branchMembershipCtes, guardedAncestorsSql } from '../../database/repositories/branch-wall';
import { FIRST_FAMILY_ID, inFamilySql } from '../../database/repositories/families';
import { GenealogyLinkRepository } from '../../database/repositories/genealogy-link.repository';
import { assertNotOnTrial } from '../../database/repositories/qr-trial';
import { UserRepository } from '../../database/repositories/user.repository';
import { isLivingMinor } from '../../common/privacy/known-minor';
import { AuthenticatedUser, member } from '../auth';
import { FamilyAddService } from '../change-requests';
import { ChatService } from '../chat';
import {
  assertAccountCanJoin,
  assertNoOpenClaim,
  assertPersonAvailable,
  identityTransaction,
  joinAccountToPerson,
  JoiningAccount,
  JoiningPerson,
  lockAccountAndPerson,
} from '../claims';
import { closeRelatives, closeRelationTo, LinkService } from '../genealogy';
import { isMinor, loadAccountBirthDate, todayInNepal } from '../profile';
import {
  changeRequestTypeForStep,
  cleanOptionalText,
  DISTANT_INVITE_DAYS,
  MAX_MIT_FRIENDS_PER_INVITER,
  MAX_WAITING_PER_INVITER,
  normalizePathSteps,
  TOKEN_PATTERN,
  UNKNOWN_NAME_EN,
  UNKNOWN_NAME_NE,
  UNPLACED_INVITE_DAYS,
} from './distant-join.policy';

const hashToken = (token: string): string => createHash('sha256').update(token).digest('hex');
const iso = (value: Date | string): string => new Date(value).toISOString();
const THREAD_KEY_PATTERN = /^(inviter|t_[a-f0-9]{24})$/;
const threadKeyFor = (unplacedId: string, otherUserId: string, isInviter: boolean): string =>
  isInviter
    ? 'inviter'
    : `t_${createHash('sha256').update(`unplaced-thread:${unplacedId}:${otherUserId}`).digest('hex').slice(0, 24)}`;

const nameSql = (personExpr: string, language: 'ne' | 'en'): string =>
  `(SELECT n.full_name FROM person_names n WHERE n.person_id = ${personExpr} AND n.language = '${language}' ORDER BY n.is_primary DESC, n.id LIMIT 1)`;

const fatherNameSql = (personExpr: string, language: 'ne' | 'en'): string =>
  `(SELECT ${nameSql('l.parent_id', language)} FROM parent_links l
     JOIN persons fp ON fp.id = l.parent_id AND fp.is_archived = FALSE
    WHERE l.child_id = ${personExpr} AND l.confidence = 'VERIFIED'
      AND (fp.gender = 'MALE' OR fp.gender IS NULL)
    ORDER BY (fp.gender = 'MALE') DESC, l.id LIMIT 1)`;

const accountNameSql = (accountAlias: string): string =>
  `COALESCE(NULLIF(BTRIM(${accountAlias}.unlinked_profile->'personalProfile'->>'fullName'), ''), 'Member')`;

interface DistantJoinRow {
  id: string;
  family_id: string;
  target_person_id: string;
  inviter_user_id: string;
  inviter_person_id: string;
  relation_path: RelationPathStepDto[];
  way: DistantJoinWay;
  status: DistantJoinStatus;
  created_at: Date;
  expires_at: Date;
  opened_by: string | null;
  opened_at: Date | null;
  inviter_confirmed_at: Date | null;
  second_decided_by: string | null;
  second_decided_at: Date | null;
  claim_id: string | null;
  source_unplaced_id: string | null;
}

interface DistantJoinDetailRow extends DistantJoinRow {
  person_name_ne: string | null;
  person_name_en: string | null;
  father_name_ne: string | null;
  father_name_en: string | null;
  place: string | null;
  place_visibility: string;
  family_name_ne: string | null;
  family_name_en: string | null;
  inviter_name_ne: string | null;
  inviter_name_en: string | null;
}

interface DraftRow {
  id: string;
  family_id: string;
  author_user_id: string;
  author_person_id: string | null;
  target_name: string | null;
  steps: RelationPathStepDto[];
  status: 'DRAFT' | 'SUBMITTED' | 'CANCELLED';
  change_request_ids: string[];
  unplaced_id: string | null;
  created_at: Date;
  updated_at: Date;
}

interface UnplacedRow {
  id: string;
  family_id: string;
  account_id: string;
  inviter_user_id: string;
  inviter_person_id: string | null;
  status: UnplacedStatus;
  note: string | null;
  placed_person_id: string | null;
  created_at: Date;
  updated_at: Date;
  ended_at: Date | null;
}

interface UnplacedInviteRow {
  id: string;
  family_id: string;
  inviter_user_id: string;
  inviter_person_id: string | null;
  kind: UnplacedInviteKind;
  status: 'OPEN' | 'USED' | 'CANCELLED';
  expires_at: Date;
}

interface InviterIdentity {
  personId: string;
  familyId: string;
  branchId: string | null;
}

interface AccountStatusRow {
  id: string;
  person_id: string | null;
  is_active: boolean;
  is_suspended: boolean;
  deleted_at: Date | null;
  unlinked_profile: unknown;
  verified: boolean;
}

interface ChatConversationRow {
  id: string;
}

const VALID_DECISIONS: ReadonlySet<string> = new Set(['YES', 'SOMEONE_ELSE', 'NOT_SURE']);
const NOBODY = '00000000-0000-0000-0000-000000000000';
const VALID_UNPLACED_KINDS: ReadonlySet<string> = new Set(['NEEDS_PLACE', 'MIT_FRIEND']);

@Injectable()
export class DistantJoinService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditOutboxRepository,
    private readonly users: UserRepository,
    private readonly graph: GenealogyLinkRepository,
    private readonly links: LinkService,
    private readonly familyAdd: FamilyAddService,
    private readonly chat: ChatService,
  ) {}

  // ---------------------------------------------------------------------------
  // Part A: Distant relative already in the tree ("second yes")
  // ---------------------------------------------------------------------------

  async issueDistantInvite(actor: AuthenticatedUser, body: unknown): Promise<IssueDistantJoinResultDto> {
    member(actor);
    allowedFields(body, ['targetPersonId', 'way', 'relationPath']);
    const input = body as Record<string, unknown>;
    const targetPersonId = uuid(input.targetPersonId, 'Person').toLowerCase();
    const way: DistantJoinWay = input.way === 'QR' ? 'QR' : 'LINK';
    const relationPath = input.relationPath === undefined
      ? []
      : normalizePathSteps(input.relationPath, false);

    const token = randomBytes(32).toString('base64url');
    return identityTransaction(this.db, async (tx) => {
      const inviter = await this.requireLinkedAdultMember(tx, actor.id);
      await assertNotOnTrial(tx, actor.id);
      const behind = await branchHidden(tx, actor.id);
      if (behind.persons.includes(targetPersonId)) {
        throw new NotFoundException({ errorCode: 'PERSON_NOT_FOUND', message: 'Person not found' });
      }
      // Verify no path step exposes a hidden person or another family's person.
      await this.assertPathPeopleVisible(tx, actor.id, inviter.familyId, relationPath, behind.persons);

      const target = (await tx.query<JoiningPerson & { family_id: string }>(
        'SELECT *, birth_date_ad::text AS birth_date_ad_text FROM persons WHERE id = $1 FOR UPDATE',
        [targetPersonId],
      )).rows[0];
      if (!target || target.family_id !== inviter.familyId) {
        throw new NotFoundException({ errorCode: 'PERSON_NOT_FOUND', message: 'Person not found' });
      }
      if (!(await this.links.visiblePeople(tx, actor.id, [targetPersonId])).has(targetPersonId)) {
        throw new NotFoundException({ errorCode: 'PERSON_NOT_FOUND', message: 'Person not found' });
      }
      // Close family stays on the simple existing flow.
      if (await closeRelationTo(tx, inviter.personId, targetPersonId)) {
        throw new ConflictException({
          errorCode: 'USE_CLOSE_RELATIVE_INVITE',
          message: 'This is a close relative. Use the normal invite.',
        });
      }
      if (target.is_claimed || target.claimed_user_id) {
        throw new ConflictException({ errorCode: 'PERSON_ALREADY_CLAIMED', message: 'This person has already joined' });
      }
      assertPersonAvailable(target);
      this.assertNotChildRecord(target);
      await assertNoOpenClaim(tx, targetPersonId);

      const row = (await tx.query<DistantJoinRow>(
        `INSERT INTO distant_relative_joins
           (family_id, target_person_id, inviter_user_id, inviter_person_id, relation_path, way, token_hash, status, expires_at)
         VALUES ($1, $2, $3, $4, $5::jsonb, $6, $7, 'OPEN', CURRENT_TIMESTAMP + make_interval(days => $8))
         RETURNING *`,
        [
          inviter.familyId,
          targetPersonId,
          actor.id,
          inviter.personId,
          JSON.stringify(relationPath),
          way,
          hashToken(token),
          DISTANT_INVITE_DAYS,
        ],
      )).rows[0];

      await this.audit.recordAuditIntent(
        {
          action: 'DISTANT_INVITE_ISSUED',
          entityType: 'DISTANT_RELATIVE_JOIN',
          entityId: row.id,
          actorId: actor.id,
          newValue: { familyId: inviter.familyId, targetPersonId, way },
        },
        tx,
      );

      return { id: row.id, token, way, expiresAt: iso(row.expires_at) };
    });
  }

  /** The newcomer says "this is me" on a distant invite. Always moves to WAITING_SECOND, never joins directly. */
  async acceptDistantInvite(actor: AuthenticatedUser, body: unknown): Promise<{ id: string; status: DistantJoinStatus }> {
    allowedFields(body, ['token']);
    const token = (body as { token?: unknown }).token;
    if (typeof token !== 'string' || !TOKEN_PATTERN.test(token)) {
      throw new NotFoundException({ errorCode: 'DISTANT_INVITE_UNAVAILABLE', message: 'This invitation does not work any more.' });
    }

    return identityTransaction(this.db, async (tx) => {
      const row = (await tx.query<DistantJoinRow>(
        'SELECT * FROM distant_relative_joins WHERE token_hash = $1 FOR UPDATE',
        [hashToken(token)],
      )).rows[0];
      if (!row || new Date(row.expires_at).getTime() <= Date.now()) {
        throw new NotFoundException({ errorCode: 'DISTANT_INVITE_UNAVAILABLE', message: 'This invitation does not work any more.' });
      }
      if (row.status === 'WAITING_SECOND' && row.opened_by === actor.id) {
        return { id: row.id, status: row.status };
      }
      if (row.status !== 'OPEN') {
        throw new NotFoundException({ errorCode: 'DISTANT_INVITE_UNAVAILABLE', message: 'This invitation does not work any more.' });
      }
      if (row.inviter_user_id === actor.id) {
        throw new ForbiddenException({ errorCode: 'CANNOT_ACCEPT_OWN_INVITE', message: 'You cannot accept your own invitation.' });
      }
      if (!(await this.isInviterActiveInFamily(tx, row.inviter_user_id, row.family_id))) {
        throw new NotFoundException({ errorCode: 'DISTANT_INVITE_UNAVAILABLE', message: 'This invitation does not work any more.' });
      }
      if (await this.isBlocked(tx, actor.id, row.inviter_user_id)) {
        throw new NotFoundException({ errorCode: 'DISTANT_INVITE_UNAVAILABLE', message: 'This invitation does not work any more.' });
      }

      const account = await this.loadAccountStatus(tx, actor.id, true);
      if (!account?.is_active || account.is_suspended || account.deleted_at) {
        throw new ForbiddenException('Active account required');
      }
      if (!account.verified) {
        throw new ForbiddenException('Verify your email or phone first');
      }
      if (account.person_id) {
        throw new ConflictException({ errorCode: 'ALREADY_IN_FAMILY', message: 'You already have a place in a family tree.' });
      }
      const otherUnplaced = (await tx.query<{ family_id: string }>(
        `SELECT family_id FROM unplaced_memberships
          WHERE account_id = $1 AND status IN ('WAITING', 'MIT_FRIEND') LIMIT 1`,
        [actor.id],
      )).rows[0];
      if (otherUnplaced && otherUnplaced.family_id !== row.family_id) {
        throw new ConflictException({ errorCode: 'ALREADY_UNPLACED', message: 'You are already waiting for a place in another family.' });
      }
      const target = (await tx.query<JoiningPerson>(
        'SELECT *, birth_date_ad::text AS birth_date_ad_text FROM persons WHERE id = $1 FOR UPDATE',
        [row.target_person_id],
      )).rows[0];
      assertPersonAvailable(target);
      this.assertNotChildRecord(target);
      await this.assertAdultAccount(tx, actor.id);
      await assertNoOpenClaim(tx, row.target_person_id, actor.id);

      const updated = (await tx.query<DistantJoinRow>(
        `UPDATE distant_relative_joins
            SET status = 'WAITING_SECOND',
                opened_by = $2,
                opened_at = CURRENT_TIMESTAMP,
                inviter_confirmed_at = CURRENT_TIMESTAMP
          WHERE id = $1
          RETURNING *`,
        [row.id, actor.id],
      )).rows[0];

      await this.audit.recordAuditIntent(
        {
          action: 'DISTANT_JOIN_ASKED',
          entityType: 'DISTANT_RELATIVE_JOIN',
          entityId: row.id,
          actorId: actor.id,
          newValue: { familyId: row.family_id, targetPersonId: row.target_person_id },
        },
        tx,
      );

      const secondYesIds = await this.secondYesRecipients(
        tx,
        row.family_id,
        row.target_person_id,
        row.inviter_user_id,
        row.inviter_person_id,
        actor.id,
      );
      if (!secondYesIds.length && (await this.decidesAlone(tx, row.inviter_user_id, { ...row, opened_by: actor.id }))) {
        secondYesIds.push(row.inviter_user_id);
      }
      await this.emitFamilyNotice(tx, 'DISTANT_SECOND_YES_NEEDED', 'DISTANT_RELATIVE_JOIN', row.id, actor.id, secondYesIds);

      return { id: updated.id, status: updated.status };
    });
  }

  /** Lists distant relative requests waiting for this caller's second yes. */
  async pendingSecondYes(actor: AuthenticatedUser): Promise<DistantJoinSummaryDto[]> {
    member(actor);
    return this.db.transaction(async (tx) => {
      const behind = await branchHidden(tx, actor.id);
      const rows = (await tx.query<DistantJoinDetailRow>(
        `SELECT j.*,
                ${nameSql('j.target_person_id', 'ne')} AS person_name_ne,
                ${nameSql('j.target_person_id', 'en')} AS person_name_en,
                ${fatherNameSql('j.target_person_id', 'ne')} AS father_name_ne,
                ${fatherNameSql('j.target_person_id', 'en')} AS father_name_en,
                tp.current_address AS place,
                tp.address_visibility AS place_visibility,
                f.name_nepali AS family_name_ne,
                f.name_english AS family_name_en,
                ${nameSql('j.inviter_person_id', 'ne')} AS inviter_name_ne,
                ${nameSql('j.inviter_person_id', 'en')} AS inviter_name_en
           FROM distant_relative_joins j
           JOIN persons tp ON tp.id = j.target_person_id
           JOIN families f ON f.id = j.family_id
          WHERE j.status = 'WAITING_SECOND'
            AND j.expires_at > CURRENT_TIMESTAMP
            AND (j.opened_by IS NULL OR j.opened_by <> $1)
            AND ${inFamilySql('$1::uuid', 'j.family_id')}
          ORDER BY j.opened_at DESC NULLS LAST, j.created_at DESC
          LIMIT 50`,
        [actor.id],
      )).rows;

      const result: DistantJoinSummaryDto[] = [];
      for (const row of rows) {
        if (behind.persons.includes(row.target_person_id) || behind.persons.includes(row.inviter_person_id)) continue;
        const own = row.inviter_user_id === actor.id;
        const alone = own && (await this.decidesAlone(tx, actor.id, row));
        if (own ? !alone : !(await this.isCloserRelativeOrAdmin(tx, actor, row.family_id, row.target_person_id))) continue;
        result.push({ ...this.toSummaryDto(row, { reviewer: true, hidden: behind.persons }), ...(alone ? { alone: true } : {}) });
      }
      return result;
    });
  }

  async getDistantJoin(actor: AuthenticatedUser, rawId: string): Promise<DistantJoinSummaryDto> {
    const id = uuid(rawId, 'request').toLowerCase();
    return this.db.transaction(async (tx) => {
      const row = (await tx.query<DistantJoinDetailRow>(
        `SELECT j.*,
                ${nameSql('j.target_person_id', 'ne')} AS person_name_ne,
                ${nameSql('j.target_person_id', 'en')} AS person_name_en,
                ${fatherNameSql('j.target_person_id', 'ne')} AS father_name_ne,
                ${fatherNameSql('j.target_person_id', 'en')} AS father_name_en,
                tp.current_address AS place,
                tp.address_visibility AS place_visibility,
                f.name_nepali AS family_name_ne,
                f.name_english AS family_name_en,
                ${nameSql('j.inviter_person_id', 'ne')} AS inviter_name_ne,
                ${nameSql('j.inviter_person_id', 'en')} AS inviter_name_en
           FROM distant_relative_joins j
           JOIN persons tp ON tp.id = j.target_person_id
           JOIN families f ON f.id = j.family_id
          WHERE j.id = $1`,
        [id],
      )).rows[0];
      if (!row) throw new NotFoundException({ errorCode: 'DISTANT_JOIN_NOT_FOUND', message: 'Request not found' });

      const behind = await branchHidden(tx, actor.id);
      if (behind.persons.includes(row.target_person_id) || behind.persons.includes(row.inviter_person_id)) {
        throw new NotFoundException({ errorCode: 'DISTANT_JOIN_NOT_FOUND', message: 'Request not found' });
      }
      const isParticipant = actor.id === row.inviter_user_id || actor.id === row.opened_by;
      const isReviewer = await this.isCloserRelativeOrAdmin(tx, actor, row.family_id, row.target_person_id);
      if (!isParticipant && !isReviewer) {
        throw new NotFoundException({ errorCode: 'DISTANT_JOIN_NOT_FOUND', message: 'Request not found' });
      }
      const alone = row.status === 'WAITING_SECOND' && actor.id === row.inviter_user_id && (await this.decidesAlone(tx, actor.id, row));
      return {
        ...this.toSummaryDto(row, {
          reviewer: isReviewer && actor.id !== row.opened_by,
          newcomer: actor.id === row.opened_by,
          hidden: behind.persons,
        }),
        ...(alone ? { alone: true } : {}),
      };
    });
  }

  /**
   * Rule A: A closer relative of the target person OR a family/branch admin gives the second yes.
   * Neither the inviter nor the newcomer may answer. Row lock prevents two people deciding at once.
   */
  async answerSecondYes(
    actor: AuthenticatedUser,
    rawId: string,
    body: unknown,
  ): Promise<{ id: string; status: DistantJoinStatus; unplacedId?: string }> {
    member(actor);
    const id = uuid(rawId, 'request').toLowerCase();
    allowedFields(body, ['decision', 'moveToUnplaced']);
    const input = body as { decision?: unknown; moveToUnplaced?: unknown };
    if (typeof input.decision !== 'string' || !VALID_DECISIONS.has(input.decision)) {
      throw new BadRequestException('Choose YES, SOMEONE_ELSE, or NOT_SURE');
    }
    const decision = input.decision as SecondYesDecision;
    const moveToUnplaced = input.moveToUnplaced === true;

    return identityTransaction(this.db, async (tx) => {
      // The tree before the request and the family's admins: a change of the tree may need both.
      await this.graph.acquireGraphMutationLock(tx);
      const row = (await tx.query<DistantJoinRow>(
        'SELECT * FROM distant_relative_joins WHERE id = $1 FOR UPDATE',
        [id],
      )).rows[0];
      if (!row) throw new NotFoundException({ errorCode: 'DISTANT_JOIN_NOT_FOUND', message: 'Request not found' });

      const behind = await branchHidden(tx, actor.id);
      if (behind.persons.includes(row.target_person_id) || behind.persons.includes(row.inviter_person_id)) {
        throw new NotFoundException({ errorCode: 'DISTANT_JOIN_NOT_FOUND', message: 'Request not found' });
      }

      // Their own request: only when nobody else in the family can give the second yes.
      let alone = false;
      if (actor.id === row.inviter_user_id && actor.id !== row.opened_by) {
        await holdFamilyAdmins(tx, row.family_id);
        alone = await this.decidesAlone(tx, actor.id, row);
      }
      if ((actor.id === row.inviter_user_id && !alone) || actor.id === row.opened_by) {
        throw new ForbiddenException({
          errorCode: 'SECOND_YES_SELF_NOT_ALLOWED',
          message: 'Neither the inviter nor the newcomer can give the second yes.',
        });
      }

      if (!(await this.isCloserRelativeOrAdmin(tx, actor, row.family_id, row.target_person_id))) {
        throw new ForbiddenException({
          errorCode: 'SECOND_YES_NOT_ALLOWED',
          message: 'Only a closer relative or an admin can confirm this person.',
        });
      }
      await assertNotOnTrial(tx, actor.id);

      if (row.status !== 'WAITING_SECOND') {
        throw new ConflictException({
          errorCode: 'ALREADY_ANSWERED',
          message: 'Another relative already answered this request.',
        });
      }
      if (new Date(row.expires_at).getTime() <= Date.now()) {
        throw new ConflictException({
          errorCode: 'DISTANT_INVITE_EXPIRED',
          message: 'This invitation expired.',
        });
      }
      if (!row.opened_by) {
        throw new ConflictException({ errorCode: 'NO_APPLICANT', message: 'Nobody has answered this invite yet.' });
      }

      // Kept with the row: without it the database refuses the sender as the second person.
      if (alone) await tx.query('UPDATE distant_relative_joins SET decided_alone = TRUE WHERE id = $1', [id]);

      if (decision === 'NOT_SURE') {
        await tx.query(
          `UPDATE distant_relative_joins
              SET status = 'NOT_SURE', second_decided_by = $2, second_decided_at = CURRENT_TIMESTAMP
            WHERE id = $1`,
          [id, actor.id],
        );
        await this.audit.recordAuditIntent(
          {
            action: 'DISTANT_JOIN_NOT_SURE',
            entityType: 'DISTANT_RELATIVE_JOIN',
            entityId: id,
            actorId: actor.id,
            newValue: { familyId: row.family_id, targetPersonId: row.target_person_id },
          },
          tx,
        );
        await this.emitFamilyNotice(
          tx,
          'DISTANT_SECOND_YES_ANSWERED',
          'DISTANT_RELATIVE_JOIN',
          id,
          actor.id,
          [row.inviter_user_id, row.opened_by],
        );
        return { id, status: 'NOT_SURE' as const };
      }

      if (decision === 'SOMEONE_ELSE') {
        let unplacedId: string | undefined;
        await tx.query(
          `UPDATE distant_relative_joins
              SET status = 'SOMEONE_ELSE', second_decided_by = $2, second_decided_at = CURRENT_TIMESTAMP
            WHERE id = $1`,
          [id, actor.id],
        );
        if (moveToUnplaced && !row.source_unplaced_id) {
          const existingUnplaced = (await tx.query<{ id: string }>(
            `SELECT id FROM unplaced_memberships
              WHERE account_id = $1 AND status IN ('WAITING', 'MIT_FRIEND')`,
            [row.opened_by],
          )).rows[0];
          if (!existingUnplaced) {
            const minor = isMinor((await loadAccountBirthDate(tx, row.opened_by)).birthDate, todayInNepal());
            if (minor === false) {
              try {
                unplacedId = (await tx.query<{ id: string }>(
                  `INSERT INTO unplaced_memberships (family_id, account_id, inviter_user_id, inviter_person_id, status)
                   VALUES ($1, $2, $3, $4, 'WAITING') RETURNING id`,
                  [row.family_id, row.opened_by, row.inviter_user_id, row.inviter_person_id],
                )).rows[0].id;
              } catch (err) {
                if ((err as { code?: string })?.code !== '23505') throw err;
              }
            }
          }
        }
        await this.audit.recordAuditIntent(
          {
            action: 'DISTANT_JOIN_SOMEONE_ELSE',
            entityType: 'DISTANT_RELATIVE_JOIN',
            entityId: id,
            actorId: actor.id,
            newValue: { familyId: row.family_id, targetPersonId: row.target_person_id, unplacedId: unplacedId ?? null },
          },
          tx,
        );
        await this.emitFamilyNotice(
          tx,
          'DISTANT_SECOND_YES_ANSWERED',
          'DISTANT_RELATIVE_JOIN',
          id,
          actor.id,
          [row.inviter_user_id, row.opened_by],
        );
        if (unplacedId) {
          const admins = await this.unplacedAdminRecipients(tx, row.family_id, row.inviter_user_id, row.inviter_person_id, row.opened_by);
          await this.emitFamilyNotice(tx, 'UNPLACED_MEMBER_WAITING', 'UNPLACED_MEMBERSHIP', unplacedId, actor.id, admins);
        }
        return { id, status: 'SOMEONE_ELSE' as const, ...(unplacedId ? { unplacedId } : {}) };
      }

      // decision === 'YES'
      await this.completeJoin(tx, actor, row, alone);
      return { id, status: 'JOINED' as const };
    });
  }

  /**
   * Joins the waiting account to the record: on the second yes, or on an admin's own when nobody else could
   * confirm. The caller holds the request row and has found the actor may decide it.
   */
  private async completeJoin(
    tx: PoolClient, actor: AuthenticatedUser, row: DistantJoinRow, alone: boolean, createdPersonIds: string[] = [],
  ): Promise<void> {
      const id = row.id;
      if (!row.opened_by) throw new ConflictException({ errorCode: 'NO_APPLICANT', message: 'Nobody has answered this invite yet.' });
      await this.graph.acquireGraphMutationLock(tx);
      if (row.source_unplaced_id) {
        const activeSource = (await tx.query<{ status: string }>(
          'SELECT status FROM unplaced_memberships WHERE id = $1 FOR UPDATE',
          [row.source_unplaced_id],
        )).rows[0];
        if (!activeSource || (activeSource.status !== 'WAITING' && activeSource.status !== 'MIT_FRIEND')) {
          throw new ConflictException({
            errorCode: 'UNPLACED_ALREADY_HANDLED',
            message: 'This person is no longer waiting for a place.',
          });
        }
      }
      // An invitation dies with its sender's membership. A placement was proposed by an admin, not invited.
      if (!row.source_unplaced_id && !(await this.isInviterActiveInFamily(tx, row.inviter_user_id, row.family_id))) {
        throw new ConflictException({ errorCode: 'DISTANT_INVITE_UNAVAILABLE', message: 'This invitation does not work any more.' });
      }
      const { user, person } = await lockAccountAndPerson(tx, row.opened_by, row.target_person_id);
      if (!user?.is_active || user.is_suspended || user.deleted_at) {
        throw new ConflictException({ errorCode: 'ACCOUNT_UNAVAILABLE', message: 'This account cannot join now.' });
      }
      assertPersonAvailable(person);
      this.assertNotChildRecord(person);
      await this.assertAdultAccount(tx, user.id);
      assertAccountCanJoin(user as JoiningAccount);
      await assertNoOpenClaim(tx, person.id, user.id);

      // Recheck eligibility under graph lock so a link removed concurrently cannot let someone through.
      if (!(await this.isCloserRelativeOrAdmin(tx, actor, row.family_id, row.target_person_id))) {
        throw new ForbiddenException({
          errorCode: 'SECOND_YES_NOT_ALLOWED',
          message: 'Only a closer relative or an admin can confirm this person.',
        });
      }

      const waiting = alone ? (await tx.query<{ id: string; status: string }>(
        `SELECT id, status FROM unplaced_memberships
          WHERE account_id = $1 AND family_id = $2 AND status IN ('WAITING', 'MIT_FRIEND') FOR UPDATE`,
        [user.id, row.family_id],
      )).rows[0] : undefined;

      await joinAccountToPerson(tx, this.users, user.id, person, actor.id);
      const claimId = (await tx.query<{ id: string }>(
        `INSERT INTO profile_claims (target_person_id, claimant_user_id, status, via, relationship_description, statement_of_truth, reviewed_by, reviewed_at)
         VALUES ($1, $2, 'APPROVED', 'invitation', $4, TRUE, $3, CURRENT_TIMESTAMP)
         RETURNING id`,
        [person.id, user.id, actor.id, alone ? ALONE_NOTE : 'Distant relative confirmed by a second relative or admin'],
      )).rows[0].id;
      if (alone) {
        await recordAloneDecision(tx, {
          familyId: row.family_id, claimId, accountId: user.id, personId: person.id, decidedBy: actor.id, unplaced: waiting, createdPersonIds,
        });
      }

      await tx.query(
        `UPDATE distant_relative_joins
            SET status = 'JOINED', second_decided_by = $2, second_decided_at = CURRENT_TIMESTAMP, claim_id = $3
          WHERE id = $1`,
        [id, actor.id, claimId],
      );

      const placed = (await tx.query<{ id: string }>(
        `UPDATE unplaced_memberships
            SET status = 'PLACED', placed_person_id = $2, placed_by = $3, ended_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
          WHERE account_id = $1 AND family_id = $4 AND status IN ('WAITING', 'MIT_FRIEND') RETURNING id`,
        [user.id, person.id, actor.id, row.family_id],
      )).rows[0];

      await this.audit.recordAuditIntent(
        {
          action: 'DISTANT_JOIN_CONFIRMED',
          entityType: 'DISTANT_RELATIVE_JOIN',
          entityId: id,
          actorId: actor.id,
          newValue: {
            familyId: row.family_id,
            targetPersonId: person.id,
            accountId: user.id,
            inviterUserId: row.inviter_user_id,
            claimId,
            ...(alone ? { appliedWithoutSecondAdmin: true } : {}),
          },
        },
        tx,
      );

      await this.emitFamilyNotice(
        tx,
        'DISTANT_SECOND_YES_ANSWERED',
        'DISTANT_RELATIVE_JOIN',
        id,
        actor.id,
        [row.inviter_user_id, user.id],
      );
      if (placed) {
        await this.emitFamilyNotice(
          tx,
          'UNPLACED_MEMBER_PLACED',
          'UNPLACED_MEMBERSHIP',
          placed.id,
          actor.id,
          [user.id],
        );
      }
  }

  // ---------------------------------------------------------------------------
  // Part B: Step-by-step relation path (proposes missing people via change_requests only)
  // ---------------------------------------------------------------------------

  async savePathDraft(actor: AuthenticatedUser, body: unknown): Promise<RelationPathDraftDto> {
    member(actor);
    allowedFields(body, ['draftId', 'targetName', 'steps']);
    const input = body as Record<string, unknown>;
    const draftId = input.draftId === undefined ? null : uuid(input.draftId, 'draft').toLowerCase();
    const targetName = cleanOptionalText(input.targetName, 120);
    const steps = normalizePathSteps(input.steps, false);

    return this.db.transaction(async (tx) => {
      const inviter = await this.requireLinkedAdultMember(tx, actor.id);
      const behind = await branchHidden(tx, actor.id);
      await this.assertPathPeopleVisible(tx, actor.id, inviter.familyId, steps, behind.persons);

      let row: DraftRow | undefined;
      if (draftId) {
        row = (await tx.query<DraftRow>(
          `UPDATE relation_path_drafts
              SET target_name = $2, steps = $3::jsonb, updated_at = CURRENT_TIMESTAMP
            WHERE id = $1 AND author_user_id = $4 AND status = 'DRAFT'
            RETURNING *`,
          [draftId, targetName, JSON.stringify(steps), actor.id],
        )).rows[0];
        if (!row) throw new NotFoundException('Draft not found');
      } else {
        row = (await tx.query<DraftRow>(
          `INSERT INTO relation_path_drafts (family_id, author_user_id, author_person_id, target_name, steps, status)
           VALUES ($1, $2, $3, $4, $5::jsonb, 'DRAFT') RETURNING *`,
          [inviter.familyId, actor.id, inviter.personId, targetName, JSON.stringify(steps)],
        )).rows[0];
      }
      return this.toDraftDto(row);
    });
  }

  async listPathDrafts(actor: AuthenticatedUser): Promise<RelationPathDraftDto[]> {
    member(actor);
    return this.db.transaction(async (tx) => {
      const behind = await branchHidden(tx, actor.id);
      const rows = (await tx.query<DraftRow>(
        `SELECT * FROM relation_path_drafts
          WHERE author_user_id = $1 AND status <> 'CANCELLED'
          ORDER BY updated_at DESC LIMIT 30`,
        [actor.id],
      )).rows;
      return rows
        .filter((r) => !(r.steps ?? []).some((s) => s.personId && behind.persons.includes(s.personId)))
        .map((r) => this.toDraftDto(r));
    });
  }

  /**
   * Submits ONLY the missing people in the path as normal genealogy_change_requests.
   * Never writes to `persons`, `parent_links`, or `spouse_links` directly.
   * Any forgotten/blank name is stored explicitly as "Name not known" / "नाम थाहा छैन".
   */
  async submitPath(
    actor: AuthenticatedUser,
    body: unknown,
    forcedUnplacedId?: string,
  ): Promise<RelationPathDraftDto> {
    member(actor);
    allowedFields(body, ['draftId', 'targetName', 'steps']);
    const input = body as Record<string, unknown>;
    const draftId = input.draftId === undefined ? null : uuid(input.draftId, 'draft').toLowerCase();
    const targetName = cleanOptionalText(input.targetName, 120);
    const steps = normalizePathSteps(input.steps, true);

    return identityTransaction(this.db, async (tx) => {
      // Placing somebody may change the tree at once: the tree is then held before any row.
      if (forcedUnplacedId) await this.graph.acquireGraphMutationLock(tx);
      const inviter = await this.requireLinkedAdultMember(tx, actor.id);
      const behind = await branchHidden(tx, actor.id);
      await this.assertPathPeopleVisible(tx, actor.id, inviter.familyId, steps, behind.persons);

      // Anchor missing proposals to the last existing person in the path, or the author if none listed.
      let anchorPersonId = inviter.personId;
      let lastExistingIndex = -1;
      for (let i = 0; i < steps.length; i++) {
        if (steps[i].isInTree && steps[i].personId) {
          anchorPersonId = steps[i].personId!;
          lastExistingIndex = i;
        }
      }

      const missingSteps = steps
        .map((step, index) => ({ step, index }))
        .filter(({ step, index }) => !step.isInTree && index > lastExistingIndex);

      let waiting: UnplacedRow | undefined;
      if (forcedUnplacedId) {
        waiting = (await tx.query<UnplacedRow>(
          'SELECT * FROM unplaced_memberships WHERE id = $1 FOR UPDATE', [forcedUnplacedId],
        )).rows[0];
        if (waiting?.family_id !== inviter.familyId) throw new NotFoundException('Unplaced member not found');
        await holdFamilyAdmins(tx, inviter.familyId);
      }
      // A brother or sister is a child of the parent, never a child of the person named before.
      if (missingSteps.some(({ step }) => step.relation === 'SELF')) {
        throw new BadRequestException('Only people already in the tree can be yourself');
      }
      if (missingSteps.some(({ step }, at) => step.relation === 'SIBLING' && at > 0)) throw this.siblingNeedsParent();
      if (missingSteps[0]?.step.relation === 'SIBLING') {
        anchorPersonId = await this.parentForSibling(tx, actor.id, anchorPersonId);
      }

      // Ensure a draft row exists for linking the change requests together.
      let draft: DraftRow;
      if (draftId) {
        const updated = (await tx.query<DraftRow>(
          `UPDATE relation_path_drafts
              SET target_name = $2, steps = $3::jsonb, unplaced_id = COALESCE($5, unplaced_id), updated_at = CURRENT_TIMESTAMP
            WHERE id = $1 AND author_user_id = $4 AND status = 'DRAFT'
            RETURNING *`,
          [draftId, targetName, JSON.stringify(steps), actor.id, forcedUnplacedId ?? null],
        )).rows[0];
        if (!updated) throw new NotFoundException('Draft not found');
        draft = updated;
      } else {
        draft = (await tx.query<DraftRow>(
          `INSERT INTO relation_path_drafts (family_id, author_user_id, author_person_id, target_name, steps, status, unplaced_id)
           VALUES ($1, $2, $3, $4, $5::jsonb, 'DRAFT', $6) RETURNING *`,
          [inviter.familyId, actor.id, inviter.personId, targetName, JSON.stringify(steps), forcedUnplacedId ?? null],
        )).rows[0];
      }

      const anchorVersion = (await tx.query<{ version: number }>(
        'SELECT version FROM persons WHERE id = $1',
        [anchorPersonId],
      )).rows[0]?.version ?? 1;

      const changeRequestIds: string[] = [];
      let previousRequestId: string | null = null;
      for (const { step, index } of missingSteps) {
        const nameUnknown = !step.name || step.name.trim().length === 0;
        const requestType = changeRequestTypeForStep(step.relation);
        const proposedChanges: Record<string, unknown> = {
          primaryNameEnglish: nameUnknown ? UNKNOWN_NAME_EN : step.name,
          primaryNameNepali: nameUnknown ? UNKNOWN_NAME_NE : step.name,
          nameUnknown,
          relationPathDraftId: draft.id,
          relationPathStepIndex: index,
          relationPathStepRelation: step.relation,
          ...(step.relationLabel ? { relationLabel: step.relationLabel } : {}),
          ...(step.gender ? { gender: step.gender } : {}),
          ...(forcedUnplacedId ? { unplacedMembershipId: forcedUnplacedId } : {}),
        };
        const reason = nameUnknown
          ? 'Step-by-step relation path: name not known yet (fill in later)'
          : `Step-by-step relation path: step ${index + 1} of ${steps.length}`;

        const isFirst = previousRequestId === null;
        // The same limit and repeat check as an addition sent the ordinary way.
        await this.familyAdd.assertUnderLimit(tx, actor.id);
        if (isFirst) await this.familyAdd.assertNotWaiting(tx, actor.id, requestType, anchorPersonId, proposedChanges);
        const crId = (await tx.query<{ id: string }>(
          `INSERT INTO genealogy_change_requests
             (target_person_id, requester_user_id, request_type, status, waits_for_id, base_version, version, proposed_changes, reason)
           VALUES ($1, $2, $3, $4, $5, $6, 1, $7::jsonb, $8)
           RETURNING id`,
          [
            isFirst ? anchorPersonId : null,
            actor.id,
            requestType,
            isFirst ? 'PENDING' : 'ON_HOLD',
            previousRequestId,
            isFirst ? anchorVersion : 0,
            JSON.stringify(proposedChanges),
            reason,
          ],
        )).rows[0].id;
        changeRequestIds.push(crId);
        previousRequestId = crId;
      }

      const submitted = (await tx.query<DraftRow>(
        `UPDATE relation_path_drafts
            SET status = 'SUBMITTED', change_request_ids = $2::uuid[], updated_at = CURRENT_TIMESTAMP
          WHERE id = $1 RETURNING *`,
        [draft.id, changeRequestIds],
      )).rows[0];

      await this.audit.recordAuditIntent(
        {
          action: 'RELATION_PATH_SUBMITTED',
          entityType: 'RELATION_PATH_DRAFT',
          entityId: draft.id,
          actorId: actor.id,
          newValue: {
            familyId: inviter.familyId,
            missingCount: changeRequestIds.length,
            changeRequestIds,
            unplacedId: forcedUnplacedId ?? null,
          },
        },
        tx,
      );

      // Placing somebody: the last person of the path is who they are. With nobody else to confirm, that is done now.
      const last = missingSteps[missingSteps.length - 1];
      if (waiting && last?.index === steps.length - 1 && (waiting.status === 'WAITING' || waiting.status === 'MIT_FRIEND')
          && (await this.placeAlone(tx, actor, inviter.personId, waiting, changeRequestIds))) {
        return { ...this.toDraftDto(submitted), joined: true };
      }

      return this.toDraftDto(submitted);
    });
  }

  /**
   * Adds the missing people and gives the waiting account the last of them, when nobody else could check either.
   * Otherwise nothing is changed and the requests wait as before.
   */
  private async placeAlone(
    tx: PoolClient, actor: AuthenticatedUser, actorPersonId: string, waiting: UnplacedRow, changeRequestIds: string[],
  ): Promise<boolean> {
    const reviewers = await additionReviewers(tx, changeRequestIds[0]);
    const may = (others: string[]) => mayDecideAlone(tx, {
      actorId: actor.id, applicantId: waiting.account_id, familyId: waiting.family_id, others,
    });
    if (!(await may(reviewers))) return false;

    await tx.query('SAVEPOINT place_alone');
    const made = await this.familyAdd.applyDecidedAlone(tx, changeRequestIds, actor.id, waiting.account_id);
    const personId = made[made.length - 1];
    // Somebody close to the new record, who has an account, could still say yes.
    if (!(await may([...reviewers, ...(await this.secondYesCandidates(tx, waiting.family_id, personId))]))) {
      await tx.query('ROLLBACK TO SAVEPOINT place_alone');
      return false;
    }
    const join = (await tx.query<DistantJoinRow>(
      `INSERT INTO distant_relative_joins
         (family_id, target_person_id, inviter_user_id, inviter_person_id, relation_path, way, token_hash,
          status, expires_at, opened_by, opened_at, inviter_confirmed_at, source_unplaced_id, decided_alone)
       VALUES ($1, $2, $3, $4, '[]'::jsonb, 'LINK', $5, 'WAITING_SECOND',
               CURRENT_TIMESTAMP + make_interval(days => $6), $7, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, $8, TRUE)
       RETURNING *`,
      [waiting.family_id, personId, actor.id, actorPersonId, hashToken(randomBytes(32).toString('base64url')),
        DISTANT_INVITE_DAYS, waiting.account_id, waiting.id],
    )).rows[0];
    await this.completeJoin(tx, actor, join, true, made);
    return true;
  }

  /**
   * Said to the admin before the tap: would their yes be enough? With a person, for placing on that record;
   * without one, for adding with relatives.
   */
  async placingAlone(actor: AuthenticatedUser, rawUnplacedId: string, rawPersonId?: string): Promise<{ alone: boolean }> {
    member(actor);
    const id = uuid(rawUnplacedId, 'unplaced').toLowerCase();
    const personId = rawPersonId ? uuid(rawPersonId, 'personId').toLowerCase() : null;
    return this.db.transaction(async (tx) => {
      const row = (await tx.query<UnplacedRow>('SELECT * FROM unplaced_memberships WHERE id = $1', [id])).rows[0];
      if (!row) throw new NotFoundException('Unplaced member not found');
      await this.assertCanAdminUnplaced(tx, actor, row);
      if (personId && !(await this.links.visiblePeople(tx, actor.id, [personId])).has(personId)) {
        throw new NotFoundException('Person not found');
      }
      const others = await this.secondYesCandidates(tx, row.family_id, personId ?? NOBODY);
      return { alone: await mayDecideAlone(tx, { actorId: actor.id, applicantId: row.account_id, familyId: row.family_id, others }) };
    });
  }

  // ---------------------------------------------------------------------------
  // Part C: "Place not known yet"
  // ---------------------------------------------------------------------------

  async issueUnplacedInvite(
    actor: AuthenticatedUser,
    body: unknown,
  ): Promise<{ id: string; token: string; kind: UnplacedInviteKind; expiresAt: string }> {
    member(actor);
    allowedFields(body, ['kind']);
    const rawKind = (body as { kind?: unknown } | undefined)?.kind;
    const kind: UnplacedInviteKind = rawKind === undefined ? 'NEEDS_PLACE' : (rawKind as UnplacedInviteKind);
    if (!VALID_UNPLACED_KINDS.has(kind)) {
      throw new BadRequestException('Choose NEEDS_PLACE or MIT_FRIEND');
    }

    const token = randomBytes(32).toString('base64url');
    return identityTransaction(this.db, async (tx) => {
      await tx.query("SELECT pg_advisory_xact_lock(hashtextextended('unplaced-invite:' || $1, 0))", [actor.id]);
      const inviter = await this.requireLinkedAdultMember(tx, actor.id);
      await assertNotOnTrial(tx, actor.id);

      await this.assertUnderUnplacedLimit(tx, actor.id, kind);

      const row = (await tx.query<UnplacedInviteRow & { expires_at: Date }>(
        `INSERT INTO unplaced_invites (family_id, inviter_user_id, inviter_person_id, token_hash, kind, status, expires_at)
         VALUES ($1, $2, $3, $4, $5, 'OPEN', CURRENT_TIMESTAMP + make_interval(days => $6))
         RETURNING id, family_id, inviter_user_id, inviter_person_id, kind, status, expires_at`,
        [inviter.familyId, actor.id, inviter.personId, hashToken(token), kind, UNPLACED_INVITE_DAYS],
      )).rows[0];

      await this.audit.recordAuditIntent(
        {
          action: 'UNPLACED_INVITE_ISSUED',
          entityType: 'UNPLACED_INVITE',
          entityId: row.id,
          actorId: actor.id,
          newValue: { familyId: inviter.familyId, kind },
        },
        tx,
      );

      return { id: row.id, token, kind, expiresAt: iso(row.expires_at) };
    });
  }

  /**
   * Adult accepts an invite without a tree place.
   * - Under 18 (or unknown age) is refused.
   * - Creates NO `persons` row, NO `family_memberships` row, NO family role.
   * - Enforces max 5 waiting per inviter under lock.
   */
  async acceptUnplacedInvite(actor: AuthenticatedUser, body: unknown): Promise<UnplacedMeDto> {
    allowedFields(body, ['token', 'note']);
    const input = body as { token?: unknown; note?: unknown };
    const token = input.token;
    if (typeof token !== 'string' || !TOKEN_PATTERN.test(token)) {
      throw new NotFoundException({ errorCode: 'UNPLACED_INVITE_UNAVAILABLE', message: 'This invitation does not work any more.' });
    }
    const note = cleanOptionalText(input.note, 300);

    const createdId = await identityTransaction(this.db, async (tx) => {
      const invite = (await tx.query<UnplacedInviteRow>(
        'SELECT * FROM unplaced_invites WHERE token_hash = $1 FOR UPDATE',
        [hashToken(token)],
      )).rows[0];
      if (!invite || invite.status !== 'OPEN' || new Date(invite.expires_at).getTime() <= Date.now()) {
        throw new NotFoundException({ errorCode: 'UNPLACED_INVITE_UNAVAILABLE', message: 'This invitation does not work any more.' });
      }
      if (invite.inviter_user_id === actor.id) {
        throw new ForbiddenException({ errorCode: 'CANNOT_ACCEPT_OWN_INVITE', message: 'You cannot accept your own invitation.' });
      }
      if (!(await this.isInviterActiveInFamily(tx, invite.inviter_user_id, invite.family_id))) {
        throw new NotFoundException({ errorCode: 'UNPLACED_INVITE_UNAVAILABLE', message: 'This invitation does not work any more.' });
      }
      if (await this.isBlocked(tx, actor.id, invite.inviter_user_id)) {
        throw new NotFoundException({ errorCode: 'UNPLACED_INVITE_UNAVAILABLE', message: 'This invitation does not work any more.' });
      }

      await tx.query("SELECT pg_advisory_xact_lock(hashtextextended('unplaced-invite:' || $1, 0))", [invite.inviter_user_id]);

      const account = await this.loadAccountStatus(tx, actor.id, true);
      if (!account?.is_active || account.is_suspended || account.deleted_at) {
        throw new ForbiddenException('Active account required');
      }
      if (!account.verified) {
        throw new ForbiddenException('Verify your email or phone first');
      }
      if (account.person_id) {
        throw new ConflictException({ errorCode: 'ALREADY_IN_FAMILY', message: 'You already have a place in a family tree.' });
      }

      // Hard rule: under 18 never joins without a place (unknown age is also refused safely).
      const minor = isMinor((await loadAccountBirthDate(tx, actor.id)).birthDate, todayInNepal());
      if (minor === true) {
        throw new ForbiddenException({
          errorCode: 'MINOR_NOT_ALLOWED',
          message: 'People under 18 can only join through close family.',
        });
      }
      if (minor === null) {
        throw new ForbiddenException({
          errorCode: 'ADULT_AGE_NOT_KNOWN',
          message: 'Your birth date is needed before joining without a place.',
        });
      }

      const existing = (await tx.query<{ id: string }>(
        `SELECT id FROM unplaced_memberships
          WHERE account_id = $1 AND status IN ('WAITING', 'MIT_FRIEND')`,
        [actor.id],
      )).rows[0];
      if (existing) {
        throw new ConflictException({ errorCode: 'ALREADY_UNPLACED', message: 'You are already waiting for a place.' });
      }

      const status: UnplacedStatus = invite.kind === 'MIT_FRIEND' ? 'MIT_FRIEND' : 'WAITING';
      await this.assertUnderUnplacedLimit(tx, invite.inviter_user_id, invite.kind, invite.id);

      let inserted: { id: string };
      try {
        inserted = (await tx.query<{ id: string }>(
          `INSERT INTO unplaced_memberships (family_id, account_id, inviter_user_id, inviter_person_id, status, note)
           VALUES ($1, $2, $3, $4, $5, $6) RETURNING id`,
          [invite.family_id, actor.id, invite.inviter_user_id, invite.inviter_person_id, status, note],
        )).rows[0];
      } catch (err) {
        if ((err as { code?: string })?.code === '23505') {
          throw new ConflictException({ errorCode: 'ALREADY_UNPLACED', message: 'You are already waiting for a place.' });
        }
        throw err;
      }

      await tx.query(
        `UPDATE unplaced_invites SET status = 'USED', used_by = $2, used_at = CURRENT_TIMESTAMP WHERE id = $1`,
        [invite.id, actor.id],
      );

      await this.audit.recordAuditIntent(
        {
          action: 'UNPLACED_JOINED',
          entityType: 'UNPLACED_MEMBERSHIP',
          entityId: inserted.id,
          actorId: actor.id,
          newValue: { familyId: invite.family_id, inviterUserId: invite.inviter_user_id, status },
        },
        tx,
      );

      const admins = await this.unplacedAdminRecipients(tx, invite.family_id, invite.inviter_user_id, invite.inviter_person_id, actor.id);
      await this.emitFamilyNotice(tx, 'UNPLACED_MEMBER_WAITING', 'UNPLACED_MEMBERSHIP', inserted.id, actor.id, admins);

      return inserted.id;
    });

    return this.unplacedMe(actor, createdId);
  }

  async unplacedMe(actor: AuthenticatedUser, knownId?: string): Promise<UnplacedMeDto> {
    return this.db.transaction(async (tx) => {
      const row = (await tx.query<{
        id: string;
        family_id: string;
        family_name_ne: string | null;
        family_name_en: string | null;
        viewer_name: string;
        inviter_user_id: string;
        inviter_person_id: string | null;
        inviter_name_ne: string | null;
        inviter_name_en: string | null;
        inviter_available: boolean;
        status: UnplacedStatus;
        created_at: Date;
      }>(
        `SELECT u.id, u.family_id,
                f.name_nepali AS family_name_ne,
                f.name_english AS family_name_en,
                ${accountNameSql('me')} AS viewer_name,
                u.inviter_user_id,
                u.inviter_person_id,
                CASE WHEN u.inviter_person_id IS NOT NULL THEN ${nameSql('u.inviter_person_id', 'ne')} ELSE ${accountNameSql('inv')} END AS inviter_name_ne,
                CASE WHEN u.inviter_person_id IS NOT NULL THEN ${nameSql('u.inviter_person_id', 'en')} ELSE ${accountNameSql('inv')} END AS inviter_name_en,
                (inv.is_active AND NOT inv.is_suspended AND inv.deleted_at IS NULL
                 AND EXISTS (SELECT 1 FROM family_memberships fm WHERE fm.account_id = inv.id AND fm.family_id = u.family_id AND fm.status = 'ACTIVE')) AS inviter_available,
                u.status,
                u.created_at
           FROM unplaced_memberships u
           JOIN families f ON f.id = u.family_id
           JOIN user_accounts me ON me.id = u.account_id
           JOIN user_accounts inv ON inv.id = u.inviter_user_id
          WHERE u.account_id = $1
            AND u.status IN ('WAITING', 'MIT_FRIEND')
            AND ($2::uuid IS NULL OR u.id = $2::uuid)
          ORDER BY u.created_at DESC LIMIT 1`,
        [actor.id, knownId ?? null],
      )).rows[0];

      if (!row) throw new NotFoundException({ errorCode: 'UNPLACED_NOT_FOUND', message: 'Not waiting for a place.' });

      const inviterBlocked = await this.isBlocked(tx, actor.id, row.inviter_user_id);
      const invites = await this.loadInvitedItems(tx, actor.id, row.family_id);
      return {
        id: row.id,
        familyId: row.family_id,
        familyNameNe: row.family_name_ne,
        familyNameEn: row.family_name_en,
        viewerName: row.viewer_name,
        inviterUserId: row.inviter_user_id,
        inviterNameNe: row.inviter_name_ne,
        inviterNameEn: row.inviter_name_en,
        inviterAvailable: row.inviter_available && !inviterBlocked,
        status: row.status,
        inviteCount: invites.length,
        createdAt: iso(row.created_at),
      };
    });
  }

  /** Only posts and events where this unplaced member was explicitly invited by name. */
  async unplacedMyInvites(actor: AuthenticatedUser): Promise<{ items: UnplacedInvitedItemDto[] }> {
    return this.db.transaction(async (tx) => {
      const row = await this.requireActiveUnplaced(tx, actor.id);
      return { items: await this.loadInvitedItems(tx, actor.id, row.family_id) };
    });
  }

  /** Member invites an unplaced member of the same family by name to a specific post. */
  async inviteUnplacedToPost(actor: AuthenticatedUser, rawPostId: string, body: unknown): Promise<{ invited: true }> {
    member(actor);
    const postId = uuid(rawPostId, 'post').toLowerCase();
    allowedFields(body, ['unplacedId', 'accountId']);
    const input = body as { unplacedId?: unknown; accountId?: unknown };
    const unplacedId = input.unplacedId !== undefined ? uuid(input.unplacedId, 'unplacedId').toLowerCase() : null;
    const accountId = input.accountId !== undefined ? uuid(input.accountId, 'accountId').toLowerCase() : null;
    if (!unplacedId && !accountId) {
      throw new BadRequestException('Provide unplacedId');
    }

    return this.db.transaction(async (tx) => {
      const post = (await tx.query<{ id: string; family_id: string; author_user_id: string; status: string }>(
        'SELECT id, family_id, author_user_id, status FROM community_posts WHERE id = $1',
        [postId],
      )).rows[0];
      if (!post || post.status !== 'PUBLISHED') {
        throw new NotFoundException('Post not found');
      }
      const behind = await branchHidden(tx, actor.id);
      if (behind.accounts.includes(post.author_user_id)) {
        throw new NotFoundException('Post not found');
      }
      if (post.author_user_id !== actor.id && !(await this.isFamilyAdmin(tx, actor, post.family_id))) {
        throw new ForbiddenException('Only the author or a family admin can invite to this post');
      }
      const target = (await tx.query<{ id: string; account_id: string; inviter_user_id: string; inviter_person_id: string | null }>(
        unplacedId
          ? `SELECT id, account_id, inviter_user_id, inviter_person_id FROM unplaced_memberships
              WHERE id = $1 AND family_id = $2 AND status IN ('WAITING', 'MIT_FRIEND')`
          : `SELECT id, account_id, inviter_user_id, inviter_person_id FROM unplaced_memberships
              WHERE account_id = $1 AND family_id = $2 AND status IN ('WAITING', 'MIT_FRIEND')`,
        [unplacedId ?? accountId, post.family_id],
      )).rows[0];
      if (!target) {
        throw new NotFoundException('Member not found');
      }
      if ((target.inviter_person_id && behind.persons.includes(target.inviter_person_id)) || behind.accounts.includes(target.inviter_user_id)) {
        throw new NotFoundException('Member not found');
      }
      await tx.query(
        `INSERT INTO post_direct_invites (post_id, invited_user_id, invited_by)
         VALUES ($1, $2, $3) ON CONFLICT (post_id, invited_user_id) DO NOTHING`,
        [postId, target.account_id, actor.id],
      );
      return { invited: true as const };
    });
  }

  /**
   * Lists one chat thread per person who can or has written to this unplaced member:
   * their inviter (labelled INVITER) and each family admin who has written (labelled FAMILY_ADMIN).
   * Threads are never mixed together.
   */
  async listUnplacedMyChats(actor: AuthenticatedUser): Promise<{ threads: UnplacedChatThreadDto[] }> {
    return this.db.transaction(async (tx) => {
      const row = await this.requireActiveUnplaced(tx, actor.id);
      const behind = await branchHidden(tx, actor.id);
      const inviterActive = await this.isInviterActiveInFamily(tx, row.inviter_user_id, row.family_id);

      const convs = (await tx.query<{
        id: string;
        other_user_id: string;
        last_text: string | null;
        last_at: Date | null;
        message_count: number;
      }>(
        `SELECT c.id,
                other.user_id AS other_user_id,
                (SELECT m.message_text FROM chat_messages m
                  WHERE m.conversation_id = c.id AND m.deleted_at IS NULL
                  ORDER BY m.sequence DESC, m.created_at DESC LIMIT 1) AS last_text,
                (SELECT m.created_at FROM chat_messages m
                  WHERE m.conversation_id = c.id AND m.deleted_at IS NULL
                  ORDER BY m.sequence DESC, m.created_at DESC LIMIT 1) AS last_at,
                (SELECT count(*)::int FROM chat_messages m
                  WHERE m.conversation_id = c.id AND m.deleted_at IS NULL) AS message_count
           FROM chat_conversations c
           JOIN chat_participants mine ON mine.conversation_id = c.id AND mine.user_id = $1
           JOIN chat_participants other ON other.conversation_id = c.id AND other.user_id <> $1
          WHERE c.direct_key LIKE 'unplaced:' || $2::text || ':%'
          ORDER BY COALESCE(
            (SELECT m.created_at FROM chat_messages m
              WHERE m.conversation_id = c.id AND m.deleted_at IS NULL
              ORDER BY m.sequence DESC, m.created_at DESC LIMIT 1),
            c.updated_at
          ) DESC`,
        [actor.id, row.id],
      )).rows;

      const candidates = new Map<string, {
        conversationId: string | null;
        role: UnplacedChatCounterpartRole;
        lastMessageText: string | null;
        lastMessageAt: string | null;
        messageCount: number;
        writerActive: boolean;
      }>();

      for (const c of convs) {
        const isInviter = c.other_user_id === row.inviter_user_id;
        candidates.set(c.other_user_id, {
          conversationId: c.id,
          role: isInviter ? 'INVITER' : 'FAMILY_ADMIN',
          lastMessageText: c.last_text,
          lastMessageAt: c.last_at ? iso(c.last_at) : null,
          messageCount: c.message_count,
          writerActive: isInviter ? inviterActive : row.status === 'WAITING',
        });
      }

      if (inviterActive && !candidates.has(row.inviter_user_id)) {
        candidates.set(row.inviter_user_id, {
          conversationId: null,
          role: 'INVITER',
          lastMessageText: null,
          lastMessageAt: null,
          messageCount: 0,
          writerActive: true,
        });
      }

      if (!inviterActive && row.status === 'WAITING' && ![...candidates.values()].some((c) => c.role === 'FAMILY_ADMIN')) {
        const fallback = await this.pickFallbackAdmin(tx, row);
        if (fallback && !candidates.has(fallback)) {
          candidates.set(fallback, {
            conversationId: null,
            role: 'FAMILY_ADMIN',
            lastMessageText: null,
            lastMessageAt: null,
            messageCount: 0,
            writerActive: true,
          });
        }
      }

      const threads: UnplacedChatThreadDto[] = [];
      for (const [otherUserId, meta] of candidates) {
        const names = await this.loadCounterpartNames(tx, otherUserId, meta.role === 'INVITER' ? row.inviter_person_id : null, behind);
        const block = await this.blockState(tx, actor.id, otherUserId);
        threads.push({
          threadKey: threadKeyFor(row.id, otherUserId, meta.role === 'INVITER'),
          conversationId: meta.conversationId,
          otherUserId,
          role: meta.role,
          nameNe: names.ne,
          nameEn: names.en,
          lastMessageText: meta.lastMessageText,
          lastMessageAt: meta.lastMessageAt,
          messageCount: meta.messageCount,
          blocked: block.blocked,
          blockedByMe: block.blockedByMe,
          canWrite: !block.blocked && meta.writerActive,
        });
      }

      threads.sort((a, b) => {
        if (a.role !== b.role) return a.role === 'INVITER' ? -1 : 1;
        return (b.lastMessageAt ?? '').localeCompare(a.lastMessageAt ?? '');
      });
      return { threads };
    });
  }

  /** Gets messages in the 1:1 chat between an unplaced member and one writer (inviter or family admin). */
  async getUnplacedChat(
    actor: AuthenticatedUser,
    rawUnplacedId?: string,
    rawWithUserId?: string,
  ): Promise<UnplacedChatDetailDto> {
    return this.db.transaction(async (tx) => {
      const withUserId = this.normalizeThreadSelector(rawWithUserId);
      const resolved = await this.resolveUnplacedChat(tx, actor, {
        rawUnplacedId,
        withUserId,
        allowBlocked: true,
        forWrite: false,
        createIfMissing: false,
      });
      const msgs = resolved.conversationId
        ? (await tx.query<{ id: string; sender_id: string; message_text: string; created_at: Date }>(
            `SELECT id, sender_id, message_text, created_at
               FROM chat_messages
              WHERE conversation_id = $1 AND deleted_at IS NULL
              ORDER BY sequence ASC, created_at ASC LIMIT 200`,
            [resolved.conversationId],
          )).rows
        : [];
      return {
        threadKey: resolved.threadKey,
        conversationId: resolved.conversationId,
        otherUserId: resolved.otherUserId,
        otherRole: resolved.otherRole,
        otherNameNe: resolved.otherNameNe,
        otherNameEn: resolved.otherNameEn,
        blocked: resolved.blocked,
        blockedByMe: resolved.blockedByMe,
        canWrite: resolved.canWrite,
        messages: msgs.map((m) => ({
          id: m.id,
          senderId: m.sender_id,
          isMine: m.sender_id === actor.id,
          text: m.message_text,
          createdAt: iso(m.created_at),
        })),
      };
    });
  }

  async sendUnplacedChat(
    actor: AuthenticatedUser,
    body: unknown,
    rawUnplacedId?: string,
    quotaError?: Error,
  ): Promise<UnplacedChatMessageDto> {
    allowedFields(body, rawUnplacedId ? ['text', 'clientMessageId'] : ['text', 'clientMessageId', 'withUserId']);
    const input = body as { text?: unknown; clientMessageId?: unknown; withUserId?: unknown };
    const text = textField(input.text, 'Message', 2000);
    const clientMessageId = input.clientMessageId === undefined
      ? null
      : uuid(input.clientMessageId, 'clientMessageId').toLowerCase();
    const withUserId = this.normalizeThreadSelector(input.withUserId);

    return this.db.transaction(async (tx) => {
      const resolved = await this.resolveUnplacedChat(tx, actor, {
        rawUnplacedId,
        withUserId,
        allowBlocked: false,
        forWrite: true,
        createIfMissing: true,
      });
      if (quotaError) {
        const prior = clientMessageId ? (await tx.query<{ id: string; sender_id: string; message_text: string; created_at: Date }>(
          'SELECT id,sender_id,message_text,created_at FROM chat_messages WHERE conversation_id=$1 AND sender_id=$2 AND client_message_id=$3',
          [resolved.conversationId, actor.id, clientMessageId],
        )).rows[0] : undefined;
        if (!prior) throw quotaError;
        return { id: prior.id, senderId: prior.sender_id, isMine: true, text: prior.message_text, createdAt: iso(prior.created_at) };
      }
      const inserted = (await tx.query<{ id: string; sender_id: string; message_text: string; created_at: Date }>(
        `INSERT INTO chat_messages (conversation_id, sender_id, message_text, client_message_id)
         VALUES ($1, $2, $3, COALESCE($4::uuid, uuid_generate_v4()))
         ON CONFLICT (conversation_id, sender_id, client_message_id) WHERE client_message_id IS NOT NULL
         DO UPDATE SET message_text = chat_messages.message_text
         RETURNING id, sender_id, message_text, created_at`,
        [resolved.conversationId, actor.id, text, clientMessageId],
      )).rows[0];
      await tx.query('UPDATE chat_conversations SET updated_at = CURRENT_TIMESTAMP WHERE id = $1', [resolved.conversationId]);
      return {
        id: inserted.id,
        senderId: inserted.sender_id,
        isMine: true,
        text: inserted.message_text,
        createdAt: iso(inserted.created_at),
      };
    });
  }

  /** Blocks the counterpart of an unplaced chat using the shared ChatService.applyBlock function. */
  async blockUnplacedChat(
    actor: AuthenticatedUser,
    rawUnplacedId?: string,
    body?: unknown,
  ): Promise<{ success: true }> {
    const input = (body ?? {}) as { withUserId?: unknown };
    allowedFields(input, rawUnplacedId ? [] : ['withUserId']);
    const withUserId = this.normalizeThreadSelector(input.withUserId);
    const otherUserId = await this.db.transaction(async (tx) => {
      const resolved = await this.resolveUnplacedChat(tx, actor, {
        rawUnplacedId,
        withUserId,
        allowBlocked: true,
        forWrite: false,
        createIfMissing: false,
      });
      return resolved.otherUserId;
    });
    return this.chat.applyBlock(actor.id, otherUserId);
  }

  /** Unblocks the counterpart of an unplaced chat (removes only caller's own block). */
  async unblockUnplacedChat(
    actor: AuthenticatedUser,
    rawUnplacedId?: string,
    body?: unknown,
  ): Promise<{ success: true }> {
    const input = (body ?? {}) as { withUserId?: unknown };
    allowedFields(input, rawUnplacedId ? [] : ['withUserId']);
    const withUserId = this.normalizeThreadSelector(input.withUserId);
    const otherUserId = await this.db.transaction(async (tx) => {
      const resolved = await this.resolveUnplacedChat(tx, actor, {
        rawUnplacedId,
        withUserId,
        allowBlocked: true,
        forWrite: false,
        createIfMissing: false,
      });
      return resolved.otherUserId;
    });
    return this.chat.removeBlock(actor.id, otherUserId);
  }

  /** Reports a message in an unplaced chat using the shared ChatService.insertMessageReport function. */
  async reportUnplacedChatMessage(
    actor: AuthenticatedUser,
    rawMessageId: string,
    body: unknown,
    rawUnplacedId?: string,
  ): Promise<{ id?: string; status?: string; alreadyReported: boolean }> {
    const messageId = uuid(rawMessageId, 'message').toLowerCase();
    allowedFields(body, rawUnplacedId ? ['reason'] : ['reason', 'withUserId']);
    const input = body as { reason?: unknown; withUserId?: unknown };
    const withUserId = this.normalizeThreadSelector(input.withUserId);
    return this.db.transaction(async (tx) => {
      const resolved = await this.resolveUnplacedChat(tx, actor, {
        rawUnplacedId,
        withUserId,
        allowBlocked: true,
        forWrite: false,
        createIfMissing: false,
      });
      if (!resolved.conversationId) {
        throw new NotFoundException('Visible message not found');
      }
      return this.chat.insertMessageReport(tx, resolved.conversationId, messageId, actor.id, { reason: input.reason });
    });
  }

  /** Unplaced member leaves on their own. */
  async unplacedLeave(actor: AuthenticatedUser): Promise<{ left: true }> {
    return identityTransaction(this.db, async (tx) => {
      const row = (await tx.query<UnplacedRow>(
        `SELECT * FROM unplaced_memberships
          WHERE account_id = $1 AND status IN ('WAITING', 'MIT_FRIEND')
          ORDER BY created_at DESC LIMIT 1 FOR UPDATE`,
        [actor.id],
      )).rows[0];
      if (!row) {
        const alreadyLeft = (await tx.query<{ id: string }>(
          `SELECT id FROM unplaced_memberships WHERE account_id = $1 AND status = 'LEFT' LIMIT 1`,
          [actor.id],
        )).rows[0];
        if (alreadyLeft) return { left: true as const };
        throw new NotFoundException({ errorCode: 'UNPLACED_NOT_FOUND', message: 'Not waiting for a place.' });
      }
      await tx.query(
        `UPDATE unplaced_memberships
            SET status = 'LEFT', ended_by = $2, ended_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
          WHERE id = $1`,
        [row.id, actor.id],
      );
      await tx.query(
        `UPDATE distant_relative_joins
            SET status = 'CANCELLED'
          WHERE source_unplaced_id = $1 AND status IN ('OPEN', 'WAITING_SECOND')`,
        [row.id],
      );
      await this.audit.recordAuditIntent(
        {
          action: 'UNPLACED_LEFT',
          entityType: 'UNPLACED_MEMBERSHIP',
          entityId: row.id,
          actorId: actor.id,
          newValue: { familyId: row.family_id },
        },
        tx,
      );
      return { left: true as const };
    });
  }

  /** Admin queue: list unplaced members of a family (or inviter's branch for branch admins). */
  async listUnplacedForAdmin(actor: AuthenticatedUser, rawFamilyId: string): Promise<UnplacedListAdminDto> {
    member(actor);
    const familyId = uuid(rawFamilyId, 'family').toLowerCase();
    return this.db.transaction(async (tx) => {
      const isFamilyAdmin = await this.isFamilyAdmin(tx, actor, familyId);
      const allowedBranchIds = isFamilyAdmin ? null : await this.branchAdminBranchesInFamily(tx, actor, familyId);
      if (!isFamilyAdmin && !allowedBranchIds?.length) {
        throw new ForbiddenException({ errorCode: 'ADMIN_REQUIRED', message: 'Only a family or branch admin can see this list.' });
      }

      const fam = (await tx.query<{ name_nepali: string | null; name_english: string | null }>(
        'SELECT name_nepali, name_english FROM families WHERE id = $1',
        [familyId],
      )).rows[0];
      if (!fam) throw new NotFoundException('Family not found');

      const behind = await branchHidden(tx, actor.id);
      const rows = (await tx.query<{
        id: string;
        family_id: string;
        account_id: string;
        name: string;
        inviter_user_id: string;
        inviter_person_id: string | null;
        inviter_branch_id: string | null;
        inviter_name_ne: string | null;
        inviter_name_en: string | null;
        status: UnplacedStatus;
        note: string | null;
        created_at: Date;
        days_ago: number;
      }>(
        `SELECT u.id, u.family_id, u.account_id,
                ${accountNameSql('acc')} AS name,
                u.inviter_user_id,
                u.inviter_person_id,
                ip.branch_id AS inviter_branch_id,
                CASE WHEN u.inviter_person_id IS NOT NULL THEN ${nameSql('u.inviter_person_id', 'ne')} ELSE ${accountNameSql('inv')} END AS inviter_name_ne,
                CASE WHEN u.inviter_person_id IS NOT NULL THEN ${nameSql('u.inviter_person_id', 'en')} ELSE ${accountNameSql('inv')} END AS inviter_name_en,
                u.status,
                u.note,
                u.created_at,
                GREATEST(0, FLOOR(EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP - u.created_at)) / 86400))::int AS days_ago
           FROM unplaced_memberships u
           JOIN user_accounts acc ON acc.id = u.account_id
           JOIN user_accounts inv ON inv.id = u.inviter_user_id
           LEFT JOIN persons ip ON ip.id = u.inviter_person_id
          WHERE u.family_id = $1
            AND u.status IN ('WAITING', 'MIT_FRIEND')
          ORDER BY (u.status = 'WAITING') DESC, u.created_at ASC`,
        [familyId],
      )).rows;

      const members: UnplacedMemberAdminDto[] = [];
      for (const r of rows) {
        if (r.inviter_person_id && behind.persons.includes(r.inviter_person_id)) continue;
        if (behind.accounts.includes(r.inviter_user_id)) continue;
        if (allowedBranchIds && (!r.inviter_branch_id || !allowedBranchIds.includes(r.inviter_branch_id))) continue;
        members.push({
          id: r.id,
          familyId: r.family_id,
          accountId: r.account_id,
          name: r.name,
          inviterUserId: r.inviter_user_id,
          inviterNameNe: r.inviter_name_ne,
          inviterNameEn: r.inviter_name_en,
          status: r.status,
          daysAgo: r.days_ago,
          note: r.note,
          createdAt: iso(r.created_at),
        });
      }

      return {
        familyId,
        familyNameNe: fam.name_nepali,
        familyNameEn: fam.name_english,
        members,
      };
    });
  }

  /**
   * Admin chooses "this is an existing person".
   * One person can have only one account; creates a distant_relative_joins request in WAITING_SECOND so Rule A applies.
   */
  async placeExisting(
    actor: AuthenticatedUser,
    rawUnplacedId: string,
    body: unknown,
  ): Promise<{ distantJoinId: string; status: 'WAITING_SECOND' | 'JOINED' }> {
    member(actor);
    const id = uuid(rawUnplacedId, 'unplaced').toLowerCase();
    allowedFields(body, ['personId']);
    const personId = uuid((body as { personId?: unknown }).personId, 'personId').toLowerCase();

    return identityTransaction(this.db, async (tx) => {
      // The tree first, then the rows: the order in which a change of the tree takes them.
      await this.graph.acquireGraphMutationLock(tx);
      const row = (await tx.query<UnplacedRow>(
        'SELECT * FROM unplaced_memberships WHERE id = $1 FOR UPDATE',
        [id],
      )).rows[0];
      if (!row) throw new NotFoundException('Unplaced member not found');
      await this.assertCanAdminUnplaced(tx, actor, row);
      await holdFamilyAdmins(tx, row.family_id);
      if (row.status !== 'WAITING' && row.status !== 'MIT_FRIEND') {
        throw new ConflictException({
          errorCode: 'UNPLACED_ALREADY_HANDLED',
          message: 'Another admin just handled this person. Refresh to check.',
        });
      }

      // Guard against two admins placing the same unplaced person simultaneously.
      const openProposal = (await tx.query<{ id: string }>(
        `SELECT id FROM distant_relative_joins
          WHERE source_unplaced_id = $1 AND status IN ('OPEN', 'WAITING_SECOND') LIMIT 1`,
        [row.id],
      )).rows[0];
      if (openProposal) {
        throw new ConflictException({
          errorCode: 'UNPLACED_ALREADY_HANDLED',
          message: 'Another admin just proposed a place for this person. Refresh to check.',
        });
      }

      const behind = await branchHidden(tx, actor.id);
      if (behind.persons.includes(personId)) {
        throw new NotFoundException('Person not found');
      }

      const person = (await tx.query<JoiningPerson & { family_id: string }>(
        'SELECT *, birth_date_ad::text AS birth_date_ad_text FROM persons WHERE id = $1 FOR UPDATE',
        [personId],
      )).rows[0];
      if (!person || person.family_id !== row.family_id) {
        throw new NotFoundException('Person not found');
      }
      // Membership is the live family-admin authority, even before its derived
      // branch role rows have been synchronized. The family and private-branch
      // checks above still apply to admins.
      if (!(await this.isFamilyAdmin(tx, actor, row.family_id))
        && !(await this.links.visiblePeople(tx, actor.id, [personId])).has(personId)) {
        throw new NotFoundException('Person not found');
      }
      if (person.is_claimed || person.claimed_user_id) {
        throw new ConflictException({
          errorCode: 'PERSON_ALREADY_CLAIMED',
          message: 'That spot already has an account.',
        });
      }
      assertPersonAvailable(person);
      this.assertNotChildRecord(person);
      await assertNoOpenClaim(tx, person.id, row.account_id);

      // Whoever proposes the place has said the first yes, so the second must come from somebody else.
      const inviterPersonId = (await tx.query<{ id: string }>(
        'SELECT p.id FROM user_accounts u JOIN persons p ON p.id = u.person_id WHERE u.id = $1 AND p.family_id = $2',
        [actor.id, row.family_id],
      )).rows[0]?.id ?? row.inviter_person_id;
      if (!inviterPersonId) throw new ForbiddenException('A linked member account is required');

      const alone = await this.decidesAlone(tx, actor.id, {
        family_id: row.family_id, target_person_id: personId, inviter_person_id: inviterPersonId, opened_by: row.account_id,
      });
      const secondYesIds = alone ? [] : await this.secondYesRecipients(
        tx,
        row.family_id,
        personId,
        actor.id,
        inviterPersonId,
        row.account_id,
      );
      if (!alone && secondYesIds.length === 0) {
        throw new ConflictException({
          errorCode: 'NO_SECOND_CONFIRMATION_PERSON',
          message: 'Somebody else must also confirm. Invite a second admin or a closer relative first.',
        });
      }

      const token = randomBytes(32).toString('base64url');
      const created = (await tx.query<DistantJoinRow>(
        `INSERT INTO distant_relative_joins
           (family_id, target_person_id, inviter_user_id, inviter_person_id, relation_path, way, token_hash,
            status, expires_at, opened_by, opened_at, inviter_confirmed_at, source_unplaced_id, decided_alone)
         VALUES ($1, $2, $3, $4, '[]'::jsonb, 'LINK', $5, 'WAITING_SECOND',
                 CURRENT_TIMESTAMP + make_interval(days => $6), $7, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, $8, $9)
         RETURNING *`,
        [
          row.family_id,
          personId,
          actor.id,
          inviterPersonId,
          hashToken(token),
          DISTANT_INVITE_DAYS,
          row.account_id,
          row.id,
          alone,
        ],
      )).rows[0];

      await this.audit.recordAuditIntent(
        {
          action: 'UNPLACED_PLACE_PROPOSED',
          entityType: 'UNPLACED_MEMBERSHIP',
          entityId: row.id,
          actorId: actor.id,
          newValue: { familyId: row.family_id, targetPersonId: personId, distantJoinId: created.id },
        },
        tx,
      );

      if (alone) {
        await this.completeJoin(tx, actor, created, true);
        return { distantJoinId: created.id, status: 'JOINED' as const };
      }
      await this.emitFamilyNotice(tx, 'DISTANT_SECOND_YES_NEEDED', 'DISTANT_RELATIVE_JOIN', created.id, actor.id, secondYesIds);

      return { distantJoinId: created.id, status: 'WAITING_SECOND' as const };
    });
  }

  /** Admin chooses "add with these relatives" (Rule B: proposes missing people via change_requests only). */
  async placePath(actor: AuthenticatedUser, rawUnplacedId: string, body: unknown): Promise<RelationPathDraftDto> {
    member(actor);
    const id = uuid(rawUnplacedId, 'unplaced').toLowerCase();
    await this.db.transaction(async (tx) => {
      const row = (await tx.query<UnplacedRow>('SELECT * FROM unplaced_memberships WHERE id = $1', [id])).rows[0];
      if (!row) throw new NotFoundException('Unplaced member not found');
      await this.assertCanAdminUnplaced(tx, actor, row);
      if (row.status !== 'WAITING' && row.status !== 'MIT_FRIEND') {
        throw new ConflictException({ errorCode: 'UNPLACED_ALREADY_HANDLED', message: 'Already handled.' });
      }
    });
    return this.submitPath(actor, body, id);
  }

  async markUnplacedMit(actor: AuthenticatedUser, rawUnplacedId: string, body: unknown): Promise<{ id: string; status: UnplacedStatus }> {
    member(actor);
    const id = uuid(rawUnplacedId, 'unplaced').toLowerCase();
    allowedFields(body, ['mitOrFriend']);
    const mitOrFriend = (body as { mitOrFriend?: unknown }).mitOrFriend;
    if (typeof mitOrFriend !== 'boolean') throw new BadRequestException('Choose true or false');

    return identityTransaction(this.db, async (tx) => {
      const row = (await tx.query<UnplacedRow>('SELECT * FROM unplaced_memberships WHERE id = $1 FOR UPDATE', [id])).rows[0];
      if (!row) throw new NotFoundException('Unplaced member not found');
      await this.assertCanAdminUnplaced(tx, actor, row);
      if (row.status !== 'WAITING' && row.status !== 'MIT_FRIEND') {
        throw new ConflictException({ errorCode: 'UNPLACED_ALREADY_HANDLED', message: 'Already handled.' });
      }
      const next: UnplacedStatus = mitOrFriend ? 'MIT_FRIEND' : 'WAITING';
      if (next !== row.status) {
        await tx.query("SELECT pg_advisory_xact_lock(hashtextextended('unplaced-invite:' || $1, 0))", [row.inviter_user_id]);
        await this.assertUnderUnplacedLimit(
          tx,
          row.inviter_user_id,
          next === 'MIT_FRIEND' ? 'MIT_FRIEND' : 'NEEDS_PLACE',
          undefined,
          row.id,
        );
      }
      await tx.query('UPDATE unplaced_memberships SET status = $2, updated_at = CURRENT_TIMESTAMP WHERE id = $1', [id, next]);
      await this.audit.recordAuditIntent(
        {
          action: 'UNPLACED_STATUS_CHANGED',
          entityType: 'UNPLACED_MEMBERSHIP',
          entityId: id,
          actorId: actor.id,
          oldValue: { status: row.status },
          newValue: { status: next },
        },
        tx,
      );
      return { id, status: next };
    });
  }

  async endUnplaced(actor: AuthenticatedUser, rawUnplacedId: string, body: unknown): Promise<{ id: string; status: 'ENDED' }> {
    member(actor);
    const id = uuid(rawUnplacedId, 'unplaced').toLowerCase();
    allowedFields(body, ['reason']);
    const reason = cleanOptionalText((body as { reason?: unknown } | undefined)?.reason, 300);

    return identityTransaction(this.db, async (tx) => {
      const row = (await tx.query<UnplacedRow>('SELECT * FROM unplaced_memberships WHERE id = $1 FOR UPDATE', [id])).rows[0];
      if (!row) throw new NotFoundException('Unplaced member not found');
      await this.assertCanAdminUnplaced(tx, actor, row);
      if (row.status === 'ENDED') return { id, status: 'ENDED' as const };
      if (row.status !== 'WAITING' && row.status !== 'MIT_FRIEND') {
        throw new ConflictException({ errorCode: 'UNPLACED_ALREADY_HANDLED', message: 'Already handled.' });
      }
      await tx.query(
        `UPDATE unplaced_memberships
            SET status = 'ENDED', ended_by = $2, ended_reason = $3, ended_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
          WHERE id = $1`,
        [id, actor.id, reason],
      );
      await tx.query(
        `UPDATE distant_relative_joins
            SET status = 'CANCELLED'
          WHERE source_unplaced_id = $1 AND status IN ('OPEN', 'WAITING_SECOND')`,
        [id],
      );
      await this.audit.recordAuditIntent(
        {
          action: 'UNPLACED_ENDED',
          entityType: 'UNPLACED_MEMBERSHIP',
          entityId: id,
          actorId: actor.id,
          newValue: { familyId: row.family_id },
        },
        tx,
      );
      return { id, status: 'ENDED' as const };
    });
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  private async loadAccountStatus(tx: PoolClient, accountId: string, lock = false): Promise<AccountStatusRow | undefined> {
    return (await tx.query<AccountStatusRow>(
      `SELECT u.id, u.person_id, u.is_active, u.is_suspended, u.deleted_at, u.unlinked_profile,
              (u.is_phone_verified OR u.created_by_qr_at IS NOT NULL
               OR EXISTS (SELECT 1 FROM account_email_identities e WHERE e.user_id = u.id AND e.verified_at IS NOT NULL)) AS verified
         FROM user_accounts u WHERE u.id = $1${lock ? ' FOR UPDATE' : ''}`,
      [accountId],
    )).rows[0];
  }

  private async requireLinkedAdultMember(tx: PoolClient, accountId: string): Promise<InviterIdentity> {
    const row = (await tx.query<{ person_id: string; family_id: string; branch_id: string | null }>(
      `SELECT p.id AS person_id, p.family_id, p.branch_id
         FROM user_accounts u
         JOIN persons p ON p.id = u.person_id AND p.claimed_user_id = u.id AND p.is_archived = FALSE
        WHERE u.id = $1 AND u.is_active = TRUE AND u.is_suspended = FALSE AND u.deleted_at IS NULL
          AND EXISTS (SELECT 1 FROM user_roles r WHERE r.user_id = u.id AND r.role NOT IN ('GUEST', 'REGISTERED_USER'))`,
      [accountId],
    )).rows[0];
    if (!row) throw new ForbiddenException('A linked member account is required');
    const minor = isMinor((await loadAccountBirthDate(tx, accountId)).birthDate, todayInNepal());
    if (minor === true) {
      throw new ForbiddenException({ errorCode: 'MINOR_NOT_ALLOWED', message: 'This action is available from age 18.' });
    }
    return { personId: row.person_id, familyId: row.family_id, branchId: row.branch_id };
  }

  private async assertPathPeopleVisible(
    tx: PoolClient,
    actorId: string,
    familyId: string,
    steps: RelationPathStepDto[],
    hiddenPersons: string[],
  ): Promise<void> {
    const ids = steps.map((s) => s.personId).filter((id): id is string => typeof id === 'string');
    if (!ids.length) return;
    for (const id of ids) {
      if (hiddenPersons.includes(id)) {
        throw new NotFoundException({ errorCode: 'PERSON_NOT_FOUND', message: 'Person not found' });
      }
    }
    const found = (await tx.query<{ id: string }>(
      'SELECT id FROM persons WHERE id = ANY($1::uuid[]) AND family_id = $2 AND is_archived = FALSE',
      [ids, familyId],
    )).rows;
    if (found.length !== new Set(ids).size) {
      throw new NotFoundException({ errorCode: 'PERSON_NOT_FOUND', message: 'Person not found' });
    }
    const visible = await this.links.visiblePeople(tx, actorId, ids);
    for (const id of ids) {
      if (!visible.has(id)) {
        throw new NotFoundException({ errorCode: 'PERSON_NOT_FOUND', message: 'Person not found' });
      }
    }
  }

  private async isFamilyAdmin(tx: PoolClient, actor: AuthenticatedUser, familyId: string): Promise<boolean> {
    return runsFamily(tx, actor.id, familyId);
  }

  private async branchAdminBranchesInFamily(tx: PoolClient, actor: AuthenticatedUser, familyId: string): Promise<string[]> {
    const rows = (await tx.query<{ branch_id: string }>(
      `SELECT r.branch_id FROM user_roles r
         JOIN branches b ON b.id = r.branch_id
        WHERE r.user_id = $1 AND r.role = 'BRANCH_ADMIN' AND b.family_id = $2`,
      [actor.id, familyId],
    )).rows;
    return rows.map((r) => r.branch_id);
  }

  private async isCloserRelativeOrAdmin(
    tx: PoolClient,
    actor: AuthenticatedUser,
    familyId: string,
    targetPersonId: string,
  ): Promise<boolean> {
    if (await this.isFamilyAdmin(tx, actor, familyId)) return true;

    const target = (await tx.query<{ branch_id: string | null }>(
      'SELECT branch_id FROM persons WHERE id = $1 AND family_id = $2',
      [targetPersonId, familyId],
    )).rows[0];
    if (target?.branch_id) {
      const branches = await this.branchAdminBranchesInFamily(tx, actor, familyId);
      if (branches.includes(target.branch_id)) return true;
    }

    // Closer relative: parent, child, spouse, or sibling of targetPersonId with an active claimed account.
    const actorPerson = (await tx.query<{ person_id: string | null }>(
      'SELECT person_id FROM user_accounts WHERE id = $1 AND is_active = TRUE AND NOT is_suspended AND deleted_at IS NULL',
      [actor.id],
    )).rows[0]?.person_id;
    if (!actorPerson) return false;
    const near = await closeRelatives(tx, targetPersonId, actorPerson);
    return near.length > 0 && this.isAdultMember(tx, actor.id, actorPerson);
  }

  /** May this member's word count: not a child by their record or by the date on their account. */
  private async isAdultMember(tx: PoolClient, accountId: string, personId: string): Promise<boolean> {
    const person = (await tx.query<JoiningPerson>(
      'SELECT *, birth_date_ad::text AS birth_date_ad_text FROM persons WHERE id = $1', [personId],
    )).rows[0];
    return Boolean(person) && !this.isChildRecord(person)
      && isMinor((await loadAccountBirthDate(tx, accountId)).birthDate, todayInNepal()) !== true;
  }

  private isChildRecord(person: JoiningPerson): boolean {
    return isLivingMinor({ ...person, birth_date_ad: (person as { birth_date_ad_text?: string | null }).birth_date_ad_text });
  }

  /** People under 18 join only through their close family. */
  private assertNotChildRecord(person: JoiningPerson): void {
    if (this.isChildRecord(person)) {
      throw new ForbiddenException({ errorCode: 'MINOR_NOT_ALLOWED', message: 'People under 18 can only join through close family.' });
    }
  }

  private async assertAdultAccount(tx: PoolClient, accountId: string): Promise<void> {
    const minor = isMinor((await loadAccountBirthDate(tx, accountId)).birthDate, todayInNepal());
    if (minor === true) {
      throw new ForbiddenException({ errorCode: 'MINOR_NOT_ALLOWED', message: 'People under 18 can only join through close family.' });
    }
    if (minor === null) {
      throw new ForbiddenException({ errorCode: 'ADULT_AGE_NOT_KNOWN', message: 'A birth date is needed before joining this way.' });
    }
  }

  private siblingNeedsParent(): BadRequestException {
    return new BadRequestException({
      errorCode: 'SIBLING_NEEDS_PARENT',
      message: 'Add their parent as a step first, then this person as that parent\'s child.',
    });
  }

  /** A recorded parent the sender may see and write to, the father first. */
  private async parentForSibling(tx: PoolClient, actorId: string, personId: string): Promise<string> {
    const parents = (await tx.query<{ id: string }>(
      `SELECT p.id FROM parent_links l JOIN persons p ON p.id = l.parent_id AND p.is_archived = FALSE
        WHERE l.child_id = $1 AND l.confidence = 'VERIFIED'
        ORDER BY (p.gender = 'MALE') DESC, l.id`,
      [personId],
    )).rows.map((r) => r.id);
    const seen = await this.links.visiblePeople(tx, actorId, parents);
    const guarded = new Set((await tx.query<{ person_id: string }>(guardedAncestorsSql('$1::uuid'), [actorId])).rows.map((r) => r.person_id));
    const parent = parents.find((id) => seen.has(id) && !guarded.has(id));
    if (!parent) throw this.siblingNeedsParent();
    return parent;
  }

  /**
   * Nobody but this account could confirm: no other admin, and no closer relative, who may see the people in the
   * request. The caller has found the account may see them.
   */
  private async decidesAlone(
    tx: PoolClient,
    actorId: string,
    request: { family_id: string; target_person_id: string; inviter_person_id: string; opened_by: string | null },
  ): Promise<boolean> {
    const others: string[] = [];
    for (const id of await this.secondYesCandidates(tx, request.family_id, request.target_person_id)) {
      if (id === actorId) continue;
      const behind = await branchHidden(tx, id);
      if (!behind.persons.includes(request.target_person_id) && !behind.persons.includes(request.inviter_person_id)) others.push(id);
    }
    return mayDecideAlone(tx, { actorId, applicantId: request.opened_by, familyId: request.family_id, others });
  }

  private async assertCanAdminUnplaced(tx: PoolClient, actor: AuthenticatedUser, row: UnplacedRow): Promise<void> {
    const behind = await branchHidden(tx, actor.id);
    if ((row.inviter_person_id && behind.persons.includes(row.inviter_person_id)) || behind.accounts.includes(row.inviter_user_id)) {
      throw new NotFoundException('Unplaced member not found');
    }
    if (await this.isFamilyAdmin(tx, actor, row.family_id)) return;
    if (row.inviter_person_id) {
      const inviterBranch = (await tx.query<{ branch_id: string | null }>(
        'SELECT branch_id FROM persons WHERE id = $1',
        [row.inviter_person_id],
      )).rows[0]?.branch_id;
      if (inviterBranch) {
        const branches = await this.branchAdminBranchesInFamily(tx, actor, row.family_id);
        if (branches.includes(inviterBranch)) return;
      }
    }
    throw new ForbiddenException({ errorCode: 'ADMIN_REQUIRED', message: 'Only a family or branch admin can do this.' });
  }

  private async isInviterActiveInFamily(tx: PoolClient, inviterUserId: string, familyId: string): Promise<boolean> {
    const row = (await tx.query<{ ok: number }>(
      `SELECT 1 AS ok
         FROM user_accounts u
         JOIN family_memberships fm ON fm.account_id = u.id
        WHERE u.id = $1 AND u.is_active = TRUE AND u.is_suspended = FALSE AND u.deleted_at IS NULL
          AND fm.family_id = $2 AND fm.status = 'ACTIVE'
        LIMIT 1`,
      [inviterUserId, familyId],
    )).rows[0];
    return Boolean(row);
  }

  private async blockState(tx: PoolClient, viewerId: string, otherId: string): Promise<{ blocked: boolean; blockedByMe: boolean }> {
    if (viewerId === otherId) return { blocked: false, blockedByMe: false };
    const rows = (await tx.query<{ blocker_id: string }>(
      `SELECT blocker_id FROM chat_blocks
        WHERE (blocker_id = $1 AND blocked_id = $2) OR (blocker_id = $2 AND blocked_id = $1)`,
      [viewerId, otherId],
    )).rows;
    return {
      blocked: rows.length > 0,
      blockedByMe: rows.some((r) => r.blocker_id === viewerId),
    };
  }

  private async isBlocked(tx: PoolClient, a: string, b: string): Promise<boolean> {
    return (await this.blockState(tx, a, b)).blocked;
  }

  /**
   * Enforces per-inviter caps under the caller's advisory lock:
   * - NEEDS_PLACE: open unexpired invites + active WAITING people <= MAX_WAITING_PER_INVITER (5)
   * - MIT_FRIEND:  open unexpired invites + active MIT_FRIEND people <= MAX_MIT_FRIENDS_PER_INVITER (10)
   */
  private async assertUnderUnplacedLimit(
    tx: PoolClient,
    inviterUserId: string,
    kind: UnplacedInviteKind,
    excludeInviteId?: string,
    excludeMembershipId?: string,
  ): Promise<void> {
    const status: UnplacedStatus = kind === 'MIT_FRIEND' ? 'MIT_FRIEND' : 'WAITING';
    const counts = (await tx.query<{ members: number; invites: number }>(
      `SELECT
         (SELECT count(*)::int FROM unplaced_memberships
           WHERE inviter_user_id = $1 AND status = $2
             AND ($4::uuid IS NULL OR id <> $4::uuid)) AS members,
         (SELECT count(*)::int FROM unplaced_invites
           WHERE inviter_user_id = $1 AND kind = $3 AND status = 'OPEN'
             AND expires_at > CURRENT_TIMESTAMP
             AND ($5::uuid IS NULL OR id <> $5::uuid)) AS invites`,
      [inviterUserId, status, kind, excludeMembershipId ?? null, excludeInviteId ?? null],
    )).rows[0];
    const total = counts.members + counts.invites;
    if (kind === 'MIT_FRIEND' && total >= MAX_MIT_FRIENDS_PER_INVITER) {
      throw new ConflictException({
        errorCode: 'MIT_FRIEND_LIMIT_REACHED',
        message: `You can have at most ${MAX_MIT_FRIENDS_PER_INVITER} active mit or close friends and open invitations at a time.`,
      });
    }
    if (kind === 'NEEDS_PLACE' && total >= MAX_WAITING_PER_INVITER) {
      throw new ConflictException({
        errorCode: 'UNPLACED_LIMIT_REACHED',
        message: `You can have at most ${MAX_WAITING_PER_INVITER} people waiting for a place and open invitations at a time.`,
      });
    }
  }

  private async loadCounterpartNames(
    tx: PoolClient,
    otherUserId: string,
    knownPersonId: string | null,
    behind: { persons: string[]; accounts: string[] },
  ): Promise<{ ne: string | null; en: string | null }> {
    if (behind.accounts.includes(otherUserId)) return { ne: null, en: null };
    const row = (await tx.query<{ person_id: string | null; name_ne: string | null; name_en: string | null }>(
      `SELECT u.person_id,
              CASE WHEN COALESCE($2::uuid, u.person_id) IS NOT NULL
                   THEN ${nameSql('COALESCE($2::uuid, u.person_id)', 'ne')}
                   ELSE ${accountNameSql('u')} END AS name_ne,
              CASE WHEN COALESCE($2::uuid, u.person_id) IS NOT NULL
                   THEN ${nameSql('COALESCE($2::uuid, u.person_id)', 'en')}
                   ELSE ${accountNameSql('u')} END AS name_en
         FROM user_accounts u
        WHERE u.id = $1`,
      [otherUserId, knownPersonId],
    )).rows[0];
    if (!row) return { ne: null, en: null };
    const checkPersonId = knownPersonId ?? row.person_id;
    if (checkPersonId && behind.persons.includes(checkPersonId)) return { ne: null, en: null };
    return { ne: row.name_ne, en: row.name_en };
  }

  private async emitFamilyNotice(
    tx: PoolClient,
    action: string,
    entityType: string,
    entityId: string,
    actorId: string,
    candidates: readonly (string | null | undefined)[],
  ): Promise<void> {
    const recipientIds = [...new Set(candidates.filter((id): id is string => Boolean(id) && id !== actorId))];
    if (!recipientIds.length) return;
    await this.audit.recordAuditIntent(
      {
        action,
        entityType,
        entityId,
        actorId,
        newValue: { recipientIds },
      },
      tx,
    );
  }

  private async secondYesRecipients(
    tx: PoolClient,
    familyId: string,
    targetPersonId: string,
    inviterUserId: string,
    inviterPersonId: string,
    applicantUserId: string,
  ): Promise<string[]> {
    const allowed: string[] = [];
    for (const id of await this.secondYesCandidates(tx, familyId, targetPersonId)) {
      if (id === inviterUserId || id === applicantUserId) continue;
      if (await this.isBlocked(tx, id, inviterUserId)) continue;
      if (await this.isBlocked(tx, id, applicantUserId)) continue;
      const behind = await branchHidden(tx, id);
      if (behind.persons.includes(targetPersonId) || behind.persons.includes(inviterPersonId) || behind.accounts.includes(inviterUserId)) {
        continue;
      }
      allowed.push(id);
    }
    return allowed;
  }

  /** Everyone the second-yes rule accepts for this record: its family's admins, its branch's, and closer relatives. */
  private async secondYesCandidates(tx: PoolClient, familyId: string, targetPersonId: string): Promise<string[]> {
    const rows = (await tx.query<{ id: string }>(
      `WITH admins AS (
         SELECT fm.account_id AS id
           FROM family_memberships fm
           JOIN user_accounts u ON u.id = fm.account_id
          WHERE fm.family_id = $1 AND fm.status = 'ACTIVE' AND fm.role IN ('OWNER', 'ADMIN')
            AND u.is_active = TRUE AND NOT u.is_suspended AND u.deleted_at IS NULL
         UNION
         SELECT r.user_id AS id
           FROM user_roles r
           JOIN user_accounts u ON u.id = r.user_id
          WHERE $1 = $3::uuid AND r.role IN ('SUPER_ADMIN', 'CENTRAL_ADMIN')
            AND u.is_active = TRUE AND NOT u.is_suspended AND u.deleted_at IS NULL
         UNION
         SELECT r.user_id AS id
           FROM user_roles r
           JOIN persons tp ON tp.id = $2 AND tp.branch_id = r.branch_id
           JOIN branches b ON b.id = r.branch_id AND b.family_id = $1
           JOIN user_accounts u ON u.id = r.user_id
          WHERE r.role = 'BRANCH_ADMIN'
            AND u.is_active = TRUE AND NOT u.is_suspended AND u.deleted_at IS NULL
       )
       SELECT id FROM admins`,
      [familyId, targetPersonId, FIRST_FAMILY_ID],
    )).rows;

    const near = (await closeRelatives(tx, targetPersonId)).map((r) => r.personId);
    const closers = (await tx.query<{ id: string; person_id: string }>(
      `SELECT u.id, p.id AS person_id FROM persons p
         JOIN user_accounts u ON u.id = p.claimed_user_id AND u.person_id = p.id
        WHERE p.id = ANY($1::uuid[]) AND p.family_id = $2 AND u.is_active AND NOT u.is_suspended AND u.deleted_at IS NULL`,
      [near, familyId],
    )).rows;
    for (const c of closers) {
      if (!rows.some((r) => r.id === c.id) && await this.isAdultMember(tx, c.id, c.person_id)) rows.push({ id: c.id });
    }

    return rows.map((r) => r.id);
  }

  private async unplacedAdminRecipients(
    tx: PoolClient,
    familyId: string,
    inviterUserId: string,
    inviterPersonId: string | null,
    unplacedAccountId: string,
  ): Promise<string[]> {
    const rows = (await tx.query<{ id: string }>(
      `SELECT fm.account_id AS id
         FROM family_memberships fm
         JOIN user_accounts u ON u.id = fm.account_id
        WHERE fm.family_id = $1 AND fm.status = 'ACTIVE' AND fm.role IN ('OWNER', 'ADMIN')
          AND u.is_active = TRUE AND NOT u.is_suspended AND u.deleted_at IS NULL
       UNION
       SELECT r.user_id AS id
         FROM user_roles r
         JOIN user_accounts u ON u.id = r.user_id
        WHERE $1 = $2::uuid AND r.role IN ('SUPER_ADMIN', 'CENTRAL_ADMIN')
          AND u.is_active = TRUE AND NOT u.is_suspended AND u.deleted_at IS NULL
       UNION
       SELECT r.user_id AS id
         FROM user_roles r
         JOIN persons ip ON ip.id = $3::uuid AND ip.branch_id = r.branch_id
         JOIN branches b ON b.id = r.branch_id AND b.family_id = $1
         JOIN user_accounts u ON u.id = r.user_id
        WHERE $3::uuid IS NOT NULL AND r.role = 'BRANCH_ADMIN'
          AND u.is_active = TRUE AND NOT u.is_suspended AND u.deleted_at IS NULL`,
      [familyId, FIRST_FAMILY_ID, inviterPersonId],
    )).rows;

    const allowed: string[] = [];
    for (const r of rows) {
      if (r.id === unplacedAccountId) continue;
      if (await this.isBlocked(tx, r.id, unplacedAccountId)) continue;
      const behind = await branchHidden(tx, r.id);
      if ((inviterPersonId && behind.persons.includes(inviterPersonId)) || behind.accounts.includes(inviterUserId)) {
        continue;
      }
      allowed.push(r.id);
    }
    return allowed;
  }

  private async pickFallbackAdmin(tx: PoolClient, row: UnplacedRow): Promise<string | null> {
    const behindViewer = await branchHidden(tx, row.account_id);
    const inviterIsPrivate = row.inviter_person_id
      ? Boolean((await tx.query<{ ok: number }>(
          `WITH RECURSIVE
             ${branchMembershipCtes('$2::uuid')}
           SELECT 1 AS ok FROM bmembers WHERE person_id = $1 AND private = TRUE LIMIT 1`,
          [row.inviter_person_id, row.family_id],
        )).rows[0])
      : false;

    const candidates = (await tx.query<{ account_id: string; person_id: string | null }>(
      `WITH RECURSIVE
         ${branchMembershipCtes('$1::uuid')}
       SELECT fm.account_id, ${accountPersonSql('u')} AS person_id
         FROM family_memberships fm
         JOIN user_accounts u ON u.id = fm.account_id
        WHERE fm.family_id = $1 AND fm.status = 'ACTIVE' AND fm.role IN ('OWNER', 'ADMIN')
          AND fm.account_id <> $2
          AND u.is_active = TRUE AND NOT u.is_suspended AND u.deleted_at IS NULL
          AND (${accountPersonSql('u')} IS NULL OR NOT EXISTS (
                SELECT 1 FROM bmembers m WHERE m.person_id = ${accountPersonSql('u')} AND m.private = TRUE))
        ORDER BY (fm.role = 'OWNER') DESC, fm.created_at ASC, fm.account_id ASC`,
      [row.family_id, row.account_id],
    )).rows;

    for (const c of candidates) {
      if (behindViewer.accounts.includes(c.account_id)) continue;
      if (c.person_id && behindViewer.persons.includes(c.person_id)) continue;
      if (await this.isBlocked(tx, row.account_id, c.account_id)) continue;
      if (inviterIsPrivate && row.inviter_person_id) {
        const behindAdmin = await branchHidden(tx, c.account_id);
        if (behindAdmin.persons.includes(row.inviter_person_id) || behindAdmin.accounts.includes(row.inviter_user_id)) {
          continue;
        }
      }
      return c.account_id;
    }
    return null;
  }

  private async requireActiveUnplaced(tx: PoolClient, accountId: string): Promise<UnplacedRow> {
    const row = (await tx.query<UnplacedRow>(
      `SELECT * FROM unplaced_memberships
        WHERE account_id = $1 AND status IN ('WAITING', 'MIT_FRIEND')
        ORDER BY created_at DESC LIMIT 1`,
      [accountId],
    )).rows[0];
    if (!row) throw new NotFoundException({ errorCode: 'UNPLACED_NOT_FOUND', message: 'Not waiting for a place.' });
    return row;
  }

  private async loadInvitedItems(tx: PoolClient, accountId: string, familyId: string): Promise<UnplacedInvitedItemDto[]> {
    const behind = await branchHidden(tx, accountId);
    const posts = (await tx.query<{ id: string; title: string; created_at: Date; author_user_id: string }>(
      `SELECT p.id, p.title, p.created_at, p.author_user_id
         FROM post_direct_invites di
         JOIN community_posts p ON p.id = di.post_id
        WHERE di.invited_user_id = $1 AND p.family_id = $2 AND p.status = 'PUBLISHED'
        ORDER BY p.created_at DESC LIMIT 50`,
      [accountId, familyId],
    )).rows.filter((p) => !behind.accounts.includes(p.author_user_id));

    const events = (await tx.query<{ id: string; title: string; created_at: Date; starts_at: Date; host_user_id: string }>(
      `SELECT e.id, e.title, e.created_at, e.starts_at, e.host_user_id
         FROM event_invitations ei
         JOIN calendar_events e ON e.id = ei.event_id
        WHERE ei.invited_user_id = $1 AND ei.revoked_at IS NULL AND e.family_id = $2 AND e.lifecycle_state = 'ACTIVE'
        ORDER BY e.starts_at ASC LIMIT 50`,
      [accountId, familyId],
    )).rows.filter((e) => !behind.accounts.includes(e.host_user_id));

    return [
      ...posts.map((p) => ({ id: p.id, kind: 'POST' as const, title: p.title, createdAt: iso(p.created_at) })),
      ...events.map((e) => ({ id: e.id, kind: 'EVENT' as const, title: e.title, createdAt: iso(e.created_at), startsAt: iso(e.starts_at) })),
    ];
  }

  private normalizeThreadSelector(raw: unknown): string | undefined {
    if (raw === undefined || raw === null || raw === '') return undefined;
    if (typeof raw !== 'string') throw new BadRequestException('Invalid chat selector');
    if (THREAD_KEY_PATTERN.test(raw)) return raw;
    return uuid(raw, 'with').toLowerCase();
  }

  private async resolveUnplacedThreadTarget(
    tx: PoolClient,
    row: UnplacedRow,
    actorId: string,
    selector: string,
  ): Promise<string | null> {
    if (selector === 'inviter') return row.inviter_user_id;
    if (THREAD_KEY_PATTERN.test(selector)) {
      const partners = (await tx.query<{ other_user_id: string }>(
        `SELECT other.user_id AS other_user_id
           FROM chat_conversations c
           JOIN chat_participants mine ON mine.conversation_id = c.id AND mine.user_id = $1
           JOIN chat_participants other ON other.conversation_id = c.id AND other.user_id <> $1
          WHERE c.direct_key LIKE 'unplaced:' || $2::text || ':%'`,
        [actorId, row.id],
      )).rows;
      for (const p of partners) {
        if (threadKeyFor(row.id, p.other_user_id, p.other_user_id === row.inviter_user_id) === selector) {
          return p.other_user_id;
        }
      }
      if (row.status === 'WAITING') {
        const fallback = await this.pickFallbackAdmin(tx, row);
        if (fallback && threadKeyFor(row.id, fallback, false) === selector) {
          return fallback;
        }
      }
      return null;
    }
    return selector;
  }

  private async resolveUnplacedChat(
    tx: PoolClient,
    actor: AuthenticatedUser,
    options: {
      rawUnplacedId?: string;
      withUserId?: string;
      allowBlocked: boolean;
      forWrite: boolean;
      createIfMissing: boolean;
    },
  ): Promise<{
    threadKey: string;
    conversationId: string | null;
    otherUserId: string;
    otherRole: UnplacedChatCounterpartRole;
    otherNameNe: string | null;
    otherNameEn: string | null;
    blocked: boolean;
    blockedByMe: boolean;
    canWrite: boolean;
  }> {
    let row: UnplacedRow;
    let otherUserId: string;
    let otherRole: UnplacedChatCounterpartRole;
    let writerActive = true;

    if (options.rawUnplacedId) {
      const id = uuid(options.rawUnplacedId, 'unplaced').toLowerCase();
      const found = (await tx.query<UnplacedRow>('SELECT * FROM unplaced_memberships WHERE id = $1', [id])).rows[0];
      if (!found || (found.status !== 'WAITING' && found.status !== 'MIT_FRIEND')) {
        throw new NotFoundException('Unplaced member not found');
      }
      const isActiveInviter = actor.id === found.inviter_user_id
        && (await this.isInviterActiveInFamily(tx, actor.id, found.family_id));
      if (!isActiveInviter) {
        await this.assertCanAdminUnplaced(tx, actor, found);
        // Admins may write only while the person is waiting for a place.
        if (found.status !== 'WAITING') {
          throw new ForbiddenException({
            errorCode: 'ADMIN_CHAT_WAITING_ONLY',
            message: 'Admins can message only while a person is waiting for a place.',
          });
        }
      }
      row = found;
      otherUserId = found.account_id;
      otherRole = isActiveInviter ? 'INVITER' : 'FAMILY_ADMIN';
    } else {
      row = await this.requireActiveUnplaced(tx, actor.id);
      const inviterActive = await this.isInviterActiveInFamily(tx, row.inviter_user_id, row.family_id);

      if (options.withUserId) {
        const targetUserId = await this.resolveUnplacedThreadTarget(tx, row, actor.id, options.withUserId);
        if (!targetUserId) {
          throw new NotFoundException('Chat not found');
        }
        const pairKey = `unplaced:${row.id}:${[actor.id, targetUserId].sort().join(':')}`;
        const existingConv = (await tx.query<ChatConversationRow>(
          'SELECT id FROM chat_conversations WHERE direct_key = $1',
          [pairKey],
        )).rows[0];
        if (targetUserId === row.inviter_user_id) {
          otherUserId = row.inviter_user_id;
          otherRole = 'INVITER';
          writerActive = inviterActive;
        } else if (existingConv) {
          otherUserId = targetUserId;
          otherRole = 'FAMILY_ADMIN';
          writerActive = row.status === 'WAITING';
        } else if (row.status === 'WAITING') {
          const fallback = await this.pickFallbackAdmin(tx, row);
          if (fallback === targetUserId) {
            otherUserId = targetUserId;
            otherRole = 'FAMILY_ADMIN';
            writerActive = true;
          } else {
            throw new NotFoundException('Chat not found');
          }
        } else {
          throw new NotFoundException('Chat not found');
        }
      } else {
        const inviterBlocked = await this.isBlocked(tx, actor.id, row.inviter_user_id);
        if (inviterActive && (!inviterBlocked || options.allowBlocked)) {
          otherUserId = row.inviter_user_id;
          otherRole = 'INVITER';
          writerActive = true;
        } else if (row.status === 'WAITING') {
          const fallback = await this.pickFallbackAdmin(tx, row);
          if (fallback) {
            otherUserId = fallback;
            otherRole = 'FAMILY_ADMIN';
            writerActive = true;
          } else if (inviterActive && options.allowBlocked) {
            otherUserId = row.inviter_user_id;
            otherRole = 'INVITER';
            writerActive = true;
          } else {
            throw new ConflictException({
              errorCode: 'NO_ADMIN_AVAILABLE',
              message: 'No family admin is available to chat right now.',
            });
          }
        } else if (inviterActive && options.allowBlocked) {
          otherUserId = row.inviter_user_id;
          otherRole = 'INVITER';
          writerActive = true;
        } else {
          throw new ConflictException({
            errorCode: 'NO_ADMIN_AVAILABLE',
            message: 'No family admin is available to chat right now.',
          });
        }
      }
    }

    const block = await this.blockState(tx, actor.id, otherUserId);
    const canWrite = !block.blocked && writerActive;
    if (options.forWrite && block.blocked) {
      throw new ForbiddenException({
        errorCode: 'CHAT_BLOCKED',
        message: 'Messages cannot be sent in this chat right now.',
      });
    }
    if (options.forWrite && !writerActive) {
      if (otherRole === 'FAMILY_ADMIN' && row.status !== 'WAITING') {
        throw new ForbiddenException({
          errorCode: 'ADMIN_CHAT_WAITING_ONLY',
          message: 'Admins can message only while a person is waiting for a place.',
        });
      }
      throw new ConflictException({
        errorCode: 'NO_ADMIN_AVAILABLE',
        message: 'No family admin is available to chat right now.',
      });
    }

    const pair = [actor.id, otherUserId].sort();
    const directKey = `unplaced:${row.id}:${pair[0]}:${pair[1]}`;
    await tx.query('SELECT pg_advisory_xact_lock(hashtextextended($1, 0))', [directKey]);
    let conv = (await tx.query<ChatConversationRow>(
      'SELECT id FROM chat_conversations WHERE direct_key = $1',
      [directKey],
    )).rows[0];
    if (!conv && options.createIfMissing) {
      conv = (await tx.query<ChatConversationRow>(
        `INSERT INTO chat_conversations (conversation_type, is_group, created_by, direct_key)
         VALUES ('DIRECT', FALSE, $1, $2)
         RETURNING id`,
        [actor.id, directKey],
      )).rows[0];
      await tx.query(
        `INSERT INTO chat_participants (conversation_id, user_id) VALUES ($1, $2), ($1, $3)
         ON CONFLICT (conversation_id, user_id) DO NOTHING`,
        [conv.id, pair[0], pair[1]],
      );
    }

    const behind = await branchHidden(tx, actor.id);
    const names = options.rawUnplacedId
      ? await this.loadCounterpartNames(tx, otherUserId, null, behind)
      : await this.loadCounterpartNames(tx, otherUserId, otherRole === 'INVITER' ? row.inviter_person_id : null, behind);

    return {
      threadKey: threadKeyFor(row.id, otherUserId, otherUserId === row.inviter_user_id),
      conversationId: conv?.id ?? null,
      otherUserId,
      otherRole,
      otherNameNe: names.ne,
      otherNameEn: names.en,
      blocked: block.blocked,
      blockedByMe: block.blockedByMe,
      canWrite,
    };
  }

  private toSummaryDto(
    row: DistantJoinDetailRow,
    reader: { reviewer: boolean; newcomer?: boolean; hidden: readonly string[] },
  ): DistantJoinSummaryDto {
    // Somebody not yet confirmed learns nothing more about the family. A home address follows the person's
    // own setting; only those who decide see one kept to relatives.
    const outside = Boolean(reader.newcomer) && !reader.reviewer;
    const placeShown = !outside && (reader.reviewer
      ? row.place_visibility !== 'PRIVATE'
      : ['VERIFIED_COMMUNITY', 'PUBLIC'].includes(row.place_visibility));
    const path = Array.isArray(row.relation_path) ? row.relation_path : [];
    const pathShown = !outside && !path.some((step) => step.personId && reader.hidden.includes(step.personId));
    const isExpired = new Date(row.expires_at).getTime() <= Date.now();
    return {
      id: row.id,
      familyId: row.family_id,
      targetPersonId: row.target_person_id,
      personNameNe: row.person_name_ne,
      personNameEn: row.person_name_en,
      fatherNameNe: outside ? null : row.father_name_ne,
      fatherNameEn: outside ? null : row.father_name_en,
      place: placeShown ? row.place : null,
      familyNameNe: row.family_name_ne,
      familyNameEn: row.family_name_en,
      inviterUserId: row.inviter_user_id,
      inviterNameNe: row.inviter_name_ne,
      inviterNameEn: row.inviter_name_en,
      way: row.way,
      status: row.status,
      relationPath: pathShown ? path : [],
      isExpired,
      alreadyAnswered: !['OPEN', 'WAITING_SECOND'].includes(row.status),
      createdAt: iso(row.created_at),
      expiresAt: iso(row.expires_at),
    };
  }

  private toDraftDto(row: DraftRow): RelationPathDraftDto {
    return {
      id: row.id,
      familyId: row.family_id,
      targetName: row.target_name,
      steps: Array.isArray(row.steps) ? row.steps : [],
      status: row.status,
      changeRequestIds: row.change_request_ids ?? [],
      createdAt: iso(row.created_at),
      updatedAt: iso(row.updated_at),
    };
  }
}
