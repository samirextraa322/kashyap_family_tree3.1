import { FamilyCirclesService, PrivacyEngineService, viewerOf } from '../genealogy';
import { reviewAnswerSummary, ReviewAnswerSummary } from '../../common/names/review-answer';
import { accountPersonSql } from '../../common/family/request-place';
import { asBranchReviewer, branchHidden, namesHidden, type BranchReviewer } from '../../database/repositories/branch-wall';
import { assertSomebodyCanDecide } from '../../database/repositories/addition-reviewers';
import { inFamilySql, requestFamilySql } from '../../database/repositories/families';
import {
  Injectable,
  Optional,
  Inject,
  forwardRef,
  NotFoundException,
  ForbiddenException,
  ConflictException,
  BadRequestException,
  UnauthorizedException,
} from '@nestjs/common';
import { isUuid, uuid } from '../../common/validation/request-fields';
import type { PoolClient } from 'pg';
import {
  AdditionClosedBecause,
  SubmitChangeRequestDto,
  ChangeRequestDetailDto,
  ReviewChangeRequestDto,
  ResubmitChangeRequestDto,
  ChangeRequestStatus,
  MergePersonsDto,
  Gender,
  Role,
  ErrorCode,
} from '@kashyap/contracts';
import { highestRole } from '../auth';
import { isMainAdmin, mayAdminister, NO_BRANCH_MESSAGE, NO_BRANCH_MESSAGE_NE } from '../../common/authority/may-administer';
import { AuthenticatedUser } from '../auth/decorators/current-user.decorator';
import { DatabaseService } from '../../database/database.service';
import { familyOfBranchOrAccountSql } from '../../database/repositories/families';
import { PersonRepository } from '../../database/repositories/person.repository';
import { GenealogyLinkRepository } from '../../database/repositories/genealogy-link.repository';
import { DuplicateService } from '../genealogy/duplicate.service';
import { BranchRepository } from '../../database/repositories/branch.repository';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { DiffService } from './diff.service';
import {
  validateMemorialPayload,
  assertPersonCanTakeMemorial,
  assertMemorialDatesAgainstPerson,
  applyApprovedMemorial,
  LinkService,
} from '../genealogy';
import { EXISTING_RELATIVE_KEYS, isAddRelativeType, validateProposal } from './proposal-validation';
import { assertSecondParent, secondParentUnavailable } from './second-parent';
import { applyAddition, finalizeApproval } from './apply-addition';
import { applyPersonEdit } from './apply-edit';
import { administersOwnFamily, appliesWithoutSecondAdmin, type Decides } from './sole-admin';
import { FamilyAddService } from './family-add.service';
import { personSnapshot } from './person-snapshot';
import { WaitingAdditionsService } from './waiting-additions.service';
import { closeAdditionsWaitingFor } from '../../database/repositories/waiting-additions';
import { canReviewEvidenceContext } from '../../media/evidence-access.policy';

export interface ChangeRequestRecord {
  id: string;
  target_person_id?: string | null;
  requester_user_id: string;
  request_type?: any;
  type?: any;
  status: ChangeRequestStatus;
  base_version: number;
  version: number;
  proposed_changes: any;
  current_snapshot?: any;
  reason: string;
  correction_notes?: string | null;
  relative_state?: string | null;
  relative_expires_at?: string | null;
  waits_for_id?: string | null;
  closed_because?: AdditionClosedBecause | null;
  family_sending_id?: string | null;
  resubmission_count: number;
  review_notes?: string | null;
  reviewed_by?: string | null;
  reviewed_at?: string | null;
  created_at: string;
  updated_at: string;
}

/** The record whose branch answers: a newcomer's "add me" has no target, but may name a relative. */
export function reviewPersonId(req: ChangeRequestRecord): string | null {
  if (req.request_type !== 'ADD_ME') return req.target_person_id ?? null;
  const asked = (req.proposed_changes ?? {}) as { invitedPersonId?: string; relativePersonId?: string };
  return asked.invitedPersonId ?? asked.relativePersonId ?? null;
}

/** The branch a request about somebody not yet in the tree would write into. */
export function proposedBranchId(req: ChangeRequestRecord): string | null {
  const changes = (req.proposed_changes ?? {}) as { branchId?: unknown; newPerson?: { branchId?: unknown } };
  const branchId = req.request_type === 'NEW_PERSON' ? changes.branchId
    : req.request_type === 'MEMORIAL' ? changes.newPerson?.branchId : null;
  return typeof branchId === 'string' && branchId ? branchId : null;
}

/** Without a named relative no branch can be told, so only the main admin answers. */
function assertMayAnswerNewcomer(req: ChangeRequestRecord, actor: AuthenticatedUser): void {
  if (req.request_type === 'ADD_ME' && !reviewPersonId(req) && !actor.roles.includes(Role.SUPER_ADMIN)) {
    throw new ForbiddenException('Only the main admin can answer this request');
  }
}

@Injectable()
export class ChangeRequestsService {
  constructor(
    private readonly db: DatabaseService,
    private readonly personRepo: PersonRepository,
    private readonly branchRepo: BranchRepository,
    private readonly linkRepo: GenealogyLinkRepository,
    private readonly auditOutboxRepo: AuditOutboxRepository,
    private readonly diffService: DiffService,
    @Inject(forwardRef(() => DuplicateService))
    private readonly duplicateService: DuplicateService,
    @Inject(forwardRef(() => LinkService))
    private readonly linkService: LinkService,
    private readonly familyAdd: FamilyAddService,
    private readonly waiting: WaitingAdditionsService,
    @Optional() private readonly circles?: FamilyCirclesService,
  ) {}

  async submitRequest(
    requesterUserId: string,
    dto: SubmitChangeRequestDto,
  ): Promise<ChangeRequestDetailDto> {
    if (!dto.reason || !dto.reason.trim()) {
      throw new BadRequestException({
        errorCode: ErrorCode.JUSTIFICATION_REQUIRED,
        message: 'A detailed justification reason is mandatory for change requests',
      });
    }

    // Made only by /newcomers/ask, which checks who may ask and what they may name.
    if ((dto.type as string) === 'ADD_ME') throw new BadRequestException('Unsupported request type');

    const clientRequestId =
      dto.clientRequestId !== undefined ? uuid(dto.clientRequestId, 'clientRequestId').toLowerCase() : null;

    if (dto.waitsForRequestId !== undefined) {
      return this.mapToDetailDto(await this.waiting.addOnto(requesterUserId, { ...dto, clientRequestId: clientRequestId ?? undefined }));
    }

    const changes = validateProposal(dto.type, dto.targetPersonId, dto.proposedChanges);

    // LIFE-03: a memorial is a governed proposal; the payload is validated before anything is stored.
    const memorialPayload = (dto.type as string) === 'MEMORIAL'
      ? validateMemorialPayload(dto.proposedChanges, !!dto.targetPersonId)
      : null;

    const replayExisting = async (client: PoolClient): Promise<ChangeRequestDetailDto | null> => {
      if (!clientRequestId) return null;
      const existing = (
        await client.query<ChangeRequestRecord>(
          'SELECT * FROM genealogy_change_requests WHERE requester_user_id = $1 AND client_request_id = $2',
          [requesterUserId, clientRequestId],
        )
      ).rows[0];
      if (!existing) return null;
      return this.mapToDetailDto(existing);
    };

    try {
      return await this.db.transaction(async (client) => {
        // The same request sent twice at once: the second waits, then finds the first.
        if (clientRequestId) await client.query('SELECT pg_advisory_xact_lock(hashtext($1))', [clientRequestId]);
        const replayed = await replayExisting(client);
        if (replayed) return replayed;
        return this.submitInside(client, requesterUserId, dto, changes, { memorialPayload, clientRequestId });
      });
    } catch (error: unknown) {
      if (clientRequestId && (error as { code?: string })?.code === '23505') {
        const replayed = await this.db.transaction(replayExisting);
        if (replayed) return replayed;
      }
      throw error;
    }
  }

  /**
   * One addition or correction, checked and stored in the caller's transaction. A single request and each
   * person of a family sending go through here, so neither has checks the other lacks.
   */
  async submitInside(
    client: PoolClient,
    requesterUserId: string,
    dto: SubmitChangeRequestDto,
    changes: Record<string, unknown>,
    options: {
      memorialPayload?: ReturnType<typeof validateMemorialPayload> | null;
      clientRequestId: string | null;
      familySendingId?: string;
    },
  ): Promise<ChangeRequestDetailDto> {
    const { memorialPayload = null, clientRequestId } = options;
    await this.assertSeesNamedPeople(client, requesterUserId, dto.targetPersonId, changes);
    if (changes.secondParentPersonId != null) await assertSecondParent(client, this.linkRepo, dto.targetPersonId!, changes);
    const founding = isAddRelativeType(dto.type) && !!dto.targetPersonId && await this.familyAdd.foundingAlone(client, requesterUserId);
    const ownEdit = (dto.type as string) === 'EDIT_PERSON' && await administersOwnFamily(client, requesterUserId, dto.targetPersonId!);
    // The same order of locks as an approval, which this then is.
    if (founding || ownEdit) await client.query("SELECT pg_advisory_xact_lock(hashtext('kashyap_lineage_graph'))");
    if (isAddRelativeType(dto.type)) {
      const account = await client.query(`SELECT ${accountPersonSql('local_account')} AS person_id FROM user_accounts local_account WHERE id = $1`, [requesterUserId]);
      if (!account.rows[0]?.person_id) {
        throw new ForbiddenException({
          errorCode: 'REQUESTER_NOT_LINKED',
          message: 'Join the family tree before adding a relative',
        });
      }
      await this.familyAdd.assertUnderLimit(client, requesterUserId);
      await this.familyAdd.assertNotWaiting(client, requesterUserId, dto.type, dto.targetPersonId, changes);
    }
    await this.validateEvidenceAssets(client, requesterUserId, dto.evidenceAssetIds);
    if (memorialPayload) {
      if (dto.targetPersonId) {
        const target = await assertPersonCanTakeMemorial(client, dto.targetPersonId);
        assertMemorialDatesAgainstPerson(memorialPayload, target);
        // One memorial proposal at a time per Person (serialised so two submits cannot both pass).
        await client.query("SELECT pg_advisory_xact_lock(hashtext('memorial-submit:' || $1))", [dto.targetPersonId]);
        const pending = await client.query(
          "SELECT 1 FROM genealogy_change_requests WHERE target_person_id = $1 AND request_type = 'MEMORIAL' AND status = 'PENDING' LIMIT 1",
          [dto.targetPersonId],
        );
        if (pending.rows.length > 0) {
          throw new ConflictException({ errorCode: 'MEMORIAL_ALREADY_PENDING', message: 'A memorial proposal for this person is already awaiting review' });
        }
      } else {
        await this.assertNoLikelyDuplicate(client, memorialPayload, requesterUserId);
      }
    }
    let baseVersion = 0;
    let snapshot: any = null;
    let branchId = memorialPayload?.newPerson?.branchId || dto.branchId || null;

    if (dto.targetPersonId) {
      const personRes = await client.query(`SELECT * FROM persons WHERE id = $1${ownEdit ? ' FOR UPDATE' : ''}`, [dto.targetPersonId]);
      const person = personRes.rows[0];
      if (!person) {
        throw new NotFoundException({
          errorCode: ErrorCode.PERSON_NOT_FOUND,
          message: `Target person record not found: ${dto.targetPersonId}`,
        });
      }
      baseVersion = person.version || 1;
      branchId = person.branch_id || branchId;

      snapshot = await personSnapshot(client, person);
    }

    const insertRes = await client.query<ChangeRequestRecord>(
      `INSERT INTO genealogy_change_requests (
        target_person_id, requester_user_id, request_type, status, base_version, version,
        proposed_changes, current_snapshot, reason, resubmission_count, client_request_id, family_sending_id
      ) VALUES ($1, $2, $3, 'PENDING', $4, 1, $5, $6, $7, 0, $8, $9) RETURNING *`,
      [
        dto.targetPersonId || null,
        requesterUserId,
        dto.type,
        baseVersion,
        JSON.stringify(memorialPayload ?? changes),
        snapshot ? JSON.stringify(snapshot) : null,
        dto.reason,
        clientRequestId,
        options.familySendingId ?? null,
      ],
    );
    const req = insertRes.rows[0];

    if (dto.evidenceAssetIds && dto.evidenceAssetIds.length > 0) {
      for (const assetId of dto.evidenceAssetIds) {
        await client.query(
          `INSERT INTO change_request_evidence_attachments (change_request_id, media_asset_id, document_type, description) VALUES ($1, $2, 'supporting_document', 'Supporting evidence')`,
          [req.id, assetId],
        );
      }
    }

    await client.query(
      `INSERT INTO workflow_state_transitions (entity_type, entity_id, from_state, to_state, actor_user_id, reason_notes)
       VALUES ('CHANGE_REQUEST', $1, 'SUBMITTED', 'PENDING', $2, $3)`,
      [req.id, requesterUserId, dto.reason],
    );

    if (founding) return this.addAtOnce(client, requesterUserId, req, changes, branchId);
    if (ownEdit && await appliesWithoutSecondAdmin(client, req, changes, this.decides)) {
      return this.editAtOnce(client, requesterUserId, req, changes, branchId);
    }

    await this.auditOutboxRepo.recordAuditIntent(
      {
        action: 'CHANGE_REQUEST_SUBMITTED',
        entityType: 'CHANGE_REQUEST',
        entityId: req.id,
        actorId: requesterUserId,
        actorRole: 'MEMBER',
        oldValue: null,
        newValue: {
          requestId: req.id,
          targetPersonId: req.target_person_id,
          type: req.request_type || req.type,
          baseVersion,
        },
      },
      client,
    );

    const detail = await this.mapToDetailDto(req, branchId);
    if (!isAddRelativeType(dto.type)) {
      await assertSomebodyCanDecide(client, 'change', req.id);
      return detail;
    }
    const route = await this.familyAdd.route(client, {
      id: req.id,
      type: dto.type,
      requesterUserId,
      targetPersonId: dto.targetPersonId ?? null,
      changes,
    });
    return {
      ...detail,
      confirmation: route.confirmation,
      ...(route.reason ? { confirmationReason: route.reason } : {}),
      ...(route.similarPersonExists ? { similarPersonExists: true } : {}),
    };
  }

  /** A founder's own addition: stored as a request and carried out in the same step, so the history is complete. */
  private async addAtOnce(
    client: PoolClient, userId: string, req: ChangeRequestRecord, changes: Record<string, unknown>, branchId: string | null,
  ): Promise<ChangeRequestDetailDto> {
    const target = (await client.query('SELECT * FROM persons WHERE id = $1 FOR UPDATE', [req.target_person_id])).rows[0];
    const type = req.request_type as string;
    if (!(await this.familyAdd.allowedInTree(client, {
      id: req.id, type, requesterUserId: userId, targetPersonId: target.id, changes,
    }))) {
      throw new ConflictException({
        errorCode: 'ADDITION_DOES_NOT_FIT',
        message: 'This does not fit what is already in the tree. Please check the details.',
        messageNepali: 'यो वृक्षमा भएको विवरणसँग मिलेन। कृपया विवरण जाँच्नुहोस्।',
      });
    }
    await applyAddition(client, this.linkRepo, {
      requestType: type, changes, targetPerson: target, changeRequestId: req.id,
      actor: { id: userId, roles: [Role.BRANCH_ADMIN], roleAssignments: [{ role: Role.BRANCH_ADMIN, branchId: target.branch_id }] },
      notes: 'Added by the founder of the family',
      origin: { createdVia: 'proposal', birthSource: 'self_reported', trust: 'verifier', minorProtected: false },
    });
    const updated = await finalizeApproval(client, this.auditOutboxRepo, {
      gcr: req, requestType: type, reviewerId: userId, actorId: userId, actorRole: 'MEMBER',
      reviewNotes: null, transitionNote: 'Added by the founder of the family', action: 'FOUNDING_ADDITION_APPLIED',
    });
    return this.mapToDetailDto(updated, branchId);
  }

  /**
   * A family admin's own correction when nobody else could check it: stored as a request and carried out in the
   * same step, as an approval would, and written down as applied without a second admin.
   */
  private async editAtOnce(
    client: PoolClient, userId: string, req: ChangeRequestRecord, changes: Record<string, unknown>, branchId: string | null,
  ): Promise<ChangeRequestDetailDto> {
    await applyPersonEdit(client, this.auditOutboxRepo, {
      personId: req.target_person_id!, changes, changeRequestId: req.id, actorId: userId, actorRole: 'MEMBER',
    });
    const updated = await finalizeApproval(client, this.auditOutboxRepo, {
      gcr: req, requestType: 'EDIT_PERSON', reviewerId: userId, actorId: userId, actorRole: 'MEMBER',
      reviewNotes: null, transitionNote: 'Applied without a second admin: nobody else could check it',
      action: 'CHANGE_REQUEST_APPLIED_WITHOUT_SECOND_ADMIN',
    });
    return this.mapToDetailDto(updated, branchId);
  }

  /** LIFE-03: search first. A likely duplicate in the tree blocks a new-person memorial unless the submitter confirms. */
  /** A hidden person is answered exactly like a person who does not exist. */
  private async assertSeesNamedPeople(
    client: PoolClient,
    requesterUserId: string,
    targetPersonId: string | null | undefined,
    changes: Record<string, unknown>,
  ) {
    if (targetPersonId && !(await this.linkService.canSeePerson(client, requesterUserId, targetPersonId))) {
      throw new NotFoundException({
        errorCode: ErrorCode.PERSON_NOT_FOUND,
        message: `Target person record not found: ${targetPersonId}`,
      });
    }
    // The same for the relative a request names: nobody can link, or feel out, a person they may not see.
    for (const key of [...EXISTING_RELATIVE_KEYS, 'secondaryPersonId', 'mergedPersonId', 'secondParentPersonId']) {
      const named = changes[key];
      if (typeof named === 'string' && named && !(await this.linkService.canSeePerson(client, requesterUserId, named))) {
        throw new NotFoundException({ errorCode: ErrorCode.PERSON_NOT_FOUND, message: 'That person was not found' });
      }
    }
  }

  private async assertNoLikelyDuplicate(client: PoolClient, payload: ReturnType<typeof validateMemorialPayload>, askedBy: string): Promise<void> {
    const np = payload.newPerson!;
    const candidates = await this.duplicateService.evaluateProposedPerson(
      {
        names: [
          ...(np.primaryNameNepali ? [{ language: 'ne' as const, fullName: np.primaryNameNepali, isPrimary: true }] : []),
          ...(np.primaryNameEnglish ? [{ language: 'en' as const, fullName: np.primaryNameEnglish, isPrimary: !np.primaryNameNepali }] : []),
        ],
        gender: np.gender || Gender.UNKNOWN,
        branchId: np.branchId,
      } as Parameters<DuplicateService['evaluateProposedPerson']>[0],
      undefined,
      client,
      { scope: 'system', crossBranch: true, askedBy },
    );
    // Same bar as admin person creation: a strong match blocks a new Person until the submitter confirms.
    if (candidates.some((c) => c.score >= 0.7) && !payload.confirmNotDuplicate) {
      throw new ConflictException({
        errorCode: ErrorCode.DUPLICATE_CANDIDATE_DETECTED,
        message: 'A matching person already exists in the tree. Search first and choose them, or confirm this is a different person.',
      });
    }
  }

  private async createMemorialPerson(client: PoolClient, payload: ReturnType<typeof validateMemorialPayload>, requesterId: string, askedBy: string): Promise<string> {
    await this.assertNoLikelyDuplicate(client, payload, askedBy);
    const np = payload.newPerson!;
    const created = await client.query(
      `INSERT INTO persons (gender, living_status, branch_id, generation, version, family_id)
       VALUES ($1, 'DECEASED', $2, $3, 1, ${familyOfBranchOrAccountSql('$2', '$4')}) RETURNING id`,
      [np.gender || Gender.UNKNOWN, np.branchId, np.generation || 1, requesterId],
    );
    const personId: string = created.rows[0].id;
    for (const [language, fullName] of [['ne', np.primaryNameNepali], ['en', np.primaryNameEnglish]] as const) {
      if (!fullName) continue;
      const parts = fullName.trim().split(/\s+/);
      await client.query(
        `INSERT INTO person_names (person_id, language, first_name, last_name, full_name, is_primary)
         VALUES ($1, $2, $3, $4, $5, TRUE)`,
        [personId, language, parts[0], parts.length > 1 ? parts.slice(1).join(' ') : '', fullName],
      );
    }
    return personId;
  }

  private assertActiveRequest(status: ChangeRequestStatus): void {
    const active = [
      ChangeRequestStatus.SUBMITTED, ChangeRequestStatus.PENDING,
      ChangeRequestStatus.CORRECTION_REQUESTED, ChangeRequestStatus.RESUBMITTED,
      ChangeRequestStatus.ESCALATED, ChangeRequestStatus.CONFLICT_DETECTED,
    ];
    if (!active.includes(status)) {
      throw new BadRequestException({
        errorCode: ErrorCode.CANNOT_MODIFY_PROCESSED_REQUEST,
        message: 'Cannot modify a terminal change request',
      });
    }
  }

  async requestCorrection(
    id: string,
    actor: AuthenticatedUser,
    notes: string,
  ): Promise<ChangeRequestDetailDto> {
    if (!notes || !notes.trim()) {
      throw new BadRequestException('Correction notes are required');
    }

    return this.db.transaction(async (client) => {
      const gcrRes = await client.query<ChangeRequestRecord>('SELECT * FROM genealogy_change_requests WHERE id = $1 FOR UPDATE', [id]);
      const gcr = gcrRes.rows[0];
      if (!gcr) {
        throw new NotFoundException('Change request not found');
      }

      if (gcr.requester_user_id === actor.id) {
        throw new ForbiddenException('Reviewers cannot request corrections on their own proposals');
      }

      assertMayAnswerNewcomer(gcr, actor);
      const as = await this.authorised(client, actor, gcr);
      await this.validateFamilyRecusal(client, as, gcr);
      this.assertActiveRequest(gcr.status);
      if (gcr.request_type === 'ADD_ME') throw new BadRequestException('Answer by adding or refusing');

      const updatedRes = await client.query<ChangeRequestRecord>(
        `UPDATE genealogy_change_requests 
         SET status = 'CORRECTION_REQUESTED', correction_notes = $1, version = version + 1, updated_at = NOW()
         WHERE id = $2 RETURNING *`,
        [notes, id],
      );
      const updated = updatedRes.rows[0];

      await client.query(
        `INSERT INTO workflow_state_transitions (entity_type, entity_id, from_state, to_state, actor_user_id, reason_notes)
         VALUES ('CHANGE_REQUEST', $1, $2, 'CORRECTION_REQUESTED', $3, $4)`,
        [id, gcr.status, actor.id, notes],
      );

      await this.auditOutboxRepo.recordAuditIntent(
        {
          action: 'CHANGE_REQUEST_CORRECTION_REQUESTED',
          entityType: 'CHANGE_REQUEST',
          entityId: id,
          actorId: actor.id,
          actorRole: highestRole(actor.roles, Role.BRANCH_ADMIN),
          oldValue: { status: gcr.status },
          newValue: { status: 'CORRECTION_REQUESTED', notes },
        },
        client,
      );

      return this.mapToDetailDto(updated, undefined, true);
    });
  }

  async resubmit(
    id: string,
    requesterUserId: string,
    dto: ResubmitChangeRequestDto,
  ): Promise<ChangeRequestDetailDto> {
    return this.db.transaction(async (client) => {
      await client.query("SELECT pg_advisory_xact_lock(hashtext('kashyap_lineage_graph'))");
      const gcrRes = await client.query<ChangeRequestRecord>('SELECT * FROM genealogy_change_requests WHERE id = $1 FOR UPDATE', [id]);
      const gcr = gcrRes.rows[0];
      if (!gcr) {
        throw new NotFoundException('Change request not found');
      }

      if (gcr.requester_user_id !== requesterUserId) {
        throw new ForbiddenException('Only the requester can resubmit this change request');
      }

      if (![ChangeRequestStatus.CORRECTION_REQUESTED, ChangeRequestStatus.CONFLICT_DETECTED].includes(gcr.status)) {
        throw new BadRequestException('Only correction-requested or conflicted proposals can be resubmitted');
      }
      if (!dto || !dto.proposedChanges || typeof dto.proposedChanges !== 'object' || Array.isArray(dto.proposedChanges) ||
          (dto.reason !== undefined && (typeof dto.reason !== 'string' || !dto.reason.trim()))) {
        throw new BadRequestException('A proposed changes object and valid optional reason are required');
      }
      validateProposal(gcr.request_type || gcr.type, gcr.target_person_id, dto.proposedChanges);
      // A corrected proposal may name somebody new, so who may be named is checked again.
      await this.assertSeesNamedPeople(client, requesterUserId, gcr.target_person_id, dto.proposedChanges);

      let refreshedBaseVersion = gcr.base_version;
      if (dto.proposedChanges.secondParentPersonId != null) await assertSecondParent(client, this.linkRepo, gcr.target_person_id!, dto.proposedChanges);
      let snapshot = gcr.current_snapshot;
      if (gcr.target_person_id) {
        const pRes = await client.query('SELECT * FROM persons WHERE id = $1', [gcr.target_person_id]);
        const person = pRes.rows[0];
        if (person) {
          refreshedBaseVersion = person.version;
          const namesRes = await client.query('SELECT * FROM person_names WHERE person_id = $1', [person.id]);
          snapshot = {
            ...snapshot,
            version: person.version,
            primaryNameNepali: namesRes.rows.find((n: any) => n.language === 'ne')?.full_name,
            primaryNameEnglish: namesRes.rows.find((n: any) => n.language === 'en')?.full_name,
          };
        }
      }

      const updatedRes = await client.query<ChangeRequestRecord>(
        `UPDATE genealogy_change_requests 
         SET status = 'PENDING',
             proposed_changes = $1,
             current_snapshot = $2,
             base_version = $3,
             resubmission_count = resubmission_count + 1,
             relative_state = CASE WHEN relative_state IS NULL THEN NULL ELSE 'ADMIN' END,
             version = version + 1,
             reason = COALESCE($4, reason),
             reviewed_by = NULL,
             reviewed_at = NULL,
             review_notes = NULL,
             correction_notes = NULL,
             updated_at = NOW()
         WHERE id = $5 RETURNING *`,
        [
          JSON.stringify(dto.proposedChanges || {}),
          JSON.stringify(snapshot),
          refreshedBaseVersion,
          dto.reason || null,
          id,
        ],
      );
      const updated = updatedRes.rows[0];

      await client.query(
        `INSERT INTO workflow_state_transitions (entity_type, entity_id, from_state, to_state, actor_user_id, reason_notes)
         VALUES ('CHANGE_REQUEST', $1, $2, 'PENDING', $3, $4)`,
        [id, gcr.status, requesterUserId, 'Requester amended and resubmitted change request proposal'],
      );
      await assertSomebodyCanDecide(client, 'change', id);

      await this.auditOutboxRepo.recordAuditIntent(
        {
          action: 'CHANGE_REQUEST_RESUBMITTED',
          entityType: 'CHANGE_REQUEST',
          entityId: id,
          actorId: requesterUserId,
          actorRole: 'MEMBER',
          oldValue: { status: gcr.status, baseVersion: gcr.base_version },
          newValue: { status: 'PENDING', baseVersion: refreshedBaseVersion },
        },
        client,
      );

      return this.mapToDetailDto(updated);
    });
  }

  /** The person who asked takes back a request nobody has decided yet. Repeating it changes nothing. */
  async withdraw(id: string, requesterUserId: string): Promise<ChangeRequestDetailDto> {
    const missing = () => new NotFoundException('Change request not found');
    if (!isUuid(id)) throw missing();
    return this.db.transaction(async (client) => {
      const gcr = (await client.query<ChangeRequestRecord>(
        'SELECT * FROM genealogy_change_requests WHERE id = $1 FOR UPDATE', [id],
      )).rows[0];
      // Someone else's request is answered like one that does not exist.
      if (!gcr || gcr.requester_user_id !== requesterUserId) throw missing();
      if (gcr.status === ChangeRequestStatus.WITHDRAWN) return this.mapToDetailDto(gcr);
      if (gcr.status !== ChangeRequestStatus.ON_HOLD) this.assertActiveRequest(gcr.status);

      const updated = (await client.query<ChangeRequestRecord>(
        `UPDATE genealogy_change_requests SET status = 'WITHDRAWN', version = version + 1, updated_at = NOW()
         WHERE id = $1 RETURNING *`,
        [id],
      )).rows[0];
      await client.query(
        `INSERT INTO workflow_state_transitions (entity_type, entity_id, from_state, to_state, actor_user_id, reason_notes)
         VALUES ('CHANGE_REQUEST', $1, $2, 'WITHDRAWN', $3, 'Withdrawn by the requester')`,
        [id, gcr.status, requesterUserId],
      );
      await this.auditOutboxRepo.recordAuditIntent(
        {
          action: 'CHANGE_REQUEST_WITHDRAWN',
          entityType: 'CHANGE_REQUEST',
          entityId: id,
          actorId: requesterUserId,
          actorRole: 'MEMBER',
          oldValue: { status: gcr.status },
          newValue: { status: 'WITHDRAWN' },
        },
        client,
      );
      if (isAddRelativeType(gcr.request_type)) {
        await closeAdditionsWaitingFor(client, this.auditOutboxRepo, [id], 'FIRST_TAKEN_BACK', requesterUserId);
      }
      return this.mapToDetailDto(updated);
    });
  }

  async escalate(
    id: string,
    actor: AuthenticatedUser,
    notes: string,
  ): Promise<ChangeRequestDetailDto> {
    return this.db.transaction(async (client) => {
      const gcrRes = await client.query<ChangeRequestRecord>('SELECT * FROM genealogy_change_requests WHERE id = $1 FOR UPDATE', [id]);
      const gcr = gcrRes.rows[0];
      if (!gcr) {
        throw new NotFoundException('Change request not found');
      }

      assertMayAnswerNewcomer(gcr, actor);
      const as = await this.authorised(client, actor, gcr);
      await this.validateFamilyRecusal(client, as, gcr);
      this.assertActiveRequest(gcr.status);

      const updatedRes = await client.query<ChangeRequestRecord>(
        `UPDATE genealogy_change_requests 
         SET status = 'ESCALATED', review_notes = $1, version = version + 1, updated_at = NOW()
         WHERE id = $2 RETURNING *`,
        [notes, id],
      );
      const updated = updatedRes.rows[0];
      // Inside a private branch the main admin sees nothing: passing it on would leave it with nobody.
      await assertSomebodyCanDecide(client, 'change', id);

      await client.query(
        `INSERT INTO workflow_state_transitions (entity_type, entity_id, from_state, to_state, actor_user_id, reason_notes)
         VALUES ('CHANGE_REQUEST', $1, $2, 'ESCALATED', $3, $4)`,
        [id, gcr.status, actor.id, notes],
      );

      await this.auditOutboxRepo.recordAuditIntent(
        {
          action: 'CHANGE_REQUEST_ESCALATED',
          entityType: 'CHANGE_REQUEST',
          entityId: id,
          actorId: actor.id,
          actorRole: highestRole(actor.roles, Role.BRANCH_ADMIN),
          oldValue: { status: gcr.status },
          newValue: { status: 'ESCALATED', notes },
        },
        client,
      );

      return this.mapToDetailDto(updated, undefined, updated.requester_user_id !== actor.id);
    });
  }

  async reviewRequest(
    id: string,
    reviewer: AuthenticatedUser,
    dto: ReviewChangeRequestDto,
  ): Promise<ChangeRequestDetailDto> {
    const outcome = await this.db.transaction((client) => this.reviewInside(client, id, reviewer, dto));

    if (outcome.status === 'CONFLICT_DETECTED') {
      throw new ConflictException({
        errorCode: ErrorCode.STALE_UPDATE_DETECTED,
        message: 'Stale update detected: target person was modified after this request was created.',
        baseVersion: outcome.baseVersion,
        currentVersion: outcome.currentVersion,
        refreshedDiff: outcome.refreshedDiff,
      });
    }

    return this.mapToDetailDto(outcome.gcr!, undefined, true);
  }

  /** One decision with all its checks, in the caller's transaction. "Approve all" runs it for each request. */
  async reviewInside(client: PoolClient, id: string, reviewer: AuthenticatedUser, dto: ReviewChangeRequestDto) {
      // 1. Lineage graph advisory lock
      await client.query("SELECT pg_advisory_xact_lock(hashtext('kashyap_lineage_graph'))");

      // 2. Lock change request
      const gcrRes = await client.query<ChangeRequestRecord>('SELECT * FROM genealogy_change_requests WHERE id = $1 FOR UPDATE', [id]);
      const gcr = gcrRes.rows[0];
      if (!gcr) {
        throw new NotFoundException('Change request not found');
      }

      // Self-review restriction
      if (gcr.requester_user_id === reviewer.id) {
        throw new ForbiddenException({
          errorCode: ErrorCode.SELF_ELEVATION_PROHIBITED,
          message: 'Reviewers cannot review or approve their own change proposals',
        });
      }

      assertMayAnswerNewcomer(gcr, reviewer);
      reviewer = await this.authorised(client, reviewer, gcr);
      await this.validateFamilyRecusal(client, reviewer, gcr);

      // Genuine Idempotency check: authorized idempotent retry
      if (gcr.status === ChangeRequestStatus.APPROVED && dto.status === ChangeRequestStatus.APPROVED) {
        return { status: 'ALREADY_APPROVED', gcr };
      }

      // Dependency guard: a missing relative hanging on an earlier addition cannot be approved until the earlier one is approved.
      if (gcr.waits_for_id && gcr.status === ChangeRequestStatus.ON_HOLD) {
        const parentReq = (await client.query<{ status: string }>(
          'SELECT status FROM genealogy_change_requests WHERE id = $1',
          [gcr.waits_for_id],
        )).rows[0];
        if (!parentReq || parentReq.status !== ChangeRequestStatus.APPROVED) {
          throw new ConflictException({
            errorCode: 'WAITS_FOR_EARLIER_RELATIVE',
            message: 'Approve the earlier relative first before approving this one.',
            messageNepali: 'यो अनुमोदन गर्नुअघि अघिल्लो आफन्तलाई अनुमोदन गर्नुहोस्।',
          });
        }
      }

      // Check reviewable states: PENDING, RESUBMITTED, ESCALATED
      const reviewableStates = [
        ChangeRequestStatus.PENDING,
        ChangeRequestStatus.RESUBMITTED,
        ChangeRequestStatus.ESCALATED,
      ];
      if (!reviewableStates.includes(gcr.status)) {
        throw new BadRequestException({
          errorCode: ErrorCode.CANNOT_MODIFY_PROCESSED_REQUEST,
          message: `Cannot review change request in state ${gcr.status}. Only PENDING, RESUBMITTED, or ESCALATED requests can be reviewed.`,
        });
      }

      if (gcr.status === ChangeRequestStatus.ESCALATED) {
        if (!reviewer.roles.includes(Role.SUPER_ADMIN) && !(reviewer as BranchReviewer).forBranch) {
          throw new ForbiddenException({
            errorCode: ErrorCode.FORBIDDEN,
            message: 'Escalated change requests strictly require designated Super Admin adjudication',
          });
        }
      }

      if (dto.status === ChangeRequestStatus.REJECTED) {
        const updatedRes = await client.query<ChangeRequestRecord>(
          `UPDATE genealogy_change_requests 
           SET status = 'REJECTED', review_notes = $1, reviewed_by = $2, reviewed_at = NOW(), version = version + 1, updated_at = NOW()
           WHERE id = $3 RETURNING *`,
          [dto.reviewNotes || null, reviewer.id, id],
        );
        const updated = updatedRes.rows[0];

        await client.query(
          `INSERT INTO workflow_state_transitions (entity_type, entity_id, from_state, to_state, actor_user_id, reason_notes)
           VALUES ('CHANGE_REQUEST', $1, $2, 'REJECTED', $3, $4)`,
          [id, gcr.status, reviewer.id, dto.reviewNotes || 'Rejected by reviewer'],
        );

        await this.auditOutboxRepo.recordAuditIntent(
          {
            action: 'CHANGE_REQUEST_REJECTED',
            entityType: 'CHANGE_REQUEST',
            entityId: id,
            actorId: reviewer.id,
            actorRole: highestRole(reviewer.roles, Role.BRANCH_ADMIN),
            oldValue: { status: gcr.status },
            newValue: { status: 'REJECTED', reviewNotes: dto.reviewNotes },
          },
          client,
        );
        if (isAddRelativeType(gcr.request_type)) {
          await closeAdditionsWaitingFor(client, this.auditOutboxRepo, [id], 'FIRST_REFUSED', reviewer.id);
        }

        return { status: 'REJECTED', gcr: updated };
      }

      if (dto.status !== ChangeRequestStatus.APPROVED) {
        throw new BadRequestException(`Invalid review decision status: ${dto.status}`);
      }

      // APPROVAL FLOW with Concurrency Conflict & Graph Mutations
      const requestType = gcr.request_type || gcr.type;
      const changes = gcr.proposed_changes || {};
      // Approving here would add nobody: the admin says where the newcomer belongs, at /newcomers/:id/add.
      if (requestType === 'ADD_ME') throw new BadRequestException('Choose where to add this person first');

      let addedId: string | null = null;
      let targetPerson: any = null;
      if (gcr.target_person_id) {
        const personRes = await client.query('SELECT * FROM persons WHERE id = $1 FOR UPDATE', [gcr.target_person_id]);
        targetPerson = personRes.rows[0];
        if (!targetPerson) {
          throw new NotFoundException(`Target person ${gcr.target_person_id} not found`);
        }

        // Stale base version check
        if (targetPerson.version !== gcr.base_version) {
          await client.query(
            `UPDATE genealogy_change_requests SET status = 'CONFLICT_DETECTED', version = version + 1, updated_at = NOW() WHERE id = $1`,
            [id],
          );

          await client.query(
            `INSERT INTO workflow_state_transitions (entity_type, entity_id, from_state, to_state, actor_user_id, reason_notes)
             VALUES ('CHANGE_REQUEST', $1, $2, 'CONFLICT_DETECTED', $3, $4)`,
            [id, gcr.status, reviewer.id, 'Stale base version conflict detected during approval'],
          );

          await this.auditOutboxRepo.recordAuditIntent(
            {
              action: 'CHANGE_REQUEST_CONFLICT_DETECTED',
              entityType: 'CHANGE_REQUEST',
              entityId: id,
              actorId: reviewer.id,
              actorRole: highestRole(reviewer.roles, Role.BRANCH_ADMIN),
              oldValue: { base_version: gcr.base_version, status: gcr.status },
              newValue: { status: 'CONFLICT_DETECTED', current_version: targetPerson.version },
            },
            client,
          );

          const refreshedDiff = this.diffService.computeVisualDiff(targetPerson, gcr.proposed_changes);

          return {
            status: 'CONFLICT_DETECTED',
            baseVersion: gcr.base_version,
            currentVersion: targetPerson.version,
            refreshedDiff,
          };
        }
      }

      // Explicit handlers for each supported request type
      if (requestType === 'NEW_PERSON') {
        const evalDto = {
          names: [
            { language: 'ne' as const, fullName: changes.primaryNameNepali || 'अज्ञात', isPrimary: true },
            { language: 'en' as const, fullName: changes.primaryNameEnglish || 'Unknown', isPrimary: false },
          ],
          gender: changes.gender || Gender.UNKNOWN,
          branchId: changes.branchId || null,
          birthYearBs: changes.birthYearBs,
        };
        const dupCandidates = await this.duplicateService.evaluateProposedPerson(evalDto as any, undefined, client, { askedBy: reviewer.id });
        if (dupCandidates.length > 0 && dupCandidates.some((c) => c.score >= 0.95) && !changes.forceCreate) {
          throw new ConflictException({
            errorCode: ErrorCode.DUPLICATE_CANDIDATE_DETECTED,
            message: 'Potential duplicate candidate detected in tree graph during person creation',
          });
        }
        const newPersonRes = await client.query(
          `INSERT INTO persons (gender, living_status, branch_id, generation, version, family_id)
           VALUES ($1, $2, $3, $4, 1, ${familyOfBranchOrAccountSql('$3', '$5')}) RETURNING *`,
          [
            changes.gender || Gender.UNKNOWN,
            changes.livingStatus || 'LIVING',
            changes.branchId || null,
            changes.generation || 1,
            gcr.requester_user_id,
          ],
        );
        const newPerson = newPersonRes.rows[0];

        if (changes.primaryNameNepali) {
          const parts = changes.primaryNameNepali.trim().split(/\s+/);
          const firstName = parts[0] || 'अज्ञात';
          const lastName = parts.slice(1).join(' ');
          await client.query(
            `INSERT INTO person_names (person_id, language, first_name, last_name, full_name, is_primary)
             VALUES ($1, 'ne', $2, $3, $4, TRUE)`,
            [newPerson.id, firstName, lastName, changes.primaryNameNepali],
          );
        }
        if (changes.primaryNameEnglish) {
          const parts = changes.primaryNameEnglish.trim().split(/\s+/);
          const firstName = parts[0] || 'Unknown';
          const lastName = parts.slice(1).join(' ');
          await client.query(
            `INSERT INTO person_names (person_id, language, first_name, last_name, full_name, is_primary)
             VALUES ($1, 'en', $2, $3, $4, TRUE)`,
            [newPerson.id, firstName, lastName, changes.primaryNameEnglish],
          );
        }
      } else if (requestType === 'EDIT_PERSON') {
        await applyPersonEdit(client, this.auditOutboxRepo, {
          personId: targetPerson.id, changes, changeRequestId: id,
          actorId: reviewer.id, actorRole: highestRole(reviewer.roles, Role.BRANCH_ADMIN),
        });
      } else if (requestType === 'MEMORIAL') {
        const payload = validateMemorialPayload(changes, !!gcr.target_person_id);
        let memorialPersonId: string = gcr.target_person_id as string;
        if (!memorialPersonId) {
          const destBranch = payload.newPerson!.branchId;
          const authorised = mayAdminister(reviewer, destBranch);
          if (!authorised) {
            throw new ForbiddenException({
              errorCode: ErrorCode.BRANCH_MISMATCH,
              message: `Branch mismatch: You do not possess administrative authority for branch ${destBranch}`,
            });
          }
          memorialPersonId = await this.createMemorialPerson(client, payload, gcr.requester_user_id, reviewer.id);
        }
        const memorialPerson = await assertPersonCanTakeMemorial(client, memorialPersonId);
        assertMemorialDatesAgainstPerson(payload, memorialPerson);
        await applyApprovedMemorial(client, { personId: memorialPersonId, changeRequestId: id, payload });
        await this.auditOutboxRepo.recordAuditIntent(
          {
            action: 'MEMORIAL_CREATED',
            entityType: 'PERSON_MEMORIAL',
            entityId: memorialPersonId,
            actorId: reviewer.id,
            actorRole: highestRole(reviewer.roles, Role.BRANCH_ADMIN),
            oldValue: null,
            newValue: { personId: memorialPersonId, changeRequestId: id, hasTithi: !!payload.deathTithi, tithiVerified: false },
          },
          client,
        );
      } else if (requestType === 'RECORD_DEATH') {
        await client.query(
          `UPDATE persons 
           SET living_status = 'DECEASED',
               death_date_bs = COALESCE($1, death_date_bs),
               death_year_bs = COALESCE($2, death_year_bs),
               version = version + 1,
               updated_at = NOW()
           WHERE id = $3`,
          [changes.deathDateBs || null, changes.deathYearBs || null, targetPerson.id],
        );
      } else if (isAddRelativeType(requestType)) {
        if (changes.secondParentPersonId && !(await this.linkService.canSeePerson(client, gcr.requester_user_id, changes.secondParentPersonId))) {
          throw secondParentUnavailable();
        }
        addedId = await applyAddition(client, this.linkRepo, {
          requestType, changes, targetPerson, changeRequestId: id, actor: reviewer, notes: dto.reviewNotes,
        });
      } else if (requestType === 'REMOVE_PARENT_LINK') {
        const parentId = changes.parentPersonId || changes.parentId;
        if (parentId) {
          await this.assertMayUnlink(client, reviewer, targetPerson, parentId);
          await client.query('DELETE FROM parent_links WHERE parent_id = $1 AND child_id = $2', [parentId, targetPerson.id]);
          await client.query('UPDATE persons SET version = version + 1, updated_at = NOW() WHERE id = $1', [targetPerson.id]);
        }
      } else if (requestType === 'REMOVE_SPOUSE_LINK') {
        const spouseId = changes.spousePersonId || changes.spouseId;
        if (spouseId) {
          await this.assertMayUnlink(client, reviewer, targetPerson, spouseId, true);
          await client.query(
            'DELETE FROM spouse_links WHERE (person_id = $1 AND spouse_id = $2) OR (person_id = $2 AND spouse_id = $1)',
            [targetPerson.id, spouseId],
          );
          await client.query('UPDATE persons SET version = version + 1, updated_at = NOW() WHERE id = $1', [targetPerson.id]);
        }
      } else if (requestType === 'BRANCH_TRANSFER') {
        const destBranchId = changes.destinationBranchId || changes.branchId;
        if (!destBranchId) {
          throw new BadRequestException('Destination branch ID is required for branch transfer');
        }

        // Verify destination branch exists
        const bRes = await client.query('SELECT id FROM branches WHERE id = $1', [destBranchId]);
        if (bRes.rows.length === 0) {
          throw new NotFoundException(`Destination branch ${destBranchId} does not exist`);
        }

        // Require dual authorization: source AND destination branch authority (or Super Admin)
        if (!mayAdminister(reviewer, targetPerson.branch_id, [Role.BRANCH_ADMIN]) ||
            !mayAdminister(reviewer, destBranchId, [Role.BRANCH_ADMIN])) {
          throw new ForbiddenException({
            errorCode: ErrorCode.BRANCH_MISMATCH,
            message: 'Branch transfer requires administrative authority for both source and destination branches',
          });
        }

        await client.query(
          'UPDATE persons SET branch_id = $1, version = version + 1, updated_at = NOW() WHERE id = $2',
          [destBranchId, targetPerson.id],
        );
      } else if (requestType === 'MERGE_PERSON') {
        const secondaryId = changes.secondaryPersonId || changes.mergedPersonId;
        if (secondaryId && secondaryId !== targetPerson.id) {
          const secRes = await client.query('SELECT * FROM persons WHERE id = $1', [secondaryId]);
          const secondaryPerson = secRes.rows[0];
          if (!secondaryPerson) {
            throw new NotFoundException(`Secondary person record not found: ${secondaryId}`);
          }
          if (secondaryPerson.is_claimed) {
            throw new ConflictException({
              errorCode: ErrorCode.CANNOT_MERGE_CLAIMED_PERSONS,
              message: 'Cannot merge claimed profile into another person',
            });
          }

          const actorContext = {
            id: reviewer.id,
            roles: reviewer.roles,
            roleAssignments: reviewer.roleAssignments,
            branchId: reviewer.branchIds?.[0],
            branchIds: reviewer.branchIds,
          };

          const mergeDto: MergePersonsDto = {
            survivingPersonId: targetPerson.id,
            mergedPersonId: secondaryId,
            survivingPersonVersion: targetPerson.version,
            mergedPersonVersion: secondaryPerson.version,
            fieldResolutions: changes.fieldResolutions || {},
            justificationReason: dto.reviewNotes?.trim() || 'Merged via governed genealogy change request resolution',
          };

          await this.duplicateService.mergePersons(mergeDto, actorContext, client);
        }
      }

      const updated = await finalizeApproval(client, this.auditOutboxRepo, {
        gcr, requestType, reviewerId: reviewer.id, actorId: reviewer.id,
        actorRole: highestRole(reviewer.roles, Role.BRANCH_ADMIN), reviewNotes: dto.reviewNotes,
        transitionNote: dto.reviewNotes || 'Approved and merged into tree graph',
        action: 'CHANGE_REQUEST_APPROVED_AND_MERGED',
      });
      if (isAddRelativeType(requestType)) await this.familyAdd.releaseWaiting(client, gcr, addedId, reviewer.id);

      return { status: 'APPROVED', gcr: updated };
  }

  async getRequestById(id: string, actor?: AuthenticatedUser): Promise<ChangeRequestDetailDto & { alreadyAnswered?: ReviewAnswerSummary }> {
    if (!actor) throw new UnauthorizedException('Authentication required');
    const res = isUuid(id)
      ? await this.db.query<ChangeRequestRecord>('SELECT * FROM genealogy_change_requests WHERE id = $1', [id])
      : { rows: [] };
    const req = res.rows[0];
    // One that waits for another addition is only its sender's business, also for an admin.
    if (!req || (req.status === ChangeRequestStatus.ON_HOLD && req.requester_user_id !== actor.id)) {
      throw new NotFoundException('Change request not found');
    }

    // Actor authorization: requester, branch admin/verifier for the branch, or Super/Central Admin
    if (req.requester_user_id !== actor.id) {
      const placedBy = reviewPersonId(req);
      const targetBranchId: string | null | undefined = placedBy
        ? (await this.db.query('SELECT branch_id FROM persons WHERE id = $1', [placedBy])).rows[0]?.branch_id
        : proposedBranchId(req);

      if (!mayAdminister(actor, targetBranchId)) actor = await asBranchReviewer(this.db, actor, 'change', req.id);
      if (!mayAdminister(actor, targetBranchId)) {
        throw new ForbiddenException({
          errorCode: ErrorCode.FORBIDDEN,
          message: 'You do not have authorization to view this change request',
        });
      }
    }

    const detail = await this.mapToDetailDto(req, undefined, await this.canReadReviewSnapshot(req, actor));
    const impact = detail.visualDiff?.graphImpact;
    if (impact?.proposedRelationship) {
      impact.relationshipPreview = await this.readRelationshipPreview(detail, actor);
    }
    const answer = req.status === 'APPROVED' ? 'YES' : req.status === 'REJECTED' ? 'NO'
      : req.status === 'CORRECTION_REQUESTED' ? 'ASK' : undefined;
    const alreadyAnswered = req.requester_user_id !== actor.id
      ? await reviewAnswerSummary(this.db, actor.id, req.reviewed_by, answer, undefined, async () => {
        const viewer = this.circles ? await this.circles.withCircles(viewerOf(actor)) : viewerOf(actor);
        return person => new PrivacyEngineService().isRecordVisible(person, viewer) ? 'NAME' : false;
      }) : undefined;
    return { ...detail, ...(alreadyAnswered ? { alreadyAnswered } : {}) };
  }

  private async readRelationshipPreview(detail: ChangeRequestDetailDto, actor: AuthenticatedUser) {
    const proposal = detail.visualDiff?.graphImpact?.proposedRelationship;
    if (!proposal || !detail.targetPersonId || ![
      ChangeRequestStatus.PENDING, ChangeRequestStatus.RESUBMITTED, ChangeRequestStatus.ESCALATED,
    ].includes(detail.status)) return undefined;

    const relativeId = 'personId' in proposal.relative ? proposal.relative.personId : null;
    if (relativeId !== null && (!isUuid(relativeId) || relativeId === detail.targetPersonId)) return undefined;
    const reviewBranches = (actor.roleAssignments ?? [])
      .filter(({ role }) => (role === Role.BRANCH_ADMIN || role === Role.BRANCH_VERIFIER) && actor.roles.includes(role))
      .map(({ branchId }) => branchId);
    const adminBranches = (actor.roleAssignments ?? [])
      .filter(({ role }) => role === Role.BRANCH_ADMIN && actor.roles.includes(role))
      .map(({ branchId }) => branchId);
    const global = actor.roles.includes(Role.SUPER_ADMIN);
    const spouse = proposal.relationship === 'SPOUSE';
    const reverse = proposal.relationship === 'PARENT';
    const crossBranch = spouse && proposal.action === 'ADD' ? adminBranches : reviewBranches;
    const result = await this.db.query<{ linked: boolean }>(`
      SELECT CASE WHEN $2::uuid IS NULL THEN FALSE
        WHEN $3::boolean THEN EXISTS (
          SELECT 1 FROM spouse_links
          WHERE (person_id = target.id AND spouse_id = relative.id)
             OR (person_id = relative.id AND spouse_id = target.id)
        )
        ELSE EXISTS (
          SELECT 1 FROM parent_links
          WHERE parent_id = CASE WHEN $4::boolean THEN relative.id ELSE target.id END
            AND child_id = CASE WHEN $4::boolean THEN target.id ELSE relative.id END
        ) END AS linked
      FROM persons target
      LEFT JOIN persons relative ON relative.id = $2
      JOIN genealogy_change_requests req ON req.id = $8 AND req.target_person_id = target.id
      WHERE target.id = $1 AND req.version = $9 AND req.status = $10
        AND target.version = req.base_version
        AND ($2::uuid IS NULL OR relative.id IS NOT NULL)
        AND ($5::boolean OR (
          target.branch_id = ANY($6::uuid[])
          AND ($2::uuid IS NULL OR relative.branch_id = target.branch_id
            OR (target.branch_id = ANY($7::uuid[]) AND relative.branch_id = ANY($7::uuid[])))
        ))
    `, [detail.targetPersonId, relativeId, spouse, reverse, global, reviewBranches, crossBranch,
      detail.id, detail.version, detail.status]);
    const edge = result.rows[0];
    return edge ? { before: edge.linked, after: proposal.action === 'ADD' } : undefined;
  }

  async reviewEvidence(requestId: string, actor: AuthenticatedUser, assetId?: string) {
    if (!isUuid(requestId) || (assetId !== undefined && !isUuid(assetId))) {
      throw new BadRequestException('Invalid request or evidence ID');
    }
    const context = (await this.db.query<{
      target_person_id: string | null; requester_user_id: string; branch_id: string | null;
    }>(`SELECT r.target_person_id, r.requester_user_id, p.branch_id
       FROM genealogy_change_requests r LEFT JOIN persons p ON p.id = r.target_person_id
       WHERE r.id = $1`, [requestId])).rows[0];
    if (!context || !await canReviewEvidenceContext(this.db, { ...context, kind: 'CHANGE' }, actor)) {
      throw new NotFoundException('Request evidence is unavailable');
    }
    return (await this.db.query(`SELECT a.*
      FROM change_request_evidence_attachments e JOIN media_assets a ON a.id = e.media_asset_id
      WHERE e.change_request_id = $1 AND ($2::uuid IS NULL OR a.id = $2)
        AND a.uploader_user_id = $3 AND a.bucket = 'private-profiles' AND a.is_private = TRUE
        AND a.quarantine_status = 'CLEAN' AND a.retention_status = 'ACTIVE'
      ORDER BY a.id`, [requestId, assetId ?? null, context.requester_user_id])).rows;
  }

  async listRequests(
    actor?: AuthenticatedUser,
    options?: { status?: ChangeRequestStatus; branchId?: string; requesterUserId?: string },
  ): Promise<ChangeRequestDetailDto[]> {
    if (!actor) throw new UnauthorizedException('Authentication required');
    let sql = `
      SELECT r.*, p.branch_id as person_branch_id
      FROM genealogy_change_requests r
      LEFT JOIN persons p ON p.id = CASE WHEN r.request_type = 'ADD_ME'
        THEN COALESCE(r.proposed_changes->>'invitedPersonId', r.proposed_changes->>'relativePersonId')::uuid
        ELSE r.target_person_id END
      WHERE 1=1
    `;
    const params: any[] = [];
    let pIdx = 1;

    // Regular members can only view their own requests
    const isReviewer = actor
      ? (actor.roles?.includes(Role.SUPER_ADMIN) ||
        (actor.roleAssignments || []).some(
          (ra) => ra.role === Role.BRANCH_ADMIN || ra.role === Role.BRANCH_VERIFIER,
        ))
      : true;

    if (actor && !isReviewer) {
      sql += ` AND r.requester_user_id = $${pIdx++}`;
      params.push(actor.id);
    } else if (options?.requesterUserId) {
      sql += ` AND r.requester_user_id = $${pIdx++}`;
      params.push(options.requesterUserId);
    }

    // One that waits for another addition is only its sender's business, also for an admin.
    if (isReviewer) {
      sql += ` AND (r.status <> 'ON_HOLD' OR r.requester_user_id = $${pIdx++})`;
      params.push(actor.id);
    }

    if (options?.branchId) {
      if (!isUuid(options.branchId)) throw new BadRequestException('Valid branch ID required');
      sql += ` AND p.branch_id = $${pIdx++}`;
      params.push(options.branchId);
    }

    if (options?.status) {
      sql += ` AND r.status = $${pIdx++}`;
      params.push(options.status);
    }

    sql += ` AND ${inFamilySql(`$${pIdx++}::uuid`, requestFamilySql('r'))}`;
    params.push(actor.id);

    sql += ' ORDER BY r.created_at DESC';
    const res = await this.db.query<any>(sql, params);

    // About, by or naming somebody a private branch hides from this account: not listed (branch-wall.ts).
    const behind = await branchHidden(this.db, actor.id);
    let rows = behind.persons.length || behind.accounts.length ? res.rows.filter((r) => !namesHidden(r, behind)) : res.rows;
    if (actor && isReviewer) {
      rows = rows.filter((r: any) => r.requester_user_id === actor.id
        // A newcomer who named nobody in the tree, or a record with no branch, is only for the main admin.
        || mayAdminister(actor, reviewPersonId(r) ? r.person_branch_id : proposedBranchId(r)));
    }

    return Promise.all(rows.map(async (r: any) =>
      this.mapToDetailDto(r, r.person_branch_id, await this.canReadReviewSnapshot(r, actor))));
  }

  private async canReadReviewSnapshot(req: ChangeRequestRecord, actor: AuthenticatedUser): Promise<boolean> {
    // A proposer cannot use their own request as an alternate private-person read endpoint.
    if (req.requester_user_id === actor.id) return false;
    const reviewer = actor.roles?.includes(Role.SUPER_ADMIN) || (actor.roleAssignments || []).some(
      assignment => assignment.role === Role.BRANCH_ADMIN || assignment.role === Role.BRANCH_VERIFIER);
    if (!reviewer) return false;
    return this.decides(this.db, actor, req);
  }

  /** The review's own checks of who may decide a request, as a yes or no. */
  readonly decides: Decides = async (client, actor, req) => {
    try {
      assertMayAnswerNewcomer(req, actor);
      await this.validateBranchAuthority(client, actor, req);
      await this.validateFamilyRecusal(client, actor, req);
      return true;
    } catch (error) {
      if (error instanceof ForbiddenException) return false;
      throw error;
    }
  };

  private async validateEvidenceAssets(client: any, requesterUserId: string, ids?: string[]): Promise<void> {
    if (ids === undefined) return;
    if (!Array.isArray(ids) || ids.length > 5 || new Set(ids).size !== ids.length || ids.some(id => typeof id !== 'string' || !isUuid(id))) {
      throw new BadRequestException('Choose up to five distinct valid private evidence assets');
    }
    // Retention/quarantine/ownership cannot change while this transaction attaches the assets.
    for (const id of [...ids].sort()) {
      const asset = (await client.query(
        'SELECT id, uploader_user_id, bucket, is_private, quarantine_status, retention_status FROM media_assets WHERE id=$1 AND family_picture_family_id IS NULL FOR SHARE', [id],
      )).rows[0];
      if (!asset || asset.uploader_user_id !== requesterUserId || asset.bucket !== 'private-profiles' ||
          asset.is_private !== true || asset.quarantine_status !== 'CLEAN' || asset.retention_status !== 'ACTIVE') {
        throw new ForbiddenException('Private evidence unavailable for this request');
      }
    }
  }

  private async mapToDetailDto(
    req: ChangeRequestRecord,
    branchId?: string | null,
    includeReviewSnapshot = false,
  ): Promise<ChangeRequestDetailDto> {
    let resolvedBranchId = branchId;
    if (!resolvedBranchId && req.target_person_id) {
      const person = await this.personRepo.findById(req.target_person_id);
      if (person) resolvedBranchId = person.branch_id || null;
    }

    const snapshot = includeReviewSnapshot ? req.current_snapshot : undefined;
    const type = req.request_type || req.type;
    const visualDiff = this.diffService.computeVisualDiff(
      snapshot,
      req.proposed_changes || {},
      includeReviewSnapshot ? type : undefined,
    );

    return {
      id: req.id,
      type,
      status: req.status,
      targetPersonId: req.target_person_id || undefined,
      branchId: resolvedBranchId,
      requesterUserId: req.requester_user_id,
      baseVersion: req.base_version || 0,
      version: req.version || 1,
      proposedChanges: req.proposed_changes || {},
      currentSnapshot: snapshot || undefined,
      visualDiff,
      reason: req.reason,
      correctionNotes: req.correction_notes || undefined,
      resubmissionCount: req.resubmission_count || 0,
      reviewNotes: req.review_notes || undefined,
      reviewedByUserId: req.reviewed_by || undefined,
      reviewedAt: req.reviewed_at || undefined,
      createdAt: req.created_at,
      updatedAt: req.updated_at,
      ...(req.status === ChangeRequestStatus.ON_HOLD && req.waits_for_id
        ? { confirmation: 'FIRST' as const, waitsForRequestId: req.waits_for_id }
        : {}),
      ...(req.closed_because ? { closedBecause: req.closed_because } : {}),
      ...(req.family_sending_id ? { familySendingId: req.family_sending_id } : {}),
      ...(!includeReviewSnapshot && req.status === ChangeRequestStatus.PENDING && req.relative_state
        ? {
            confirmation: req.relative_state === 'OPEN' && new Date(req.relative_expires_at!) > new Date()
              ? ('RELATIVE' as const)
              : ('ADMIN' as const),
          }
        : {}),
    };
  }

  /** The review's branch rule, met also by an admin of the private branch the request is inside. */
  private async authorised(client: PoolClient, actor: AuthenticatedUser, req: ChangeRequestRecord): Promise<AuthenticatedUser> {
    try {
      await this.validateBranchAuthority(client, actor, req);
      return actor;
    } catch (error) {
      if (!(error instanceof ForbiddenException)) throw error;
      const as = await asBranchReviewer(client, actor, 'change', req.id);
      if (!as.forBranch) throw error;
      return as;
    }
  }

  private async validateBranchAuthority(client: any, actor: AuthenticatedUser, req: ChangeRequestRecord) {
    if (isMainAdmin(actor)) return;
    let personId = reviewPersonId(req);
    if (!personId && req.waits_for_id) {
      personId = (await client.query(
        `WITH RECURSIVE chain AS (
           SELECT id, target_person_id, waits_for_id, 0 AS depth FROM genealogy_change_requests WHERE id = $1
           UNION ALL
           SELECT r.id, r.target_person_id, r.waits_for_id, c.depth + 1
             FROM genealogy_change_requests r JOIN chain c ON r.id = c.waits_for_id
            WHERE c.target_person_id IS NULL AND c.depth < 12
         )
         SELECT target_person_id FROM chain WHERE target_person_id IS NOT NULL ORDER BY depth ASC LIMIT 1`,
        [req.waits_for_id],
      )).rows[0]?.target_person_id ?? null;
    }
    const branchId: string | null | undefined = personId
      ? (await client.query('SELECT branch_id FROM persons WHERE id = $1', [personId])).rows[0]?.branch_id
      : proposedBranchId(req);

    if (!mayAdminister(actor, branchId)) {
      throw new ForbiddenException({
        errorCode: ErrorCode.BRANCH_MISMATCH,
        message: branchId ? `Branch mismatch: You do not possess administrative authority for branch ${branchId}` : NO_BRANCH_MESSAGE,
        messageNepali: branchId ? 'शाखा बेमेल: तपाईंसँग यस शाखाको लागि प्रशासनिक अधिकार छैन।' : NO_BRANCH_MESSAGE_NE,
      });
    }
  }

  /** Removing a link needs authority over both people, as adding it did. */
  private async assertMayUnlink(
    client: PoolClient,
    actor: AuthenticatedUser,
    target: { branch_id: string | null },
    otherId: string,
    spouse = false,
  ) {
    const other = (await client.query('SELECT branch_id FROM persons WHERE id = $1', [otherId])).rows[0];
    if (!other) return; // no such person, so there is no link to remove
    const as = spouse && other.branch_id !== target.branch_id ? [Role.BRANCH_ADMIN] : undefined;
    if (!mayAdminister(actor, target.branch_id, as) || !mayAdminister(actor, other.branch_id, as)) {
      throw new ForbiddenException({
        errorCode: ErrorCode.BRANCH_MISMATCH,
        message: 'Cross-branch relationship links require administrative authority for both branches',
      });
    }
  }

  private async validateFamilyRecusal(client: any, actor: AuthenticatedUser, req: ChangeRequestRecord) {
    // Everyone the request is about: its own person, and the one it would link or merge with them.
    const changes = (req.proposed_changes ?? {}) as Record<string, unknown>;
    const about = [reviewPersonId(req), ...[...EXISTING_RELATIVE_KEYS, 'secondaryPersonId', 'mergedPersonId', 'secondParentPersonId'].map((key) => changes[key])]
      .filter((id): id is string => typeof id === 'string' && isUuid(id));
    if (!about.length) return;
    const actorUserRes = await client.query(`SELECT ${accountPersonSql('local_account')} AS person_id FROM user_accounts local_account WHERE id = $1`, [actor.id]);
    const actorPersonId = actorUserRes.rows[0]?.person_id;
    if (!actorPersonId) return;

    if (about.includes(actorPersonId)) {
      throw new ForbiddenException({
        errorCode: ErrorCode.SELF_VERIFICATION_PROHIBITED,
        message: 'Family recusal: Reviewer cannot verify change proposals for their own person record. Another admin of this branch or a Super Admin can.',
      });
    }

    const relRes = await client.query(
      `SELECT 1 FROM parent_links 
       WHERE (parent_id = $1 AND child_id = ANY($2::uuid[])) OR (child_id = $1 AND parent_id = ANY($2::uuid[]))
       UNION
       SELECT 1 FROM spouse_links 
       WHERE (person_id = $1 AND spouse_id = ANY($2::uuid[])) OR (spouse_id = $1 AND person_id = ANY($2::uuid[]))
       UNION
       SELECT 1 FROM parent_links mine JOIN parent_links theirs ON theirs.parent_id = mine.parent_id
       WHERE mine.child_id = $1 AND theirs.child_id = ANY($2::uuid[])`,
      [actorPersonId, about],
    );

    if (relRes.rows.length > 0) {
      throw new ForbiddenException({
        errorCode: ErrorCode.SELF_VERIFICATION_PROHIBITED,
        message: 'Family recusal: Reviewer cannot review change proposals for immediate family members (parent, child, spouse, sibling). Another admin of this branch or a Super Admin can.',
      });
    }
  }
}
