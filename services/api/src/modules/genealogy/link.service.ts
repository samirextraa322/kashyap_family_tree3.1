import { branchHidden } from '../../database/repositories/branch-wall';
import { assertNotOnTrial, onTrialSql } from '../../database/repositories/qr-trial';
import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  HttpException,
  HttpStatus,
  Inject,
  Injectable,
  Logger,
  NotFoundException,
  OnModuleDestroy,
  OnModuleInit,
  Optional,
  ServiceUnavailableException,
  UnprocessableEntityException,
} from '@nestjs/common';
import { mayAdminister } from '../../common/authority/may-administer';
import { assertReviewerIndependence } from './reviewer-independence';
import { createHash, randomInt } from 'crypto';
import type { PoolClient } from 'pg';
import {
  AnalyticsEventName,
  ErrorCode,
  LinkRequestDto,
  LinkRequestListResponseDto,
  LinkRequestRelation,
  LinkRequestStatus,
  LinkReviewCandidateDto,
  ParentType,
  PrivacyVisibility,
  Role,
} from '@kashyap/contracts';
import { MATCHING_THRESHOLDS, scoreMatch } from '../../common/matching/name-matcher';
import { allowedFields, uuid } from '../../common/validation/request-fields';
import { DatabaseService } from '../../database/database.service';
import { allowSeveralFamiliesInTx, familyOfPersonSql, rethrowSeveralFamiliesGuardError, startMembership } from '../../database/repositories/families';
import { notFormerCodeFamilySql } from '../../database/repositories/family-code-waiting';
import { alignGenerations } from '../../database/repositories/generations';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { GenealogyLinkRepository } from '../../database/repositories/genealogy-link.repository';
import { personNameKeyColumns } from '../../database/repositories/name-keys';
import { UserRepository } from '../../database/repositories/user.repository';
import { runsBackgroundJobs } from '../../platform/runtime/process-role';
import { AnalyticsService, daysSince } from '../analytics';
import { ApplicationSettingsService } from '../application-settings';
import { AuthenticatedUser } from '../auth';
import { MinorPolicyService, minorNotAllowed } from '../profile';
import { accountMinorSql, livingMinorSql } from '../../common/privacy/known-minor';
import { relativeInvitesEnabled } from '../../platform/config/relative-invites';
import { tellCloseFamily } from './close-relatives';
import { familyInviterPersonId } from './family-inviter';
import { FAMILY_SUGGESTIONS_MAX_DISTANCE, nptDayWindow } from './family-suggestions.service';
import {
  evaluateMutualConsentInvariants,
  ExistingVerifiedParent,
  accountBirthRange,
  BirthRange,
  extractAccountAdDob,
  isParentAgeGapValid,
  selectLinkSample,
  splitFullNameParts,
} from './link-eligibility';
import { FamilyCirclesService } from './privacy/family-circles.service';
import { KinshipReadPort } from './privacy/kinship-read';
import { PrivacyEngineService, ViewerContext } from './privacy/privacy-engine.service';

export const LINK_CLOCK = 'LINK_CLOCK';
export const LINK_SAMPLE_RNG = 'LINK_SAMPLE_RNG';
export const LINK_REQUEST_OPEN_LIMIT = 10;
export const LINK_REQUEST_DAILY_LIMIT = 20;
export const LINK_REQUEST_EXPIRY_DAYS = 14;
const ACTIVE_CLAIM_STATUSES = [
  'PENDING_TIER1',
  'PENDING_TIER2',
  'CORRECTION_REQUESTED',
  'RESUBMITTED',
  'ESCALATED',
  'DISPUTED',
];
const OPEN_CHANGE_REQUEST_STATUSES = ['SUBMITTED', 'PENDING', 'CORRECTION_REQUESTED', 'RESUBMITTED', 'ESCALATED'];
const OPEN_CHANGE_REQUEST_TYPES = [
  'ADD_PARENT_LINK',
  'ADD_PARENT',
  'ADD_CHILD',
  'REMOVE_PARENT_LINK',
  'MERGE_PERSON',
];
const EXPIRY_POLL_INTERVAL_MS = 60_000;
/** The tree already has the two people of `lr` as parent and child or as spouses. */
const ALREADY_CONNECTED = `EXISTS (
  SELECT 1 FROM persons a
    JOIN persons b ON b.id = COALESCE(lr.child_person_id, (SELECT person_id FROM user_accounts WHERE id = lr.child_account_id))
   WHERE a.id = lr.parent_person_id AND a.is_archived = FALSE AND b.is_archived = FALSE
     AND (EXISTS (SELECT 1 FROM parent_links p WHERE p.confidence = 'VERIFIED'
            AND ((p.parent_id = a.id AND p.child_id = b.id) OR (p.parent_id = b.id AND p.child_id = a.id)))
       OR EXISTS (SELECT 1 FROM spouse_links s WHERE s.confidence = 'VERIFIED' AND s.status <> 'DIVORCED'
            AND ((s.person_id = a.id AND s.spouse_id = b.id) OR (s.person_id = b.id AND s.spouse_id = a.id)))))`;

export class LinkRequestRateLimitException extends HttpException {
  constructor(readonly retryAfterSeconds: number, message: string) {
    super(
      {
        statusCode: HttpStatus.TOO_MANY_REQUESTS,
        code: ErrorCode.RATE_LIMIT_EXCEEDED,
        errorCode: ErrorCode.RATE_LIMIT_EXCEEDED,
        message,
      },
      HttpStatus.TOO_MANY_REQUESTS,
    );
  }
}

export interface LinkRequestRow {
  id: string;
  /** For 'spouse' and 'sibling', parent_* is the member who was asked and child_account_id the newcomer. */
  kind: LinkRequestDto['kind'];
  parent_person_id: string;
  parent_account_id: string;
  child_person_id: string | null;
  child_account_id: string | null;
  proposer_account_id: string;
  proposer_relation: LinkRequestRelation;
  parent_role: ParentType;
  already_connected?: boolean;
  parent_accepted_at: Date | string | null;
  child_accepted_at: Date | string | null;
  status: LinkRequestStatus;
  expires_at: Date | string;
  committed_edge_id: string | null;
  created_person_id: string | null;
  match_score: string | number | null;
  review_reason: string | null;
  review_candidate_ids: string[] | null;
  review_candidates: unknown;
  decided_by: string | null;
  decided_at: Date | string | null;
  created_at: Date | string;
  updated_at: Date | string;
  linked_child_account_id?: string | null;
  child_name?: string | null;
  parent_names?: { ne?: string; en?: string } | null;
  common_parent_names?: Array<{ ne?: string; en?: string } | null> | null;
}

export interface AccountEligibilityRow {
  id: string;
  person_id: string | null;
  is_phone_verified: boolean;
  has_verified_contact: boolean;
  is_active: boolean;
  is_suspended: boolean;
  deleted_at: Date | null;
  unlinked_profile: unknown;
  min_age_attested_at?: Date | null;
  created_at?: Date | null;
}

export interface PersonRow {
  id: string;
  branch_id: string | null;
  generation: number;
  gender: string;
  living_status: string;
  birth_year_bs: number | null;
  birth_date_ad_text: string | null;
  birth_date_bs: string | null;
  is_minor_protected: boolean;
  profile_visibility: PrivacyVisibility;
  is_archived: boolean;
  is_claimed: boolean;
  claimed_user_id: string | null;
}

interface RoleRow {
  role: Role;
  branch_id: string | null;
}

interface Queryable {
  query<T = Record<string, unknown>>(sql: string, params?: unknown[]): Promise<{ rows: T[]; rowCount?: number | null }>;
}

function hashPayload(value: unknown): string {
  return createHash('sha256').update(JSON.stringify(value)).digest('hex');
}

function toIso(value: Date | string | null | undefined): string | null {
  if (!value) return null;
  return new Date(value).toISOString();
}

function firstNameKey(name: string | null | undefined): string | null {
  const first = name?.trim().split(/\s+/)[0];
  return first ? personNameKeyColumns(first).nameKey || null : null;
}

/** What the member typed themselves. A BS date is kept as typed; nothing is worked out from an AD one. */
function typedProfileFacts(unlinkedProfile: unknown): { gender: string; birthDateBs: string | null; birthYearBs: number | null } {
  let raw = unlinkedProfile;
  if (typeof raw === 'string') {
    try {
      raw = JSON.parse(raw) as unknown;
    } catch {
      raw = null;
    }
  }
  const account = raw as { gender?: unknown; personalProfile?: { gender?: unknown; birthDate?: { calendar?: unknown; value?: unknown } } } | null;
  const gender = account?.personalProfile?.gender ?? account?.gender;
  const date = account?.personalProfile?.birthDate;
  const bs = date?.calendar === 'BS' && typeof date.value === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(date.value) ? date.value : null;
  return {
    gender: gender === 'MALE' || gender === 'FEMALE' || gender === 'OTHER' ? gender : 'UNKNOWN',
    birthDateBs: bs,
    birthYearBs: bs ? Number(bs.slice(0, 4)) : null,
  };
}

function extractNewcomerChildName(unlinkedProfile: unknown): string | null {
  let profileRaw = unlinkedProfile;
  if (typeof profileRaw === 'string') {
    try {
      profileRaw = JSON.parse(profileRaw) as unknown;
    } catch {
      return null;
    }
  }
  const fullName = (profileRaw as { personalProfile?: { fullName?: unknown } } | null)?.personalProfile?.fullName;
  if (typeof fullName !== 'string') return null;
  const trimmed = fullName.trim();
  return trimmed.length > 0 ? trimmed : null;
}

function newcomerChildNameFromAccount(
  row: Pick<LinkRequestRow, 'child_person_id' | 'created_person_id'>,
  account: Pick<AccountEligibilityRow, 'person_id' | 'is_suspended' | 'deleted_at' | 'unlinked_profile'> | null | undefined,
): string | null {
  if (!account || row.child_person_id !== null || row.created_person_id !== null) return null;
  if (account.person_id !== null || account.is_suspended || account.deleted_at) return null;
  return extractNewcomerChildName(account.unlinked_profile);
}

export function neutralLinkInboxMessage(action: string): string {
  switch (action) {
    case 'LINK_REQUEST_PROPOSED':
      return 'एक नातेदारले तपाईंसँग वंशवृक्षमा जोडिन अनुरोध पठाएका छन्। (A relative asked to link with you)';
    case 'LINK_REQUEST_ACCEPTED':
      return 'तपाईंको पारिवारिक सम्बन्ध अनुरोधमा स्वीकृति प्राप्त भएको छ। (A family link request was accepted by the other party)';
    case 'LINK_REQUEST_COMMITTED':
      return 'पारिवारिक सम्बन्ध अनुरोध पूरा भएको छ। (A family link request was completed)';
    case 'LINK_REQUEST_NEEDS_REVIEW':
      return 'नाता जोड्ने अनुरोध जाँचका लागि पठाइयो। (A family link request was sent for verifier review)';
    case 'LINK_REQUEST_DECLINED':
      return 'पारिवारिक सम्बन्ध अनुरोध अस्वीकार गरिएको छ। (A family link request was declined)';
    case 'LINK_REQUEST_WITHDRAWN':
      return 'पारिवारिक सम्बन्ध अनुरोध फिर्ता लिइएको छ। (A family link request was withdrawn)';
    case 'LINK_REQUEST_EXPIRED':
      return '१४ दिन पूरा भएकाले पारिवारिक सम्बन्ध अनुरोधको म्याद सकिएको छ। (A family link request expired after 14 days)';
    case 'LINK_REQUEST_REVERTED':
      return 'पारिवारिक सम्बन्ध समीक्षामा फिर्ता गरिएको छ। (A family link was reverted after review)';
    default:
      return 'पारिवारिक सम्बन्ध अनुरोधमा अपडेट छ। (A family link request has an update)';
  }
}

export async function insertNeutralLinkInboxItems(
  tx: Queryable,
  outboxId: string,
  action: string,
  recipientUserIds: ReadonlyArray<string>,
): Promise<void> {
  const uniqueIds = Array.from(new Set(recipientUserIds.filter((id) => typeof id === 'string' && id.length > 0)));
  if (uniqueIds.length === 0) return;
  const message = neutralLinkInboxMessage(action);
  for (const recipientId of uniqueIds) {
    await tx.query(
      `INSERT INTO notification_inbox (
         outbox_id, recipient_user_id, category, action, message, destination, chat_message_id
       )
       SELECT $1, u.id, 'WORKFLOW', $3, $4, '/link-requests', NULL
       FROM user_accounts u
       LEFT JOIN notification_preferences np ON np.user_id = u.id
       WHERE u.id = $2
         AND u.is_active = TRUE
         AND u.is_suspended = FALSE
         AND u.deleted_at IS NULL
         AND COALESCE(np.in_app_enabled, TRUE) = TRUE
         AND COALESCE(np.workflow_enabled, TRUE) = TRUE
       ON CONFLICT (outbox_id, recipient_user_id) DO NOTHING`,
      [outboxId, recipientId, action, message],
    );
  }
}

@Injectable()
export class LinkService {
  private readonly logger = new Logger(LinkService.name);
  private faultAfterPersonInsertForTest: ((tx: PoolClient, personId: string) => Promise<void>) | null = null;

  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditOutboxRepository,
    private readonly linkRepo: GenealogyLinkRepository,
    private readonly users: UserRepository,
    private readonly kinship: KinshipReadPort,
    private readonly privacyEngine: PrivacyEngineService,
    private readonly minorPolicy: MinorPolicyService,
    private readonly settings: ApplicationSettingsService,
    @Optional() private readonly analytics?: AnalyticsService,
    @Optional() @Inject(LINK_CLOCK) private readonly clock?: () => Date,
    @Optional() @Inject(LINK_SAMPLE_RNG) private readonly sampleRng?: () => number,
    @Optional() private readonly familyCircles?: FamilyCirclesService,
  ) {}

  private now(explicit?: Date): Date {
    return explicit ?? (this.clock ? this.clock() : new Date());
  }

  private async transaction<T>(run: (tx: PoolClient) => Promise<T>): Promise<T> {
    for (let attempt = 0; ; attempt++) {
      try {
        return await this.db.transaction(async (tx) => {
          await tx.query("SET LOCAL lock_timeout = '5s'");
          return run(tx);
        });
      } catch (error: unknown) {
        const code = (error as { code?: string } | null)?.code;
        if ((code === '40P01' || code === '40001') && attempt < 1) continue;
        if (code === '40P01' || code === '40001' || code === '55P03') {
          throw new ServiceUnavailableException('Linking operation is busy; please retry the same request');
        }
        throw error;
      }
    }
  }

  private mapDto(row: LinkRequestRow, viewerAccountId: string, childName: string | null = null): LinkRequestDto {
    const viewerSide: 'parent' | 'child' = row.parent_account_id === viewerAccountId ? 'parent' : 'child';
    const resolvedChildName =
      row.child_person_id === null &&
      row.created_person_id === null &&
      typeof childName === 'string' &&
      childName.trim().length > 0
        ? childName.trim()
        : null;
    return {
      id: row.id,
      kind: row.kind ?? 'parent_child',
      parentPersonId: row.parent_person_id,
      childPersonId: row.child_person_id,
      childName: resolvedChildName,
      childAccountId: row.child_account_id,
      proposerAccountId: row.proposer_account_id,
      proposerRelation: row.proposer_relation,
      parentRole: row.parent_role,
      viewerSide,
      status: row.status,
      parentAcceptedAt: toIso(row.parent_accepted_at),
      childAcceptedAt: toIso(row.child_accepted_at),
      expiresAt: new Date(row.expires_at).toISOString(),
      committedEdgeId: row.committed_edge_id,
      createdPersonId: row.created_person_id,
      // A newcomer asking as a spouse, brother or sister is not told what the member's family already shows.
      reviewReason: viewerSide === 'child' && (row.kind ?? 'parent_child') !== 'parent_child' ? null : row.review_reason,
      createdAt: new Date(row.created_at).toISOString(),
      updatedAt: new Date(row.updated_at).toISOString(),
    };
  }

  private async loadNewcomerChildName(tx: Queryable, childAccountId: string): Promise<string | null> {
    const res = await tx.query<{ child_name: string | null }>(
      `SELECT CASE
                WHEN person_id IS NULL
                 AND is_suspended = FALSE
                 AND deleted_at IS NULL
                 AND jsonb_typeof(unlinked_profile->'personalProfile'->'fullName') = 'string'
                THEN NULLIF(BTRIM(unlinked_profile->'personalProfile'->>'fullName'), '')
                ELSE NULL
              END AS child_name
       FROM user_accounts
       WHERE id = $1`,
      [childAccountId],
    );
    const name = res.rows[0]?.child_name;
    if (typeof name !== 'string') return null;
    const trimmed = name.trim();
    return trimmed.length > 0 ? trimmed : null;
  }

  private async resolveRowChildName(
    tx: Queryable,
    row: Pick<LinkRequestRow, 'child_person_id' | 'created_person_id' | 'child_account_id'>,
  ): Promise<string | null> {
    if (row.child_person_id !== null || row.created_person_id !== null || !row.child_account_id) {
      return null;
    }
    return this.loadNewcomerChildName(tx, row.child_account_id);
  }

  private async hydrateChildName(tx: Queryable, dto: LinkRequestDto): Promise<LinkRequestDto> {
    if (dto.childPersonId !== null || dto.createdPersonId !== null || !dto.childAccountId) {
      return { ...dto, childName: null };
    }
    return { ...dto, childName: await this.loadNewcomerChildName(tx, dto.childAccountId) };
  }

  private async loadAccount(tx: Queryable, accountId: string, forUpdate = false): Promise<AccountEligibilityRow | null> {
    const lock = forUpdate ? ' FOR UPDATE OF u' : '';
    const res = await tx.query<AccountEligibilityRow>(
      `SELECT u.id, u.person_id, u.is_phone_verified, u.is_active, u.is_suspended, u.deleted_at,
              u.unlinked_profile, u.min_age_attested_at, u.created_at,
              (u.created_by_qr_at IS NOT NULL OR EXISTS(SELECT 1 FROM account_email_identities e WHERE e.user_id = u.id AND e.verified_at IS NOT NULL)) AS has_verified_contact
       FROM user_accounts u
       WHERE u.id = $1${lock}`,
      [accountId],
    );
    return res.rows[0] ?? null;
  }

  private async loadPerson(tx: Queryable, personId: string, forUpdate = false): Promise<PersonRow | null> {
    const lock = forUpdate ? ' FOR UPDATE' : '';
    const res = await tx.query<PersonRow>(
      `SELECT id, branch_id, generation, gender, living_status, birth_year_bs,
              birth_date_bs, is_minor_protected, TO_CHAR(birth_date_ad, 'YYYY-MM-DD') AS birth_date_ad_text,
              profile_visibility, is_archived, is_claimed, claimed_user_id
       FROM persons
       WHERE id = $1${lock}`,
      [personId],
    );
    return res.rows[0] ?? null;
  }

  private async assertAccountEligibleForSide(
    tx: Queryable,
    account: AccountEligibilityRow | null,
    person: PersonRow | null,
    side: 'caller' | 'counterpart',
  ): Promise<BirthRange> {
    if (!account || !account.is_active || account.is_suspended || account.deleted_at) {
      if (side === 'caller') {
        throw new ForbiddenException({
          statusCode: 403,
          code: 'ACCOUNT_INACTIVE',
          errorCode: 'ACCOUNT_INACTIVE',
          message: 'Active account required',
        });
      }
      throw new UnprocessableEntityException({
        statusCode: 422,
        code: 'COUNTERPART_INELIGIBLE',
        errorCode: 'COUNTERPART_INELIGIBLE',
        message: 'Counterpart account is unavailable for mutual-consent linking',
      });
    }

    if (!account.is_phone_verified && !account.has_verified_contact) {
      if (side === 'caller') {
        throw new ForbiddenException({
          statusCode: 403,
          code: 'ACCOUNT_NOT_VERIFIED',
          errorCode: 'ACCOUNT_NOT_VERIFIED',
          message: 'A verified account is required for mutual-consent linking',
        });
      }
      throw new UnprocessableEntityException({
        statusCode: 422,
        code: 'COUNTERPART_INELIGIBLE',
        errorCode: 'COUNTERPART_INELIGIBLE',
        message: 'Both accounts must be verified for mutual-consent linking',
      });
    }

    if (await this.minorPolicy.isKnownMinor(account.id, tx)) {
      if (side === 'caller') {
        throw minorNotAllowed();
      }
      throw new UnprocessableEntityException({
        statusCode: 422,
        code: 'COUNTERPART_INELIGIBLE',
        errorCode: 'COUNTERPART_INELIGIBLE',
        message: 'Both accounts must be adults for mutual-consent linking',
      });
    }

    const birth = accountBirthRange(account.unlinked_profile, person);
    if (!birth) {
      throw new UnprocessableEntityException({
        statusCode: 422,
        code: 'DOB_REQUIRED',
        errorCode: 'DOB_REQUIRED',
        message: 'Both accounts must have a recorded date of birth for mutual-consent linking',
      });
    }
    return birth;
  }

  /**
   * The same visibility rule for another module: false for a missing, archived or hidden record.
   * `asSearched` also holds the inviter's family to whom the search would list: living grown-ups.
   */
  async canSeePerson(tx: PoolClient, accountId: string, personId: string, options: { asSearched?: boolean } = {}): Promise<boolean> {
    const account = await this.loadAccount(tx, accountId);
    const person = await this.loadPerson(tx, personId);
    // A private family branch first (branch-wall.ts), for answers to a write as much as for reads.
    if ((await branchHidden(tx, accountId)).persons.includes(personId)) return false;
    return !!account && !!person && (await this.canProposerSeeTarget(tx, account, person, options));
  }

  /** Of these people, those this member may see with more than a name. One viewer is built for all of them. */
  async visiblePeople(tx: PoolClient, accountId: string, personIds: readonly string[]): Promise<Set<string>> {
    const account = await this.loadAccount(tx, accountId);
    const seen = new Set<string>();
    if (!account || !personIds.length) return seen;
    const viewer = await this.viewerOf(tx, account);
    const behind = new Set((await branchHidden(tx, accountId)).persons);
    for (const id of personIds.filter((one) => !behind.has(one))) {
      const person = await this.loadPerson(tx, id);
      if (person && !person.is_archived && this.seesPerson(viewer, person)) seen.add(id);
    }
    return seen;
  }

  private async viewerOf(tx: PoolClient, callerAccount: AccountEligibilityRow): Promise<ViewerContext> {
    const rolesRes = await tx.query<RoleRow>('SELECT role, branch_id FROM user_roles WHERE user_id = $1', [
      callerAccount.id,
    ]);
    const roleAssignments = rolesRes.rows.map((r) => ({ role: r.role, branchId: r.branch_id }));
    const roles = roleAssignments.map((r) => r.role);
    const branchIds = roleAssignments.map((r) => r.branchId).filter((b): b is string => Boolean(b));

    const caller: ViewerContext = {
      userId: callerAccount.id,
      personId: callerAccount.person_id ?? undefined,
      roles,
      roleAssignments,
      branchId: branchIds[0],
      branchIds,
      isVerifiedMember: roles.some((r) =>
        [
          Role.VERIFIED_MEMBER,
          Role.BRANCH_VERIFIER,
          Role.BRANCH_ADMIN,
          Role.CENTRAL_ADMIN,
          Role.SUPER_ADMIN,
        ].includes(r),
      ),
    };
    return this.familyCircles ? await this.familyCircles.withCircles(caller, tx) : caller;
  }

  private seesPerson(viewer: ViewerContext, targetPerson: PersonRow): boolean {
    return this.privacyEngine.isRecordVisible(
      {
        id: targetPerson.id,
        is_archived: targetPerson.is_archived,
        branch_id: targetPerson.branch_id ?? undefined,
        living_status: targetPerson.living_status,
        is_minor_protected: targetPerson.is_minor_protected,
        birth_year_bs: targetPerson.birth_year_bs,
        birth_date_bs: targetPerson.birth_date_bs,
        birth_date_ad: targetPerson.birth_date_ad_text,
        profile_visibility: targetPerson.profile_visibility,
        claimed_user_id: targetPerson.claimed_user_id ?? undefined,
      },
      viewer,
    ) && !this.privacyEngine.isNameOnly(viewer, targetPerson.id, targetPerson.branch_id ?? undefined);
  }

  private async canProposerSeeTarget(
    tx: PoolClient,
    callerAccount: AccountEligibilityRow,
    targetPerson: PersonRow,
    options: { byFamilyCode?: boolean; asSearched?: boolean } = {},
  ): Promise<boolean> {
    if (targetPerson.is_archived) return false;
    const viewer = await this.viewerOf(tx, callerAccount);
    if (this.seesPerson(viewer, targetPerson)) return true;

    // The inviter's family is for an account that has no place in the tree yet. A member reaches it only to
    // ask for a link, and only with a relative's family code.
    if (viewer.personId && !options.byFamilyCode) return false;
    if (viewer.personId || options.asSearched) {
      // Whom the search leaves out is answered like an id nobody has.
      const searchable = await tx.query(
        `SELECT 1 FROM persons p LEFT JOIN user_accounts a ON a.id = p.claimed_user_id
          WHERE p.id = $1 AND p.living_status = 'LIVING' AND p.privacy_redacted_at IS NULL
            AND NOT ${livingMinorSql('p')} AND NOT ${accountMinorSql('a')}`, [targetPerson.id]);
      if (!searchable.rows.length) return false;
    }
    // E3-2 Find-my-family scope: inviter (access invite or family code) neighbourhood <= 6 hops for PUBLIC / VERIFIED_COMMUNITY.
    if (targetPerson.profile_visibility === PrivacyVisibility.PUBLIC || targetPerson.profile_visibility === PrivacyVisibility.VERIFIED_COMMUNITY) {
      const issuerPersonId = await familyInviterPersonId(tx, callerAccount.id, { codeWhenLinked: true });
      if (issuerPersonId) {
        const dist = await this.kinship.distance(issuerPersonId, targetPerson.id, FAMILY_SUGGESTIONS_MAX_DISTANCE, tx);
        if (dist !== null && dist <= FAMILY_SUGGESTIONS_MAX_DISTANCE) {
          return true;
        }
      }
    }

    return false;
  }

  /**
   * True only for an open claim, or an open change request about this same pair or one that would give
   * the child a competing parent of the same kind. A member's unrelated requests block nothing.
   */
  private async hasOpenExternalConflict(
    tx: Queryable,
    parent: Pick<PersonRow, 'id' | 'gender'>,
    parentAccountId: string,
    childPersonId: string | null,
    childAccountId: string,
    parentRole: string,
  ): Promise<boolean> {
    const personIds = childPersonId ? [parent.id, childPersonId] : [parent.id];
    const accountIds = [parentAccountId, childAccountId];
    const claimConflict = await tx.query<{ id: string }>(
      `SELECT id FROM profile_claims
       WHERE status = ANY($1::text[])
         AND (target_person_id = ANY($2::uuid[]) OR claimant_user_id = ANY($3::uuid[]))
       LIMIT 1`,
      [ACTIVE_CLAIM_STATUSES, personIds, accountIds],
    );
    if (claimConflict.rows.length > 0) return true;

    const open = await tx.query<{
      request_type: string;
      target_person_id: string;
      changes: Record<string, unknown> | null;
    }>(
      `SELECT request_type, target_person_id, proposed_changes AS changes FROM genealogy_change_requests
       WHERE status = ANY($1::text[])
         AND request_type = ANY($2::text[])
         AND (target_person_id = ANY($3::uuid[]) OR proposed_changes->>'childPersonId' = $4)`,
      [OPEN_CHANGE_REQUEST_STATUSES, OPEN_CHANGE_REQUEST_TYPES, personIds, childPersonId],
    );
    if (open.rows.length === 0) return false;

    const newcomerKey = childPersonId ? null : firstNameKey(await this.loadNewcomerChildName(tx, childAccountId));
    for (const request of open.rows) {
      const changes = request.changes ?? {};
      const target = request.target_person_id;
      const text = (key: string) => (typeof changes[key] === 'string' ? (changes[key] as string) : null);
      if (request.request_type === 'MERGE_PERSON') {
        const other = text('secondaryPersonId') ?? text('mergedPersonId');
        if (other && childPersonId && personIds.includes(target) && personIds.includes(other)) return true;
        continue;
      }
      const addsChild =
        request.request_type === 'ADD_CHILD' || (request.request_type === 'ADD_PARENT_LINK' && changes.isChild === true);
      const proposedParent = addsChild ? target : (text('parentPersonId') ?? text('parentId'));
      const proposedChild = addsChild ? text('childPersonId') : target;

      if (!childPersonId) {
        // A newcomer has no record yet: only the same child, proposed by name under this parent, is this pair.
        const name = text('primaryNameEnglish') ?? text('primaryNameNepali');
        const names = [name, text('primaryNameNepali')].map(firstNameKey);
        if (addsChild && proposedParent === parent.id && !proposedChild && newcomerKey && names.includes(newcomerKey)) {
          return true;
        }
        continue;
      }
      // The same two people, in either direction.
      if (
        (proposedParent === parent.id && proposedChild === childPersonId) ||
        (proposedParent === childPersonId && proposedChild === parent.id)
      ) {
        return true;
      }
      if (proposedChild !== childPersonId || request.request_type === 'REMOVE_PARENT_LINK') continue;
      // Another birth parent for this child. Change requests only ever add birth parents.
      if (parentRole !== 'BIOLOGICAL') continue;
      const otherSex = proposedParent
        ? (await tx.query<{ gender: string }>('SELECT gender FROM persons WHERE id::text = $1', [proposedParent])).rows[0]?.gender
        : text('gender');
      const known = (sex: string | null | undefined) => sex === 'MALE' || sex === 'FEMALE';
      if (!(known(otherSex) && known(parent.gender) && otherSex !== parent.gender)) return true;
    }
    return false;
  }

  private async loadExistingVerifiedParents(
    tx: Queryable,
    childPersonId: string | null,
  ): Promise<ExistingVerifiedParent[]> {
    if (!childPersonId) return [];
    const res = await tx.query<{ parent_id: string; gender: string; parent_type: string }>(
      `SELECT pl.parent_id, p.gender, pl.parent_type
       FROM parent_links pl
       JOIN persons p ON p.id = pl.parent_id
       WHERE pl.child_id = $1
         AND pl.confidence = 'VERIFIED'
         AND p.is_archived = FALSE`,
      [childPersonId],
    );
    return res.rows.map((r) => ({
      personId: r.parent_id,
      sex: r.gender,
      parentType: r.parent_type,
    }));
  }

  private async computeProposalMatchScore(
    tx: Queryable,
    parentPerson: PersonRow,
    childAccount: AccountEligibilityRow,
    childPerson: PersonRow | null,
  ): Promise<number | null> {
    const parentNamesRes = await tx.query<{ full_name: string }>(
      'SELECT full_name FROM person_names WHERE person_id = $1',
      [parentPerson.id],
    );
    const parentNames = parentNamesRes.rows.map((r) => r.full_name).filter(Boolean);
    if (parentNames.length === 0) return null;

    let profileRaw = childAccount.unlinked_profile;
    if (typeof profileRaw === 'string') {
      try {
        profileRaw = JSON.parse(profileRaw) as unknown;
      } catch {
        profileRaw = {};
      }
    }
    const pp = (profileRaw as { personalProfile?: { fullName?: string; fatherName?: string; motherName?: string } } | null)
      ?.personalProfile;
    const hintNames = [pp?.fatherName, pp?.motherName].filter((s): s is string => typeof s === 'string' && s.trim().length > 0);
    if (hintNames.length === 0) {
      if (childPerson) {
        const childNamesRes = await tx.query<{ full_name: string }>(
          'SELECT full_name FROM person_names WHERE person_id = $1',
          [childPerson.id],
        );
        const childNames = childNamesRes.rows.map((r) => r.full_name).filter(Boolean);
        if (childNames.length === 0) return null;
        return scoreMatch(
          { names: childNames, branchId: childPerson.branch_id, intent: 'proposal' },
          {
            personId: parentPerson.id,
            names: parentNames,
            birth: { ad: parentPerson.birth_date_ad_text ? Number(parentPerson.birth_date_ad_text.slice(0, 4)) : null, bs: parentPerson.birth_year_bs },
            branchId: parentPerson.branch_id,
            sex: parentPerson.gender,
          },
        ).score;
      }
      return null;
    }

    const res = scoreMatch(
      {
        names: hintNames,
        branchId: parentPerson.branch_id,
        intent: 'proposal',
      },
      {
        personId: parentPerson.id,
        names: parentNames,
        birth: {
          ad: parentPerson.birth_date_ad_text ? Number(parentPerson.birth_date_ad_text.slice(0, 4)) : null,
          bs: parentPerson.birth_year_bs,
        },
        branchId: parentPerson.branch_id,
        sex: parentPerson.gender,
      },
    );
    return res.score;
  }

  private async checkIdempotencyReplay<T>(
    tx: Queryable,
    accountId: string,
    route: string,
    idempotencyKey: string | undefined,
    payloadHash: string,
  ): Promise<T | null> {
    if (!idempotencyKey) return null;
    const res = await tx.query<{ payload_hash: string; response_json: T }>(
      `SELECT payload_hash, response_json
       FROM link_request_receipts
       WHERE account_id = $1 AND route = $2 AND idempotency_key = $3`,
      [accountId, route, idempotencyKey],
    );
    const row = res.rows[0];
    if (!row) return null;
    if (row.payload_hash !== payloadHash) {
      throw new ConflictException({
        statusCode: 409,
        code: 'IDEMPOTENCY_KEY_REUSED',
        errorCode: 'IDEMPOTENCY_KEY_REUSED',
        message: 'Idempotency-Key was already used with a different request payload',
      });
    }
    return row.response_json;
  }

  private async saveIdempotencyReceipt(
    tx: Queryable,
    accountId: string,
    route: string,
    idempotencyKey: string | undefined,
    payloadHash: string,
    statusCode: number,
    response: LinkRequestDto,
  ): Promise<void> {
    if (!idempotencyKey) return;
    // Never persist the newcomer's self-reported name in stored idempotency responses; hydrate on replay.
    const stored: LinkRequestDto = { ...response, childName: null };
    await tx.query(
      `INSERT INTO link_request_receipts (account_id, route, idempotency_key, payload_hash, status_code, response_json)
       VALUES ($1, $2, $3, $4, $5, $6)
       ON CONFLICT (account_id, route, idempotency_key) DO NOTHING`,
      [accountId, route, idempotencyKey, payloadHash, statusCode, JSON.stringify(stored)],
    );
  }

  private resolveCallerSide(row: LinkRequestRow, callerId: string): 'parent' | 'child' {
    const isParent = row.parent_account_id === callerId;
    const isChild =
      row.child_account_id === callerId || (row.child_person_id !== null && row.linked_child_account_id === callerId);
    if (isParent) return 'parent';
    if (isChild) return 'child';
    throw new NotFoundException({
      statusCode: 404,
      code: 'LINK_REQUEST_NOT_FOUND',
      errorCode: 'LINK_REQUEST_NOT_FOUND',
      message: 'Link request not found',
    });
  }

  private resolveParties(row: LinkRequestRow): { parentAccountId: string; childAccountId: string } {
    const childAccountId = row.child_account_id ?? row.linked_child_account_id ?? '';
    return { parentAccountId: row.parent_account_id, childAccountId };
  }

  private async expireSingleInTx(tx: Queryable, row: LinkRequestRow, now: Date): Promise<void> {
    await tx.query('UPDATE link_requests SET status = $2, updated_at = $3 WHERE id = $1', [
      row.id,
      'expired',
      now.toISOString(),
    ]);
    const outbox = await this.audit.recordAuditIntent(
      {
        action: 'LINK_REQUEST_EXPIRED',
        entityType: 'LINK_REQUEST',
        entityId: row.id,
        actorId: null,
        actorRole: 'SYSTEM',
        oldValue: { status: row.status },
        newValue: { status: 'expired' },
      },
      tx,
    );
    const { parentAccountId, childAccountId } = this.resolveParties(row);
    await insertNeutralLinkInboxItems(tx, outbox.id, 'LINK_REQUEST_EXPIRED', [parentAccountId, childAccountId]);
  }

  async propose(
    actor: AuthenticatedUser,
    rawBody: unknown,
    idempotencyKey?: string,
    nowOverride?: Date,
  ): Promise<LinkRequestDto> {
    allowedFields(rawBody, ['targetPersonId', 'relation', 'parentRole']);
    const body = rawBody as { targetPersonId?: unknown; relation?: unknown; parentRole?: unknown };
    const targetPersonId = uuid(body.targetPersonId, 'Target person');
    // A newcomer may also be the spouse, brother or sister of the member they ask. The member stands on the parent side.
    const kind: LinkRequestDto['kind'] = !relativeInvitesEnabled() ? 'parent_child'
      : body.relation === 'SPOUSE_OF_ME' ? 'spouse' : body.relation === 'SIBLING_OF_ME' ? 'sibling' : 'parent_child';
    if (kind === 'parent_child' && body.relation !== 'PARENT_OF_ME' && body.relation !== 'CHILD_OF_ME') {
      throw new BadRequestException({
        statusCode: 400,
        code: 'INVALID_RELATION',
        errorCode: 'INVALID_RELATION',
        message: 'relation must be PARENT_OF_ME or CHILD_OF_ME',
      });
    }
    const relation = body.relation as LinkRequestRelation;
    const parentRole: ParentType =
      body.parentRole === undefined
        ? ParentType.BIOLOGICAL
        : body.parentRole === ParentType.BIOLOGICAL || body.parentRole === ParentType.ADOPTIVE
          ? body.parentRole
          : (() => {
              throw new BadRequestException('parentRole must be BIOLOGICAL or ADOPTIVE');
            })();

    if (kind !== 'parent_child' && parentRole !== ParentType.BIOLOGICAL) {
      throw new BadRequestException('parentRole is only for a parent and child');
    }

    const now = this.now(nowOverride);
    const payloadHash = hashPayload({ targetPersonId, relation, parentRole });

    const { dto, analyticsStart } = await this.transaction(async (tx) => {
      await tx.query("SELECT pg_advisory_xact_lock(hashtextextended('link-request:propose:' || $1, 0))", [actor.id]);

      const replay = await this.checkIdempotencyReplay<LinkRequestDto>(
        tx,
        actor.id,
        'POST:/genealogy/link-requests',
        idempotencyKey,
        payloadHash,
      );
      if (replay) {
        return { dto: await this.hydrateChildName(tx, replay), analyticsStart: false };
      }

      const callerAccount = await this.loadAccount(tx, actor.id);
      if (!callerAccount) {
        throw new ForbiddenException('Active account required');
      }

      // Visibility check MUST happen before parent-linked / eligibility checks to prevent enumeration (Invariant 6).
      const targetPerson = await this.loadPerson(tx, targetPersonId);
      if (!targetPerson || !(await this.canProposerSeeTarget(tx, callerAccount, targetPerson, { byFamilyCode: true }))) {
        throw new NotFoundException({
          statusCode: 404,
          code: ErrorCode.PERSON_NOT_FOUND,
          errorCode: ErrorCode.PERSON_NOT_FOUND,
          message: 'Target person not found',
        });
      }
      await assertNotOnTrial(tx, actor.id);

      let parentPerson: PersonRow;
      let parentAccount: AccountEligibilityRow | null;
      let childPerson: PersonRow | null = null;
      let childAccount: AccountEligibilityRow | null;

      if (relation !== 'CHILD_OF_ME') {
        parentPerson = targetPerson;
        if (!parentPerson.is_claimed || !parentPerson.claimed_user_id) {
          throw new UnprocessableEntityException({
            statusCode: 422,
            code: 'PARENT_NOT_LINKED',
            errorCode: 'PARENT_NOT_LINKED',
            message: 'The parent must have a linked account; ask a verifier instead',
          });
        }
        if (parentPerson.living_status !== 'LIVING') {
          throw new UnprocessableEntityException({
            statusCode: 422,
            code: 'COUNTERPART_INELIGIBLE',
            errorCode: 'COUNTERPART_INELIGIBLE',
            message: 'The parent record is unavailable for mutual-consent linking',
          });
        }
        parentAccount = await this.loadAccount(tx, parentPerson.claimed_user_id);
        if (!parentAccount || parentAccount.person_id !== parentPerson.id) {
          throw new UnprocessableEntityException({
            statusCode: 422,
            code: 'PARENT_NOT_LINKED',
            errorCode: 'PARENT_NOT_LINKED',
            message: 'The parent must have a linked account; ask a verifier instead',
          });
        }

        childAccount = callerAccount;
        if (kind !== 'parent_child' && callerAccount.person_id) {
          throw new ConflictException({
            statusCode: 409,
            code: 'ALREADY_IN_FAMILY',
            errorCode: 'ALREADY_IN_FAMILY',
            message: 'You already have a place in the family tree',
          });
        }
        if (callerAccount.person_id) {
          childPerson = await this.loadPerson(tx, callerAccount.person_id);
          if (!childPerson || childPerson.is_archived) {
            throw new ConflictException('Linked account Person record is unavailable');
          }
        }
      } else {
        if (!callerAccount.person_id) {
          throw new UnprocessableEntityException({
            statusCode: 422,
            code: 'PARENT_NOT_LINKED',
            errorCode: 'PARENT_NOT_LINKED',
            message: 'Link to the family tree before proposing a child link; ask a verifier instead',
          });
        }
        const loadedCallerPerson = await this.loadPerson(tx, callerAccount.person_id);
        if (
          !loadedCallerPerson ||
          loadedCallerPerson.is_archived ||
          !loadedCallerPerson.is_claimed ||
          loadedCallerPerson.claimed_user_id !== callerAccount.id
        ) {
          throw new UnprocessableEntityException({
            statusCode: 422,
            code: 'PARENT_NOT_LINKED',
            errorCode: 'PARENT_NOT_LINKED',
            message: 'Link to the family tree before proposing a child link; ask a verifier instead',
          });
        }
        parentPerson = loadedCallerPerson;
        parentAccount = callerAccount;

        if (!targetPerson.is_claimed || !targetPerson.claimed_user_id) {
          throw new UnprocessableEntityException({
            statusCode: 422,
            code: 'UNCLAIMED_PERSON_OUT_OF_SCOPE',
            errorCode: 'UNCLAIMED_PERSON_OUT_OF_SCOPE',
            message: 'Unclaimed Persons use Person invitations or verifier review',
          });
        }
        if (targetPerson.living_status !== 'LIVING') {
          throw new UnprocessableEntityException({
            statusCode: 422,
            code: 'COUNTERPART_INELIGIBLE',
            errorCode: 'COUNTERPART_INELIGIBLE',
            message: 'Target person is unavailable for mutual-consent linking',
          });
        }
        childPerson = targetPerson;
        childAccount = await this.loadAccount(tx, targetPerson.claimed_user_id);
        if (!childAccount || childAccount.person_id !== childPerson.id) {
          throw new UnprocessableEntityException({
            statusCode: 422,
            code: 'COUNTERPART_INELIGIBLE',
            errorCode: 'COUNTERPART_INELIGIBLE',
            message: 'Target person is unavailable for mutual-consent linking',
          });
        }
      }

      if (parentPerson.id === childPerson?.id || parentAccount.id === childAccount.id) {
        throw new BadRequestException({
          statusCode: 400,
          code: ErrorCode.SELF_LINK_PROHIBITED,
          errorCode: ErrorCode.SELF_LINK_PROHIBITED,
          message: 'Cannot link an account or Person to itself',
        });
      }

      const callerSideIsParent = relation === 'CHILD_OF_ME';
      const callerDob = await this.assertAccountEligibleForSide(
        tx,
        callerSideIsParent ? parentAccount : childAccount,
        callerSideIsParent ? parentPerson : childPerson,
        'caller',
      );
      const counterpartDob = await this.assertAccountEligibleForSide(
        tx,
        callerSideIsParent ? childAccount : parentAccount,
        callerSideIsParent ? childPerson : parentPerson,
        'counterpart',
      );
      const parentDob = callerSideIsParent ? callerDob : counterpartDob;
      const childDob = callerSideIsParent ? counterpartDob : callerDob;

      // Rate limit checks (open cap + daily NPT cap)
      const openCountRes = await tx.query<{ count: number }>(
        `SELECT count(*)::int AS count
         FROM link_requests
         WHERE proposer_account_id = $1
           AND status IN ('proposed', 'half_accepted', 'committing')`,
        [actor.id],
      );
      if ((openCountRes.rows[0]?.count ?? 0) >= LINK_REQUEST_OPEN_LIMIT) {
        throw new LinkRequestRateLimitException(60, 'Too many open link requests; resolve existing ones first');
      }

      const { start, nextStart } = nptDayWindow(now);
      const dailyCountRes = await tx.query<{ count: number }>(
        `SELECT count(*)::int AS count
         FROM link_requests
         WHERE proposer_account_id = $1
           AND created_at >= $2
           AND created_at < $3`,
        [actor.id, start.toISOString(), nextStart.toISOString()],
      );
      if ((dailyCountRes.rows[0]?.count ?? 0) >= LINK_REQUEST_DAILY_LIMIT) {
        const retryAfter = Math.max(1, Math.ceil((nextStart.getTime() - now.getTime()) / 1000));
        throw new LinkRequestRateLimitException(retryAfter, 'Daily link request limit reached; try again tomorrow');
      }

      if (kind === 'sibling' && !(await this.loadExistingVerifiedParents(tx, parentPerson.id)).length) {
        throw new UnprocessableEntityException({
          statusCode: 422,
          code: 'COMMON_PARENT_MISSING',
          errorCode: 'COMMON_PARENT_MISSING',
          message: 'Your common parent is not in the family tree yet. They must be added first.',
        });
      }

      if (childPerson) {
        const existingEdge = await tx.query<{ id: string }>(
          'SELECT id FROM parent_links WHERE parent_id = $1 AND child_id = $2 LIMIT 1',
          [parentPerson.id, childPerson.id],
        );
        if (existingEdge.rows.length > 0) {
          throw new ConflictException({
            statusCode: 409,
            code: ErrorCode.DUPLICATE_PARENT_LINK,
            errorCode: ErrorCode.DUPLICATE_PARENT_LINK,
            message: 'Parent-child relationship already exists',
          });
        }
      }

      const childKey = childPerson ? childPerson.id : childAccount.id;
      const existingOpen = await tx.query<{ id: string }>(
        `SELECT id FROM link_requests
         WHERE parent_person_id = $1
           AND COALESCE(child_person_id, child_account_id) = $2
           AND status IN ('proposed', 'half_accepted', 'committing', 'needs_review')
         LIMIT 1`,
        [parentPerson.id, childKey],
      );
      if (existingOpen.rows.length > 0) {
        throw new ConflictException({
          statusCode: 409,
          code: 'LINK_REQUEST_ALREADY_OPEN',
          errorCode: 'LINK_REQUEST_ALREADY_OPEN',
          message: 'An open link request already exists for this relationship',
        });
      }

      const mutualConsentBranches = await this.settings.mutualConsentBranches(tx);
      const existingParents = await this.loadExistingVerifiedParents(tx, childPerson?.id ?? null);
      const hasOpenConflict = await this.hasOpenExternalConflict(
        tx,
        parentPerson,
        parentAccount.id,
        childPerson?.id ?? null,
        childAccount.id,
        parentRole,
      );
      const wouldCycle = childPerson
        ? await this.linkRepo.checkWouldCreateCycle(parentPerson.id, childPerson.id, tx)
        : false;
      const matchScore = kind === 'parent_child' ? await this.computeProposalMatchScore(tx, parentPerson, childAccount, childPerson) : null;

      // For a spouse, brother or sister the member answers first; relativeReviewReason looks at the rest at the join.
      const check = kind !== 'parent_child' ? { eligible: true, reason: null } : evaluateMutualConsentInvariants({
        parentDobAd: parentDob.earliest,
        parentDobLatestAd: parentDob.latest,
        childDobAd: childDob.earliest,
        childDobLatestAd: childDob.latest,
        parentSex: parentPerson.gender,
        parentRole,
        existingVerifiedParents: existingParents,
        hasOpenConflict,
        wouldCycle,
        parentBranchId: parentPerson.branch_id,
        childBranchId: childPerson ? childPerson.branch_id : undefined,
        mutualConsentBranches,
      });

      const initialStatus: LinkRequestStatus = check.eligible ? 'proposed' : 'needs_review';
      const expiresAt = new Date(now.getTime() + LINK_REQUEST_EXPIRY_DAYS * 86_400_000);

      const inserted = await tx.query<LinkRequestRow>(
        `INSERT INTO link_requests (
           parent_person_id, parent_account_id, child_person_id, child_account_id,
           proposer_account_id, proposer_relation, parent_role, status,
           review_reason, match_score, expires_at, created_at, updated_at, kind
         ) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $12, $13)
         RETURNING *`,
        [
          parentPerson.id,
          parentAccount.id,
          childPerson ? childPerson.id : null,
          childPerson ? null : childAccount.id,
          actor.id,
          relation,
          parentRole,
          initialStatus,
          check.reason,
          matchScore,
          expiresAt.toISOString(),
          now.toISOString(),
          kind,
        ],
      );
      const row = inserted.rows[0];
      const mapped = this.mapDto(row, actor.id, newcomerChildNameFromAccount(row, childAccount));

      const counterpartId = actor.id === parentAccount.id ? childAccount.id : parentAccount.id;
      const action = initialStatus === 'proposed' ? 'LINK_REQUEST_PROPOSED' : 'LINK_REQUEST_NEEDS_REVIEW';
      const outbox = await this.audit.recordAuditIntent(
        {
          action,
          entityType: 'LINK_REQUEST',
          entityId: row.id,
          actorId: actor.id,
          newValue: {
            status: initialStatus,
            relation,
            parentRole,
            ...(check.reason ? { reviewReason: check.reason } : {}),
          },
        },
        tx,
      );

      const notifyRecipients = initialStatus === 'proposed' ? [counterpartId] : [parentAccount.id, childAccount.id];
      await insertNeutralLinkInboxItems(tx, outbox.id, action, notifyRecipients);
      await this.saveIdempotencyReceipt(
        tx,
        actor.id,
        'POST:/genealogy/link-requests',
        idempotencyKey,
        payloadHash,
        201,
        mapped,
      );

      return { dto: mapped, analyticsStart: initialStatus === 'proposed' };
    });

    if (analyticsStart) {
      this.analytics?.record(AnalyticsEventName.LINK_PATH_STARTED, actor.id, { path: 'find_my_family' });
    }
    return dto;
  }

  /** A request whose two people the tree already has as parent, child or spouse is left over: it closes. */
  private async closeAlreadyConnected(accountId: string): Promise<void> {
    await this.db.transaction(async (tx) => {
      const closed = (await tx.query<{ id: string; old_status: string }>(
        `UPDATE link_requests SET status = 'withdrawn', updated_at = NOW()
           FROM (SELECT lr.id, lr.status AS old_status FROM link_requests lr
                  WHERE (lr.parent_account_id = $1 OR lr.child_account_id = $1
                      OR lr.child_person_id IN (SELECT id FROM persons WHERE claimed_user_id = $1))
                    AND lr.status IN ('proposed', 'half_accepted', 'needs_review') AND ${ALREADY_CONNECTED}
                  FOR UPDATE OF lr SKIP LOCKED) left_over
          WHERE link_requests.id = left_over.id RETURNING link_requests.id, left_over.old_status`,
        [accountId],
      )).rows;
      for (const row of closed) {
        // No notice goes out: nothing changed for anybody.
        await this.audit.recordAuditIntent({
          action: 'LINK_CLOSED_ALREADY_CONNECTED', entityType: 'LINK_REQUEST', entityId: row.id, actorId: null, actorRole: 'SYSTEM',
          oldValue: { status: row.old_status }, newValue: { status: 'withdrawn' },
        }, tx);
      }
    });
  }

  /** Apps from before spouse, brother and sister requests do not ask for them and are not sent them. */
  async listMine(actor: AuthenticatedUser, allRelations = false): Promise<LinkRequestListResponseDto> {
    const res = await this.db.query<LinkRequestRow>(
      `SELECT lr.*,
              cp.claimed_user_id AS linked_child_account_id,
              CASE
                WHEN lr.child_person_id IS NULL
                 AND lr.created_person_id IS NULL
                 AND cu.person_id IS NULL
                 AND cu.is_suspended = FALSE
                 AND cu.deleted_at IS NULL
                 AND jsonb_typeof(cu.unlinked_profile->'personalProfile'->'fullName') = 'string'
                THEN NULLIF(BTRIM(cu.unlinked_profile->'personalProfile'->>'fullName'), '')
                ELSE NULL
              END AS child_name,
              -- A newcomer cannot open the parent's record yet, but must see whom they asked.
              (SELECT jsonb_object_agg(n.language, n.full_name)
                 FROM (SELECT DISTINCT ON (pn.language) pn.language, pn.full_name
                         FROM person_names pn WHERE pn.person_id = pp.id AND pn.language IN ('ne', 'en')
                        ORDER BY pn.language, pn.is_primary DESC, pn.created_at, pn.id) n) AS parent_names,
              -- The member who confirms a brother or sister must see under which parents they will be placed.
              CASE WHEN lr.kind = 'sibling' AND lr.parent_account_id = $1 THEN (
                SELECT jsonb_agg((SELECT jsonb_object_agg(n.language, n.full_name)
                                    FROM (SELECT DISTINCT ON (pn.language) pn.language, pn.full_name
                                            FROM person_names pn WHERE pn.person_id = c.id AND pn.language IN ('ne', 'en')
                                           ORDER BY pn.language, pn.is_primary DESC, pn.created_at, pn.id) n) ORDER BY c.id)
                  FROM parent_links pl JOIN persons c ON c.id = pl.parent_id AND c.is_archived = FALSE
                 WHERE pl.child_id = lr.parent_person_id AND pl.confidence = 'VERIFIED') END AS common_parent_names,
              lr.status IN ('proposed', 'half_accepted', 'needs_review', 'withdrawn') AND ${ALREADY_CONNECTED} AS already_connected
       FROM link_requests lr
       LEFT JOIN persons pp ON pp.id = lr.parent_person_id AND pp.is_archived = FALSE AND pp.privacy_redacted_at IS NULL
         AND (lr.parent_accepted_at IS NOT NULL OR pp.profile_visibility IN ('PUBLIC', 'VERIFIED_COMMUNITY'))
       LEFT JOIN persons cp ON cp.id = lr.child_person_id
       LEFT JOIN user_accounts cu ON cu.id = lr.child_account_id AND lr.child_person_id IS NULL
       WHERE ${linkRequestParticipantSql('$1')}
         AND (lr.kind = 'parent_child' OR $2)
         AND ${notFormerCodeFamilySql('$1::uuid', 'pp.family_id')}
       ORDER BY lr.created_at DESC, lr.id DESC
       LIMIT 100`,
      [actor.id, allRelations && relativeInvitesEnabled()],
    );
    // Nearly always there is nothing to close, and then this is one query and no write.
    const leftOver = res.rows.filter((row) => row.already_connected && ['proposed', 'half_accepted', 'needs_review'].includes(row.status));
    if (leftOver.length) {
      await this.closeAlreadyConnected(actor.id);
      for (const row of leftOver) row.status = 'withdrawn';
    }
    const incoming: LinkRequestDto[] = [];
    const outgoing: LinkRequestDto[] = [];
    for (const row of res.rows) {
      const dto = this.mapDto(row, actor.id, row.child_name ?? null);
      if (dto.viewerSide === 'child' && row.parent_names) dto.parentNames = row.parent_names;
      if (row.already_connected) dto.alreadyConnected = true;
      const common = row.common_parent_names?.filter((names) => names !== null) ?? [];
      if (common.length) dto.commonParentNames = common;
      if (row.proposer_account_id === actor.id) {
        outgoing.push(dto);
      } else {
        incoming.push(dto);
      }
    }
    return { incoming, outgoing };
  }

  async accept(
    actor: AuthenticatedUser,
    requestIdRaw: string,
    idempotencyKey?: string,
    nowOverride?: Date,
  ): Promise<LinkRequestDto> {
    const requestId = uuid(requestIdRaw, 'Link request');
    const now = this.now(nowOverride);
    const route = `POST:/genealogy/link-requests/${requestId}/accept`;
    const payloadHash = hashPayload({ action: 'accept', requestId });

    const { dto, committedChildAccountId } = await this.transaction(async (tx) => {
      // The second yes changes the tree, and the tree is held before any row. Which yes this is shows only
      // under the row lock, so both take it.
      await this.linkRepo.acquireGraphMutationLock(tx);
      const replay = await this.checkIdempotencyReplay<LinkRequestDto>(tx, actor.id, route, idempotencyKey, payloadHash);
      if (replay) {
        return { dto: await this.hydrateChildName(tx, replay), committedChildAccountId: null as string | null };
      }

      const row = (
        await tx.query<LinkRequestRow>(
          `SELECT lr.*, cp.claimed_user_id AS linked_child_account_id
           FROM link_requests lr
           LEFT JOIN persons cp ON cp.id = lr.child_person_id
           WHERE lr.id = $1
           FOR UPDATE OF lr`,
          [requestId],
        )
      ).rows[0];

      if (!row) {
        throw new NotFoundException({
          statusCode: 404,
          code: 'LINK_REQUEST_NOT_FOUND',
          errorCode: 'LINK_REQUEST_NOT_FOUND',
          message: 'Link request not found',
        });
      }

      const side = this.resolveCallerSide(row, actor.id);
      if ((row.kind ?? 'parent_child') !== 'parent_child' && !relativeInvitesEnabled()) throw new NotFoundException();

      const callerAccount = await this.loadAccount(tx, actor.id);
      const callerPerson = callerAccount?.person_id ? await this.loadPerson(tx, callerAccount.person_id) : null;
      await this.assertAccountEligibleForSide(tx, callerAccount, callerPerson, 'caller');
      await assertNotOnTrial(tx, actor.id);

      if (row.status !== 'proposed' && row.status !== 'half_accepted') {
        throw new ConflictException({
          statusCode: 409,
          code: 'INVALID_LINK_REQUEST_STATE',
          errorCode: 'INVALID_LINK_REQUEST_STATE',
          message: `Cannot accept link request in status ${row.status}`,
        });
      }

      if (new Date(row.expires_at).getTime() <= now.getTime()) {
        await this.expireSingleInTx(tx, row, now);
        throw new ConflictException({
          statusCode: 409,
          code: 'LINK_REQUEST_EXPIRED',
          errorCode: 'LINK_REQUEST_EXPIRED',
          message: 'Link request has expired',
        });
      }

      const alreadyAccepted = side === 'parent' ? Boolean(row.parent_accepted_at) : Boolean(row.child_accepted_at);
      if (alreadyAccepted) {
        throw new ConflictException({
          statusCode: 409,
          code: 'ALREADY_ACCEPTED',
          errorCode: 'ALREADY_ACCEPTED',
          message: 'You have already accepted this link request',
        });
      }

      const isFirstAcceptance = !row.parent_accepted_at && !row.child_accepted_at;
      if (isFirstAcceptance) {
        const updatedRes = await tx.query<LinkRequestRow>(
          `UPDATE link_requests
           SET parent_accepted_at = CASE WHEN $2 = 'parent' THEN $3 ELSE parent_accepted_at END,
               child_accepted_at = CASE WHEN $2 = 'child' THEN $3 ELSE child_accepted_at END,
               status = 'half_accepted',
               updated_at = $3
           WHERE id = $1
           RETURNING *`,
          [row.id, side, now.toISOString()],
        );
        const updated = { ...updatedRes.rows[0], linked_child_account_id: row.linked_child_account_id };
        const childName = await this.resolveRowChildName(tx, updated);
        const mapped = this.mapDto(updated, actor.id, childName);

        const { parentAccountId, childAccountId } = this.resolveParties(updated);
        const otherId = actor.id === parentAccountId ? childAccountId : parentAccountId;
        const outbox = await this.audit.recordAuditIntent(
          {
            action: 'LINK_REQUEST_ACCEPTED',
            entityType: 'LINK_REQUEST',
            entityId: row.id,
            actorId: actor.id,
            oldValue: { status: row.status },
            newValue: { status: 'half_accepted', acceptedSide: side },
          },
          tx,
        );
        // The proposer's own yes is part of asking; the other side was just told about the request.
        if (actor.id !== row.proposer_account_id) {
          await insertNeutralLinkInboxItems(tx, outbox.id, 'LINK_REQUEST_ACCEPTED', [otherId]);
        }
        await this.saveIdempotencyReceipt(tx, actor.id, route, idempotencyKey, payloadHash, 200, mapped);

        return { dto: mapped, committedChildAccountId: null as string | null };
      }

      // Second acceptance: transition to committing and execute LinkService.commit() in the same transaction.
      await tx.query(
        `UPDATE link_requests
         SET parent_accepted_at = CASE WHEN $2 = 'parent' THEN $3 ELSE parent_accepted_at END,
             child_accepted_at = CASE WHEN $2 = 'child' THEN $3 ELSE child_accepted_at END,
             status = 'committing',
             updated_at = $3
         WHERE id = $1`,
        [row.id, side, now.toISOString()],
      );

      const committed = await this.commitInTransaction(tx, row.id, actor.id, now);
      const mapped = this.mapDto(committed.row, actor.id, committed.childName);
      await this.saveIdempotencyReceipt(tx, actor.id, route, idempotencyKey, payloadHash, 200, mapped);

      return {
        dto: mapped,
        committedChildAccountId: committed.row.status === 'committed' ? committed.childAccountId : null,
      };
    });

    if (committedChildAccountId) {
      await this.recordLinkCompletedAnalytics(committedChildAccountId, now);
    }

    return dto;
  }

  async commit(
    requestIdRaw: string,
    options?: { tx?: PoolClient; acceptorId?: string; now?: Date },
  ): Promise<LinkRequestDto> {
    const requestId = uuid(requestIdRaw, 'Link request');
    const now = this.now(options?.now);
    if (options?.tx) {
      const result = await this.commitInTransaction(options.tx, requestId, options.acceptorId ?? null, now);
      return this.mapDto(result.row, result.row.proposer_account_id, result.childName);
    }
    const { dto, committedChildAccountId } = await this.transaction(async (tx) => {
      await this.linkRepo.acquireGraphMutationLock(tx);
      const result = await this.commitInTransaction(tx, requestId, options?.acceptorId ?? null, now);
      return {
        dto: this.mapDto(result.row, result.row.proposer_account_id, result.childName),
        committedChildAccountId: result.row.status === 'committed' ? result.childAccountId : null,
      };
    });
    if (committedChildAccountId) {
      await this.recordLinkCompletedAnalytics(committedChildAccountId, now);
    }
    return dto;
  }

  /** Test-only fault injection hook (AC-GEN-06-2). Strictly rejected outside NODE_ENV=test. */
  setFaultAfterPersonInsertForTest(hook: ((tx: PoolClient, personId: string) => Promise<void>) | null): void {
    if (process.env.NODE_ENV !== 'test') {
      throw new Error('Fault injection hook is strictly prohibited outside NODE_ENV=test');
    }
    this.faultAfterPersonInsertForTest = hook;
  }

  private async markNeedsReviewInTx(
    tx: Queryable,
    row: LinkRequestRow,
    reason: string,
    actorId: string | null,
    now: Date,
    duplicateMeta?: {
      candidateIds: string[];
      candidates: Array<{ personId: string; score: number; signals: Record<string, unknown> }>;
      topScore: number;
    },
  ): Promise<LinkRequestRow> {
    const updatedRes = await tx.query<LinkRequestRow>(
      `UPDATE link_requests
       SET status = 'needs_review',
           review_reason = $2,
           review_candidate_ids = COALESCE($3::uuid[], review_candidate_ids),
           review_candidates = COALESCE($4::jsonb, review_candidates),
           match_score = COALESCE($5::numeric, match_score),
           updated_at = $6
       WHERE id = $1
       RETURNING *`,
      [
        row.id,
        reason,
        duplicateMeta ? duplicateMeta.candidateIds : null,
        duplicateMeta ? JSON.stringify(duplicateMeta.candidates) : null,
        duplicateMeta ? duplicateMeta.topScore : null,
        now.toISOString(),
      ],
    );
    const updated = { ...updatedRes.rows[0], linked_child_account_id: row.linked_child_account_id };
    const outbox = await this.audit.recordAuditIntent(
      {
        action: 'LINK_REQUEST_NEEDS_REVIEW',
        entityType: 'LINK_REQUEST',
        entityId: row.id,
        actorId,
        oldValue: { status: row.status },
        newValue: { status: 'needs_review', reviewReason: reason },
      },
      tx,
    );
    const { parentAccountId, childAccountId } = this.resolveParties(updated);
    await insertNeutralLinkInboxItems(tx, outbox.id, 'LINK_REQUEST_NEEDS_REVIEW', [parentAccountId, childAccountId]);
    return updated;
  }

  /** Why a spouse, brother or sister both people agreed on still needs a reviewer, or null when they may join. */
  private async relativeReviewReason(tx: Queryable, input: {
    kind: 'spouse' | 'sibling';
    member: PersonRow;
    memberAccountId: string;
    newcomerAccountId: string;
    birth: BirthRange;
    commonParents: Array<{ person: PersonRow; type: string }>;
    mutualConsentBranches: 'ALL' | ReadonlySet<string>;
    openConflict: boolean;
  }): Promise<string | null> {
    const { member } = input;
    if (input.openConflict) return 'OPEN_CONFLICT';
    if (input.mutualConsentBranches !== 'ALL' && !(member.branch_id && input.mutualConsentBranches.has(member.branch_id))) return 'BRANCH_NOT_ENABLED';
    if (input.kind === 'spouse') {
      const married = await tx.query(
        `SELECT 1 FROM spouse_links s JOIN persons p ON p.id = CASE WHEN s.person_id = $1 THEN s.spouse_id ELSE s.person_id END
          WHERE $1 IN (s.person_id, s.spouse_id) AND s.status = 'CURRENT' AND p.is_archived = FALSE LIMIT 1`, [member.id]);
      if (married.rows.length) return 'SPOUSE_ALREADY_RECORDED';
      const asked = await tx.query(
        `SELECT 1 FROM genealogy_change_requests WHERE status = ANY($1::text[]) AND request_type IN ('ADD_SPOUSE', 'ADD_SPOUSE_LINK')
            AND (target_person_id = $2 OR $2::text IN (proposed_changes->>'spousePersonId', proposed_changes->>'spouseId')) LIMIT 1`,
        [OPEN_CHANGE_REQUEST_STATUSES, member.id]);
      return asked.rows.length ? 'OPEN_CONFLICT' : null;
    }
    if (!input.commonParents.length) return 'COMMON_PARENT_MISSING';
    // An adoptive or step parent of one is not known to be a parent of the other.
    if (input.commonParents.some((parent) => parent.type !== 'BIOLOGICAL')) return 'COMMON_PARENT_UNCLEAR';
    for (const { person } of input.commonParents) {
      const parentBirth = accountBirthRange(null, person);
      if (parentBirth && (!isParentAgeGapValid(parentBirth.earliest, input.birth.latest) || !isParentAgeGapValid(parentBirth.latest, input.birth.earliest))) {
        return 'AGE_GAP_OUT_OF_RANGE';
      }
      if (await this.hasOpenExternalConflict(tx, person, input.memberAccountId, null, input.newcomerAccountId, 'BIOLOGICAL')) return 'OPEN_CONFLICT';
    }
    return null;
  }

  private async commitInTransaction(
    tx: PoolClient,
    requestId: string,
    acceptorId: string | null,
    now: Date,
  ): Promise<{ row: LinkRequestRow; childAccountId: string; childName: string | null }> {
    // Fixed lock order (Spec §2 #4): request -> Person(s) -> account(s).
    const row = (
      await tx.query<LinkRequestRow>(
        `SELECT lr.*, cp.claimed_user_id AS linked_child_account_id
         FROM link_requests lr
         LEFT JOIN persons cp ON cp.id = lr.child_person_id
         WHERE lr.id = $1
         FOR UPDATE OF lr`,
        [requestId],
      )
    ).rows[0];

    if (!row) {
      throw new NotFoundException({
        statusCode: 404,
        code: 'LINK_REQUEST_NOT_FOUND',
        errorCode: 'LINK_REQUEST_NOT_FOUND',
        message: 'Link request not found',
      });
    }

    if (row.status !== 'half_accepted' && row.status !== 'committing') {
      throw new ConflictException({
        statusCode: 409,
        code: 'INVALID_LINK_REQUEST_STATE',
        errorCode: 'INVALID_LINK_REQUEST_STATE',
        message: `Cannot commit link request in status ${row.status}`,
      });
    }
    if (!row.parent_accepted_at || !row.child_accepted_at) {
      throw new ConflictException({
        statusCode: 409,
        code: 'BOTH_SIDES_MUST_ACCEPT',
        errorCode: 'BOTH_SIDES_MUST_ACCEPT',
        message: 'Both parties must accept before committing',
      });
    }

    const kind = row.kind ?? 'parent_child';
    const commonParents = kind === 'sibling' ? await this.loadExistingVerifiedParents(tx, row.parent_person_id) : [];
    const personIdsToLock = [...new Set([row.parent_person_id, ...(row.child_person_id ? [row.child_person_id] : []),
      ...commonParents.map((parent) => parent.personId)])].sort();
    const lockedPersons = new Map<string, PersonRow>();
    for (const pid of personIdsToLock) {
      const p = await this.loadPerson(tx, pid, true);
      if (p) lockedPersons.set(pid, p);
    }

    const parentPerson = lockedPersons.get(row.parent_person_id) ?? null;
    const childPerson = row.child_person_id ? (lockedPersons.get(row.child_person_id) ?? null) : null;

    const targetChildAccountId = row.child_account_id ?? childPerson?.claimed_user_id ?? null;
    const childAccount = targetChildAccountId ? await this.loadAccount(tx, targetChildAccountId, true) : null;
    const parentAccount = await this.loadAccount(tx, row.parent_account_id, false);
    const resolvedChildAccountId = targetChildAccountId ?? '';

    const failReview = async (reason: string) => {
      const updated = await this.markNeedsReviewInTx(tx, row, reason, acceptorId, now);
      return {
        row: updated,
        childAccountId: resolvedChildAccountId,
        childName: newcomerChildNameFromAccount(updated, childAccount),
      };
    };

    if (
      !parentPerson ||
      parentPerson.is_archived ||
      parentPerson.living_status !== 'LIVING' ||
      !parentPerson.is_claimed ||
      !parentPerson.claimed_user_id ||
      parentPerson.claimed_user_id !== row.parent_account_id ||
      !parentAccount ||
      !parentAccount.is_active ||
      parentAccount.is_suspended ||
      parentAccount.deleted_at ||
      parentAccount.person_id !== parentPerson.id ||
      (!parentAccount.is_phone_verified && !parentAccount.has_verified_contact)
    ) {
      return failReview('PARENT_LINK_INVALID');
    }

    if (await this.minorPolicy.isKnownMinor(parentAccount.id, tx)) {
      return failReview('PARENT_MINOR_NOT_ALLOWED');
    }

    const parentDob = accountBirthRange(parentAccount.unlinked_profile, parentPerson);
    if (!parentDob) {
      return failReview('MISSING_DAY_PRECISION_DOB');
    }

    if (
      !childAccount ||
      !childAccount.is_active ||
      childAccount.is_suspended ||
      childAccount.deleted_at ||
      (!childAccount.is_phone_verified && !childAccount.has_verified_contact)
    ) {
      return failReview('CHILD_INELIGIBLE');
    }

    if (await this.minorPolicy.isKnownMinor(childAccount.id, tx)) {
      return failReview('CHILD_MINOR_NOT_ALLOWED');
    }

    if ((await tx.query(`SELECT 1 WHERE ${onTrialSql('$1::uuid')} OR ${onTrialSql('$2::uuid')}`, [parentAccount.id, childAccount.id])).rows.length) {
      return failReview('QR_TRIAL');
    }

    if (row.child_person_id === null) {
      if (childAccount.person_id !== null) {
        return failReview('CHILD_ACCOUNT_ALREADY_LINKED');
      }
    } else {
      if (
        !childPerson ||
        childPerson.is_archived ||
        childPerson.living_status !== 'LIVING' ||
        !childPerson.is_claimed ||
        !childPerson.claimed_user_id ||
        childAccount.person_id !== childPerson.id
      ) {
        return failReview('CHILD_PERSON_INVALID');
      }
      if (parentPerson.id === childPerson.id || parentAccount.id === childAccount.id) {
        return failReview('SELF_LINK_PROHIBITED');
      }
      const existingEdge = await tx.query<{ id: string }>(
        'SELECT id FROM parent_links WHERE parent_id = $1 AND child_id = $2 LIMIT 1',
        [parentPerson.id, childPerson.id],
      );
      if (existingEdge.rows.length > 0) {
        return failReview('DUPLICATE_PARENT_LINK');
      }
    }

    // A new family record needs the exact day; an existing one may have only the year.
    const childDay = extractAccountAdDob(childAccount.unlinked_profile, childPerson?.birth_date_ad_text ?? null);
    const childDob = childPerson ? accountBirthRange(childAccount.unlinked_profile, childPerson) : childDay ? { earliest: childDay, latest: childDay } : null;
    if (!childDob) {
      return failReview('MISSING_DAY_PRECISION_DOB');
    }

    const mutualConsentBranches = await this.settings.mutualConsentBranches(tx);
    const existingParents = await this.loadExistingVerifiedParents(tx, childPerson?.id ?? null);
    const hasOpenClaimOrChange = await this.hasOpenExternalConflict(
      tx,
      parentPerson,
      parentAccount.id,
      childPerson?.id ?? null,
      childAccount.id,
      row.parent_role,
    );
    const otherOpenLink = await tx.query<{ id: string }>(
      `SELECT id FROM link_requests
       WHERE id <> $1
         AND parent_person_id = $2
         AND COALESCE(child_person_id, child_account_id) = $3
         AND status IN ('proposed', 'half_accepted', 'committing')
       LIMIT 1`,
      [row.id, parentPerson.id, childPerson ? childPerson.id : childAccount.id],
    );
    const wouldCycle = childPerson
      ? await this.linkRepo.checkWouldCreateCycle(parentPerson.id, childPerson.id, tx)
      : false;

    const relativeReason = kind === 'parent_child' ? null : await this.relativeReviewReason(tx, {
      kind, member: parentPerson, memberAccountId: parentAccount.id, newcomerAccountId: childAccount.id, birth: childDob,
      commonParents: commonParents.flatMap((parent) => {
        const person = lockedPersons.get(parent.personId);
        return person ? [{ person, type: parent.parentType }] : [];
      }),
      mutualConsentBranches, openConflict: hasOpenClaimOrChange || otherOpenLink.rows.length > 0,
    });
    if (relativeReason) return failReview(relativeReason);

    const invariantCheck = kind !== 'parent_child' ? { eligible: true, reason: null } : evaluateMutualConsentInvariants({
      parentDobAd: parentDob.earliest,
      parentDobLatestAd: parentDob.latest,
      childDobAd: childDob.earliest,
      childDobLatestAd: childDob.latest,
      parentSex: parentPerson.gender,
      parentRole: row.parent_role,
      existingVerifiedParents: existingParents,
      hasOpenConflict: hasOpenClaimOrChange || otherOpenLink.rows.length > 0,
      wouldCycle,
      parentBranchId: parentPerson.branch_id,
      childBranchId: childPerson ? childPerson.branch_id : undefined,
      mutualConsentBranches,
    });

    if (!invariantCheck.eligible) {
      return failReview(invariantCheck.reason ?? 'INVARIANT_CHECK_FAILED');
    }

    // Parse newcomer profile and check for duplicate unclaimed child under this parent (02 §4.3 step 2, AC-GEN-06-3).
    let newcomerName = 'Unknown';
    let newcomerLang: 'ne' | 'en' = 'en';
    const reportCandidates: Array<{ personId: string; score: number; signals: Record<string, unknown> }> = [];
    if (row.child_person_id === null) {
      let profileRaw = childAccount.unlinked_profile;
      if (typeof profileRaw === 'string') {
        try {
          profileRaw = JSON.parse(profileRaw) as unknown;
        } catch {
          profileRaw = {};
        }
      }
      const pp = (
        profileRaw as {
          personalProfile?: { fullName?: string; nameLanguage?: string; birthDate?: { calendar?: string; value?: string } };
        } | null
      )?.personalProfile;
      if (!pp?.fullName || typeof pp.fullName !== 'string' || !pp.fullName.trim()) {
        return failReview('CHILD_PROFILE_INCOMPLETE');
      }
      newcomerName = pp.fullName.trim();
      newcomerLang = pp.nameLanguage === 'ne' ? 'ne' : 'en';

      const unclaimedChildren = await tx.query<{
        person_id: string;
        gender: string;
        living_status: string;
        branch_id: string | null;
        birth_year_bs: number | null;
        birth_year_ad: number | null;
        names: string[];
      }>(
        `SELECT p.id AS person_id,
                p.gender,
                p.living_status,
                p.branch_id,
                p.birth_year_bs,
                EXTRACT(YEAR FROM p.birth_date_ad)::int AS birth_year_ad,
                COALESCE(array_agg(pn.full_name) FILTER (WHERE pn.full_name IS NOT NULL), '{}') AS names
         FROM parent_links pl
         JOIN persons p ON p.id = pl.child_id
         LEFT JOIN person_names pn ON pn.person_id = p.id
         WHERE pl.parent_id = ANY($1::uuid[])
           AND pl.confidence = 'VERIFIED'
           AND p.is_archived = FALSE
           AND p.is_claimed = FALSE
           AND p.claimed_user_id IS NULL
         GROUP BY p.id`,
        [kind === 'parent_child' ? [parentPerson.id] : commonParents.map((parent) => parent.personId)],
      );

      const childBirthYearAd = Number(childDob.earliest.slice(0, 4));
      const matchedCandidates: Array<{ personId: string; score: number; signals: Record<string, unknown> }> = [];
      for (const candidate of unclaimedChildren.rows) {
        const result = scoreMatch(
          {
            names: [newcomerName],
            birth: { ad: childBirthYearAd },
            branchId: parentPerson.branch_id,
            intent: 'self_registration',
          },
          {
            personId: candidate.person_id,
            names: candidate.names ?? [],
            birth: { ad: candidate.birth_year_ad, bs: candidate.birth_year_bs },
            branchId: candidate.branch_id,
            sex: candidate.gender,
            deceased: candidate.living_status === 'DECEASED',
          },
        );
        if (!result.excluded && result.score >= MATCHING_THRESHOLDS.strongThreshold) {
          matchedCandidates.push({
            personId: candidate.person_id,
            score: result.score,
            signals: { ...result.signals },
          });
        } else if (!result.excluded && result.score >= MATCHING_THRESHOLDS.reportThreshold) {
          reportCandidates.push({
            personId: candidate.person_id,
            score: result.score,
            signals: { ...result.signals },
          });
        }
      }

      if (matchedCandidates.length > 0) {
        matchedCandidates.sort((a, b) => b.score - a.score || a.personId.localeCompare(b.personId));
        const updated = await this.markNeedsReviewInTx(tx, row, 'DUPLICATE_CANDIDATE_FOUND', acceptorId, now, {
          candidateIds: matchedCandidates.map((c) => c.personId),
          candidates: matchedCandidates,
          topScore: matchedCandidates[0].score,
        });
        return {
          row: updated,
          childAccountId: childAccount.id,
          childName: newcomerChildNameFromAccount(updated, childAccount),
        };
      }
      reportCandidates.sort((a, b) => b.score - a.score || a.personId.localeCompare(b.personId));
    }

    // Atomic commit inside SAVEPOINT so any insert failure (or test fault injection) leaves zero partial rows.
    await tx.query('SAVEPOINT link_commit_work');
    try {
      let createdPersonId: string | null = null;
      let createdClaimId: string | null = null;
      let grantedVerifiedRoleId: string | null = null;
      let childPersonIdForEdge: string;

      if (row.child_person_id === null) {
        await allowSeveralFamiliesInTx(tx);
        const generation = parentPerson.generation === null ? null : kind === 'parent_child' ? Math.min(100, parentPerson.generation + 1) : parentPerson.generation;
        const typed = typedProfileFacts(childAccount.unlinked_profile);
        let insertedPerson: { id: string };
        try {
          insertedPerson = (
            await tx.query<{ id: string }>(
              `INSERT INTO persons (
                 branch_id, generation, gender, living_status, birth_date_ad, birth_date_bs, birth_year_bs, birth_source,
                 created_via, profile_visibility, is_minor_protected, is_claimed, claimed_user_id,
                 created_by, updated_by, version, family_id
               ) VALUES ($1, $2, $5, 'LIVING', $3::date, $6, $7, 'self_reported',
                         'self_claim', 'VERIFIED_COMMUNITY', FALSE, TRUE, $4,
                         $4, $4, 1, ${familyOfPersonSql('$8')})
               RETURNING id`,
              [parentPerson.branch_id, generation, childDob.earliest, childAccount.id, typed.gender, typed.birthDateBs, typed.birthYearBs, parentPerson.id],
            )
          ).rows[0];
        } catch (error) {
          rethrowSeveralFamiliesGuardError(error);
        }
        createdPersonId = insertedPerson.id;
        childPersonIdForEdge = createdPersonId;

        const parts = splitFullNameParts(newcomerName);
        const keys = personNameKeyColumns(parts.fullName);
        await tx.query(
          `INSERT INTO person_names (
             person_id, language, first_name, middle_name, last_name, full_name,
             is_primary, name_key, phonetic_key, name_key_version, source
           ) VALUES ($1, $2, $3, $4, $5, $6, TRUE, $7, $8, $9, 'self_reported')`,
          [
            createdPersonId,
            newcomerLang,
            parts.firstName,
            parts.middleName,
            parts.lastName,
            parts.fullName,
            keys.nameKey,
            keys.phoneticKey,
            keys.version,
          ],
        );

        if (process.env.NODE_ENV === 'test' && this.faultAfterPersonInsertForTest) {
          await this.faultAfterPersonInsertForTest(tx, createdPersonId);
        }

        const insertedClaim = (
          await tx.query<{ id: string }>(
            `INSERT INTO profile_claims (
               target_person_id, claimant_user_id, status, via,
               relationship_description, statement_of_truth, reviewed_at
             ) VALUES ($1, $2, 'APPROVED', 'mutual_consent', $4, TRUE, $3)
             RETURNING id`,
            [createdPersonId, childAccount.id, now.toISOString(), kind === 'parent_child' ? 'Mutual-consent parent-child link'
              : kind === 'spouse' ? 'Confirmed by their spouse' : 'Confirmed by their brother or sister'],
          )
        ).rows[0];
        createdClaimId = insertedClaim.id;

        await tx.query('UPDATE user_accounts SET person_id = $1, updated_at = $2 WHERE id = $3', [
          createdPersonId,
          now.toISOString(),
          childAccount.id,
        ]);
        await startMembership(tx, childAccount.id, createdPersonId);

        const existingVerifiedRoleRes = await tx.query<{ id: string }>(
          `SELECT id FROM user_roles
           WHERE user_id = $1 AND role = $2 AND branch_id IS NOT DISTINCT FROM $3
           LIMIT 1`,
          [childAccount.id, Role.VERIFIED_MEMBER, parentPerson.branch_id],
        );
        const assignedRole = await this.users.assignRole(
          childAccount.id,
          Role.VERIFIED_MEMBER,
          parentPerson.branch_id,
          parentAccount.id,
          tx,
        );
        if (existingVerifiedRoleRes.rows.length === 0) {
          grantedVerifiedRoleId = assignedRole?.id ?? null;
        }
      } else {
        childPersonIdForEdge = row.child_person_id;
      }

      await this.linkRepo.acquireGraphMutationLock(tx);

      let committedEdgeId: string | null = null;
      if (kind === 'spouse') {
        await tx.query(
          `INSERT INTO spouse_links (person_id, spouse_id, status, created_by, confidence, provenance, trust, family_id)
           SELECT p, q, 'CURRENT', $3, 'VERIFIED', $4::jsonb, 'mutual_consent', ${familyOfPersonSql('$1')}
             FROM (VALUES ($1::uuid, $2::uuid), ($2::uuid, $1::uuid)) pair(p, q)`,
          [parentPerson.id, childPersonIdForEdge, acceptorId ?? childAccount.id, JSON.stringify({ source: 'LINK_REQUEST', linkRequestId: row.id })],
        );
        await alignGenerations(tx, parentPerson.id, childPersonIdForEdge, 0);
      } else {
        // The parents were read before the tree was locked; a brother or sister is never placed on an older answer.
        if (kind === 'sibling' && (await this.loadExistingVerifiedParents(tx, parentPerson.id)).map((p) => p.personId).sort().join()
          !== commonParents.map((p) => p.personId).sort().join()) throw new Error('COMMON_PARENT_CHANGED');
        for (const parentId of kind === 'sibling' ? commonParents.map((p) => p.personId).sort() : [parentPerson.id]) {
          const edge = (
            await tx.query<{ id: string }>(
              `INSERT INTO parent_links (
                 parent_id, child_id, parent_type, confidence, trust, source_request_id, created_by, family_id
               ) VALUES ($1, $2, $3, 'VERIFIED', 'mutual_consent', $4, $5, ${familyOfPersonSql('$1')})
               RETURNING id`,
              [parentId, childPersonIdForEdge, row.parent_role, row.id, acceptorId ?? childAccount.id],
            )
          ).rows[0];
          committedEdgeId ??= edge.id;
          await alignGenerations(tx, parentId, childPersonIdForEdge, 1);
        }
      }

      await tx.query(
        'UPDATE graph_state SET graph_version = graph_version + 1, updated_at = clock_timestamp() WHERE id = TRUE',
      );

      const committedRes = await tx.query<LinkRequestRow>(
        `UPDATE link_requests
         SET status = 'committed',
             created_person_id = $2,
             committed_edge_id = $3,
             granted_verified_role_id = $4,
             review_candidate_ids = COALESCE($5::uuid[], review_candidate_ids),
             review_candidates = COALESCE($6::jsonb, review_candidates),
             updated_at = $7
         WHERE id = $1
         RETURNING *`,
        [
          row.id,
          createdPersonId,
          committedEdgeId,
          grantedVerifiedRoleId,
          reportCandidates.length > 0 ? reportCandidates.map((c) => c.personId) : null,
          reportCandidates.length > 0 ? JSON.stringify(reportCandidates) : null,
          now.toISOString(),
        ],
      );
      const committedRow = { ...committedRes.rows[0], linked_child_account_id: childAccount.id };

      const deadlineDays =
        typeof this.settings.linkSampleReviewDeadlineDays === 'function'
          ? await this.settings.linkSampleReviewDeadlineDays(tx)
          : 7;
      const gaEnabled =
        typeof this.settings.gaSamplingEnabled === 'function' ? await this.settings.gaSamplingEnabled(tx) : false;
      const autoProposeThreshold = await this.settings.matchingAutoProposeThreshold(tx);

      let childBranchForSampling: string | null = childPerson ? childPerson.branch_id : null;
      if (!childBranchForSampling && childPerson === null) {
        const inviteBranchRes = await tx.query<{ branch_id: string | null }>(
          `SELECT ip.branch_id
           FROM access_invites ai
           JOIN persons ip ON ip.id = ai.issuer_person_id
           WHERE ai.used_by = $1 AND ai.status = 'used'
           ORDER BY ai.used_at DESC NULLS LAST, ai.created_at DESC
           LIMIT 1`,
          [childAccount.id],
        );
        childBranchForSampling = inviteBranchRes.rows[0]?.branch_id ?? null;
      }

      const randomRoll = this.sampleRng ? this.sampleRng() : randomInt(0, 1_000_000) / 1_000_000;
      const sampleDecision = selectLinkSample({
        gaSamplingEnabled: gaEnabled,
        matchScore: row.match_score !== null && row.match_score !== undefined ? Number(row.match_score) : null,
        autoProposeThreshold,
        parentBranchId: parentPerson.branch_id,
        childBranchId: childBranchForSampling,
        parentAccountCreatedAt: parentAccount.created_at,
        childAccountCreatedAt: childAccount.created_at,
        now,
        randomRoll,
      });

      let sampleId: string | null = null;
      if (sampleDecision.sampled) {
        const sampleRow = (
          await tx.query<{ id: string }>(
            `INSERT INTO link_samples (
               link_request_id, branch_id, sample_rate, sample_reason, status, review_deadline_at
             ) VALUES ($1, $2, $3, $4, 'pending', $5::timestamptz + ($6::int * INTERVAL '1 day'))
             RETURNING id`,
            [
              row.id,
              parentPerson.branch_id,
              sampleDecision.sampleRate.toFixed(4),
              sampleDecision.sampleReason ?? 'pilot_100_percent',
              now.toISOString(),
              deadlineDays,
            ],
          )
        ).rows[0];
        sampleId = sampleRow.id;
      }

      const outbox = await this.audit.recordAuditIntent(
        {
          action: 'LINK_REQUEST_COMMITTED',
          entityType: 'LINK_REQUEST',
          entityId: row.id,
          actorId: acceptorId,
          oldValue: { status: row.status },
          newValue: {
            status: 'committed',
            path: row.child_person_id === null ? 'newcomer' : 'linked_pair',
            parentPersonId: parentPerson.id,
            childPersonId: childPersonIdForEdge,
            ...(createdPersonId ? { createdPersonId, createdVia: 'self_claim' } : {}),
            ...(createdClaimId ? { claimId: createdClaimId, via: 'mutual_consent' } : {}),
            ...(committedEdgeId ? { edgeId: committedEdgeId } : {}),
            ...(kind === 'parent_child' ? {} : { kind, commonParentIds: commonParents.map((p) => p.personId) }),
            ...(sampleId ? { sampleId } : { sampled: false }),
            parentType: row.parent_role,
            trust: 'mutual_consent',
          },
        },
        tx,
      );

      await insertNeutralLinkInboxItems(tx, outbox.id, 'LINK_REQUEST_COMMITTED', [parentAccount.id, childAccount.id]);
      if (kind !== 'parent_child' && createdPersonId) {
        const joined = await this.audit.recordAuditIntent({ action: 'RELATIVE_JOINED', entityType: 'LINK_REQUEST', entityId: row.id,
          actorId: acceptorId, newValue: { personId: createdPersonId } }, tx);
        await tellCloseFamily(tx, joined.id, createdPersonId, [parentAccount.id, childAccount.id]);
      }
      await tx.query('RELEASE SAVEPOINT link_commit_work');
      return { row: committedRow, childAccountId: childAccount.id, childName: null };
    } catch (error) {
      await tx.query('ROLLBACK TO SAVEPOINT link_commit_work');
      await tx.query('RELEASE SAVEPOINT link_commit_work');
      if (error instanceof ConflictException
        && (error.getResponse() as { errorCode?: string }).errorCode === 'SEVERAL_FAMILIES_NOT_ENABLED') throw error;
      return failReview('COMMIT_TRANSACTION_FAILED');
    }
  }

  private async recordLinkCompletedAnalytics(childAccountId: string, now: Date): Promise<void> {
    if (!this.analytics) return;
    try {
      const [profileAuditRes, accountRes] = await Promise.all([
        this.db.query<{ created_at: Date }>(
          `SELECT created_at
           FROM audit_outbox
           WHERE entity_type = 'USER_ACCOUNT'
             AND entity_id = $1::text
             AND action = 'PERSONAL_PROFILE_COMPLETED'
           ORDER BY created_at ASC
           LIMIT 1`,
          [childAccountId],
        ),
        this.db.query<{ min_age_attested_at: Date | null; created_at: Date | null }>(
          `SELECT min_age_attested_at, created_at
           FROM user_accounts
           WHERE id = $1::uuid`,
          [childAccountId],
        ),
      ]);
      const anchor =
        profileAuditRes.rows[0]?.created_at ??
        accountRes.rows[0]?.min_age_attested_at ??
        accountRes.rows[0]?.created_at ??
        now;
      this.analytics.record(AnalyticsEventName.LINK_COMPLETED, childAccountId, {
        path: 'find_my_family',
        days_since_profile: daysSince(anchor, now),
      });
    } catch {
      // Analytics is best-effort post-commit and never fails the linking response.
    }
  }

  /** Verifier-only candidate read (AC-GEN-06-3): proposer never sees candidate details or scores. */
  async getReviewCandidates(
    actor: AuthenticatedUser,
    requestIdRaw: string,
  ): Promise<{ requestId: string; status: LinkRequestStatus; reviewReason: string | null; candidates: LinkReviewCandidateDto[] }> {
    const requestId = uuid(requestIdRaw, 'Link request');
    const row = (
      await this.db.query<LinkRequestRow & { parent_branch_id: string | null }>(
        `SELECT lr.*, p.branch_id AS parent_branch_id
         FROM link_requests lr
         JOIN persons p ON p.id = lr.parent_person_id
         WHERE lr.id = $1`,
        [requestId],
      )
    ).rows[0];

    if (!row) {
      throw new NotFoundException({
        statusCode: 404,
        code: 'LINK_REQUEST_NOT_FOUND',
        errorCode: 'LINK_REQUEST_NOT_FOUND',
        message: 'Link request not found',
      });
    }

    if (!this.privacyEngine.isAuthorizedAdmin({ userId: actor.id, roles: actor.roles as Role[], roleAssignments: actor.roleAssignments, branchIds: actor.branchIds }, row.parent_branch_id ?? undefined)) {
      throw new ForbiddenException('Branch verifier or admin authority required for this branch');
    }
    await assertReviewerIndependence(this.db, this.kinship, actor.id, row);

    const stored = Array.isArray(row.review_candidates)
      ? (row.review_candidates as Array<{ personId: string; score: number; signals?: Record<string, unknown> }>)
      : [];
    const candidateIds = stored.map((c) => c.personId).filter(Boolean);
    if (candidateIds.length === 0) {
      return {
        requestId: row.id,
        status: row.status,
        reviewReason: row.review_reason,
        candidates: [],
      };
    }

    const personRows = (
      await this.db.query<{
        id: string;
        birth_year_bs: number | null;
        birth_year_ad: number | null;
        display_name: string | null;
        branch_id: string | null;
      }>(
        `SELECT p.id, p.branch_id, p.birth_year_bs, EXTRACT(YEAR FROM p.birth_date_ad)::int AS birth_year_ad,
                (SELECT full_name FROM person_names pn WHERE pn.person_id = p.id ORDER BY pn.is_primary DESC, pn.created_at ASC LIMIT 1) AS display_name
         FROM persons p
         WHERE p.id = ANY($1::uuid[]) AND p.is_archived = FALSE`,
        [candidateIds],
      )
    ).rows;
    // Only records that are still there and that this reviewer may look at; the rest are as if never listed.
    const byId = new Map<string, (typeof personRows)[number]>();
    for (const p of personRows) {
      if (mayAdminister(actor, p.branch_id) || (await this.db.transaction((tx) => this.canSeePerson(tx, actor.id, p.id)))) byId.set(p.id, p);
    }

    const candidates: LinkReviewCandidateDto[] = stored.filter((entry) => byId.has(entry.personId)).map((entry) => {
      const p = byId.get(entry.personId);
      return {
        personId: entry.personId,
        displayName: p?.display_name ?? 'Unknown',
        ...(p?.birth_year_bs !== null && p?.birth_year_bs !== undefined ? { birthYearBs: p.birth_year_bs } : {}),
        ...(p?.birth_year_ad !== null && p?.birth_year_ad !== undefined ? { birthYearAd: p.birth_year_ad } : {}),
        score: entry.score,
        signals: entry.signals ?? {},
      };
    });

    return {
      requestId: row.id,
      status: row.status,
      reviewReason: row.review_reason,
      candidates,
    };
  }

  async decline(
    actor: AuthenticatedUser,
    requestIdRaw: string,
    idempotencyKey?: string,
    nowOverride?: Date,
  ): Promise<LinkRequestDto> {
    const requestId = uuid(requestIdRaw, 'Link request');
    const now = this.now(nowOverride);
    const route = `POST:/genealogy/link-requests/${requestId}/decline`;
    const payloadHash = hashPayload({ action: 'decline', requestId });

    return this.transaction(async (tx) => {
      const replay = await this.checkIdempotencyReplay<LinkRequestDto>(tx, actor.id, route, idempotencyKey, payloadHash);
      if (replay) return this.hydrateChildName(tx, replay);

      const row = (
        await tx.query<LinkRequestRow>(
          `SELECT lr.*, cp.claimed_user_id AS linked_child_account_id
           FROM link_requests lr
           LEFT JOIN persons cp ON cp.id = lr.child_person_id
           WHERE lr.id = $1
           FOR UPDATE OF lr`,
          [requestId],
        )
      ).rows[0];

      if (!row) {
        throw new NotFoundException({
          statusCode: 404,
          code: 'LINK_REQUEST_NOT_FOUND',
          errorCode: 'LINK_REQUEST_NOT_FOUND',
          message: 'Link request not found',
        });
      }

      this.resolveCallerSide(row, actor.id);

      if (row.status !== 'proposed' && row.status !== 'half_accepted') {
        throw new ConflictException({
          statusCode: 409,
          code: 'INVALID_LINK_REQUEST_STATE',
          errorCode: 'INVALID_LINK_REQUEST_STATE',
          message: `Cannot decline link request in status ${row.status}`,
        });
      }

      if (new Date(row.expires_at).getTime() <= now.getTime()) {
        await this.expireSingleInTx(tx, row, now);
        throw new ConflictException({
          statusCode: 409,
          code: 'LINK_REQUEST_EXPIRED',
          errorCode: 'LINK_REQUEST_EXPIRED',
          message: 'Link request has expired',
        });
      }

      const updated = (
        await tx.query<LinkRequestRow>(
          `UPDATE link_requests
           SET status = 'declined', decided_by = $2, decided_at = $3, updated_at = $3
           WHERE id = $1
           RETURNING *`,
          [row.id, actor.id, now.toISOString()],
        )
      ).rows[0];
      // A refused newcomer loses active family-code name search immediately; a new valid code restores it.
      if (row.child_person_id === null && row.child_account_id) {
        await tx.query(
          `UPDATE family_code_uses SET ended_at = CURRENT_TIMESTAMP
            WHERE account_id = $1 AND ended_at IS NULL`,
          [row.child_account_id],
        );
      }
      const full = { ...updated, linked_child_account_id: row.linked_child_account_id };
      const childName = await this.resolveRowChildName(tx, full);
      const mapped = this.mapDto(full, actor.id, childName);

      const { parentAccountId, childAccountId } = this.resolveParties(full);
      const otherId = actor.id === parentAccountId ? childAccountId : parentAccountId;
      const outbox = await this.audit.recordAuditIntent(
        {
          action: 'LINK_REQUEST_DECLINED',
          entityType: 'LINK_REQUEST',
          entityId: row.id,
          actorId: actor.id,
          oldValue: { status: row.status },
          newValue: { status: 'declined' },
        },
        tx,
      );
      await insertNeutralLinkInboxItems(tx, outbox.id, 'LINK_REQUEST_DECLINED', [otherId]);
      await this.saveIdempotencyReceipt(tx, actor.id, route, idempotencyKey, payloadHash, 200, mapped);
      return mapped;
    });
  }

  async withdraw(
    actor: AuthenticatedUser,
    requestIdRaw: string,
    idempotencyKey?: string,
    nowOverride?: Date,
  ): Promise<LinkRequestDto> {
    const requestId = uuid(requestIdRaw, 'Link request');
    const now = this.now(nowOverride);
    const route = `POST:/genealogy/link-requests/${requestId}/withdraw`;
    const payloadHash = hashPayload({ action: 'withdraw', requestId });

    return this.transaction(async (tx) => {
      const replay = await this.checkIdempotencyReplay<LinkRequestDto>(tx, actor.id, route, idempotencyKey, payloadHash);
      if (replay) return this.hydrateChildName(tx, replay);

      const row = (
        await tx.query<LinkRequestRow>(
          `SELECT lr.*, cp.claimed_user_id AS linked_child_account_id
           FROM link_requests lr
           LEFT JOIN persons cp ON cp.id = lr.child_person_id
           WHERE lr.id = $1
           FOR UPDATE OF lr`,
          [requestId],
        )
      ).rows[0];

      if (!row) {
        throw new NotFoundException({
          statusCode: 404,
          code: 'LINK_REQUEST_NOT_FOUND',
          errorCode: 'LINK_REQUEST_NOT_FOUND',
          message: 'Link request not found',
        });
      }

      this.resolveCallerSide(row, actor.id);

      if (row.proposer_account_id !== actor.id) {
        throw new ForbiddenException({
          statusCode: 403,
          code: 'ONLY_PROPOSER_CAN_WITHDRAW',
          errorCode: 'ONLY_PROPOSER_CAN_WITHDRAW',
          message: 'Only the proposer may withdraw a link request',
        });
      }

      if (row.status !== 'proposed' && row.status !== 'half_accepted' && row.status !== 'needs_review') {
        throw new ConflictException({
          statusCode: 409,
          code: 'INVALID_LINK_REQUEST_STATE',
          errorCode: 'INVALID_LINK_REQUEST_STATE',
          message: `Cannot withdraw link request in status ${row.status}`,
        });
      }

      // A request waiting for a reviewer does not expire.
      if (row.status !== 'needs_review' && new Date(row.expires_at).getTime() <= now.getTime()) {
        await this.expireSingleInTx(tx, row, now);
        throw new ConflictException({
          statusCode: 409,
          code: 'LINK_REQUEST_EXPIRED',
          errorCode: 'LINK_REQUEST_EXPIRED',
          message: 'Link request has expired',
        });
      }

      const updated = (
        await tx.query<LinkRequestRow>(
          `UPDATE link_requests
           SET status = 'withdrawn', decided_by = $2, decided_at = $3, updated_at = $3
           WHERE id = $1
           RETURNING *`,
          [row.id, actor.id, now.toISOString()],
        )
      ).rows[0];
      const full = { ...updated, linked_child_account_id: row.linked_child_account_id };
      const childName = await this.resolveRowChildName(tx, full);
      const mapped = this.mapDto(full, actor.id, childName);

      const { parentAccountId, childAccountId } = this.resolveParties(full);
      const otherId = actor.id === parentAccountId ? childAccountId : parentAccountId;
      const outbox = await this.audit.recordAuditIntent(
        {
          action: 'LINK_REQUEST_WITHDRAWN',
          entityType: 'LINK_REQUEST',
          entityId: row.id,
          actorId: actor.id,
          oldValue: { status: row.status },
          newValue: { status: 'withdrawn' },
        },
        tx,
      );
      await insertNeutralLinkInboxItems(tx, outbox.id, 'LINK_REQUEST_WITHDRAWN', [otherId]);
      await this.saveIdempotencyReceipt(tx, actor.id, route, idempotencyKey, payloadHash, 200, mapped);
      return mapped;
    });
  }
}

@Injectable()
export class LinkExpiryPollerService implements OnModuleInit, OnModuleDestroy {
  private readonly logger = new Logger(LinkExpiryPollerService.name);
  private timer?: NodeJS.Timeout;
  private work?: Promise<number>;
  private stopped = false;

  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditOutboxRepository,
    @Optional() @Inject(LINK_CLOCK) private readonly clock?: () => Date,
  ) {}

  onModuleInit(): void {
    if (process.env.NODE_ENV !== 'test' && runsBackgroundJobs()) {
      this.timer = setInterval(() => {
        if (!this.work && !this.stopped) {
          this.work = this.expireDueRequests()
            .catch(() => {
              this.logger.warn('Link request expiry cycle failed; pending requests remain guarded');
              return 0;
            })
            .finally(() => {
              this.work = undefined;
            });
        }
      }, EXPIRY_POLL_INTERVAL_MS);
      this.timer.unref();
    }
  }

  async onModuleDestroy(): Promise<void> {
    this.stopped = true;
    if (this.timer) {
      clearInterval(this.timer);
      this.timer = undefined;
    }
    await this.work;
  }

  /** Worker-only 14-day expiry poller (AC-GEN-06-7): marks expired requests and writes neutral inbox items to both sides. */
  async expireDueRequests(nowOverride?: Date): Promise<number> {
    const now = nowOverride ?? (this.clock ? this.clock() : new Date());
    let totalExpired = 0;

    for (let batch = 0; batch < 20; batch++) {
      const expiredInBatch = await this.db.transaction(async (tx) => {
        const due = await tx.query<LinkRequestRow>(
          `SELECT lr.*, cp.claimed_user_id AS linked_child_account_id
           FROM link_requests lr
           LEFT JOIN persons cp ON cp.id = lr.child_person_id
           WHERE lr.status IN ('proposed', 'half_accepted')
             AND lr.expires_at <= $1::timestamptz
           ORDER BY lr.expires_at ASC, lr.id ASC
           LIMIT 50
           FOR UPDATE OF lr SKIP LOCKED`,
          [now.toISOString()],
        );
        if (due.rows.length === 0) return 0;

        for (const row of due.rows) {
          await tx.query('UPDATE link_requests SET status = $2, updated_at = $3 WHERE id = $1', [
            row.id,
            'expired',
            now.toISOString(),
          ]);
          const outbox = await this.audit.recordAuditIntent(
            {
              action: 'LINK_REQUEST_EXPIRED',
              entityType: 'LINK_REQUEST',
              entityId: row.id,
              actorId: null,
              actorRole: 'SYSTEM',
              oldValue: { status: row.status },
              newValue: { status: 'expired' },
            },
            tx,
          );
          const childAccountId = row.child_account_id ?? row.linked_child_account_id ?? '';
          await insertNeutralLinkInboxItems(tx, outbox.id, 'LINK_REQUEST_EXPIRED', [
            row.parent_account_id,
            childAccountId,
          ]);
        }

        return due.rows.length;
      });

      totalExpired += expiredInBatch;
      if (expiredInBatch < 50) break;
    }

    return totalExpired;
  }
}

/** Shared list projection: a request is visible only to its own participants. */
export function linkRequestParticipantSql(account: string): string {
  return `(lr.parent_account_id = ${account}
          OR lr.child_account_id = ${account}
          OR cp.claimed_user_id = ${account})`;
}
