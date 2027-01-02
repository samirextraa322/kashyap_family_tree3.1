import { familySqlScopeEnabled, selectedContentFamilySql, selectedFamilySql } from '../../common/family/request-place';
import { branchHidden } from '../../database/repositories/branch-wall';
import {
  Injectable,
  Optional,
  NotFoundException,
  BadRequestException, ConflictException,
  ForbiddenException,
  Logger,
} from '@nestjs/common';
import { highestRole } from '../auth';
import { DatabaseService } from '../../database/database.service';
import { allowSeveralFamiliesInTx, FIRST_FAMILY_ID, rethrowSeveralFamiliesGuardError, startMembership } from '../../database/repositories/families';
import {
  mergedPersonColumns, moveRecordsForMerge, OPEN_CLAIM_STATUSES, writeMergedColumns,
} from '../../database/repositories/person-merge';
import { alignLinks } from '../../database/repositories/generations';
import { PersonRepository } from '../../database/repositories/person.repository';
import { GenealogyLinkRepository } from '../../database/repositories/genealogy-link.repository';
import { DuplicateRepository } from '../../database/repositories/duplicate.repository';
import { personNameKeyColumns } from '../../database/repositories/name-keys';
import { hasUsableName } from '../../common/matching/name-matcher';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { isoDay } from './life-dates';
import { PrivacyEngineService, ViewerContext } from './privacy/privacy-engine.service';
import { FamilyCirclesService } from './privacy/family-circles.service';
import {
  ErrorCode,
  Role,
  DuplicateCandidateDto,
  DuplicateCandidateQueryDto,
  DuplicateCompareDto,
  ResolveDuplicateCandidateDto,
  MergePersonsDto,
  MergeResultDto,
  EvaluatePersonDto,
  PersonSummaryDto,
  PersonDetailDto,
} from '@kashyap/contracts';
import { PoolClient } from 'pg';
import { FamilyBranchesService } from '../families';
import { mergeBranches } from './merge-branches';
import { familyCommonAncestorEnabled } from '../../common/family/common-ancestor';

@Injectable()
export class DuplicateService {
  private readonly logger = new Logger(DuplicateService.name);

  constructor(
    private readonly db: DatabaseService,
    private readonly personRepo: PersonRepository,
    private readonly linkRepo: GenealogyLinkRepository,
    private readonly duplicateRepo: DuplicateRepository,
    private readonly auditOutboxRepo: AuditOutboxRepository,
    private readonly privacyEngine: PrivacyEngineService,
    @Optional() private readonly familyCircles?: FamilyCirclesService,
    @Optional() private readonly branches?: FamilyBranchesService,
  ) {}

  /** Holds the family's row, which every change of its branches holds too (families/branches.service.ts). */
  private lockFamily(client: PoolClient, personIds: string[]) {
    return client.query('SELECT 1 FROM families WHERE id IN (SELECT family_id FROM persons WHERE id = ANY($1::uuid[])) ORDER BY id FOR UPDATE', [personIds]);
  }

  /** Why a merge of this pair would be refused for the sake of a family branch, whichever record is kept. */
  private async branchRefusals(a: string, b: string, actorId?: string): Promise<DuplicateCompareDto['branchRefusals']> {
    return this.db.transaction(async (client) => {
      await this.linkRepo.acquireGraphMutationLock(client);
      await this.lockFamily(client, [a, b]);
      const records = (await client.query<{ family_id: string }>(
        'SELECT family_id FROM persons WHERE id IN ($1, $2) AND is_archived = FALSE', [a, b]))?.rows ?? [];
      if (records.length !== 2 || records[0].family_id !== records[1].family_id) return undefined;
      const of = async (from: string, to: string) =>
        (await mergeBranches(client, this.linkRepo, { from, to, familyId: records[0].family_id, actorId })).refusal?.message;
      const keepA = await of(b, a);
      const keepB = await of(a, b);
      return keepA || keepB ? { keepA, keepB } : undefined;
    });
  }

  /**
   * The branches whose records this viewer may administer, by the privacy engine's own answer; undefined for
   * someone who may administer every record. A pair is theirs only when both records are in these branches, and
   * whoever may administer a record may also see it.
   */
  private administeredBranches(viewer?: ViewerContext): string[] | undefined {
    if (this.privacyEngine.isAuthorizedAdmin(viewer)) return undefined;
    const named = [...(viewer?.roleAssignments ?? []).map((a) => a.branchId), viewer?.branchId, ...(viewer?.branchIds ?? [])];
    return [...new Set(named)].filter((id): id is string => !!id && this.privacyEngine.isAuthorizedAdmin(viewer, id));
  }

  /**
   * Pre-creation duplicate evaluation before committing a proposed Person (DUP-FR-001)
   */
  async evaluateProposedPerson(
    dto: EvaluatePersonDto,
    viewer?: ViewerContext,
    client?: PoolClient,
    options: { scope?: 'viewer' | 'system'; crossBranch?: boolean; familyId?: string; askedBy?: string } = {},
  ): Promise<Array<{ person: PersonSummaryDto; score: number; signals: any }>> {
    // `viewer` scope (default when a viewer is given) only scores Persons that viewer may see (E3-1);
    // `system` is for authoritative server-side checks that must also catch hidden duplicates.
    const scope = options.scope ?? (viewer ? 'viewer' : 'system');
    const allNames = dto.names.map((n) => n.fullName).filter((n): n is string => typeof n === 'string');
    const primaryName = dto.names.find((n) => n.isPrimary) || dto.names[0];
    if (!primaryName || !hasUsableName(allNames)) {
      // Spec M-12: an empty query is rejected for people, never a full-table scan. System checks just skip.
      if (scope === 'viewer') {
        throw new BadRequestException({ errorCode: 'QUERY_REQUIRED', message: 'A name is required to look for matches' });
      }
      return [];
    }

    const matches = await this.duplicateRepo.findPotentialDuplicateMatches(
      primaryName.fullName,
      dto.branchId,
      dto.birthYearBs,
      undefined,
      client,
      {
        names: allNames,
        gender: dto.gender,
        parentPersonIds: dto.parentPersonIds?.map((p) => p.personId),
        fatherNameHint: dto.fatherNameHint,
        motherNameHint: dto.motherNameHint,
        intent: dto.matchIntent,
        viewer: scope === 'viewer' ? viewer : undefined,
        crossBranch: options.crossBranch,
        familyId: options.familyId,
      },
    );

    // Whoever gets the answer never learns of somebody a private branch hides from them (branch-wall.ts).
    const askedBy = options.askedBy ?? (scope === 'viewer' ? viewer?.userId : undefined);
    const behind = new Set(askedBy ? (await branchHidden(client ?? this.db, askedBy)).persons : []);
    const results = await Promise.all(
      matches.filter((match) => !behind.has(match.person_id)).map(async (m) => {
        const person = await this.personRepo.findById(m.person_id);
        if (!person) return null;
        const [names, branchRes] = await Promise.all([
          this.personRepo.findNamesByPersonId(m.person_id),
          person.branch_id
            ? this.db.query('SELECT name_nepali FROM branches WHERE id = $1', [person.branch_id])
            : Promise.resolve({ rows: [] }),
        ]);
        const nameNe = names.find((n) => n.language === 'ne')?.full_name || names[0]?.full_name || 'अज्ञात';
        const nameEn = names.find((n) => n.language === 'en')?.full_name || names[0]?.full_name || 'Unknown';

        const summary: PersonSummaryDto = {
          id: person.id,
          primaryNameNepali: nameNe,
          primaryNameEnglish: nameEn,
          gender: person.gender,
          livingStatus: person.living_status,
          generation: person.generation,
          branchId: person.branch_id || undefined,
          branchName: branchRes.rows[0]?.name_nepali || undefined,
          birthYearBs: person.birth_year_bs,
          deathYearBs: person.death_year_bs,
          isClaimed: person.is_claimed,
          version: person.version,
        };

        return {
          person: this.privacyEngine.filterPersonSummary(summary, viewer),
          score: m.score,
          signals: m.signals,
        };
      }),
    );

    return results.filter((r): r is { person: PersonSummaryDto; score: number; signals: any } => r !== null);
  }

  /**
   * Scans and inserts duplicate candidates for a newly created or updated person record
   */
  async scanAndRecordCandidates(personId: string, client?: PoolClient): Promise<void> {
    const person = await this.personRepo.findById(personId, false, client);
    if (!person) return;

    const names = await this.personRepo.findNamesByPersonId(personId, client);
    if (names.length === 0) return;
    const adYear = Number(isoDay(person.birth_date_ad)?.slice(0, 4)) || undefined;
    const matches = await this.duplicateRepo.findPotentialDuplicateMatches(
      names[0].full_name,
      person.branch_id,
      person.birth_year_bs,
      person.id,
      client,
      {
        names: names.map((n) => n.full_name),
        gender: person.gender,
        birthYearAd: adYear !== undefined && !Number.isNaN(adYear) ? adYear : undefined,
      },
    );

    for (const match of matches) {
      await this.duplicateRepo.createOrUpdateCandidate(person.id, match.person_id, match.score, match.signals, client);
    }
  }

  /**
   * List duplicate candidate review queue (DUP-FR-003)
   */
  async listCandidates(
    query: DuplicateCandidateQueryDto,
    viewer?: ViewerContext,
  ): Promise<{ items: DuplicateCandidateDto[]; total: number }> {
    const { items, total } = await this.duplicateRepo.listCandidates(query, undefined, this.administeredBranches(viewer), viewer?.userId);

    const candidates = await Promise.all(
      items.map(async (rec) => {
        const [personA, personB] = await Promise.all([
          this.loadSummary(rec.person_a_id, viewer),
          this.loadSummary(rec.person_b_id, viewer),
        ]);

        if (!personA || !personB) return null;

        const candidateDto: DuplicateCandidateDto = {
          id: rec.id,
          personAId: rec.person_a_id,
          personBId: rec.person_b_id,
          personA,
          personB,
          confidenceScore: parseFloat(rec.confidence_score.toString()),
          detectionSignals: rec.detection_signals,
          status: rec.status,
          reviewNotes: rec.review_notes,
          reviewedBy: rec.reviewed_by,
          reviewedAt: rec.reviewed_at,
          createdAt: rec.created_at,
          ...(rec.reported_at ? { memberReport: { at: rec.reported_at, note: rec.report_note || undefined } } : {}),
        };
        return candidateDto;
      }),
    );

    return {
      items: candidates.filter((c): c is DuplicateCandidateDto => c !== null),
      total,
    };
  }

  /**
   * Side-by-side comparison for duplicate review (ADM-UI-011)
   */
  async comparePersons(
    personAId: string,
    personBId: string,
    candidateId?: string,
    viewer?: ViewerContext,
  ): Promise<DuplicateCompareDto> {
    // Relatives of the two records are shown only when the viewer may see them, which may be through the family.
    if (this.familyCircles) viewer = await this.familyCircles.withCircles(viewer);

    const [personA, personB] = await Promise.all([
      this.loadDetail(personAId, viewer),
      this.loadDetail(personBId, viewer),
    ]);

    if (!personA || !personB) {
      throw new NotFoundException({
        errorCode: ErrorCode.PERSON_NOT_FOUND,
        message: 'One or both person records not found for comparison',
      });
    }

    let candidateRecord = null;
    if (candidateId) {
      // An id that belongs to another pair is ignored: its signals carry that pair's names.
      const named = await this.duplicateRepo.getCandidateById(candidateId);
      if (named && [named.person_a_id, named.person_b_id].sort().join() === [personA.id, personB.id].sort().join()) {
        candidateRecord = named;
      }
    }
    if (!candidateRecord) {
      candidateRecord = await this.duplicateRepo.findCandidate(personAId, personBId);
    }

    // Build field difference matrix
    const fieldsToCompare = [
      { key: 'primaryNameNepali', labelNe: 'नेपाली नाम', labelEn: 'Nepali Name' },
      { key: 'primaryNameEnglish', labelNe: 'अंग्रेजी नाम', labelEn: 'English Name' },
      { key: 'gender', labelNe: 'लिङ्ग', labelEn: 'Gender' },
      { key: 'livingStatus', labelNe: 'स्थिति', labelEn: 'Living Status' },
      { key: 'generation', labelNe: 'पुस्ता', labelEn: 'Generation' },
      { key: 'birthYearBs', labelNe: 'जन्म वर्ष (वि.सं.)', labelEn: 'Birth Year (BS)' },
      { key: 'birthDateBs', labelNe: 'जन्म मिति (वि.सं.)', labelEn: 'Birth Date (BS)' },
      { key: 'birthPlace', labelNe: 'जन्मस्थान', labelEn: 'Birth Place' },
      { key: 'deathYearBs', labelNe: 'मृत्यु वर्ष (वि.सं.)', labelEn: 'Death Year (BS)' },
      { key: 'deathPlace', labelNe: 'मृत्युस्थान', labelEn: 'Death Place' },
      { key: 'gotra', labelNe: 'गोत्र', labelEn: 'Gotra' },
      { key: 'moolGhar', labelNe: 'मूल घर', labelEn: 'Mool Ghar' },
      { key: 'currentAddress', labelNe: 'हालको ठेगाना', labelEn: 'Current Address' },
      { key: 'occupation', labelNe: 'पेशा', labelEn: 'Occupation' },
      { key: 'isClaimed', labelNe: 'दाबी गरिएको', labelEn: 'Is Claimed' },
    ];

    const fieldDifferences = fieldsToCompare.map((f) => {
      const valA = (personA as any)[f.key];
      const valB = (personB as any)[f.key];
      const hasConflict = valA !== undefined && valB !== undefined && valA !== null && valB !== null && String(valA) !== String(valB);
      return {
        field: f.key,
        labelNepali: f.labelNe,
        labelEnglish: f.labelEn,
        valueA: valA,
        valueB: valB,
        hasConflict,
      };
    });

    // Relationship overlaps
    const parentsA = personA.parents || [];
    const parentsB = personB.parents || [];
    const sharedParents = parentsA.map((pA) => {
      const match = parentsB.find((pB) => pB.personId === pA.personId);
      return {
        idA: pA.personId,
        idB: match?.personId,
        person: pA.person,
        matched: Boolean(match),
      };
    });

    const spousesA = personA.spouses || [];
    const spousesB = personB.spouses || [];
    const sharedSpouses = spousesA.map((sA) => {
      const match = spousesB.find((sB) => sB.spousePersonId === sA.spousePersonId);
      return {
        idA: sA.spousePersonId,
        idB: match?.spousePersonId,
        person: sA.person,
        matched: Boolean(match),
      };
    });

    const childrenA = personA.children || [];
    const childrenB = personB.children || [];
    const sharedChildren = childrenA.map((cA) => {
      const match = childrenB.find((cB) => cB.personId === cA.personId);
      return {
        idA: cA.personId,
        idB: match?.personId,
        person: cA.person,
        matched: Boolean(match),
      };
    });

    // Dual-branch authorization check for duplicate comparison: must possess authority over BOTH records
    const isSuper = viewer?.roles?.some((r) => r === Role.SUPER_ADMIN || r === Role.CENTRAL_ADMIN);
    if (!isSuper) {
      const allowedA = this.privacyEngine.isAuthorizedAdmin(viewer, personA.branchId);
      const allowedB = this.privacyEngine.isAuthorizedAdmin(viewer, personB.branchId);
      if (!allowedA || !allowedB) {
        throw new ForbiddenException({
          errorCode: ErrorCode.BRANCH_MISMATCH,
          message: 'You must possess administrative authority across both branches for duplicate comparison',
        });
      }
    }

    const rawSignals = candidateRecord?.detection_signals || {
      nameSimilarity: 0.8,
      matchingNames: [personA.primaryNameNepali],
      sameBranch: personA.branchId === personB.branchId,
      sharedParentsCount: sharedParents.filter((p) => p.matched).length,
      reasons: ['Direct comparison requested'],
    };

    const sanitizedSignals = this.privacyEngine.filterDuplicateSignals(rawSignals, viewer);

    return {
      branchRefusals: await this.branchRefusals(personA.id, personB.id, viewer?.userId),
      candidateId: candidateRecord?.id,
      personA,
      personB,
      confidenceScore: candidateRecord ? parseFloat(candidateRecord.confidence_score.toString()) : 0.75,
      detectionSignals: sanitizedSignals,
      fieldDifferences,
      sharedRelationships: {
        parents: sharedParents,
        spouses: sharedSpouses,
        children: sharedChildren,
      },
    };
  }

  /**
   * Mark candidate as NOT_A_DUPLICATE or CONFIRMED_DUPLICATE (DUP-FR-004)
   * Enforces dual-branch authority and atomic audit outbox persistence inside transaction.
   */
  async resolveCandidate(
    candidateId: string,
    dto: ResolveDuplicateCandidateDto,
    actor: { id: string; roles: Role[]; branchId?: string; branchIds?: string[]; ipAddress?: string; userAgent?: string },
  ): Promise<DuplicateCandidateDto> {
    const candidate = await this.duplicateRepo.getCandidateById(candidateId);
    if (!candidate) {
      throw new NotFoundException({
        errorCode: ErrorCode.DUPLICATE_CANDIDATE_NOT_FOUND,
        message: 'Duplicate candidate not found',
      });
    }

    const [personA, personB] = await Promise.all([
      this.personRepo.findById(candidate.person_a_id),
      this.personRepo.findById(candidate.person_b_id),
    ]);

    if (!personA || !personB) {
      throw new NotFoundException({
        errorCode: ErrorCode.PERSON_NOT_FOUND,
        message: 'One or both candidate person records not found',
      });
    }

    // Dual-branch authorization check for candidate resolution
    const allowedA = this.privacyEngine.isAuthorizedAdmin(actor, personA.branch_id);
    const allowedB = this.privacyEngine.isAuthorizedAdmin(actor, personB.branch_id);
    if (!allowedA || !allowedB) {
      throw new ForbiddenException({
        errorCode: ErrorCode.BRANCH_MISMATCH,
        message: 'Branch Administrators must possess authority across both candidates branches to resolve duplicates',
      });
    }

    return this.db.transaction(async (client: PoolClient) => {
      // Recheck candidate record and branch authorization inside transaction
      const txCandidate = await this.duplicateRepo.getCandidateById(candidateId, client);
      if (!txCandidate) {
        throw new NotFoundException({
          errorCode: ErrorCode.DUPLICATE_CANDIDATE_NOT_FOUND,
          message: 'Duplicate candidate not found',
        });
      }

      const [txPersonA, txPersonB] = await Promise.all([
        this.personRepo.findById(txCandidate.person_a_id, false, client),
        this.personRepo.findById(txCandidate.person_b_id, false, client),
      ]);

      if (!txPersonA || !txPersonB) {
        throw new NotFoundException({
          errorCode: ErrorCode.PERSON_NOT_FOUND,
          message: 'One or both candidate person records not found',
        });
      }

      const allowedTxA = this.privacyEngine.isAuthorizedAdmin(actor, txPersonA.branch_id);
      const allowedTxB = this.privacyEngine.isAuthorizedAdmin(actor, txPersonB.branch_id);
      if (!allowedTxA || !allowedTxB) {
        throw new ForbiddenException({
          errorCode: ErrorCode.BRANCH_MISMATCH,
          message: 'Branch Administrators must possess authority across both candidates branches to resolve duplicates',
        });
      }

      const updated = await this.duplicateRepo.updateCandidateStatus(
        candidateId,
        dto.status,
        dto.notes,
        actor.id,
        client,
      );

      if (!updated) {
        throw new NotFoundException('Failed to update duplicate candidate');
      }

      await this.auditOutboxRepo.recordAuditIntent(
        {
          actorId: actor.id,
          actorRole: highestRole(actor.roles, Role.BRANCH_ADMIN),
          ipAddress: actor.ipAddress || '127.0.0.1',
          userAgent: actor.userAgent || 'system',
          action: 'GENEALOGY_RESOLVE_DUPLICATE_CANDIDATE',
          entityType: 'duplicate_candidate',
          entityId: candidateId,
          oldValue: { status: txCandidate.status },
          newValue: { status: dto.status, notes: dto.notes, reviewedBy: actor.id },
        },
        client,
      );

      const [summaryA, summaryB] = await Promise.all([
        this.loadSummary(updated.person_a_id),
        this.loadSummary(updated.person_b_id),
      ]);

      return {
        id: updated.id,
        personAId: updated.person_a_id,
        personBId: updated.person_b_id,
        personA: summaryA!,
        personB: summaryB!,
        confidenceScore: parseFloat(updated.confidence_score.toString()),
        detectionSignals: updated.detection_signals,
        status: updated.status,
        reviewNotes: updated.review_notes,
        reviewedBy: updated.reviewed_by,
        reviewedAt: updated.reviewed_at,
        createdAt: updated.created_at,
      };
    });
  }

  /**
   * Governed Atomic Merge of two Person records (DUP-FR-005..009)
   */
  async mergePersons(
    dto: MergePersonsDto,
    actor: { id: string; roles: Role[]; branchId?: string; branchIds?: string[]; roleAssignments?: { role: Role; branchId?: string | null }[]; ipAddress?: string; userAgent?: string },
    externalClient?: PoolClient,
    // The merge route: only a pair from the duplicates list. An approved merge request was checked by its review.
    openPairOnly = false,
  ): Promise<MergeResultDto> {
    const { survivingPersonId, mergedPersonId, fieldResolutions, justificationReason } = dto;

    if (!justificationReason || !justificationReason.trim()) {
      throw new BadRequestException({
        errorCode: ErrorCode.JUSTIFICATION_REQUIRED,
        message: 'A detailed justification reason is mandatory for genealogy merge operations',
      });
    }

    if (survivingPersonId === mergedPersonId) {
      throw new BadRequestException({
        errorCode: ErrorCode.CANNOT_MERGE_SAME_PERSON,
        message: 'Cannot merge a person into themselves',
      });
    }

    if (dto.survivingPersonVersion === undefined || dto.survivingPersonVersion === null ||
        dto.mergedPersonVersion === undefined || dto.mergedPersonVersion === null) {
      throw new BadRequestException({
        errorCode: ErrorCode.STALE_UPDATE_DETECTED,
        message: 'Both survivingPersonVersion and mergedPersonVersion are required for merge operations',
      });
    }

    // Validate fieldResolutions: reject unsupported resolution fields
    const allowedUpdates = [
      'generation', 'gender', 'living_status', 'birth_year_bs', 'birth_date_bs', 'birth_date_ad', 'birth_place',
      'death_year_bs', 'death_date_bs', 'death_date_ad', 'death_place', 'gotra', 'kuldevata', 'mool_ghar',
      'current_address', 'occupation', 'education', 'biography', 'phone_visibility', 'address_visibility', 'dob_visibility',
    ];
    if (fieldResolutions) {
      for (const k of Object.keys(fieldResolutions)) {
        if (!allowedUpdates.includes(k)) {
          throw new BadRequestException({
            errorCode: ErrorCode.MERGE_CONFLICT_UNRESOLVED,
            message: `Unsupported field resolution: '${k}' is not a permitted merge resolution attribute`,
          });
        }
      }
    }

    const runMergeLogic = async (client: PoolClient): Promise<MergeResultDto> => {
      // 1. Acquire transaction graph mutation lock
      await this.linkRepo.acquireGraphMutationLock(client);

      // Before the persons: a change of a branch takes them in this order.
      await this.lockFamily(client, [survivingPersonId, mergedPersonId]);

      // 2. Lock both records in deterministic ID order to prevent deadlocks
      const [firstId, secondId] = [survivingPersonId, mergedPersonId].sort();
      const lockRes = await client.query(
        `SELECT * FROM persons WHERE id IN ($1, $2)${selectedContentFamilySql('family_id')} ORDER BY id FOR UPDATE`,
        [firstId, secondId],
      );

      if (lockRes.rows.length < 2) {
        throw new NotFoundException({
          errorCode: ErrorCode.PERSON_NOT_FOUND,
          message: 'One or both person records to merge could not be found',
        });
      }

      const survivingRecord = lockRes.rows.find((r) => r.id === survivingPersonId);
      const mergedRecord = lockRes.rows.find((r) => r.id === mergedPersonId);

      if (!survivingRecord || !mergedRecord) {
        throw new NotFoundException({
          errorCode: ErrorCode.PERSON_NOT_FOUND,
          message: 'One or both person records not found',
        });
      }

      if (familySqlScopeEnabled()) {
        // Hold current place and role rows until the merge commits; authentication is not lasting authority.
        const place=await client.query(`SELECT m.id FROM family_memberships m JOIN user_accounts u ON u.id=m.account_id
          WHERE m.account_id=$1 AND m.family_id=${selectedFamilySql()} AND m.status='ACTIVE'
            AND u.is_active AND NOT u.is_suspended AND u.deleted_at IS NULL FOR SHARE OF m,u`,[actor.id]);
        await client.query('SELECT 1 FROM user_roles WHERE user_id=$1 FOR SHARE',[actor.id]);
        const authority=(await client.query<{allowed:boolean}>(`SELECT bool_and(
          EXISTS(SELECT 1 FROM family_memberships m WHERE m.account_id=$1 AND m.family_id=p.family_id AND m.status='ACTIVE' AND m.role IN ('OWNER','ADMIN'))
          OR EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=$1 AND (r.role='BRANCH_ADMIN' AND r.branch_id=p.branch_id
            OR r.role IN ('SUPER_ADMIN','CENTRAL_ADMIN') AND p.family_id=$3))) AS allowed
          FROM persons p WHERE p.id=ANY($2::uuid[])`,[actor.id,[survivingPersonId,mergedPersonId],FIRST_FAMILY_ID])).rows[0];
        if (!place.rows.length || !authority?.allowed) throw new ForbiddenException('Merge authority required');
      }

      // Dual-branch authorization check, before any answer that says something about either record
      const allowedA = this.privacyEngine.isAuthorizedAdmin(actor, survivingRecord.branch_id);
      const allowedB = this.privacyEngine.isAuthorizedAdmin(actor, mergedRecord.branch_id);
      if (!allowedA || !allowedB) {
        throw new ForbiddenException({
          errorCode: ErrorCode.BRANCH_MISMATCH,
          message: 'Branch Administrators can only merge records within their assigned branch scope',
        });
      }

      if (survivingRecord.is_archived || mergedRecord.is_archived) {
        throw new BadRequestException({
          errorCode: ErrorCode.CANNOT_MODIFY_PROCESSED_REQUEST,
          message: 'Cannot merge already archived or previously merged person records',
        });
      }

      // Each family keeps its own record of somebody who is in both (docs/20, decision 8). Those two are never one.
      if (survivingRecord.family_id !== mergedRecord.family_id) {
        throw new ConflictException({
          errorCode: 'CANNOT_MERGE_DIFFERENT_FAMILIES',
          message: 'These two records belong to different families, so they cannot be merged. Each family keeps its own record.',
        });
      }

      if (openPairOnly && !(await client.query(
        `SELECT 1 FROM duplicate_candidates WHERE LEAST(person_a_id, person_b_id) = $1 AND GREATEST(person_a_id, person_b_id) = $2
            AND status IN ('DETECTED', 'UNDER_REVIEW', 'CONFIRMED_DUPLICATE') FOR UPDATE`, [firstId.toLowerCase(), secondId.toLowerCase()])).rowCount) {
        throw new ConflictException({
          errorCode: 'NOT_A_DUPLICATE_CANDIDATE',
          message: 'These two records are not an open pair in the duplicates list, so they cannot be merged.',
        });
      }

      // 3. Stale-write / Optimistic concurrency protection
      if (survivingRecord.version !== dto.survivingPersonVersion) {
        throw new BadRequestException({
          errorCode: ErrorCode.STALE_UPDATE_DETECTED,
          message: `Surviving person record was modified (expected version ${dto.survivingPersonVersion}, current ${survivingRecord.version})`,
        });
      }
      if (mergedRecord.version !== dto.mergedPersonVersion) {
        throw new BadRequestException({
          errorCode: ErrorCode.STALE_UPDATE_DETECTED,
          message: `Merged person record was modified (expected version ${dto.mergedPersonVersion}, current ${mergedRecord.version})`,
        });
      }

      // Material conflict check: if both records have conflicting non-null fields and no resolution is provided
      const materialConflictFields = [
        'generation', 'gender', 'living_status', 'birth_year_bs', 'birth_place',
        'death_year_bs', 'death_place', 'gotra', 'mool_ghar'
      ];
      for (const field of materialConflictFields) {
        const valA = survivingRecord[field];
        const valB = mergedRecord[field];
        if (valA !== null && valA !== undefined && valB !== null && valB !== undefined && String(valA) !== String(valB)) {
          if (!fieldResolutions || fieldResolutions[field] === undefined) {
            throw new BadRequestException({
              errorCode: ErrorCode.MERGE_CONFLICT_UNRESOLVED,
              message: `Unresolved material field conflict on '${field}'. Explicit field resolution is required.`,
            });
          }
        }
      }

      // 4. One account at most (DUP-FR-005 / DUP_5005). An account is joined to a record by
      // user_accounts.person_id, by the record's claimed_user_id, or by both.
      const linked = await client.query(
        familySqlScopeEnabled() ? `SELECT u.id,u.person_id FROM user_accounts u WHERE u.person_id IN ($1,$2) OR EXISTS(SELECT 1 FROM family_memberships m WHERE m.account_id=u.id AND m.person_id IN ($1,$2)) ORDER BY u.id FOR UPDATE` : 'SELECT id, person_id FROM user_accounts WHERE person_id IN ($1, $2) ORDER BY id FOR UPDATE',
        [survivingPersonId, mergedPersonId],
      );
      const accounts = new Set<string>(
        [...linked.rows.map((u) => u.id), survivingRecord.claimed_user_id, mergedRecord.claimed_user_id].filter(Boolean),
      );
      if (accounts.size > 1) {
        throw new BadRequestException({
          errorCode: ErrorCode.CANNOT_MERGE_CLAIMED_PERSONS,
          message: 'These two records belong to two different accounts, so they cannot be merged (DUP_5005).',
        });
      }

      // A record emptied on a person's request stays empty, and its fuller twin is not folded into it or it into them.
      if (survivingRecord.privacy_redacted_at || mergedRecord.privacy_redacted_at) {
        throw new ConflictException({
          errorCode: 'CANNOT_MERGE_REMOVED_RECORD',
          message: 'One of these records was removed at the person’s request, so it cannot be merged.',
        });
      }
      // A record can have one open "this is me" at a time, and which of two is right is not for a merge to say.
      const openClaims = await client.query(
        'SELECT target_person_id FROM profile_claims WHERE target_person_id IN ($1, $2) AND status = ANY($3::text[]) ORDER BY id FOR UPDATE',
        [survivingPersonId, mergedPersonId, OPEN_CLAIM_STATUSES],
      );
      if (new Set(openClaims.rows.map((c) => c.target_person_id)).size > 1) {
        throw new ConflictException({
          errorCode: 'CANNOT_MERGE_OPEN_CLAIMS',
          message: 'Both records have an open “this is me” request. Decide one of them first, then merge.',
        });
      }

      // Family branches that start from these records: refused before anything changes, or joined.
      const branches = await mergeBranches(client, this.linkRepo,
        { from: mergedPersonId, to: survivingPersonId, familyId: survivingRecord.family_id, actorId: actor.id });
      if (branches.refusal) throw new ConflictException(branches.refusal);
      if (branches.join) {
        if (!this.branches) throw new ConflictException({ errorCode: 'MERGE_NEEDS_BRANCH_ADMIN', message: 'This merge needs the help of a branch admin.' });
        const { familyId, branchId, intoBranchId } = branches.join;
        await this.branches.joinOpen(client, { accountId: actor.id, familyId }, branchId, intoBranchId);
      }

      // 5. Pre-merge snapshots for immutable audit record
      const [namesA, namesB] = await Promise.all([
        this.personRepo.findNamesByPersonId(survivingPersonId, client),
        this.personRepo.findNamesByPersonId(mergedPersonId, client),
      ]);

      const auditSnapshot = {
        action: 'DUPLICATE_MERGE',
        justificationReason,
        survivingPersonBefore: { ...survivingRecord, names: namesA },
        mergedPersonBefore: { ...mergedRecord, names: namesB },
        fieldResolutions: fieldResolutions || {},
        mergedAt: new Date().toISOString(),
      };

      // 6. Apply field resolutions to surviving person
      const resolvedFields: Record<string, any> = {};
      if (fieldResolutions) {
        for (const [k, v] of Object.entries(fieldResolutions)) {
          if (allowedUpdates.includes(k) && v !== undefined) {
            resolvedFields[k] = v;
          }
        }
      }

      // What only the other record knows, its narrower privacy choices and a child's protection.
      const columns = mergedPersonColumns(survivingRecord, mergedRecord, resolvedFields);
      if (!columns) {
        throw new BadRequestException({
          errorCode: ErrorCode.MERGE_CONFLICT_UNRESOLVED,
          message: 'The birth and death dates of these two records contradict each other. Choose the correct ones first.',
        });
      }

      // The claim goes with the record that stays. An account may claim only one record at a time, so the record
      // that goes lets it go first.
      await allowSeveralFamiliesInTx(client);
      if (mergedRecord.is_claimed || mergedRecord.claimed_user_id) {
        resolvedFields.is_claimed = true;
        if (mergedRecord.claimed_user_id) resolvedFields.claimed_user_id = mergedRecord.claimed_user_id;
        await client.query('UPDATE persons SET claimed_user_id = NULL, is_claimed = FALSE WHERE id = $1', [mergedPersonId]);
      }

      // Update surviving record
      try {
        await this.personRepo.updatePerson(survivingPersonId, resolvedFields, undefined, survivingRecord.version, client);
      } catch (error) {
        rethrowSeveralFamiliesGuardError(error);
      }

      await writeMergedColumns(client, { from: mergedPersonId, to: survivingPersonId }, columns);

      // Transfer account linkage in user_accounts table
      const moved = await client.query('UPDATE user_accounts SET person_id = $1 WHERE person_id = $2 RETURNING id', [survivingPersonId, mergedPersonId]);
      for (const account of moved.rows) await startMembership(client, account.id, survivingPersonId);

      if (familySqlScopeEnabled()) {
        try {
          await client.query('UPDATE family_memberships SET person_id=$1,updated_at=NOW() WHERE person_id=$2', [survivingPersonId,mergedPersonId]);
        } catch (error) {
          rethrowSeveralFamiliesGuardError(error);
        }
      }

      // 7. Migrate relationships (parents, children, spouses)
      const linkMigration = await this.linkRepo.migrateLinksForMerge(mergedPersonId, survivingPersonId, client);

      // 8. Re-verify graph acyclicity
      const survivingParents = await this.linkRepo.getParentsByChildId(survivingPersonId, client);
      for (const sp of survivingParents) {
        const isCycle = await this.linkRepo.checkWouldCreateCycle(sp.parent_id, survivingPersonId, client);
        if (isCycle) {
          throw new BadRequestException({
            errorCode: ErrorCode.DUPLICATE_MERGE_CYCLE,
            message: 'Merge operation aborted: resulting graph contains an ancestry cycle (DUP_5003)',
          });
        }
      }

      // The moved children may lead back up through a record of the survivor in a joined family.
      if (familyCommonAncestorEnabled() && await this.linkRepo.isOwnAncestor(survivingPersonId, client)) {
        throw new BadRequestException({
          errorCode: ErrorCode.DUPLICATE_MERGE_CYCLE,
          message: 'Merge operation aborted: resulting graph contains an ancestry cycle (DUP_5003)',
        });
      }

      // The joined record's relatives may have been numbered from another tree.
      await alignLinks(client, { personId: survivingPersonId });

      // 9. Preserve merged person names as non-primary aliases on surviving person (migration 005)
      for (const name of namesB) {
        const existsExact = namesA.some((nA) => nA.language === name.language && nA.full_name === name.full_name);
        if (!existsExact) {
          const keys = personNameKeyColumns(name.full_name);
          await client.query(
            `INSERT INTO person_names (person_id, language, first_name, middle_name, last_name, full_name, is_primary, name_key, phonetic_key, name_key_version, source)
             SELECT $1, $2, $3, $4, $5, $6, FALSE, $7, $8, $9, source FROM person_names WHERE id = $10`,
            [survivingPersonId, name.language, name.first_name, name.middle_name || null, name.last_name, name.full_name, keys.nameKey, keys.phoneticKey, keys.version, name.id],
          );
        }
      }

      // 10. Transfer profile claims and change requests
      const claimsRes = await client.query(
        'UPDATE profile_claims SET target_person_id = $1 WHERE target_person_id = $2 RETURNING id',
        [survivingPersonId, mergedPersonId],
      );
      const reqsRes = await client.query(
        'UPDATE genealogy_change_requests SET target_person_id = $1 WHERE target_person_id = $2 RETURNING id',
        [survivingPersonId, mergedPersonId],
      );

      // Everything else that points at the record that goes (PERSON_REFERENCES).
      const account = [...accounts][0];
      const survivorHad = survivingRecord.claimed_user_id === account
        || linked.rows.some((u) => u.id === account && u.person_id === survivingPersonId);
      await moveRecordsForMerge(client, {
        from: mergedPersonId, to: survivingPersonId, actorId: actor.id, account,
        accountMoved: Boolean(account) && !survivorHad,
      });

      // 11. Soft-archive merged person record with canonical reference (GEN-FR-017, DUP-FR-008)
      await this.personRepo.archivePerson(mergedPersonId, `MERGED_INTO:${survivingPersonId}`, client);

      // Flatten existing canonical redirect chains pointing to mergedPersonId
      await client.query(
        "UPDATE persons SET archive_reason = $1 WHERE archive_reason = $2",
        [`MERGED_INTO:${survivingPersonId}`, `MERGED_INTO:${mergedPersonId}`],
      );

      // 12. Record merge entry in duplicate_merges table
      await this.duplicateRepo.recordMerge(
        survivingPersonId,
        mergedPersonId,
        auditSnapshot,
        actor.id,
        client,
      );

      // 13. Update candidate queue status to MERGED
      await this.duplicateRepo.markCandidatesAsMerged(mergedPersonId, client);

      // 14. Record durable audit outbox intent in same transaction
      await this.auditOutboxRepo.recordAuditIntent(
        {
          actorId: actor.id,
          actorRole: highestRole(actor.roles, Role.SUPER_ADMIN),
          ipAddress: actor.ipAddress || '127.0.0.1',
          userAgent: actor.userAgent || 'system',
          action: 'GENEALOGY_MERGE_DUPLICATE',
          entityType: 'person',
          entityId: survivingPersonId,
          oldValue: { mergedPersonId, version: mergedRecord.version },
          newValue: { survivingPersonId, auditSnapshot },
        },
        client,
      );

      return {
        canonicalPersonId: survivingPersonId,
        mergedPersonId,
        migratedParentLinksCount: linkMigration.parentsMigrated,
        migratedChildLinksCount: linkMigration.childrenMigrated,
        migratedSpouseLinksCount: linkMigration.spousesMigrated,
        migratedClaimsCount: claimsRes.rowCount || 0,
        migratedRequestsCount: reqsRes.rowCount || 0,
        executedAt: new Date().toISOString(),
      };
    };

    if (externalClient) {
      return runMergeLogic(externalClient);
    }
    return this.db.transaction(runMergeLogic);
  }

  private async loadSummary(personId: string, viewer?: ViewerContext): Promise<PersonSummaryDto | null> {
    const person = await this.personRepo.findById(personId, true);
    if (!person) return null;
    const [names, branchRes] = await Promise.all([
      this.personRepo.findNamesByPersonId(personId),
      person.branch_id
        ? this.db.query('SELECT name_nepali FROM branches WHERE id = $1', [person.branch_id])
        : Promise.resolve({ rows: [] }),
    ]);
    const nameNe = names.find((n) => n.language === 'ne')?.full_name || names[0]?.full_name || 'अज्ञात';
    const nameEn = names.find((n) => n.language === 'en')?.full_name || names[0]?.full_name || 'Unknown';

    const summary: PersonSummaryDto = {
      id: person.id,
      primaryNameNepali: nameNe,
      primaryNameEnglish: nameEn,
      gender: person.gender,
      livingStatus: person.living_status,
      generation: person.generation,
      branchId: person.branch_id || undefined,
      branchName: branchRes.rows[0]?.name_nepali || undefined,
      birthYearBs: person.birth_year_bs,
      deathYearBs: person.death_year_bs,
      isClaimed: person.is_claimed,
      isArchived: person.is_archived,
      version: person.version,
    };

    return this.privacyEngine.filterPersonSummary(summary, viewer);
  }

  /** A relative of a compared record, left out when the viewer may not see them. */
  private async loadRelative(personId: string, viewer?: ViewerContext): Promise<PersonSummaryDto | null> {
    const person = await this.personRepo.findById(personId, true);
    if (!person || !this.privacyEngine.isRecordVisible(person, viewer)) return null;
    return this.loadSummary(personId, viewer);
  }

  private async loadDetail(personId: string, viewer?: ViewerContext): Promise<PersonDetailDto | null> {
    const person = await this.personRepo.findById(personId, true);
    if (!person) return null;

    const [names, parentLinks, childLinks, spouseLinks, branchRes] = await Promise.all([
      this.personRepo.findNamesByPersonId(personId),
      this.linkRepo.getParentsByChildId(personId),
      this.linkRepo.getChildrenByParentId(personId),
      this.linkRepo.getSpousesByPersonId(personId),
      person.branch_id
        ? this.db.query('SELECT name_nepali FROM branches WHERE id = $1', [person.branch_id])
        : Promise.resolve({ rows: [] }),
    ]);

    const nameNe = names.find((n) => n.language === 'ne')?.full_name || names[0]?.full_name || 'अज्ञात';
    const nameEn = names.find((n) => n.language === 'en')?.full_name || names[0]?.full_name || 'Unknown';

    const parents = await Promise.all(
      parentLinks.map(async (pl) => ({
        id: pl.id,
        personId: pl.parent_id,
        parentType: pl.parent_type,
        person: (await this.loadRelative(pl.parent_id, viewer))!,
      })),
    );

    const children = await Promise.all(
      childLinks.map(async (cl) => ({
        id: cl.id,
        personId: cl.child_id,
        parentType: cl.parent_type,
        person: (await this.loadRelative(cl.child_id, viewer))!,
      })),
    );

    const spouses = await Promise.all(
      spouseLinks.map(async (sl) => ({
        id: sl.id,
        spousePersonId: sl.spouse_id,
        status: sl.status,
        marriageDateBs: sl.marriage_date_bs,
        person: (await this.loadRelative(sl.spouse_id, viewer))!,
      })),
    );

    const detail: PersonDetailDto = {
      id: person.id,
      primaryNameNepali: nameNe,
      primaryNameEnglish: nameEn,
      gender: person.gender,
      livingStatus: person.living_status,
      generation: person.generation,
      branchId: person.branch_id || undefined,
      branchName: branchRes.rows[0]?.name_nepali || undefined,
      birthYearBs: person.birth_year_bs,
      birthDateBs: person.birth_date_bs,
      birthDateAd: isoDay(person.birth_date_ad) ?? undefined,
      birthPlace: person.birth_place,
      deathYearBs: person.death_year_bs,
      deathDateBs: person.death_date_bs,
      deathDateAd: isoDay(person.death_date_ad) ?? undefined,
      deathPlace: person.death_place,
      gotra: person.gotra,
      kuldevata: person.kuldevata,
      moolGhar: person.mool_ghar,
      currentAddress: person.current_address,
      occupation: person.occupation,
      education: person.education,
      biography: person.biography,
      isClaimed: person.is_claimed,
      claimedByUserId: person.claimed_user_id,
      isArchived: person.is_archived,
      version: person.version,
      isMinorProtected: person.is_minor_protected,
      names: names.map((n) => ({
        language: n.language,
        firstName: n.first_name,
        middleName: n.middle_name,
        lastName: n.last_name,
        fullName: n.full_name,
        isPrimary: n.is_primary,
      })),
      privacy: {
        phoneVisibility: person.phone_visibility,
        addressVisibility: person.address_visibility,
        dobVisibility: person.dob_visibility,
        profileVisibility: person.profile_visibility,
      },
      parents: parents.filter((p) => p.person !== null),
      spouses: spouses.filter((s) => s.person !== null),
      children: children.filter((c) => c.person !== null),
    };

    return this.privacyEngine.filterPersonDetail(detail, viewer);
  }
}
