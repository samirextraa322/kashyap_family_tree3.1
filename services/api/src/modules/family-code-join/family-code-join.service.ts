import { FamilyCirclesService, PrivacyEngineService, viewerOf } from '../genealogy';
import { reviewAnswerSummary, ReviewAnswerSummary } from '../../common/names/review-answer';
import { codeIssuerOwnsPersonSql } from '../../database/repositories/family-code-waiting';
import { saveJoinProfile, applyRequestJoinProfile } from '../../database/repositories/join-profile';
import { familySqlScopeEnabled, setRequestPlace } from '../../common/family/request-place';
import { familyCodeSharingSql, lockFamilyCodeSharing } from '../../database/repositories/family-code-sharing';
import { liveFamilyCodeWaitingSql } from '../../database/repositories/family-code-waiting';
import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  Inject,
  Injectable,
  Optional,
  NotFoundException,
  ServiceUnavailableException,
} from '@nestjs/common';
import type { PoolClient } from 'pg';
import type {
  FamilyCodeJoinAdminDecisionDto,
  FamilyCodeJoinChatDetailDto,
  FamilyCodeJoinChatMessageDto,
  FamilyCodeJoinChatThreadDto,
  FamilyCodeJoinEventDto,
  FamilyCodeJoinFeedPostDto,
  FamilyCodeJoinRelation,
  FamilyCodeJoinRequestDto,
  FamilyCodeJoinStage,
  FamilyCodeNamesTreeDto,
  FamilyCodePreviewDto,
} from '@kashyap/contracts';
import { accountMinorSql, isLivingMinor } from '../../common/privacy/known-minor';
import { childApproval, childConfirmers } from './family-code-child-review';
import { holdFamilyAdmins, mayDecideAlone, recordAloneDecision, ALONE_NOTE } from '../../database/repositories/second-person';
import { Gender } from '@kashyap/contracts';
import { allowedFields, textField, uuid } from '../../common/validation/request-fields';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { branchHidden } from '../../database/repositories/branch-wall';
import { GenealogyLinkRepository } from '../../database/repositories/genealogy-link.repository';
import { alignGenerations } from '../../database/repositories/generations';
import { UserRepository } from '../../database/repositories/user.repository';
import { APP_CONFIG, AppConfig } from '../../platform/config/app-config';
import { RedisService } from '../../redis/redis.service';
import { AuthenticatedUser } from '../auth';
import { applyAddition } from '../change-requests';
import { ChatService } from '../chat';
import { accountPersonInFamily, identityTransaction, joinAccountToPerson, lockAccountAndPerson } from '../claims';
import {
  FAMILY_CODE_HASH_KEY_MIN_LENGTH,
  FAMILY_CODE_MAX_WRONG_TRIES,
  FAMILY_CODE_TRY_WINDOW_SECONDS,
  familyCodeDigest,
  normalizeFamilyCode,
} from '../genealogy';
import {
  activeFamilyAdmins,
  assertAccountActive,
  canAdministerJoinRequest,
  checkRequestHiddenFromAdmin,
  endWaitingRequests,
  findActiveCodeUse,
  isFamilyAdmin,
  type JoinRequestRow,
} from './family-code-join-access';
import {
  cleanOptionalText,
  cleanRequiredName,
  FamilyCodeJoinRateLimitException,
  FCJOIN_CHAT_MAX_LENGTH,
  FCJOIN_MANUAL_REMIND_GAP_HOURS,
  FCJOIN_MAX_TRIES_PER_FAMILY_30_DAYS,
  FCJOIN_MAX_WAITING_PER_FAMILY,
  FCJOIN_NAME_MAX_LENGTH,
  FCJOIN_NOTE_MAX_LENGTH,
  FCJOIN_NOTICE_APPROVED,
  FCJOIN_NOTICE_CHAT_MESSAGE,
  FCJOIN_NOTICE_DECLINED,
  FCJOIN_NOTICE_DECLINE_UNDONE,
  FCJOIN_NOTICE_ENDED,
  FCJOIN_NOTICE_WAITING,
  FCJOIN_REASON_MAX_LENGTH,
  FCJOIN_REMIND_DAY3_DAYS,
  FCJOIN_REMIND_DAY7_DAYS,
  FCJOIN_TRY_WINDOW_DAYS,
  FCJOIN_UNDO_WINDOW_DAYS,
  fcJoinDirectKey,
  firstNameOf,
  parseNameLanguage,
  parseRelation,
} from './family-code-join.policy';
import { buildNamesOnlyFamilyTree, countVisibleFamilyPeople } from './family-code-join-tree';

/** One identical answer for unknown, wrong, expired, revoked, full, or invalid codes. */
const invalidCode = () =>
  new NotFoundException({ errorCode: 'FAMILY_CODE_INVALID', message: 'This family code does not work' });

const requestNotFound = () =>
  new NotFoundException({ errorCode: 'JOIN_REQUEST_NOT_FOUND', message: 'Join request not found' });

const personNotFound = () =>
  new NotFoundException({ errorCode: 'PERSON_NOT_FOUND', message: 'Person not found' });

const postNotFound = () =>
  new NotFoundException({ errorCode: 'POST_NOT_FOUND', message: 'Post not found' });

const eventNotFound = () =>
  new NotFoundException({ errorCode: 'EVENT_NOT_FOUND', message: 'Event not found' });

const OPEN_CLAIM_STATUSES = [
  'PENDING_TIER1',
  'PENDING_TIER2',
  'CORRECTION_REQUESTED',
  'RESUBMITTED',
  'ESCALATED',
  'DISPUTED',
];

/** SQL: did this request's account ask the same family again later and withdraw? `request` is an internal alias. */
const withdrawnSinceSql = (request: string) => `EXISTS (SELECT 1 FROM family_code_join_requests later
  WHERE later.account_id = ${request}.account_id AND later.family_id = ${request}.family_id
    AND later.status = 'WITHDRAWN' AND later.created_at > ${request}.created_at)`;

const iso = (value: Date | string | null | undefined): string | null =>
  value ? new Date(value).toISOString() : null;

@Injectable()
export class FamilyCodeJoinService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditOutboxRepository,
    private readonly users: UserRepository,
    private readonly links: GenealogyLinkRepository,
    private readonly chat: ChatService,
    private readonly redis: RedisService,
    @Inject(APP_CONFIG) private readonly config: AppConfig,
    @Optional() private readonly circles?: FamilyCirclesService,
  ) {}

  private hashKey(): string {
    const key = this.config.auth.accessInvites.hashKey.trim();
    if (key.length < FAMILY_CODE_HASH_KEY_MIN_LENGTH) {
      throw new ServiceUnavailableException('Family codes are unavailable');
    }
    return key;
  }

  // --- Stage 0: enter code, see which family, view names-only tree ---

  async preview(
    actor: AuthenticatedUser,
    body: unknown,
    ip: string,
  ): Promise<FamilyCodePreviewDto> {
    allowedFields(body, ['code']);
    const input = (body ?? {}) as { code?: unknown };
    if (typeof input.code !== 'string') throw invalidCode();
    const hashKey = this.hashKey();

    await this.db.transaction(async (tx) => assertAccountActive(tx, actor.id));

    // Reserve try before inspecting code (identical to family-codes.service.ts).
    const keys = [`family-code:tries:account:${actor.id}`, `family-code:tries:ip:${ip}`];
    await this.reserveTry(keys);

    const normalized = normalizeFamilyCode(input.code);
    if (!normalized) throw invalidCode();

    const previewResult = await this.db.transaction(async (tx) => {
      await tx.query("SET LOCAL lock_timeout = '5s'");
      const account = await assertAccountActive(tx, actor.id, true);

      await lockFamilyCodeSharing(tx, { codeHash: familyCodeDigest(normalized, hashKey) });
      const codeRow = (await tx.query<{
        id: string;
        issuer_person_id: string;
        issuer_account_id: string;
        family_id: string;
        family_name_nepali: string | null;
        family_name_english: string | null;
        issuer_first_name: string | null;
        use_count: number;
        max_uses: number;
      }>(
        `SELECT c.id,
                c.issuer_person_id,
                c.issuer_account_id,
                p.family_id,
                f.name_nepali AS family_name_nepali,
                f.name_english AS family_name_english,
                (SELECT NULLIF(BTRIM(n.first_name), '')
                   FROM person_names n
                  WHERE n.person_id = p.id
                  ORDER BY n.is_primary DESC, CASE WHEN n.language = 'en' THEN 0 ELSE 1 END, n.id
                  LIMIT 1) AS issuer_first_name,
                c.use_count,
                c.max_uses
           FROM family_codes c
           JOIN user_accounts i ON i.id = c.issuer_account_id
                AND i.is_active = TRUE AND i.is_suspended = FALSE AND i.deleted_at IS NULL
                AND ${codeIssuerOwnsPersonSql()}
           JOIN persons p ON p.id = c.issuer_person_id AND p.is_archived = FALSE
           JOIN families f ON f.id = p.family_id AND f.status = 'ACTIVE'
          WHERE c.code_hash = $1
            AND ${familyCodeSharingSql('c.issuer_account_id', 'p.family_id', '$2')}
            AND c.revoked_at IS NULL
            AND c.expires_at > CURRENT_TIMESTAMP
          FOR UPDATE OF c FOR SHARE OF f, p`,
        [familyCodeDigest(normalized, hashKey), actor.id],
      )).rows[0];

      if (!codeRow || codeRow.issuer_person_id === account.person_id || codeRow.issuer_account_id === actor.id) {
        throw invalidCode();
      }

      const existingUse = (await tx.query<{ ended_at: Date | null }>(
        'SELECT ended_at FROM family_code_uses WHERE code_id = $1 AND account_id = $2 FOR UPDATE',
        [codeRow.id, actor.id],
      )).rows[0];

      if (existingUse) {
        if (existingUse.ended_at) throw invalidCode();
        await tx.query(
          'UPDATE family_code_uses SET account_person_id = $3 WHERE code_id = $1 AND account_id = $2',
          [codeRow.id, actor.id, account.person_id],
        );
      } else {
        if (codeRow.use_count >= codeRow.max_uses) throw invalidCode();
        await tx.query('UPDATE family_codes SET use_count = use_count + 1 WHERE id = $1', [codeRow.id]);
        await tx.query(
          'INSERT INTO family_code_uses (code_id, account_id, issuer_person_id, account_person_id) VALUES ($1, $2, $3, $4)',
          [codeRow.id, actor.id, codeRow.issuer_person_id, account.person_id],
        );
        // Audit without code text.
        await this.audit.recordAuditIntent(
          {
            action: 'FAMILY_CODE_REDEEMED',
            entityType: 'family_code',
            entityId: codeRow.id,
            actorId: actor.id,
            newValue: { issuerPersonId: codeRow.issuer_person_id, via: 'family_code_join' },
          },
          tx,
        );
      }

      const isMember = (await tx.query<{ ok: boolean }>(
        `SELECT EXISTS (
           SELECT 1 FROM family_memberships fm
            WHERE fm.account_id = $1 AND fm.family_id = $2 AND fm.status = 'ACTIVE'
         ) AS ok`,
        [actor.id, codeRow.family_id],
      )).rows[0]?.ok === true;

      const waiting = (await tx.query<{ id: string }>(
        `SELECT id FROM family_code_join_requests
          WHERE account_id = $1 AND family_id = $2 AND status = 'WAITING'
          LIMIT 1`,
        [actor.id, codeRow.family_id],
      )).rows[0];

      const stage: FamilyCodeJoinStage = isMember ? 'MEMBER' : waiting ? 'STAGE_1' : 'STAGE_0';
      if (familySqlScopeEnabled()) setRequestPlace({ accountId:actor.id, familyId:codeRow.family_id, personId:null });
      const peopleCount = await countVisibleFamilyPeople(tx, codeRow.family_id, isMember ? actor.id : null);
      const hiddenIssuer = (await branchHidden(tx, isMember ? actor.id : null)).persons.includes(codeRow.issuer_person_id);

      return {
        familyId: codeRow.family_id,
        familyNameNepali: codeRow.family_name_nepali,
        familyNameEnglish: codeRow.family_name_english,
        inviterFirstName: hiddenIssuer ? null : firstNameOf(codeRow.issuer_first_name),
        peopleCount,
        stage,
        ...(waiting ? { waitingRequestId: waiting.id } : {}),
      };
    });

    await this.releaseTry(keys);
    return previewResult;
  }

  async tree(actor: AuthenticatedUser, rawFamilyId?: string): Promise<FamilyCodeNamesTreeDto> {
    const requestedFamilyId = rawFamilyId ? uuid(rawFamilyId, 'familyId').toLowerCase() : null;
    return this.db.transaction(async (tx) => {
      await assertAccountActive(tx, actor.id);

      // Active member viewing their own family's names-only tree (includes waiting dotted nodes).
      if (requestedFamilyId) {
        const isMember = (await tx.query<{ ok: boolean }>(
          `SELECT EXISTS (
             SELECT 1 FROM family_memberships fm
              WHERE fm.account_id = $1 AND fm.family_id = $2 AND fm.status = 'ACTIVE'
           ) AS ok`,
          [actor.id, requestedFamilyId],
        )).rows[0]?.ok === true;
        if (isMember) {
          if (familySqlScopeEnabled()) setRequestPlace({ accountId:actor.id, familyId:requestedFamilyId, personId:null });
          return buildNamesOnlyFamilyTree(tx, requestedFamilyId, actor.id);
        }
      }

      // Stage 0 / Stage 1: must have an active valid family code use.
      const codeUse = await findActiveCodeUse(tx, actor.id, requestedFamilyId);
      if (!codeUse) throw invalidCode();

      if (familySqlScopeEnabled()) setRequestPlace({ accountId:actor.id, familyId:codeUse.family_id, personId:null });
      // Always view private branches as outside (viewerAccountId = null).
      return buildNamesOnlyFamilyTree(tx, codeUse.family_id, null);
    });
  }

  // --- Stage 1: submit request, view status, withdraw, remind ---

  async submitRequest(actor: AuthenticatedUser, body: unknown): Promise<FamilyCodeJoinRequestDto> {
    allowedFields(body, [
      'kind',
      'targetPersonId',
      'relativePersonId',
      'relationToRelative',
      'proposedName',
      'proposedNameLanguage',
      'note',
      ...(familySqlScopeEnabled() ? ['joinProfile'] : []),
    ]);
    const input = (body ?? {}) as Record<string, unknown>;
    const kind = input.kind;
    if (kind !== 'CLAIM_EXISTING' && kind !== 'ADD_SELF') {
      throw new BadRequestException({ errorCode: 'INVALID_KIND', message: 'Choose an existing person or add yourself' });
    }
    const note = cleanOptionalText(input.note, FCJOIN_NOTE_MAX_LENGTH, 'NOTE_TOO_LONG');

    const createdId = await identityTransaction(this.db, async (tx) => {
      await assertAccountActive(tx, actor.id, true);

      let targetPersonId: string | null = null;
      let relativePersonId: string | null = null;
      let relationToRelative: FamilyCodeJoinRelation | null = null;
      let proposedName: string | null = null;
      let proposedNameLanguage: 'ne' | 'en' | null = null;
      let anchorPersonId: string;

      if (kind === 'CLAIM_EXISTING') {
        targetPersonId = uuid(input.targetPersonId, 'targetPersonId').toLowerCase();
        anchorPersonId = targetPersonId;
      } else {
        relativePersonId = uuid(input.relativePersonId, 'relativePersonId').toLowerCase();
        relationToRelative = parseRelation(input.relationToRelative);
        proposedName = cleanRequiredName(input.proposedName);
        proposedNameLanguage = parseNameLanguage(input.proposedNameLanguage);
        anchorPersonId = relativePersonId;
      }

      // Resolve anchor person strictly inside a family the caller holds a valid code use for.
      const anchor = (await tx.query<{
        id: string;
        family_id: string;
        branch_id: string | null;
        living_status: string;
        is_archived: boolean;
        is_claimed: boolean;
        claimed_user_id: string | null;
      }>(
        `SELECT id, family_id, branch_id, living_status, is_archived, is_claimed, claimed_user_id
           FROM persons
          WHERE id = $1
          ${kind === 'CLAIM_EXISTING' ? 'FOR UPDATE' : 'FOR SHARE'}`,
        [anchorPersonId],
      )).rows[0];
      // Do the same checks for missing and hidden anchors, avoiding the obvious early-return timing oracle.
      const codeUse = await findActiveCodeUse(tx, actor.id, anchor?.family_id ?? null);
      if (familySqlScopeEnabled() && codeUse) setRequestPlace({ accountId:actor.id, familyId:codeUse.family_id, personId:null });
      const behind = await branchHidden(tx, null);
      if (!anchor || anchor.is_archived || !codeUse || behind.persons.includes(anchor.id)) throw personNotFound();

      // Serialize open/quota checks for this family.
      await tx.query("SELECT pg_advisory_xact_lock(hashtextextended('fcjoin:family:' || $1, 0))", [anchor.family_id]);

      const alreadyMember = (await tx.query<{ ok: boolean }>(
        `SELECT EXISTS (
           SELECT 1 FROM family_memberships
            WHERE account_id = $1 AND family_id = $2 AND status = 'ACTIVE'
         ) AS ok`,
        [actor.id, anchor.family_id],
      )).rows[0]?.ok === true;
      if (alreadyMember) {
        throw new ConflictException({ errorCode: 'ALREADY_A_MEMBER', message: 'You are already a member of this family' });
      }

      // An expired/revoked old request cannot reserve this account's place forever. Replacing it
      // stays inside the same account-locked transaction, so no intermediate session/access grant occurs.
      const obsolete = (await tx.query<{ code_id: string }>(
        `UPDATE family_code_join_requests r SET status = 'ENDED_CODE_REVOKED', ended_at = CURRENT_TIMESTAMP,
           updated_at = CURRENT_TIMESTAMP
          WHERE r.account_id = $1 AND r.family_id = $2 AND r.status = 'WAITING'
            AND r.id NOT IN (${liveFamilyCodeWaitingSql()}) RETURNING r.code_id`, [actor.id, anchor.family_id],
      )).rows;
      for (const old of obsolete) await tx.query(
        'UPDATE family_code_uses SET ended_at = COALESCE(ended_at, CURRENT_TIMESTAMP) WHERE account_id = $1 AND code_id = $2',
        [actor.id, old.code_id]);

      const openExisting = (await tx.query<{ id: string }>(
        `SELECT id FROM family_code_join_requests
          WHERE account_id = $1 AND family_id = $2 AND status = 'WAITING'
          LIMIT 1`,
        [actor.id, anchor.family_id],
      )).rows[0];
      if (openExisting) {
        throw new ConflictException({
          errorCode: 'JOIN_REQUEST_ALREADY_OPEN',
          message: 'You already have a request waiting in this family',
        });
      }

      const tries = (await tx.query<{ count: number }>(
        `SELECT count(*)::int AS count
           FROM family_code_join_requests
          WHERE account_id = $1 AND family_id = $2
            AND created_at >= CURRENT_TIMESTAMP - ($3::int * INTERVAL '1 day')`,
        [actor.id, anchor.family_id, FCJOIN_TRY_WINDOW_DAYS],
      )).rows[0].count;
      if (tries >= FCJOIN_MAX_TRIES_PER_FAMILY_30_DAYS) {
        throw new FamilyCodeJoinRateLimitException('JOIN_REQUEST_TRY_LIMIT', 86400);
      }

      const waitingCount = (await tx.query<{ count: number }>(
        `SELECT count(*)::int AS count
           FROM family_code_join_requests
          WHERE family_id = $1 AND status = 'WAITING'`,
        [anchor.family_id],
      )).rows[0].count;
      if (waitingCount >= FCJOIN_MAX_WAITING_PER_FAMILY) {
        throw new ConflictException({
          errorCode: 'FAMILY_WAITING_LIMIT',
          message: 'Too many requests are waiting in this family right now. Please try again later.',
        });
      }

      if (kind === 'CLAIM_EXISTING') {
        if (anchor.living_status !== 'LIVING') {
          throw new ConflictException({ errorCode: 'PLACE_NOT_FREE', message: 'This place cannot be claimed' });
        }
        if (anchor.is_claimed || anchor.claimed_user_id) {
          throw new ConflictException({ errorCode: 'PLACE_NOT_FREE', message: 'This person has already joined' });
        }
        const otherWaiting = (await tx.query<{ id: string }>(
          `SELECT id FROM family_code_join_requests
            WHERE target_person_id = $1 AND kind = 'CLAIM_EXISTING' AND status = 'WAITING'
            LIMIT 1`,
          [anchor.id],
        )).rows[0];
        if (otherWaiting) {
          throw new ConflictException({
            errorCode: 'PLACE_ALREADY_REQUESTED',
            message: 'Someone is already waiting for this place',
          });
        }
        const openClaim = (await tx.query<{ id: string }>(
          `SELECT id FROM profile_claims
            WHERE target_person_id = $1 AND status = ANY($2::text[])
            LIMIT 1`,
          [anchor.id, OPEN_CLAIM_STATUSES],
        )).rows[0];
        if (openClaim) {
          throw new ConflictException({
            errorCode: 'PLACE_ALREADY_REQUESTED',
            message: 'Someone is already waiting for this place',
          });
        }
      }

      // NO persons row, NO parent_links/spouse_links row, NO membership, NO role!
      let row: JoinRequestRow;
      try {
        row = (await tx.query<JoinRequestRow>(
          `INSERT INTO family_code_join_requests (
             family_id, code_id, account_id, issuer_account_id, issuer_person_id,
             kind, status, target_person_id, relative_person_id, relation_to_relative,
             proposed_name, proposed_name_language, note
           ) VALUES ($1, $2, $3, $4, $5, $6, 'WAITING', $7, $8, $9, $10, $11, $12)
           RETURNING *`,
          [
            anchor.family_id,
            codeUse.code_id,
            actor.id,
            codeUse.issuer_account_id,
            codeUse.issuer_person_id,
            kind,
            targetPersonId,
            relativePersonId,
            relationToRelative,
            proposedName,
            proposedNameLanguage,
            note,
          ],
        )).rows[0];
      } catch (error: unknown) {
        if ((error as { code?: string })?.code === '23505') {
          throw new ConflictException({
            errorCode: 'PLACE_ALREADY_REQUESTED',
            message: 'This place already has a waiting request',
          });
        }
        throw error;
      }

      await saveJoinProfile(tx, 'family_code_join_requests', row.id, actor.id, input.joinProfile);
      const admins = await activeFamilyAdmins(tx, anchor.family_id, {
        targetPersonId: anchorPersonId,
        excludeAccountId: actor.id,
      });
      if (admins.length) {
        await this.audit.recordAuditIntent(
          {
            action: FCJOIN_NOTICE_WAITING,
            entityType: 'FAMILY_CODE_JOIN',
            entityId: row.id,
            actorId: actor.id,
            actorRole: 'REGISTERED_USER',
            oldValue: null,
            newValue: { recipientIds: admins, familyId: anchor.family_id },
          },
          tx,
        );
      }

      await this.audit.recordAuditIntent(
        {
          action: 'FAMILY_CODE_JOIN_REQUESTED',
          entityType: 'FAMILY_CODE_JOIN',
          entityId: row.id,
          actorId: actor.id,
          actorRole: 'REGISTERED_USER',
          oldValue: null,
          newValue: { familyId: anchor.family_id, kind, codeId: codeUse.code_id },
        },
        tx,
      );

      return row.id;
    });

    return this.db.transaction((tx) => this.loadRequestDto(tx, createdId));
  }

  async me(actor: AuthenticatedUser): Promise<{ items: FamilyCodeJoinRequestDto[] }> {
    return this.db.transaction(async (tx) => {
      await assertAccountActive(tx, actor.id);
      const rows = (await tx.query<{ id: string }>(
        `SELECT id FROM family_code_join_requests
          WHERE account_id = $1
          ORDER BY (status = 'WAITING') DESC, created_at DESC
          LIMIT 20`,
        [actor.id],
      )).rows;
      const items: FamilyCodeJoinRequestDto[] = [];
      for (const r of rows) {
        const dto = await this.loadRequestDto(tx, r.id);
        if (dto.status !== 'WAITING' && dto.status !== 'APPROVED') {
          dto.familyNameNepali = null; dto.familyNameEnglish = null;
          dto.targetPersonId = null; dto.targetPersonName = null;
          dto.relativePersonId = null; dto.relativePersonName = null;
          dto.issuerPersonId = null; dto.issuerFirstName = null; dto.placedPersonId = null;
        }
        items.push(dto);
      }
      return { items };
    });
  }

  async withdraw(actor: AuthenticatedUser, rawRequestId: string): Promise<FamilyCodeJoinRequestDto> {
    const requestId = uuid(rawRequestId, 'requestId').toLowerCase();
    await identityTransaction(this.db, async (tx) => {
      const row = (await tx.query<JoinRequestRow>(
        'SELECT * FROM family_code_join_requests WHERE id = $1 AND account_id = $2 FOR UPDATE',
        [requestId, actor.id],
      )).rows[0];
      if (!row) throw requestNotFound();
      if (row.status !== 'WAITING') {
        throw new ConflictException({ errorCode: 'REQUEST_ALREADY_DECIDED', message: 'This request is no longer waiting' });
      }
      await endWaitingRequests(tx, [row], 'WITHDRAWN', { endCodeUse: true });
      await this.audit.recordAuditIntent(
        {
          action: 'FAMILY_CODE_JOIN_WITHDRAWN',
          entityType: 'FAMILY_CODE_JOIN',
          entityId: row.id,
          actorId: actor.id,
          actorRole: 'REGISTERED_USER',
          oldValue: { status: 'WAITING' },
          newValue: { status: 'WITHDRAWN', familyId: row.family_id },
        },
        tx,
      );
    });
    return this.db.transaction((tx) => this.loadRequestDto(tx, requestId));
  }

  async remindAdmin(actor: AuthenticatedUser, rawRequestId: string): Promise<{ reminded: true; adminsTold: number }> {
    const requestId = uuid(rawRequestId, 'requestId').toLowerCase();
    return this.db.transaction(async (tx) => {
      const row = await this.requireActiveWaitingRequest(tx, actor.id, requestId, true);
      if (
        row.last_manual_reminder_at &&
        Date.now() - new Date(row.last_manual_reminder_at).getTime() < FCJOIN_MANUAL_REMIND_GAP_HOURS * 3_600_000
      ) {
        throw new FamilyCodeJoinRateLimitException('REMIND_TOO_SOON', 3600);
      }
      await tx.query(
        'UPDATE family_code_join_requests SET last_manual_reminder_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP WHERE id = $1',
        [row.id],
      );
      const anchor = row.kind === 'CLAIM_EXISTING' ? row.target_person_id : row.relative_person_id;
      const admins = await activeFamilyAdmins(tx, row.family_id, {
        targetPersonId: anchor,
        excludeAccountId: actor.id,
      });
      if (admins.length) {
        await this.audit.recordAuditIntent(
          {
            action: FCJOIN_NOTICE_WAITING,
            entityType: 'FAMILY_CODE_JOIN',
            entityId: row.id,
            actorId: actor.id,
            actorRole: 'REGISTERED_USER',
            oldValue: null,
            newValue: { recipientIds: admins, familyId: row.family_id, manual: true },
          },
          tx,
        );
      }
      return { reminded: true as const, adminsTold: new Set(admins).size };
    });
  }

  // --- Stage 1 read-only news, posts & events (no contacts, photos, guest list, or full_members_only) ---

  async feed(
    actor: AuthenticatedUser,
    rawRequestId: string,
    rawLimit?: string,
    rawOffset?: string,
  ): Promise<{ items: FamilyCodeJoinFeedPostDto[]; total: number }> {
    const requestId = uuid(rawRequestId, 'requestId').toLowerCase();
    const limit = Math.min(Math.max(Number.parseInt(rawLimit ?? '20', 10) || 20, 1), 50);
    const offset = Math.max(Number.parseInt(rawOffset ?? '0', 10) || 0, 0);
    return this.db.transaction(async (tx) => {
      const req = await this.requireActiveWaitingRequest(tx, actor.id, requestId);
      const behind = await branchHidden(tx, null);

      const countRes = (await tx.query<{ total: number }>(
        `SELECT count(*)::int AS total
           FROM community_posts p
          WHERE p.family_id = $1
            AND p.deleted_at IS NULL
            AND p.status = 'PUBLISHED'
            AND p.audience = 'EVERYONE'
            AND p.full_members_only = FALSE
            AND NOT (p.author_user_id = ANY($2::uuid[]))
            AND NOT EXISTS (SELECT 1 FROM chat_blocks b
              WHERE (b.blocker_id = $3 AND b.blocked_id = p.author_user_id)
                 OR (b.blocker_id = p.author_user_id AND b.blocked_id = $3))`,
        [req.family_id, behind.accounts, actor.id],
      )).rows[0];

      const rows = (await tx.query<{
        id: string;
        title: string;
        content: string;
        category: string;
        created_at: Date;
        updated_at: Date;
      }>(
        `SELECT p.id, p.title, p.content, p.category, p.created_at, p.updated_at
           FROM community_posts p
          WHERE p.family_id = $1
            AND p.deleted_at IS NULL
            AND p.status = 'PUBLISHED'
            AND p.audience = 'EVERYONE'
            AND p.full_members_only = FALSE
            AND NOT (p.author_user_id = ANY($2::uuid[]))
            AND NOT EXISTS (SELECT 1 FROM chat_blocks b
              WHERE (b.blocker_id = $5 AND b.blocked_id = p.author_user_id)
                 OR (b.blocker_id = p.author_user_id AND b.blocked_id = $5))
          ORDER BY p.created_at DESC, p.id DESC
          LIMIT $3 OFFSET $4`,
        [req.family_id, behind.accounts, limit, offset, actor.id],
      )).rows;

      return {
        items: rows.map((p) => ({
          id: p.id,
          title: p.title,
          content: p.content,
          category: p.category,
          createdAt: new Date(p.created_at).toISOString(),
          updatedAt: new Date(p.updated_at).toISOString(),
        })),
        total: countRes.total,
      };
    });
  }

  async postDetail(
    actor: AuthenticatedUser,
    rawRequestId: string,
    rawPostId: string,
  ): Promise<FamilyCodeJoinFeedPostDto> {
    const requestId = uuid(rawRequestId, 'requestId').toLowerCase();
    const postId = uuid(rawPostId, 'postId').toLowerCase();
    return this.db.transaction(async (tx) => {
      const req = await this.requireActiveWaitingRequest(tx, actor.id, requestId);
      const behind = await branchHidden(tx, null);
      const row = (await tx.query<{
        id: string;
        title: string;
        content: string;
        category: string;
        created_at: Date;
        updated_at: Date;
      }>(
        `SELECT p.id, p.title, p.content, p.category, p.created_at, p.updated_at
           FROM community_posts p
          WHERE p.id = $1
            AND p.family_id = $2
            AND p.deleted_at IS NULL
            AND p.status = 'PUBLISHED'
            AND p.audience = 'EVERYONE'
            AND p.full_members_only = FALSE
            AND NOT (p.author_user_id = ANY($3::uuid[]))
            AND NOT EXISTS (SELECT 1 FROM chat_blocks b
              WHERE (b.blocker_id = $4 AND b.blocked_id = p.author_user_id)
                 OR (b.blocker_id = p.author_user_id AND b.blocked_id = $4))`,
        [postId, req.family_id, behind.accounts, actor.id],
      )).rows[0];
      if (!row) throw postNotFound();
      return {
        id: row.id,
        title: row.title,
        content: row.content,
        category: row.category,
        createdAt: new Date(row.created_at).toISOString(),
        updatedAt: new Date(row.updated_at).toISOString(),
      };
    });
  }

  async events(
    actor: AuthenticatedUser,
    rawRequestId: string,
  ): Promise<{ items: FamilyCodeJoinEventDto[] }> {
    const requestId = uuid(rawRequestId, 'requestId').toLowerCase();
    return this.db.transaction(async (tx) => {
      const req = await this.requireActiveWaitingRequest(tx, actor.id, requestId);
      const behind = await branchHidden(tx, null);
      const rows = (await tx.query<{
        id: string;
        title: string;
        description: string | null;
        starts_at: Date | null;
        date_bs: string | null;
        location: string | null;
        lifecycle_state: string;
      }>(
        `SELECT e.id, e.title, e.description, e.starts_at, e.date_bs, e.location, e.lifecycle_state
           FROM calendar_events e
          WHERE e.family_id = $1
            AND e.lifecycle_state = 'ACTIVE'
            AND e.recurrence_rule_id IS NULL
            AND e.audience_scope IN ('PUBLIC', 'COMMUNITY')
            AND NOT (e.host_user_id = ANY($2::uuid[]))
          ORDER BY COALESCE(e.starts_at, e.created_at) ASC, e.id ASC
          LIMIT 50`,
        [req.family_id, behind.accounts],
      )).rows;

      return {
        items: rows.map((e) => ({
          id: e.id,
          title: e.title,
          description: e.description,
          startsAt: iso(e.starts_at),
          endsAt: null,
          dateBs: e.date_bs,
          location: e.location,
          lifecycleState: e.lifecycle_state,
        })),
      };
    });
  }

  async eventDetail(
    actor: AuthenticatedUser,
    rawRequestId: string,
    rawEventId: string,
  ): Promise<FamilyCodeJoinEventDto> {
    const requestId = uuid(rawRequestId, 'requestId').toLowerCase();
    const eventId = uuid(rawEventId, 'eventId').toLowerCase();
    return this.db.transaction(async (tx) => {
      const req = await this.requireActiveWaitingRequest(tx, actor.id, requestId);
      const behind = await branchHidden(tx, null);
      const e = (await tx.query<{
        id: string;
        title: string;
        description: string | null;
        starts_at: Date | null;
        date_bs: string | null;
        location: string | null;
        lifecycle_state: string;
      }>(
        `SELECT e.id, e.title, e.description, e.starts_at, e.date_bs, e.location, e.lifecycle_state
           FROM calendar_events e
          WHERE e.id = $1
            AND e.family_id = $2
            AND e.lifecycle_state = 'ACTIVE'
            AND e.recurrence_rule_id IS NULL
            AND e.audience_scope IN ('PUBLIC', 'COMMUNITY')
            AND NOT (e.host_user_id = ANY($3::uuid[]))`,
        [eventId, req.family_id, behind.accounts],
      )).rows[0];
      if (!e) throw eventNotFound();
      return {
        id: e.id,
        title: e.title,
        description: e.description,
        startsAt: iso(e.starts_at),
        endsAt: null,
        dateBs: e.date_bs,
        location: e.location,
        lifecycleState: e.lifecycle_state,
      };
    });
  }

  // --- Stage 1 Chat: active family admins only (reuses ChatService block/report/limits) ---

  async listChats(
    actor: AuthenticatedUser,
    rawRequestId: string,
  ): Promise<{ threads: FamilyCodeJoinChatThreadDto[] }> {
    const requestId = uuid(rawRequestId, 'requestId').toLowerCase();
    return this.db.transaction(async (tx) => {
      const req = await this.requireActiveWaitingRequest(tx, actor.id, requestId);
      const anchor = req.kind === 'CLAIM_EXISTING' ? req.target_person_id : req.relative_person_id;
      const adminIds = await activeFamilyAdmins(tx, req.family_id, {
        targetPersonId: anchor,
        excludeAccountId: actor.id,
      });

      const threads: FamilyCodeJoinChatThreadDto[] = [];
      for (const adminId of adminIds) {
        const key = fcJoinDirectKey(req.id, actor.id, adminId);
        const conv = (await tx.query<{
          id: string;
          last_text: string | null;
          last_at: Date | null;
          msg_count: number;
        }>(
          `SELECT c.id,
                  (SELECT m.message_text FROM chat_messages m WHERE m.conversation_id = c.id AND m.deleted_at IS NULL ORDER BY m.sequence DESC LIMIT 1) AS last_text,
                  (SELECT m.created_at FROM chat_messages m WHERE m.conversation_id = c.id AND m.deleted_at IS NULL ORDER BY m.sequence DESC LIMIT 1) AS last_at,
                  (SELECT count(*)::int FROM chat_messages m WHERE m.conversation_id = c.id AND m.deleted_at IS NULL) AS msg_count
             FROM chat_conversations c
            WHERE c.direct_key = $1`,
          [key],
        )).rows[0];
        const block = await this.blockState(tx, actor.id, adminId);
        const names = await this.accountFirstNames(tx, adminId);
        threads.push({
          otherUserId: adminId,
          nameNe: names.ne,
          nameEn: names.en,
          conversationId: conv?.id ?? null,
          lastMessageText: conv?.last_text ?? null,
          lastMessageAt: iso(conv?.last_at),
          messageCount: conv?.msg_count ?? 0,
          blocked: block.blocked,
          blockedByMe: block.blockedByMe,
          canWrite: !block.blocked,
        });
      }
      return { threads };
    });
  }

  async getChat(
    actor: AuthenticatedUser,
    rawRequestId: string,
    rawWithUserId?: string,
  ): Promise<FamilyCodeJoinChatDetailDto> {
    const requestId = uuid(rawRequestId, 'requestId').toLowerCase();
    const withUserId = rawWithUserId ? uuid(rawWithUserId, 'with').toLowerCase() : null;
    return this.db.transaction(async (tx) => {
      const req = await this.requireActiveWaitingRequest(tx, actor.id, requestId);
      const otherId = await this.resolveAdminCounterpart(tx, req, actor.id, withUserId);
      return this.loadChatDetail(tx, req.id, actor.id, otherId, false);
    });
  }

  async sendChat(
    actor: AuthenticatedUser,
    rawRequestId: string,
    body: unknown,
    quotaError?: Error,
  ): Promise<FamilyCodeJoinChatMessageDto> {
    const requestId = uuid(rawRequestId, 'requestId').toLowerCase();
    allowedFields(body, ['text', 'clientMessageId', 'withUserId']);
    const input = (body ?? {}) as { text?: unknown; clientMessageId?: unknown; withUserId?: unknown };
    const text = textField(input.text, 'Message', FCJOIN_CHAT_MAX_LENGTH);
    const clientMessageId = input.clientMessageId === undefined
      ? null
      : uuid(input.clientMessageId, 'clientMessageId').toLowerCase();
    const withUserId = input.withUserId ? uuid(input.withUserId, 'withUserId').toLowerCase() : null;

    return this.db.transaction(async (tx) => {
      const req = await this.requireActiveWaitingRequest(tx, actor.id, requestId);
      const otherId = await this.resolveAdminCounterpart(tx, req, actor.id, withUserId);
      return this.writeChatMessage(tx, req, actor.id, otherId, text, clientMessageId, 'REGISTERED_USER', quotaError);
    });
  }

  async blockChat(actor: AuthenticatedUser, rawRequestId: string, body?: unknown): Promise<{ success: true }> {
    const requestId = uuid(rawRequestId, 'requestId').toLowerCase();
    allowedFields(body ?? {}, ['withUserId']);
    const input = (body ?? {}) as { withUserId?: unknown };
    const withUserId = input.withUserId ? uuid(input.withUserId, 'withUserId').toLowerCase() : null;
    const otherId = await this.db.transaction(async (tx) => {
      const req = await this.requireActiveWaitingRequest(tx, actor.id, requestId);
      return this.resolveAdminCounterpart(tx, req, actor.id, withUserId);
    });
    return this.chat.applyBlock(actor.id, otherId);
  }

  async unblockChat(actor: AuthenticatedUser, rawRequestId: string, body?: unknown): Promise<{ success: true }> {
    const requestId = uuid(rawRequestId, 'requestId').toLowerCase();
    allowedFields(body ?? {}, ['withUserId']);
    const input = (body ?? {}) as { withUserId?: unknown };
    const withUserId = input.withUserId ? uuid(input.withUserId, 'withUserId').toLowerCase() : null;
    const otherId = await this.db.transaction(async (tx) => {
      const req = await this.requireActiveWaitingRequest(tx, actor.id, requestId);
      return this.resolveAdminCounterpart(tx, req, actor.id, withUserId);
    });
    return this.chat.removeBlock(actor.id, otherId);
  }

  async reportChatMessage(
    actor: AuthenticatedUser,
    rawRequestId: string,
    rawMessageId: string,
    body: unknown,
  ): Promise<{ id?: string; status?: string; alreadyReported: boolean }> {
    const requestId = uuid(rawRequestId, 'requestId').toLowerCase();
    const messageId = uuid(rawMessageId, 'messageId').toLowerCase();
    allowedFields(body, ['reason', 'withUserId']);
    const input = (body ?? {}) as { reason?: unknown; withUserId?: unknown };
    const withUserId = input.withUserId ? uuid(input.withUserId, 'withUserId').toLowerCase() : null;
    return this.db.transaction(async (tx) => {
      const req = await this.requireActiveWaitingRequest(tx, actor.id, requestId);
      const otherId = await this.resolveAdminCounterpart(tx, req, actor.id, withUserId);
      const convId = await this.findConversationId(tx, req.id, actor.id, otherId);
      if (!convId) throw new NotFoundException('Message not found');
      return this.chat.insertMessageReport(tx, convId, messageId, actor.id, { reason: input.reason });
    });
  }

  // --- Admin review & decision ---

  /** People waiting; with `refused`, those refused in the last seven days, whose refusal can be undone. */
  async adminList(actor: AuthenticatedUser, rawFamilyId: string, refused = false): Promise<{ items: FamilyCodeJoinRequestDto[] }> {
    const familyId = uuid(rawFamilyId, 'familyId').toLowerCase();
    return this.db.transaction(async (tx) => {
      await assertAccountActive(tx, actor.id);
      const famAdmin = await isFamilyAdmin(tx, actor.id, familyId);
      const rows = (await tx.query<JoinRequestRow>(
        `SELECT * FROM family_code_join_requests
          WHERE family_id = $1 AND ${refused
            ? `status = 'DECLINED' AND undo_until > CURRENT_TIMESTAMP AND NOT ${withdrawnSinceSql('family_code_join_requests')}
               ORDER BY decided_at DESC, id ASC LIMIT 20`
            : "status = 'WAITING' ORDER BY created_at ASC, id ASC"}`,
        [familyId],
      )).rows;

      const items: FamilyCodeJoinRequestDto[] = [];
      for (const row of rows) {
        const anchor = row.kind === 'CLAIM_EXISTING' ? row.target_person_id : row.relative_person_id;
        const allowed = famAdmin
          ? !(await checkRequestHiddenFromAdmin(tx, actor.id, row))
          : await canAdministerJoinRequest(tx, actor.id, familyId, {
              targetPersonId: anchor,
              excludeAccountId: row.account_id,
            });
        const parentSecond = !refused && !allowed && !!row.first_approval_by &&
          (await childConfirmers(tx, row, row.first_approval_target_person_id ?? row.target_person_id)).includes(actor.id);
        if (!allowed && !parentSecond) continue;
        items.push(await this.loadRequestDto(tx, row.id, actor.id));
      }
      if (!famAdmin && !items.length) {
        // Confirm caller has some admin/branch-admin authority in this family, else 404.
        const anyBranch = (await tx.query<{ ok: boolean }>(
          `SELECT EXISTS (
             SELECT 1 FROM user_roles r JOIN branches b ON b.id = r.branch_id
              WHERE r.user_id = $1 AND b.family_id = $2 AND r.role = 'BRANCH_ADMIN'
           ) OR EXISTS (
             SELECT 1 FROM family_branch_admins a JOIN family_branches b ON b.id = a.branch_id
              WHERE a.account_id = $1 AND b.family_id = $2 AND b.status = 'ACTIVE'
           ) AS ok`,
          [actor.id, familyId],
        )).rows[0]?.ok === true;
        if (!anyBranch) throw requestNotFound();
      }
      return { items };
    });
  }

  async adminDetail(actor: AuthenticatedUser, rawRequestId: string): Promise<FamilyCodeJoinRequestDto & { alreadyAnswered?: ReviewAnswerSummary }> {
    const requestId = uuid(rawRequestId, 'requestId').toLowerCase();
    return this.db.transaction(async (tx) => {
      await assertAccountActive(tx, actor.id);
      const row = (await tx.query<JoinRequestRow>(
        'SELECT * FROM family_code_join_requests WHERE id = $1',
        [requestId],
      )).rows[0];
      if (!row) throw requestNotFound();
      const anchor = row.kind === 'CLAIM_EXISTING' ? row.target_person_id : row.relative_person_id;
      const allowed = await canAdministerJoinRequest(tx, actor.id, row.family_id, {
        targetPersonId: anchor,
        excludeAccountId: row.account_id,
      });
      if (!allowed && !(row.first_approval_by && (await childConfirmers(tx, row, row.first_approval_target_person_id ?? row.target_person_id)).includes(actor.id))) throw requestNotFound();
      const detail = await this.loadRequestDto(tx, row.id, actor.id);
      const answer = row.status === 'APPROVED' ? 'YES' : row.status === 'DECLINED' ? 'NO' : undefined;
      const alreadyAnswered = await reviewAnswerSummary(this.db, actor.id, row.decided_by, answer, tx, async () => {
        const viewer = this.circles ? await this.circles.withCircles(viewerOf(actor), tx) : viewerOf(actor);
        return person => new PrivacyEngineService().isRecordVisible(person, viewer) ? 'NAME' : false;
      });
      return { ...detail, ...(alreadyAnswered ? { alreadyAnswered } : {}) };
    });
  }

  async adminUndoDecline(actor: AuthenticatedUser, rawRequestId: string): Promise<FamilyCodeJoinRequestDto> {
    const requestId = uuid(rawRequestId, 'requestId').toLowerCase();
    await identityTransaction(this.db, async (tx) => {
      await assertAccountActive(tx, actor.id, true);
      const family = (await tx.query<{ family_id: string }>(
        'SELECT family_id FROM family_code_join_requests WHERE id = $1', [requestId],
      )).rows[0];
      if (!family) throw requestNotFound();
      await holdFamilyAdmins(tx, family.family_id);
      // Code before request, as in adminDecide; exclusive for reopening the use.
      await tx.query(
        `SELECT c.id FROM family_codes c
         JOIN family_code_join_requests r ON r.code_id = c.id WHERE r.id = $1 FOR UPDATE OF c`, [requestId],
      );
      const req = (await tx.query<JoinRequestRow>(
        'SELECT * FROM family_code_join_requests WHERE id = $1 FOR UPDATE', [requestId],
      )).rows[0];
      if (!req) throw requestNotFound();
      const anchor = req.kind === 'CLAIM_EXISTING' ? req.target_person_id : req.relative_person_id;
      if (!(await canAdministerJoinRequest(tx, actor.id, req.family_id, {
        targetPersonId: anchor, excludeAccountId: req.account_id,
      }))) throw requestNotFound();
      const fail = (errorCode: string): never => { throw new ConflictException({ errorCode }); };
      if (req.status !== 'DECLINED') fail('REQUEST_NOT_DECLINED');
      // The person asked again and then took that back: their last word stands.
      if ((await tx.query(
        `SELECT 1 FROM family_code_join_requests r WHERE r.id = $1 AND ${withdrawnSinceSql('r')}`, [req.id],
      )).rows.length) fail('REQUEST_NOT_DECLINED');
      const timely = (await tx.query<{ ok: boolean }>(
        'SELECT $1::timestamptz > CURRENT_TIMESTAMP AS ok', [req.undo_until],
      )).rows[0]?.ok;
      if (!timely) fail('UNDO_EXPIRED');
      if (!anchor) throw requestNotFound();
      const { user, person } = await lockAccountAndPerson(tx, req.account_id, anchor);
      await assertAccountActive(tx, req.account_id);
      if (!person || person.family_id !== req.family_id || person.is_archived) fail('PLACE_TAKEN');
      if (req.kind === 'CLAIM_EXISTING' &&
          (person?.is_claimed || person?.claimed_user_id || person?.living_status !== 'LIVING')) fail('PLACE_TAKEN');
      await tx.query("SELECT pg_advisory_xact_lock(hashtextextended('fcjoin:family:' || $1, 0))", [req.family_id]);
      const other = (await tx.query<{ ok: boolean }>(
        // This family only: a request elsewhere neither stops the undo nor is told to this admin.
        `SELECT EXISTS (SELECT 1 FROM family_code_join_requests WHERE account_id = $1 AND family_id = $2 AND status = 'WAITING')
          OR EXISTS (SELECT 1 FROM family_memberships WHERE account_id = $1 AND family_id = $2 AND status = 'ACTIVE') AS ok`,
        [req.account_id, req.family_id],
      )).rows[0]?.ok;
      if (!user || other) fail('HAS_OTHER_REQUEST');
      if (req.kind === 'CLAIM_EXISTING' && (await tx.query(
        "SELECT id FROM family_code_join_requests WHERE target_person_id = $1 AND kind = 'CLAIM_EXISTING' AND status = 'WAITING'",
        [req.target_person_id],
      )).rows.length) fail('PLACE_TAKEN');
      const waiting = (await tx.query<{ count: number }>(
        "SELECT count(*)::int AS count FROM family_code_join_requests WHERE family_id = $1 AND status = 'WAITING'", [req.family_id],
      )).rows[0].count;
      if (waiting >= FCJOIN_MAX_WAITING_PER_FAMILY) fail('FAMILY_WAITING_LIMIT');
      // This person's use was counted when the code was entered, so a full code
      // is no obstacle: nobody new comes in by it.
      const use = await tx.query(
        `UPDATE family_code_uses SET ended_at = NULL WHERE code_id = $1 AND account_id = $2 RETURNING code_id`,
        [req.code_id, req.account_id],
      );
      // Reuse joining's issuer, sharing, active-family, expiry and revocation checks.
      // Any failure rolls back the reopened use as well.
      if (!use.rowCount || !(await findActiveCodeUse(tx, req.account_id, req.family_id, req.code_id))) fail('CODE_CLOSED');
      await tx.query(
        `UPDATE family_code_join_requests SET status = 'WAITING', decided_by = NULL, decided_at = NULL,
          ended_at = NULL, undo_until = NULL, decision_reason = NULL, first_approval_by = NULL,
          first_approval_at = NULL, first_approval_key = NULL, first_approval_target_person_id = NULL,
          first_approval_relative_person_id = NULL, first_approval_details = NULL, updated_at = CURRENT_TIMESTAMP
         WHERE id = $1`, [req.id],
      );
      await this.audit.recordAuditIntent({
        action: 'FAMILY_CODE_JOIN_DECLINE_UNDO_AUDIT', entityType: 'FAMILY_CODE_JOIN', entityId: req.id,
        actorId: actor.id, actorRole: 'ADMIN',
        oldValue: { status: 'DECLINED', decidedBy: req.decided_by, hadReason: Boolean(req.decision_reason) },
        newValue: { status: 'WAITING', undoneBy: actor.id, hadReason: Boolean(req.decision_reason) },
      }, tx);
      await this.emitSimpleNotice(tx, FCJOIN_NOTICE_DECLINE_UNDONE, req.id, actor.id, [req.account_id]);
    });
    return this.db.transaction((tx) => this.loadRequestDto(tx, requestId, actor.id));
  }

  async adminDecide(
    actor: AuthenticatedUser,
    rawRequestId: string,
    body: unknown,
  ): Promise<FamilyCodeJoinRequestDto> {
    const requestId = uuid(rawRequestId, 'requestId').toLowerCase();
    allowedFields(body, [
      'decision',
      'existingPersonId',
      'relativePersonId',
      'relationToRelative',
      'proposedName',
      'proposedNameLanguage',
      'reason',
    ]);
    const input = (body ?? {}) as Partial<FamilyCodeJoinAdminDecisionDto>;
    if (input.decision !== 'APPROVE' && input.decision !== 'OTHER_PLACE' && input.decision !== 'DECLINE') {
      throw new BadRequestException({ errorCode: 'INVALID_DECISION', message: 'Choose approve, other place, or no' });
    }
    const reason = cleanOptionalText(input.reason, FCJOIN_REASON_MAX_LENGTH, 'REASON_TOO_LONG');

    await identityTransaction(this.db, async (tx) => {
      // A yes may add to the tree, so the tree is held before any row, as every change of it does.
      if (input.decision !== 'DECLINE') await this.links.acquireGraphMutationLock(tx);
      await assertAccountActive(tx, actor.id, true);
      const family = (await tx.query<{ family_id: string }>('SELECT family_id FROM family_code_join_requests WHERE id = $1', [requestId])).rows[0];
      if (!family) throw requestNotFound();
      await holdFamilyAdmins(tx, family.family_id);
      // Match code revocation's lock order (code before request).
      await tx.query(
        `SELECT c.id FROM family_codes c JOIN family_code_join_requests r ON r.code_id = c.id
          WHERE r.id = $1 FOR SHARE OF c`,
        [requestId],
      );
      const req = (await tx.query<JoinRequestRow>(
        'SELECT * FROM family_code_join_requests WHERE id = $1 FOR UPDATE',
        [requestId],
      )).rows[0];
      if (!req) throw requestNotFound();

      const anchor = req.kind === 'CLAIM_EXISTING' ? req.target_person_id : req.relative_person_id;
      const allowed = await canAdministerJoinRequest(tx, actor.id, req.family_id, {
        targetPersonId: anchor,
        excludeAccountId: req.account_id,
      });
      const parentTarget = input.decision === 'OTHER_PLACE' && input.existingPersonId
        ? uuid(input.existingPersonId, 'existingPersonId').toLowerCase() : req.target_person_id;
      const parentSecond = !allowed && !!req.first_approval_by && input.decision !== 'DECLINE' && !!parentTarget
        && (await childConfirmers(tx, req, parentTarget)).includes(actor.id);
      if (!allowed && !parentSecond) throw requestNotFound();

      if (req.status !== 'WAITING') {
        throw new ConflictException({
          errorCode: 'REQUEST_ALREADY_DECIDED',
          message: 'This request has already been answered',
        });
      }

      const undoUntil = new Date(Date.now() + FCJOIN_UNDO_WINDOW_DAYS * 86_400_000);

      if (input.decision === 'DECLINE') {
        await endWaitingRequests(tx, [req], 'DECLINED', {
          decidedBy: actor.id,
          reason,
          endCodeUse: true,
          undoUntil,
        });
        await this.emitSimpleNotice(tx, FCJOIN_NOTICE_DECLINED, req.id, actor.id, [req.account_id]);
        await this.audit.recordAuditIntent(
          {
            action: 'FAMILY_CODE_JOIN_DECLINED',
            entityType: 'FAMILY_CODE_JOIN',
            entityId: req.id,
            actorId: actor.id,
            actorRole: 'ADMIN',
            oldValue: { status: 'WAITING' },
            newValue: { status: 'DECLINED', familyId: req.family_id, hasReason: Boolean(reason) },
          },
          tx,
        );
        return;
      }

      // Lock the live code/use before granting access; revocation holds the code lock too.
      if (!(await findActiveCodeUse(tx, req.account_id, req.family_id, req.code_id))) throw requestNotFound();
      const applicant = (await tx.query<{ minor: boolean }>(
        `SELECT ${accountMinorSql('u')} AS minor FROM user_accounts u WHERE u.id = $1 FOR UPDATE`,
        [req.account_id],
      )).rows[0];
      const confirmChild = async (targetId: string | null, placement: FamilyCodeJoinAdminDecisionDto): Promise<boolean> => {
        const confirmers = await childConfirmers(tx, req, targetId);
        const outcome = await childApproval(tx, req, actor.id, {
          decision: placement.decision as 'APPROVE' | 'OTHER_PLACE', existingPersonId: placement.existingPersonId ?? null,
          relativePersonId: placement.relativePersonId ?? null, relationToRelative: placement.relationToRelative ?? null,
          proposedName: placement.proposedName ?? null, proposedNameLanguage: placement.proposedNameLanguage ?? null,
        }, confirmers);
        if (outcome === 'WAITING') await this.emitSimpleNotice(tx, FCJOIN_NOTICE_WAITING, req.id, actor.id,
          [...confirmers.filter((id) => id !== actor.id), req.account_id], { reviewState: 'ONE_MORE_ADMIN_NEEDED' });
        return outcome === 'APPROVED';
      };

      // APPROVE or OTHER_PLACE: make full member through the EXISTING joinAccountToPerson() code.
      const isOtherPlace = input.decision === 'OTHER_PLACE';
      let placedPersonId: string;
      let changeRequestId: string | null = null;
      const createdPersonIds: string[] = [];
      const unplaced = (await tx.query<{ id: string; status: string }>(
        `SELECT id, status FROM unplaced_memberships WHERE account_id = $1 AND family_id = $2
          AND status IN ('WAITING', 'MIT_FRIEND') FOR UPDATE`, [req.account_id, req.family_id],
      )).rows[0];

      if (
        (isOtherPlace && input.existingPersonId) ||
        (!isOtherPlace && req.kind === 'CLAIM_EXISTING')
      ) {
        const targetId = isOtherPlace
          ? uuid(input.existingPersonId, 'existingPersonId').toLowerCase()
          : req.target_person_id!;
        const canTarget = await canAdministerJoinRequest(tx, actor.id, req.family_id, {
          targetPersonId: targetId,
          excludeAccountId: req.account_id,
        });
        if (!canTarget && !parentSecond) throw personNotFound();

        const { user, person } = await lockAccountAndPerson(tx, req.account_id, targetId);
        if (!user || !user.is_active || user.is_suspended || user.deleted_at) {
          await endWaitingRequests(tx, [req], 'ENDED_ACCOUNT_CLOSED', { decidedBy: actor.id });
          throw new ConflictException({ errorCode: 'ACCOUNT_INACTIVE', message: 'This account is no longer active' });
        }
        if (user.person_id) {
          throw new ConflictException({ errorCode: 'ACCOUNT_ALREADY_LINKED', message: 'This account is already linked to a person' });
        }
        if (!person || (person as unknown as { family_id?: string }).family_id !== req.family_id) {
          throw personNotFound();
        }
        if (person.is_archived || person.living_status !== 'LIVING' || !person.branch_id) {
          throw new ConflictException({ errorCode: 'PLACE_NOT_FREE', message: 'This person cannot be joined' });
        }
        if (person.is_claimed || person.claimed_user_id) {
          await endWaitingRequests(tx, [req], 'ENDED_PLACE_TAKEN', { decidedBy: actor.id });
          throw new ConflictException({ errorCode: 'PLACE_NOT_FREE', message: 'This person has already joined' });
        }

        if (applicant?.minor || isLivingMinor({ ...person, birth_date_ad: person.birth_date_ad_text })) {
          if (!(await confirmChild(targetId, isOtherPlace ? { decision: 'OTHER_PLACE', existingPersonId: targetId } : { decision: 'APPROVE' }))) return;
        } else if (!allowed) throw requestNotFound();
        await joinAccountToPerson(tx, this.users, req.account_id, person, actor.id, req.id);
        placedPersonId = person.id;
      } else {
        // Create new person next to relative (either ADD_SELF approval or OTHER_PLACE beside a relative).
        const relPersonId = isOtherPlace
          ? uuid(input.relativePersonId, 'relativePersonId').toLowerCase()
          : req.relative_person_id!;
        const relation = isOtherPlace
          ? parseRelation(input.relationToRelative)
          : req.relation_to_relative!;
        const name = isOtherPlace && input.proposedName !== undefined
          ? cleanRequiredName(input.proposedName)
          : cleanRequiredName(req.proposed_name);
        const lang = isOtherPlace && input.proposedNameLanguage !== undefined
          ? parseNameLanguage(input.proposedNameLanguage)
          : req.proposed_name_language ?? 'en';

        const canRel = await canAdministerJoinRequest(tx, actor.id, req.family_id, {
          targetPersonId: relPersonId,
          excludeAccountId: req.account_id,
        });
        if (!canRel) throw personNotFound();

        const relative = (await tx.query<{
          id: string;
          family_id: string;
          branch_id: string | null;
          generation: number | null;
          is_archived: boolean;
        }>(
          'SELECT id, family_id, branch_id, generation, is_archived FROM persons WHERE id = $1 FOR UPDATE',
          [relPersonId],
        )).rows[0];
        if (!relative || relative.family_id !== req.family_id || relative.is_archived || !relative.branch_id) {
          throw personNotFound();
        }

        // Check joining account is active and unlinked before creating any person record.
        const joiningAccount = (await tx.query<{
          id: string;
          person_id: string | null;
          is_active: boolean;
          is_suspended: boolean;
          deleted_at: Date | null;
        }>(
          'SELECT id, person_id, is_active, is_suspended, deleted_at FROM user_accounts WHERE id = $1 FOR UPDATE',
          [req.account_id],
        )).rows[0];
        if (!joiningAccount || !joiningAccount.is_active || joiningAccount.is_suspended || joiningAccount.deleted_at) {
          await endWaitingRequests(tx, [req], 'ENDED_ACCOUNT_CLOSED', { decidedBy: actor.id });
          throw new ConflictException({ errorCode: 'ACCOUNT_INACTIVE', message: 'This account is no longer active' });
        }
        if (familySqlScopeEnabled() && joiningAccount) joiningAccount.person_id = await accountPersonInFamily(tx, req.account_id, req.family_id);
        if (joiningAccount.person_id) {
          throw new ConflictException({ errorCode: 'ACCOUNT_ALREADY_LINKED', message: 'This account is already linked to a person' });
        }

        if (!allowed) throw requestNotFound();
        if (applicant?.minor && !(await confirmChild(null, isOtherPlace ? { decision: 'OTHER_PLACE', relativePersonId: relative.id, relationToRelative: relation, proposedName: name, proposedNameLanguage: lang } : { decision: 'APPROVE' }))) return;
        changeRequestId = (await tx.query<{ id: string }>(
          `INSERT INTO genealogy_change_requests (target_person_id, requester_user_id, request_type, status,
             proposed_changes, reason, reviewed_by, reviewed_at)
           VALUES ($1, $2, $3, 'APPROVED', $4::jsonb, $5, $6, CURRENT_TIMESTAMP) RETURNING id`,
          [relative.id, req.account_id, 'ADD_ME', JSON.stringify({ relationToRelative: relation, relativePersonId: relative.id, ...(lang === 'ne' ? { primaryNameNepali: name } : { primaryNameEnglish: name }) }),
            reason ?? 'Family code placement', actor.id],
        )).rows[0].id;

        if (relation === 'SIBLING') {
          // Correct parentage only: link to existing verified parent(s), NEVER invent a parent or gender.
          const parents = (await tx.query<{ parent_id: string; parent_type: string }>(
            `SELECT parent_id, parent_type
               FROM parent_links
              WHERE child_id = $1 AND family_id = $2 AND confidence = 'VERIFIED'
              ORDER BY parent_id`,
            [relative.id, req.family_id],
          )).rows;
          if (!parents.length) {
            throw new ConflictException({
              errorCode: 'NO_VERIFIED_PARENT_FOR_SIBLING',
              message: 'Add a parent first, or choose another place in the tree',
            });
          }
          const created = (await tx.query<{ id: string; branch_id: string | null }>(
            `INSERT INTO persons (
               gender, living_status, branch_id, family_id, generation, version,
               created_via, birth_source, is_minor_protected
             ) VALUES ($1, 'LIVING', $2, $3, $4, 1, 'proposal', 'self_reported', $5)
             RETURNING id, branch_id`,
            [Gender.UNKNOWN, relative.branch_id, req.family_id, relative.generation, applicant?.minor ?? false],
          )).rows[0];
          const parts = name.trim().split(/\s+/);
          await tx.query(
            `INSERT INTO person_names (person_id, language, first_name, last_name, full_name, is_primary)
             VALUES ($1, $2, $3, $4, $5, TRUE)`,
            [created.id, lang, parts[0] || name, parts.slice(1).join(' '), name],
          );
          for (const parent of parents) {
            await tx.query(
              `INSERT INTO parent_links (parent_id, child_id, parent_type, confidence, created_by, trust, family_id)
               VALUES ($1, $2, $3, 'VERIFIED', $4, 'verifier', $5)
               ON CONFLICT (parent_id, child_id) DO NOTHING`,
              [parent.parent_id, created.id, parent.parent_type, actor.id, req.family_id],
            );
            await alignGenerations(tx, parent.parent_id, created.id, 1);
          }
          await joinAccountToPerson(tx, this.users, req.account_id, created, actor.id, req.id);
          placedPersonId = created.id;
          createdPersonIds.push(created.id);
        } else {
          // Reuse existing applyAddition for CHILD / PARENT / SPOUSE (no invented gender or other parent).
          const requestType = relation === 'CHILD' ? 'ADD_CHILD' : relation === 'PARENT' ? 'ADD_PARENT' : 'ADD_SPOUSE';
          const changes = {
            ...(lang === 'ne' ? { primaryNameNepali: name } : { primaryNameEnglish: name }),
            gender: Gender.UNKNOWN,
            livingStatus: 'LIVING',
          };
          const createdId = await applyAddition(tx, this.links, {
            requestType,
            changes,
            targetPerson: {
              id: relative.id,
              branch_id: relative.branch_id,
              generation: relative.generation ?? 1,
            },
            changeRequestId: changeRequestId!,
            actor: {
              id: actor.id,
              roles: actor.roles,
              roleAssignments: actor.roleAssignments,
            },
            notes: reason ?? 'Approved from family code join request',
            origin: {
              createdVia: 'proposal',
              birthSource: 'self_reported',
              trust: 'verifier',
              minorProtected: applicant?.minor ?? false,
            },
          });
          if (!createdId) {
            throw new ConflictException({ errorCode: 'PLACEMENT_FAILED', message: 'Could not place this person' });
          }
          await joinAccountToPerson(tx, this.users, req.account_id, { id: createdId, branch_id: relative.branch_id }, actor.id, req.id);
          placedPersonId = createdId;
          createdPersonIds.push(createdId);
        }
      }

      await applyRequestJoinProfile(tx, 'family_code_join_requests', req.id, placedPersonId!);
      const admins = await activeFamilyAdmins(tx, req.family_id, { targetPersonId: placedPersonId, excludeAccountId: req.account_id });
      const alone = await mayDecideAlone(tx, {
        actorId: actor.id, applicantId: req.account_id, familyId: req.family_id, branchAdmins: admins, others: admins,
      });
      const claimId = (await tx.query<{ id: string }>(
        `INSERT INTO profile_claims (target_person_id, claimant_user_id, status, via, relationship_description,
           statement_of_truth, reviewed_by, reviewed_at)
         VALUES ($1, $2, 'APPROVED', 'invitation', $3, TRUE, $4, CURRENT_TIMESTAMP) RETURNING id`,
        [placedPersonId, req.account_id, alone ? ALONE_NOTE : 'Family code join approved', actor.id],
      )).rows[0].id;
      // Adult one-admin approval is final even with other admins; all these placements have the same undo.
      await recordAloneDecision(tx, { familyId: req.family_id, claimId, accountId: req.account_id,
        personId: placedPersonId, decidedBy: actor.id, createdPersonIds, unplaced });
      if (unplaced) await tx.query(
        `UPDATE unplaced_memberships SET status = 'PLACED', placed_person_id = $2, placed_by = $3,
          ended_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP WHERE id = $1`,
        [unplaced.id, placedPersonId, actor.id]);

      await tx.query(
        `UPDATE family_code_join_requests
            SET status = 'APPROVED',
                placed_person_id = $2,
                placed_by_other_place = $3,
                decided_by = $4,
                decided_at = CURRENT_TIMESTAMP,
                decision_reason = $5,
                undo_until = $6,
                claim_id = $7,
                change_request_id = $8,
                ended_at = CURRENT_TIMESTAMP,
                updated_at = CURRENT_TIMESTAMP
          WHERE id = $1`,
        [req.id, placedPersonId, isOtherPlace, actor.id, reason, undoUntil, claimId, changeRequestId],
      );

      // End any competing waiting requests for that exact person at once.
      const competing = (await tx.query<{ id: string; account_id: string; code_id: string }>(
        `SELECT id, account_id, code_id
           FROM family_code_join_requests
          WHERE id <> $1 AND status = 'WAITING'
            AND kind = 'CLAIM_EXISTING' AND target_person_id = $2
          FOR UPDATE`,
        [req.id, placedPersonId],
      )).rows;
      if (competing.length) {
        await endWaitingRequests(tx, competing, 'ENDED_PLACE_TAKEN', { decidedBy: actor.id, endCodeUse: true });
        await this.emitSimpleNotice(tx, FCJOIN_NOTICE_ENDED, req.id, actor.id, competing.map((c) => c.account_id));
      }

      await this.emitSimpleNotice(tx, FCJOIN_NOTICE_APPROVED, req.id, actor.id, [req.account_id]);
      await this.audit.recordAuditIntent(
        {
          action: isOtherPlace ? 'FAMILY_CODE_JOIN_PLACED_OTHER' : 'FAMILY_CODE_JOIN_APPROVED',
          entityType: 'FAMILY_CODE_JOIN',
          entityId: req.id,
          actorId: actor.id,
          actorRole: 'ADMIN',
          oldValue: { status: 'WAITING' },
          newValue: { status: 'APPROVED', familyId: req.family_id, placedPersonId, otherPlace: isOtherPlace },
        },
        tx,
      );
    });

    return this.db.transaction((tx) => this.loadRequestDto(tx, requestId, actor.id));
  }

  // --- Admin chat with waiting requester ---

  async adminGetChat(actor: AuthenticatedUser, rawRequestId: string): Promise<FamilyCodeJoinChatDetailDto> {
    const requestId = uuid(rawRequestId, 'requestId').toLowerCase();
    return this.db.transaction(async (tx) => {
      const req = await this.requireAdminForRequest(tx, actor.id, requestId);
      return this.loadChatDetail(tx, req.id, actor.id, req.account_id, true);
    });
  }

  async adminSendChat(
    actor: AuthenticatedUser,
    rawRequestId: string,
    body: unknown,
    quotaError?: Error,
  ): Promise<FamilyCodeJoinChatMessageDto> {
    const requestId = uuid(rawRequestId, 'requestId').toLowerCase();
    allowedFields(body, ['text', 'clientMessageId']);
    const input = (body ?? {}) as { text?: unknown; clientMessageId?: unknown };
    const text = textField(input.text, 'Message', FCJOIN_CHAT_MAX_LENGTH);
    const clientMessageId = input.clientMessageId === undefined
      ? null
      : uuid(input.clientMessageId, 'clientMessageId').toLowerCase();

    return this.db.transaction(async (tx) => {
      const req = await this.requireAdminForRequest(tx, actor.id, requestId);
      if (req.status !== 'WAITING') {
        throw new ConflictException({ errorCode: 'REQUEST_ALREADY_DECIDED', message: 'This request is no longer waiting' });
      }
      return this.writeChatMessage(tx, req, actor.id, req.account_id, text, clientMessageId, 'ADMIN', quotaError);
    });
  }

  async adminBlockChat(actor: AuthenticatedUser, rawRequestId: string): Promise<{ success: true }> {
    const requestId = uuid(rawRequestId, 'requestId').toLowerCase();
    const otherId = await this.db.transaction(async (tx) => (await this.requireAdminForRequest(tx, actor.id, requestId)).account_id);
    return this.chat.applyBlock(actor.id, otherId);
  }

  async adminUnblockChat(actor: AuthenticatedUser, rawRequestId: string): Promise<{ success: true }> {
    const requestId = uuid(rawRequestId, 'requestId').toLowerCase();
    const otherId = await this.db.transaction(async (tx) => (await this.requireAdminForRequest(tx, actor.id, requestId)).account_id);
    return this.chat.removeBlock(actor.id, otherId);
  }

  async adminReportChatMessage(
    actor: AuthenticatedUser,
    rawRequestId: string,
    rawMessageId: string,
    body: unknown,
  ): Promise<{ id?: string; status?: string; alreadyReported: boolean }> {
    const requestId = uuid(rawRequestId, 'requestId').toLowerCase();
    const messageId = uuid(rawMessageId, 'messageId').toLowerCase();
    allowedFields(body, ['reason']);
    const input = (body ?? {}) as { reason?: unknown };
    return this.db.transaction(async (tx) => {
      const req = await this.requireAdminForRequest(tx, actor.id, requestId);
      const convId = await this.findConversationId(tx, req.id, actor.id, req.account_id);
      if (!convId) throw new NotFoundException('Message not found');
      return this.chat.insertMessageReport(tx, convId, messageId, actor.id, { reason: input.reason });
    });
  }

  // --- Admin reminders (day 3 and day 7) ---

  async runReminders(now = new Date()): Promise<{ day3: number; day7: number }> {
    const day3Cutoff = new Date(now.getTime() - FCJOIN_REMIND_DAY3_DAYS * 86_400_000);
    const day7Cutoff = new Date(now.getTime() - FCJOIN_REMIND_DAY7_DAYS * 86_400_000);
    let day3 = 0;
    let day7 = 0;

    await this.db.transaction(async (tx) => {
      const due3 = (await tx.query<JoinRequestRow>(
        `SELECT * FROM family_code_join_requests
          WHERE status = 'WAITING' AND reminded_day3_at IS NULL AND created_at <= $1
          ORDER BY created_at ASC LIMIT 50
          FOR UPDATE SKIP LOCKED`,
        [day3Cutoff],
      )).rows;
      for (const req of due3) {
        await tx.query(
          'UPDATE family_code_join_requests SET reminded_day3_at = $2, updated_at = CURRENT_TIMESTAMP WHERE id = $1',
          [req.id, now],
        );
        const anchor = req.kind === 'CLAIM_EXISTING' ? req.target_person_id : req.relative_person_id;
        const admins = await activeFamilyAdmins(tx, req.family_id, { targetPersonId: anchor, excludeAccountId: req.account_id });
        if (admins.length) {
          await this.emitSimpleNotice(tx, FCJOIN_NOTICE_WAITING, req.id, null, admins, { reminderDay: 3 });
        }
        day3++;
      }

      const due7 = (await tx.query<JoinRequestRow>(
        `SELECT * FROM family_code_join_requests
          WHERE status = 'WAITING' AND reminded_day7_at IS NULL AND created_at <= $1
          ORDER BY created_at ASC LIMIT 50
          FOR UPDATE SKIP LOCKED`,
        [day7Cutoff],
      )).rows;
      for (const req of due7) {
        await tx.query(
          'UPDATE family_code_join_requests SET reminded_day7_at = $2, updated_at = CURRENT_TIMESTAMP WHERE id = $1',
          [req.id, now],
        );
        const anchor = req.kind === 'CLAIM_EXISTING' ? req.target_person_id : req.relative_person_id;
        const admins = await activeFamilyAdmins(tx, req.family_id, { targetPersonId: anchor, excludeAccountId: req.account_id });
        if (admins.length) {
          await this.emitSimpleNotice(tx, FCJOIN_NOTICE_WAITING, req.id, null, admins, { reminderDay: 7 });
        }
        day7++;
      }
    });

    return { day3, day7 };
  }

  // --- Internal helpers ---

  private async requireActiveWaitingRequest(
    tx: PoolClient,
    accountId: string,
    requestId: string,
    lock = false,
  ): Promise<JoinRequestRow> {
    await assertAccountActive(tx, accountId, lock);
    const req = (await tx.query<JoinRequestRow>(
      `SELECT * FROM family_code_join_requests
        WHERE id = $1 AND account_id = $2${lock ? ' FOR UPDATE' : ''}`,
      [requestId, accountId],
    )).rows[0];
    if (!req || req.status !== 'WAITING') throw requestNotFound();

    const validCode = await findActiveCodeUse(tx, accountId, req.family_id, req.code_id);
    if (!validCode) throw requestNotFound();
    if (familySqlScopeEnabled()) setRequestPlace({ accountId, familyId:req.family_id, personId:null });

    if (req.kind === 'CLAIM_EXISTING' && req.target_person_id) {
      const target = (await tx.query<{ is_claimed: boolean; claimed_user_id: string | null; is_archived: boolean; living_status: string }>(
        'SELECT is_claimed, claimed_user_id, is_archived, living_status FROM persons WHERE id = $1',
        [req.target_person_id],
      )).rows[0];
      if (!target || target.living_status !== 'LIVING' || target.is_archived || target.is_claimed || target.claimed_user_id) {
        throw requestNotFound();
      }
    }
    return req;
  }

  private async requireAdminForRequest(
    tx: PoolClient,
    adminId: string,
    requestId: string,
  ): Promise<JoinRequestRow> {
    await assertAccountActive(tx, adminId);
    const req = (await tx.query<JoinRequestRow>(
      'SELECT * FROM family_code_join_requests WHERE id = $1',
      [requestId],
    )).rows[0];
    if (!req) throw requestNotFound();
    const anchor = req.kind === 'CLAIM_EXISTING' ? req.target_person_id : req.relative_person_id;
    const allowed = await canAdministerJoinRequest(tx, adminId, req.family_id, {
      targetPersonId: anchor,
      excludeAccountId: req.account_id,
    });
    if (!allowed) throw requestNotFound();
    return req;
  }

  private async resolveAdminCounterpart(
    tx: PoolClient,
    req: JoinRequestRow,
    actorId: string,
    requestedAdminId: string | null,
  ): Promise<string> {
    const anchor = req.kind === 'CLAIM_EXISTING' ? req.target_person_id : req.relative_person_id;
    const admins = await activeFamilyAdmins(tx, req.family_id, {
      targetPersonId: anchor,
      excludeAccountId: actorId,
    });
    if (!admins.length) {
      throw new ForbiddenException({ errorCode: 'NO_ACTIVE_ADMIN', message: 'No family admin is available right now' });
    }
    if (requestedAdminId) {
      if (!admins.includes(requestedAdminId)) {
        throw new ForbiddenException({
          errorCode: 'ADMIN_CHAT_ONLY',
          message: 'You can only write to an active admin of this family',
        });
      }
      return requestedAdminId;
    }
    return admins[0];
  }

  private async findConversationId(
    tx: PoolClient,
    requestId: string,
    userA: string,
    userB: string,
  ): Promise<string | null> {
    const key = fcJoinDirectKey(requestId, userA, userB);
    const row = (await tx.query<{ id: string }>(
      'SELECT id FROM chat_conversations WHERE direct_key = $1',
      [key],
    )).rows[0];
    return row?.id ?? null;
  }

  private async loadChatDetail(
    tx: PoolClient,
    requestId: string,
    viewerId: string,
    otherId: string,
    isAdminViewer: boolean,
  ): Promise<FamilyCodeJoinChatDetailDto> {
    const convId = await this.findConversationId(tx, requestId, viewerId, otherId);
    const block = await this.blockState(tx, viewerId, otherId);
    const names = isAdminViewer
      ? await this.requesterDisplayName(tx, requestId)
      : await this.accountFirstNames(tx, otherId);
    const msgs = convId
      ? (await tx.query<{ id: string; sender_id: string; message_text: string; created_at: Date }>(
          `SELECT id, sender_id, message_text, created_at
             FROM chat_messages
            WHERE conversation_id = $1 AND deleted_at IS NULL
            ORDER BY sequence ASC, created_at ASC
            LIMIT 200`,
          [convId],
        )).rows
      : [];
    return {
      conversationId: convId,
      otherUserId: otherId,
      otherNameNe: names.ne,
      otherNameEn: names.en,
      blocked: block.blocked,
      blockedByMe: block.blockedByMe,
      canWrite: !block.blocked,
      messages: msgs.map((m) => ({
        id: m.id,
        senderId: m.sender_id,
        isMine: m.sender_id === viewerId,
        text: m.message_text,
        createdAt: new Date(m.created_at).toISOString(),
      })),
    };
  }

  private async writeChatMessage(
    tx: PoolClient,
    req: JoinRequestRow,
    senderId: string,
    recipientId: string,
    text: string,
    clientMessageId: string | null,
    actorRole: string,
    quotaError?: Error,
  ): Promise<FamilyCodeJoinChatMessageDto> {
    const block = await this.blockState(tx, senderId, recipientId);
    if (block.blocked) {
      throw new ForbiddenException({ errorCode: 'CHAT_BLOCKED', message: 'You cannot send messages in this chat' });
    }
    const key = fcJoinDirectKey(req.id, senderId, recipientId);
    await tx.query('SELECT pg_advisory_xact_lock(hashtextextended($1, 0))', [key]);
    let convId = (await tx.query<{ id: string }>(
      'SELECT id FROM chat_conversations WHERE direct_key = $1 FOR UPDATE',
      [key],
    )).rows[0]?.id;
    if (!convId) {
      const insertedConv = (await tx.query<{ id: string }>(
        `INSERT INTO chat_conversations (conversation_type, direct_key, is_group, created_by, title)
         VALUES ('DIRECT', $1, FALSE, $2, 'Family code join chat')
         RETURNING id`,
        [key, senderId],
      )).rows[0];
      convId = insertedConv.id;
      for (const participantId of [senderId, recipientId]) {
        await tx.query(
          `INSERT INTO chat_participants (conversation_id, user_id, group_role)
           VALUES ($1, $2, 'MEMBER')
           ON CONFLICT (conversation_id, user_id) DO NOTHING`,
          [convId, participantId],
        );
      }
    }

    if (quotaError) {
      const prior = clientMessageId ? (await tx.query<{ id: string; sender_id: string; message_text: string; created_at: Date }>(
        'SELECT id,sender_id,message_text,created_at FROM chat_messages WHERE conversation_id=$1 AND sender_id=$2 AND client_message_id=$3',
        [convId, senderId, clientMessageId],
      )).rows[0] : undefined;
      if (!prior) throw quotaError;
      return { id: prior.id, senderId: prior.sender_id, isMine: true, text: prior.message_text, createdAt: new Date(prior.created_at).toISOString() };
    }

    const msg = (await tx.query<{ id: string; sender_id: string; message_text: string; created_at: Date }>(
      `INSERT INTO chat_messages (conversation_id, sender_id, message_text, client_message_id)
       VALUES ($1, $2, $3, COALESCE($4::uuid, uuid_generate_v4()))
       ON CONFLICT (conversation_id, sender_id, client_message_id) WHERE client_message_id IS NOT NULL
       DO UPDATE SET message_text = chat_messages.message_text
       RETURNING id, sender_id, message_text, created_at`,
      [convId, senderId, text, clientMessageId],
    )).rows[0];
    await tx.query('UPDATE chat_conversations SET updated_at = CURRENT_TIMESTAMP WHERE id = $1', [convId]);

    // Quiet notice with NO family member names in push text.
    await this.emitSimpleNotice(tx, FCJOIN_NOTICE_CHAT_MESSAGE, req.id, senderId, [recipientId], { actorRole });
    return {
      id: msg.id,
      senderId: msg.sender_id,
      isMine: true,
      text: msg.message_text,
      createdAt: new Date(msg.created_at).toISOString(),
    };
  }

  private async blockState(
    tx: PoolClient,
    viewerId: string,
    otherId: string,
  ): Promise<{ blocked: boolean; blockedByMe: boolean }> {
    const row = (await tx.query<{ by_me: boolean; by_other: boolean }>(
      `SELECT EXISTS (SELECT 1 FROM chat_blocks WHERE blocker_id = $1 AND blocked_id = $2) AS by_me,
              EXISTS (SELECT 1 FROM chat_blocks WHERE blocker_id = $2 AND blocked_id = $1) AS by_other`,
      [viewerId, otherId],
    )).rows[0];
    return { blocked: Boolean(row?.by_me || row?.by_other), blockedByMe: Boolean(row?.by_me) };
  }

  private async accountFirstNames(tx: PoolClient, accountId: string): Promise<{ ne: string | null; en: string | null }> {
    const rows = (await tx.query<{ language: string; first_name: string }>(
      `SELECT n.language, n.first_name
         FROM user_accounts u
         JOIN person_names n ON n.person_id = u.person_id
        WHERE u.id = $1 AND NULLIF(BTRIM(n.first_name), '') IS NOT NULL
        ORDER BY n.is_primary DESC, n.id`,
      [accountId],
    )).rows;
    const ne = rows.find((r) => r.language === 'ne')?.first_name ?? null;
    const en = rows.find((r) => r.language === 'en')?.first_name ?? null;
    return { ne, en };
  }

  private async requesterDisplayName(tx: PoolClient, requestId: string): Promise<{ ne: string | null; en: string | null }> {
    const req = (await tx.query<{
      proposed_name: string | null;
      proposed_name_language: string | null;
      target_person_id: string | null;
    }>(
      'SELECT proposed_name, proposed_name_language, target_person_id FROM family_code_join_requests WHERE id = $1',
      [requestId],
    )).rows[0];
    if (!req) return { ne: null, en: null };
    if (req.proposed_name) {
      return req.proposed_name_language === 'ne'
        ? { ne: req.proposed_name, en: null }
        : { ne: null, en: req.proposed_name };
    }
    if (req.target_person_id) {
      const name = await this.personPrimaryName(tx, req.target_person_id);
      return { ne: null, en: name };
    }
    return { ne: null, en: null };
  }

  private async personPrimaryName(tx: PoolClient, personId: string | null): Promise<string | null> {
    if (!personId) return null;
    const row = (await tx.query<{ full_name: string | null }>(
      `SELECT NULLIF(BTRIM(full_name), '') AS full_name
         FROM person_names
        WHERE person_id = $1
        ORDER BY is_primary DESC, CASE WHEN language = 'en' THEN 0 ELSE 1 END, id
        LIMIT 1`,
      [personId],
    )).rows[0];
    return row?.full_name ?? null;
  }

  private async loadRequestDto(tx: PoolClient, requestId: string, viewerId?: string): Promise<FamilyCodeJoinRequestDto> {
    const row = (await tx.query<JoinRequestRow & {
      family_name_nepali: string | null;
      family_name_english: string | null;
      issuer_first_name: string | null;
      applicant_name: string | null;
    }>(
      `SELECT r.*,
              (SELECT NULLIF(BTRIM(a.unlinked_profile->'personalProfile'->>'fullName'), '')
                 FROM user_accounts a WHERE a.id = r.account_id) AS applicant_name,
              f.name_nepali AS family_name_nepali,
              f.name_english AS family_name_english,
              (SELECT NULLIF(BTRIM(n.first_name), '')
                 FROM person_names n
                WHERE n.person_id = r.issuer_person_id
                ORDER BY n.is_primary DESC, CASE WHEN n.language = 'en' THEN 0 ELSE 1 END, n.id
                LIMIT 1) AS issuer_first_name
         FROM family_code_join_requests r
         JOIN families f ON f.id = r.family_id
        WHERE r.id = $1`,
      [requestId],
    )).rows[0];
    if (!row) throw requestNotFound();
    if (familySqlScopeEnabled()) setRequestPlace({ accountId:viewerId ?? row.account_id, familyId:row.family_id, personId:null });
    // Requesters use the outside-branch view; reviewers see only their own branch permissions.
    const hidden = new Set((await branchHidden(tx, viewerId ?? null)).persons);
    const visible = (id: string | null) => id && !hidden.has(id) ? id : null;
    const live = row.status === 'APPROVED' || (row.status === 'WAITING' && !!(await findActiveCodeUse(tx, row.account_id, row.family_id, row.code_id)));
    const targetId = live ? visible(row.target_person_id) : null;
    const relativeId = live ? visible(row.relative_person_id) : null;
    const issuerId = live ? visible(row.issuer_person_id) : null;
    return {
      id: row.id,
      reviewState: !live || row.status !== 'WAITING' ? 'COMPLETED' : row.first_approval_by ? 'ONE_MORE_ADMIN_NEEDED' : 'WAITING_FIRST_APPROVAL',
      firstApprovalAt: iso(row.first_approval_at),
      firstApprovalPlacement: live && row.first_approval_details ? {
        decision: row.first_approval_details.decision,
        ...(visible(row.first_approval_target_person_id) ? { existingPersonId: visible(row.first_approval_target_person_id)! } : {}),
        ...(visible(row.first_approval_relative_person_id) ? { relativePersonId: visible(row.first_approval_relative_person_id)! } : {}),
        ...(row.first_approval_details.relationToRelative ? { relationToRelative: row.first_approval_details.relationToRelative } : {}),
        ...(row.first_approval_details.proposedName ? { proposedName: row.first_approval_details.proposedName } : {}),
        ...(row.first_approval_details.proposedNameLanguage ? { proposedNameLanguage: row.first_approval_details.proposedNameLanguage } : {}),
      } : null,
      familyId: row.family_id,
      familyNameNepali: live ? row.family_name_nepali : null,
      familyNameEnglish: live ? row.family_name_english : null,
      codeId: row.code_id,
      accountId: row.account_id,
      // An admin must see who is asking, not only whom they say they are.
      ...(viewerId ? { applicantName: live ? row.applicant_name : null } : {}),
      kind: row.kind,
      status: !live && row.status === 'WAITING' ? 'ENDED_CODE_REVOKED' : row.status,
      targetPersonId: targetId,
      targetPersonName: await this.personPrimaryName(tx, targetId),
      relativePersonId: relativeId,
      relativePersonName: await this.personPrimaryName(tx, relativeId),
      relationToRelative: row.relation_to_relative,
      proposedName: row.proposed_name,
      proposedNameLanguage: row.proposed_name_language,
      note: row.note,
      issuerPersonId: issuerId,
      issuerFirstName: issuerId ? firstNameOf(row.issuer_first_name) : null,
      placedPersonId: live ? visible(row.placed_person_id) : null,
      placedByOtherPlace: row.placed_by_other_place,
      decisionReason: row.decision_reason,
      undoUntil: iso(row.undo_until),
      createdAt: new Date(row.created_at).toISOString(),
      decidedAt: iso(row.decided_at),
      endedAt: iso(row.ended_at),
    };
  }

  private async emitSimpleNotice(
    tx: PoolClient,
    action: string,
    entityId: string,
    actorId: string | null,
    recipientIds: string[],
    extra: Record<string, unknown> = {},
  ): Promise<void> {
    const unique = [...new Set(recipientIds)];
    if (!unique.length) return;
    await this.audit.recordAuditIntent(
      {
        action,
        entityType: 'FAMILY_CODE_JOIN',
        entityId,
        actorId,
        actorRole: typeof extra.actorRole === 'string' ? extra.actorRole : 'SYSTEM',
        oldValue: null,
        newValue: { recipientIds: unique, ...extra },
      },
      tx,
    );
  }

  private async reserveTry(keys: string[]): Promise<void> {
    if (!this.redis.isReady()) throw new ServiceUnavailableException('Family codes are unavailable');
    const [count, ttl] = (await this.redis.eval(
      `local worst, wait = 0, 0
       for _, key in ipairs(KEYS) do
         local count = redis.call('INCR', key)
         local ttl = redis.call('TTL', key)
         if ttl < 0 then redis.call('EXPIRE', key, ARGV[1]) ttl = tonumber(ARGV[1]) end
         if count > worst then worst = count end
         if count > tonumber(ARGV[2]) and ttl > wait then wait = ttl end
       end
       return {worst, wait}`,
      keys.length,
      ...keys,
      FAMILY_CODE_TRY_WINDOW_SECONDS,
      FAMILY_CODE_MAX_WRONG_TRIES,
    )) as [number, number];
    if (Number(count) > FAMILY_CODE_MAX_WRONG_TRIES) {
      throw new FamilyCodeJoinRateLimitException('FAMILY_CODE_TRIES', Math.max(1, Number(ttl)));
    }
  }

  private async releaseTry(keys: string[]): Promise<void> {
    await this.redis
      .eval(
        `for _, key in ipairs(KEYS) do
           if tonumber(redis.call('GET', key) or '0') > 0 then redis.call('DECR', key) end
         end
         return 1`,
        keys.length,
        ...keys,
      )
      .catch(() => undefined);
  }
}
