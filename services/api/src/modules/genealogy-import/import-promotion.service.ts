import { endRequestsWithoutPlace } from '../../database/repositories/family-code-ended';
import { ConflictException, ForbiddenException, Inject, Injectable } from '@nestjs/common';
import { randomUUID } from 'crypto';
import { PoolClient } from 'pg';
import {
  GenealogyImportPayload,
  GenealogyImportPromotionResult,
  GenealogyImportPromotionStatus,
  GenealogyImportReport,
  GenealogyImportRollbackBlockers,
  GenealogyImportRollbackResult,
} from '@kashyap/contracts';
import { allowedFields, textField } from '../../common/validation/request-fields';
import { DatabaseService } from '../../database/database.service';
import { survivorsOf } from '../../database/repositories/person-merge';
import { familyOfBranchSql, familyOfPersonSql } from '../../database/repositories/families';
import { alignLinks } from '../../database/repositories/generations';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { personNameKeyColumns } from '../../database/repositories/name-keys';
import { APP_CONFIG, AppConfig } from '../../platform/config/app-config';
import { isMinorProtectedOnCreate } from '../genealogy';
import { GenealogyImportService, computeDecisionsHash } from './genealogy-import.service';
import { openImportContacts } from './import-contact-storage';
import {
  ROLLBACK_WINDOW_DAYS,
  StoredPromotionState,
  assertSeparatePeople,
  isPromotionAllowed,
  nextPromotionState,
  rollbackWindowOpen,
} from './import-promotion-state';
import { isOrdinarySpouseUnion } from './import-validation';

interface BatchRow { id: string; branch_id: string; source_hash: string; payload: unknown }
interface PromotionRow {
  batch_id: string;
  state: StoredPromotionState;
  reviewed_run_id: string;
  steward_id: string;
  steward_at: string;
  approver_id: string | null;
  approved_at: string | null;
  promoted_at: string | null;
  rollback_deadline: string | null;
  rolled_back_at: string | null;
}
interface RunRow { id: string; report: GenealogyImportReport }

const UNAVAILABLE = 'Import promotion is not available';
/** Payload sections that have no live home yet; the validator already blocks them, this is the second lock. */
const NOT_PROMOTABLE_SECTIONS = ['privateContacts', 'residences', 'claims', 'branches', 'evidenceSources'] as const;

/**
 * GEN-14 / RG-03 / FAMILY-IMPORT-2:
 * Step 1 (review): Branch Admin of the batch branch, OR a Super Admin (single-branch families).
 * Step 2 (approve): A different Super Admin (never the same person who did step 1).
 * Promotion: one transaction, set-based bulk SQL, BS dates stored as self_reported without conversion,
 * ordinary spouse links promoted as CURRENT/VERIFIED/import, notes never published on person,
 * minor protection reused from genealogy.
 * Rollback: 30-day per-batch undo removing created parent links, spouse links, and archiving created persons.
 * Audit payloads carry ids, hashes and counts only — never names, dates, notes or contacts.
 */
@Injectable()
export class GenealogyImportPromotionService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditOutboxRepository,
    private readonly imports: GenealogyImportService,
    @Inject(APP_CONFIG) private readonly config: AppConfig,
  ) {}

  private requireSwitch(): void {
    if (!this.config.importPromotion.enabled) throw new ForbiddenException(UNAVAILABLE);
  }

  private async evidence(tx: PoolClient, userId: string, batchId: string, action: string, data: Record<string, unknown>): Promise<void> {
    await this.audit.recordAuditIntent({ action, entityType: 'GENEALOGY_IMPORT', entityId: batchId, actorId: userId, newValue: data }, tx);
  }

  private checkHash(body: { sourceHash?: unknown }, batch: BatchRow): void {
    if (body.sourceHash !== batch.source_hash) throw new ConflictException('Source changed; select and review its retained hash');
  }

  private async latestRun(tx: PoolClient, batchId: string): Promise<RunRow | undefined> {
    return (await tx.query<RunRow>('SELECT id, report FROM genealogy_import_runs WHERE batch_id = $1 ORDER BY sequence DESC LIMIT 1', [batchId])).rows[0];
  }

  private async currentDecisionsSummary(tx: PoolClient, batchId: string) {
    const decisions = await this.imports.loadDecisions(tx, batchId);
    const decisionsHash = computeDecisionsHash(
      decisions.map((d) => ({ sourceId: d.source_id, decision: d.decision, targetPersonId: d.target_person_id })),
    );
    return {
      decisionsCount: decisions.length,
      sameDecisionsCount: decisions.filter((d) => d.decision === 'SAME').length,
      differentDecisionsCount: decisions.filter((d) => d.decision === 'DIFFERENT').length,
      decisionsHash,
    };
  }

  private runIsCurrentAndPassed(
    run: RunRow | undefined,
    batch: BatchRow,
    reviewedRunId: string | null,
    currentDecisionsHash: string,
  ): boolean {
    if (!run || run.id !== reviewedRunId || run.report.validationPassed !== true || run.report.sourceHash !== batch.source_hash) {
      return false;
    }
    if (run.report.decisionsHash && run.report.decisionsHash !== currentDecisionsHash) {
      return false;
    }
    return true;
  }

  private async promotionRow(tx: PoolClient, batchId: string): Promise<PromotionRow | undefined> {
    return (await tx.query<PromotionRow>('SELECT * FROM genealogy_import_promotions WHERE batch_id = $1 FOR UPDATE', [batchId])).rows[0];
  }

  private toStatus(
    batchId: string,
    row: PromotionRow | undefined,
    allowed: boolean,
    summary: { decisionsCount: number; sameDecisionsCount: number; differentDecisionsCount: number; unresolvedDuplicatesCount: number },
  ): GenealogyImportPromotionStatus {
    return {
      batchId,
      state: row?.state ?? 'NOT_STARTED',
      promotionAllowed: allowed,
      reviewedRunId: row?.reviewed_run_id ?? null,
      stewardId: row?.steward_id ?? null,
      stewardAt: row?.steward_at ?? null,
      approverId: row?.approver_id ?? null,
      approvedAt: row?.approved_at ?? null,
      promotedAt: row?.promoted_at ?? null,
      rollbackDeadline: row?.rollback_deadline ?? null,
      rolledBackAt: row?.rolled_back_at ?? null,
      decisionsCount: summary.decisionsCount,
      sameDecisionsCount: summary.sameDecisionsCount,
      differentDecisionsCount: summary.differentDecisionsCount,
      unresolvedDuplicatesCount: summary.unresolvedDuplicatesCount,
    };
  }

  async status(userId: string, batchId: string): Promise<GenealogyImportPromotionStatus> {
    this.requireSwitch();
    return this.db.transaction(async (tx) => {
      // Returns 404 if batch does not exist or belongs to another branch (never leaks cross-branch batches).
      const { batch } = await this.imports.batchForActor(tx, userId, batchId);
      const row = await this.promotionRow(tx, batchId);
      const latest = await this.latestRun(tx, batchId);
      const decSummary = await this.currentDecisionsSummary(tx, batchId);
      const unresolvedDuplicatesCount = latest
        ? latest.report.issues.filter((i) => i.code === 'TARGET_NAME_DUPLICATE_CANDIDATE').length
        : 0;
      const allowed = isPromotionAllowed({
        state: row?.state ?? null,
        switchOn: this.config.importPromotion.enabled,
        reviewedRunIsCurrentAndPassed: this.runIsCurrentAndPassed(latest, batch, row?.reviewed_run_id ?? null, decSummary.decisionsHash),
      });
      return this.toStatus(batchId, row, allowed, { ...decSummary, unresolvedDuplicatesCount });
    });
  }

  async review(userId: string, batchId: string, body: unknown): Promise<GenealogyImportPromotionStatus> {
    this.requireSwitch();
    return this.db.transaction(async (tx) => {
      // Branch Admin of this branch OR Super Admin may perform step 1 (never reveals other branch batches).
      const { batch } = await this.imports.batchForActor(tx, userId, batchId);
      allowedFields(body, ['sourceHash']);
      this.checkHash(body as { sourceHash?: unknown }, batch);
      const run = await this.latestRun(tx, batchId);
      const decSummary = await this.currentDecisionsSummary(tx, batchId);
      if (
        !run ||
        run.report.validationPassed !== true ||
        run.report.sourceHash !== batch.source_hash ||
        (run.report.decisionsHash && run.report.decisionsHash !== decSummary.decisionsHash)
      ) {
        throw new ConflictException('Batch validation is stale or failed; run a new dry run');
      }
      const current = await this.promotionRow(tx, batchId);
      nextPromotionState(current?.state ?? null, 'REVIEW');
      const saved = (
        await tx.query<PromotionRow>(
          `INSERT INTO genealogy_import_promotions(batch_id,state,reviewed_run_id,steward_id)
           VALUES($1,'STEWARD_REVIEWED',$2,$3)
           ON CONFLICT(batch_id) DO UPDATE SET
             state='STEWARD_REVIEWED',
             reviewed_run_id=$2,
             steward_id=$3,
             steward_at=clock_timestamp(),
             approver_id=NULL,
             approved_at=NULL
           RETURNING *`,
          [batchId, run.id, userId],
        )
      ).rows[0];
      await this.evidence(tx, userId, batchId, 'GENEALOGY_IMPORT_PROMOTION_REVIEWED', {
        runId: run.id,
        sourceHash: batch.source_hash,
        decisionsHash: decSummary.decisionsHash,
      });
      return this.toStatus(batchId, saved, false, { ...decSummary, unresolvedDuplicatesCount: 0 });
    });
  }

  async approve(userId: string, batchId: string, body: unknown): Promise<GenealogyImportPromotionStatus> {
    this.requireSwitch();
    return this.db.transaction(async (tx) => {
      await this.imports.authorize(userId, tx);
      const batch = await this.imports.batch(tx, batchId);
      allowedFields(body, ['sourceHash']);
      this.checkHash(body as { sourceHash?: unknown }, batch);
      const current = await this.promotionRow(tx, batchId);
      nextPromotionState(current?.state ?? null, 'APPROVE');
      if (!current) throw new ConflictException('Action is not available in the current promotion state');
      assertSeparatePeople(current.steward_id, userId);
      const decSummary = await this.currentDecisionsSummary(tx, batchId);
      if (!this.runIsCurrentAndPassed(await this.latestRun(tx, batchId), batch, current.reviewed_run_id, decSummary.decisionsHash)) {
        throw new ConflictException('Batch validation is stale or failed; run a new dry run and review again');
      }
      const saved = (
        await tx.query<PromotionRow>(
          `UPDATE genealogy_import_promotions SET state='APPROVED', approver_id=$2, approved_at=clock_timestamp() WHERE batch_id=$1 RETURNING *`,
          [batchId, userId],
        )
      ).rows[0];
      await this.evidence(tx, userId, batchId, 'GENEALOGY_IMPORT_PROMOTION_APPROVED', {
        runId: current.reviewed_run_id,
        sourceHash: batch.source_hash,
        decisionsHash: decSummary.decisionsHash,
      });
      return this.toStatus(batchId, saved, true, { ...decSummary, unresolvedDuplicatesCount: 0 });
    });
  }

  /** One transaction, set-based bulk writes: either the whole family and its mapping exist, or nothing does. */
  async promote(userId: string, batchId: string, body: unknown): Promise<GenealogyImportPromotionResult> {
    this.requireSwitch();
    return this.db.transaction(async (tx) => {
      await this.imports.authorize(userId, tx);
      const batch = await this.imports.batch(tx, batchId);
      allowedFields(body, ['sourceHash']);
      this.checkHash(body as { sourceHash?: unknown }, batch);
      const current = await this.promotionRow(tx, batchId);
      nextPromotionState(current?.state ?? null, 'PROMOTE');
      if (!current) throw new ConflictException('Action is not available in the current promotion state');
      const decSummary = await this.currentDecisionsSummary(tx, batchId);
      if (!this.runIsCurrentAndPassed(await this.latestRun(tx, batchId), batch, current.reviewed_run_id, decSummary.decisionsHash)) {
        throw new ConflictException('Batch validation is stale or failed; run a new dry run and review again');
      }

      // Serialise with every other graph writer, then re-validate the exact snapshot we write into.
      await tx.query("SELECT pg_advisory_xact_lock(hashtext('kashyap_lineage_graph'))");
      // Hold the family row FOR SHARE so a concurrent privacy switch cannot commit before the links are written.
      await tx.query(
        'SELECT id FROM families WHERE id = (SELECT family_id FROM branches WHERE id = $1) FOR SHARE',
        [batch.branch_id],
      );
      // Lock every existing record this batch maps onto BEFORE reading it: a claim approved meanwhile (claims do not
      // take the graph lock) must either be seen by the report or wait until the links are written.
      const existingTargetIds = Array.from(
        new Set([
          ...(await this.imports.loadDecisions(tx, batchId)).filter((d) => d.decision === 'SAME').map((d) => d.target_person_id),
          ...((batch.payload as GenealogyImportPayload).persons ?? []).map((p) => p.targetPersonId),
        ].filter((v): v is string => Boolean(v)).map((v) => v.toLowerCase())),
      );
      if (existingTargetIds.length > 0) {
        await tx.query('SELECT id FROM persons WHERE id = ANY($1::uuid[]) FOR SHARE', [existingTargetIds]);
      }
      const { report, sameTargets } = await this.imports.buildReportDetailed(tx, batchId, batch);
      if (!report.validationPassed) {
        throw new ConflictException('Batch validation is stale or failed; run a new dry run and review again');
      }
      const payload = openImportContacts(batch.payload as GenealogyImportPayload, batch.source_hash);
      for (const section of NOT_PROMOTABLE_SECTIONS) {
        const value = payload[section];
        if (Array.isArray(value) && value.length > 0) {
          throw new ConflictException('Batch contains sections that cannot be promoted yet');
        }
      }
      for (const u of payload.unions ?? []) {
        if (!isOrdinarySpouseUnion(u)) {
          throw new ConflictException('Batch contains union claims that cannot be promoted yet');
        }
      }

      const personIds = new Map<string, string>();
      const personRows: Array<{
        id: string;
        branchId: string;
        generation: number | null;
        gender: string;
        livingStatus: string;
        birthDateAd: string | null;
        deathDateAd: string | null;
        birthDateBs: string | null;
        birthYearBs: number | null;
        deathDateBs: string | null;
        deathYearBs: number | null;
        birthSource: string;
        isMinorProtected: boolean;
        createdBy: string;
      }> = [];
      const nameRows: Array<{
        personId: string;
        language: string;
        fullName: string;
        nameKey: string;
        phoneticKey: string;
        nameKeyVersion: string;
      }> = [];
      const entityRows: Array<{
        batchId: string;
        kind: 'PERSON' | 'PARENT_LINK' | 'SPOUSE_LINK';
        sourceId: string;
        entityId: string;
        created: boolean;
      }> = [];

      let mappedTargets = 0;
      for (const p of payload.persons) {
        const existingId = p.targetPersonId?.toLowerCase() ?? sameTargets.get(p.sourceId);
        if (existingId) {
          // Existing person is never modified, merged, or overwritten.
          personIds.set(p.sourceId, existingId);
          entityRows.push({ batchId, kind: 'PERSON', sourceId: p.sourceId, entityId: existingId, created: false });
          mappedTargets++;
          continue;
        }
        const id = randomUUID();
        const birthDateAd = p.birth?.calendar === 'AD' && p.birth.precision === 'EXACT' ? p.birth.value : null;
        const deathDateAd = p.death?.calendar === 'AD' && p.death.precision === 'EXACT' ? p.death.value : null;
        const birthDateBs = p.birth?.calendar === 'BS' && p.birth.precision === 'EXACT' ? p.birth.value : null;
        const birthYearBs = p.birth?.calendar === 'BS' && /^\d{4}/.test(p.birth.value) ? Number(p.birth.value.slice(0, 4)) : null;
        const deathDateBs = p.death?.calendar === 'BS' && p.death.precision === 'EXACT' ? p.death.value : null;
        const deathYearBs = p.death?.calendar === 'BS' && /^\d{4}/.test(p.death.value) ? Number(p.death.value.slice(0, 4)) : null;
        const isMinorProtected = isMinorProtectedOnCreate({
          livingStatus: p.livingStatus,
          birthDateAd,
          birthDateBs,
          birthYearBs,
        });
        // BS dates are stored strictly as given, never converted, marked self_reported.
        // Notes (sourceMetadata.lineageNotes) stay with the batch payload and are NEVER written onto the person.
        personRows.push({
          id,
          branchId: payload.branchId,
          generation: p.generation,
          gender: p.gender,
          livingStatus: p.livingStatus,
          birthDateAd,
          deathDateAd,
          birthDateBs,
          birthYearBs,
          deathDateBs,
          deathYearBs,
          birthSource: 'self_reported',
          isMinorProtected,
          createdBy: userId,
        });

        const neKeys = personNameKeyColumns(p.nameNepali);
        nameRows.push({
          personId: id,
          language: 'ne',
          fullName: p.nameNepali,
          nameKey: neKeys.nameKey,
          phoneticKey: neKeys.phoneticKey,
          nameKeyVersion: neKeys.version,
        });
        if (p.nameEnglish) {
          const enKeys = personNameKeyColumns(p.nameEnglish);
          nameRows.push({
            personId: id,
            language: 'en',
            fullName: p.nameEnglish,
            nameKey: enKeys.nameKey,
            phoneticKey: enKeys.phoneticKey,
            nameKeyVersion: enKeys.version,
          });
        }
        personIds.set(p.sourceId, id);
        entityRows.push({ batchId, kind: 'PERSON', sourceId: p.sourceId, entityId: id, created: true });
      }

      if (personRows.length > 0) {
        await tx.query(
          `INSERT INTO persons(
             id, branch_id, generation, gender, living_status,
             birth_date_ad, death_date_ad, birth_date_bs, birth_year_bs, death_date_bs, death_year_bs,
             birth_source, is_minor_protected,
             phone_visibility, address_visibility, dob_visibility, profile_visibility,
             created_via, created_by, updated_by, family_id
           )
           SELECT
             r.id, r."branchId", r.generation, r.gender, r."livingStatus",
             r."birthDateAd"::date, r."deathDateAd"::date, r."birthDateBs", r."birthYearBs", r."deathDateBs", r."deathYearBs",
             r."birthSource", r."isMinorProtected",
             'PRIVATE', 'PRIVATE', 'PRIVATE', 'VERIFIED_COMMUNITY',
             'import', r."createdBy", r."createdBy", ${familyOfBranchSql('r."branchId"')}
           FROM jsonb_to_recordset($1::jsonb) AS r(
             id uuid, "branchId" uuid, generation int, gender text, "livingStatus" text,
             "birthDateAd" text, "deathDateAd" text, "birthDateBs" text, "birthYearBs" int,
             "deathDateBs" text, "deathYearBs" int, "birthSource" text, "isMinorProtected" boolean, "createdBy" uuid
           )`,
          [JSON.stringify(personRows)],
        );
      }

      if (nameRows.length > 0) {
        await tx.query(
          `INSERT INTO person_names(person_id, language, first_name, last_name, full_name, is_primary, name_key, phonetic_key, name_key_version)
           SELECT r."personId", r.language, r."fullName", '', r."fullName", TRUE, r."nameKey", r."phoneticKey", r."nameKeyVersion"
             FROM jsonb_to_recordset($1::jsonb) AS r(
               "personId" uuid, language text, "fullName" text, "nameKey" text, "phoneticKey" text, "nameKeyVersion" text
             )`,
          [JSON.stringify(nameRows)],
        );
      }

      // Prepare & bulk-insert parent links.
      const parentSourceById = new Map<string, string>();
      const parentInput: Array<{ id: string; parentId: string; childId: string; parentType: string; createdBy: string }> = [];
      for (const link of payload.parentLinks) {
        const parentId = personIds.get(link.parentSourceId);
        const childId = personIds.get(link.childSourceId);
        if (!parentId || !childId) {
          throw new ConflictException('Batch validation is stale or failed; run a new dry run and review again');
        }
        const id = randomUUID();
        parentSourceById.set(id, link.sourceId);
        parentInput.push({ id, parentId, childId, parentType: link.type, createdBy: userId });
      }
      let createdParentLinks = 0;
      if (parentInput.length > 0) {
        const insertedParents = (
          await tx.query<{ id: string }>(
            `INSERT INTO parent_links(id, parent_id, child_id, parent_type, confidence, trust, created_by, family_id)
             SELECT r.id, r."parentId", r."childId", r."parentType", 'VERIFIED', 'import', r."createdBy", ${familyOfPersonSql('r."parentId"')}
               FROM jsonb_to_recordset($1::jsonb) AS r(
                 id uuid, "parentId" uuid, "childId" uuid, "parentType" text, "createdBy" uuid
               )
             ON CONFLICT (parent_id, child_id) DO NOTHING
             RETURNING id`,
            [JSON.stringify(parentInput)],
          )
        ).rows;
        for (const r of insertedParents) {
          const sourceId = parentSourceById.get(r.id);
          if (sourceId) {
            entityRows.push({ batchId, kind: 'PARENT_LINK', sourceId, entityId: r.id, created: true });
            createdParentLinks++;
          }
        }
      }

      // Prepare & bulk-insert ordinary spouse links (status CURRENT, trust import, no ceremony or order claims).
      const spouseSourceById = new Map<string, string>();
      const spouseInput: Array<{ id: string; personId: string; spouseId: string; createdBy: string; provenance: string }> = [];
      const provenance = JSON.stringify({
        batchId,
        sourceHash: batch.source_hash,
        stewardId: current.steward_id,
        approverId: current.approver_id,
      });
      for (const u of payload.unions ?? []) {
        const a = personIds.get(u.partner1SourceId);
        const b = personIds.get(u.partner2SourceId);
        if (!a || !b) {
          throw new ConflictException('Batch validation is stale or failed; run a new dry run and review again');
        }
        const [personId, spouseId] = a < b ? [a, b] : [b, a];
        const id = randomUUID();
        spouseSourceById.set(id, u.sourceId);
        spouseInput.push({ id, personId, spouseId, createdBy: userId, provenance });
      }
      let createdSpouseLinks = 0;
      if (spouseInput.length > 0) {
        const insertedSpouses = (
          await tx.query<{ id: string }>(
            `INSERT INTO spouse_links(id, person_id, spouse_id, status, created_by, confidence, provenance, trust, family_id)
             SELECT r.id, r."personId", r."spouseId", 'CURRENT', r."createdBy", 'VERIFIED', r.provenance::jsonb, 'import', ${familyOfPersonSql('r."personId"')}
               FROM jsonb_to_recordset($1::jsonb) AS r(
                 id uuid, "personId" uuid, "spouseId" uuid, "createdBy" uuid, provenance text
               )
             ON CONFLICT (person_id, spouse_id) DO NOTHING
             RETURNING id`,
            [JSON.stringify(spouseInput)],
          )
        ).rows;
        for (const r of insertedSpouses) {
          const sourceId = spouseSourceById.get(r.id);
          if (sourceId) {
            entityRows.push({ batchId, kind: 'SPOUSE_LINK', sourceId, entityId: r.id, created: true });
            createdSpouseLinks++;
          }
        }
      }

      // The file's numbers may disagree with the links now that the two are joined to what was here.
      await alignLinks(tx, {
        parentLinkIds: entityRows.filter((e) => e.kind === 'PARENT_LINK').map((e) => e.entityId),
        spouseLinkIds: entityRows.filter((e) => e.kind === 'SPOUSE_LINK').map((e) => e.entityId),
      });

      if (entityRows.length > 0) {
        await tx.query(
          `INSERT INTO genealogy_import_entities(batch_id, kind, source_id, entity_id, created)
           SELECT r."batchId", r.kind, r."sourceId", r."entityId", r.created
             FROM jsonb_to_recordset($1::jsonb) AS r(
               "batchId" uuid, kind text, "sourceId" text, "entityId" uuid, created boolean
             )`,
          [JSON.stringify(entityRows)],
        );
      }

      const done = (
        await tx.query<PromotionRow>(
          `UPDATE genealogy_import_promotions
              SET state='PROMOTED', promoted_by=$2, promoted_at=clock_timestamp(),
                  rollback_deadline=clock_timestamp()+make_interval(days=>$3)
            WHERE batch_id=$1
            RETURNING *`,
          [batchId, userId, ROLLBACK_WINDOW_DAYS],
        )
      ).rows[0];
      await this.evidence(tx, userId, batchId, 'GENEALOGY_IMPORT_PROMOTED', {
        sourceHash: batch.source_hash,
        createdPersons: personRows.length,
        mappedTargets,
        createdParentLinks,
        createdSpouseLinks,
        decisionsHash: decSummary.decisionsHash,
      });
      return {
        batchId,
        state: 'PROMOTED',
        createdPersons: personRows.length,
        mappedTargets,
        createdParentLinks,
        createdSpouseLinks,
        rollbackDeadline: String(done.rollback_deadline),
      };
    });
  }

  /** Counts (never names) of later, non-import data that still depends on the batch's created people. */
  private async blockers(tx: PoolClient, personIds: string[], parentLinkIds: string[], spouseLinkIds: string[]): Promise<GenealogyImportRollbackBlockers> {
    const r = (
      await tx.query<Record<keyof GenealogyImportRollbackBlockers, string>>(
        `SELECT
          (SELECT count(*) FROM persons WHERE id=ANY($1::uuid[]) AND (is_claimed OR claimed_user_id IS NOT NULL)) AS "claimedPersons",
          (SELECT count(*) FROM profile_claims WHERE target_person_id=ANY($1::uuid[])) AS "profileClaims",
          (SELECT count(*) FROM person_link_invitations WHERE target_person_id=ANY($1::uuid[]))
            + (SELECT count(*) FROM relative_invitations WHERE target_person_id=ANY($1::uuid[]) OR inviter_person_id=ANY($1::uuid[])) AS "linkInvitations",
          (SELECT count(*) FROM link_requests WHERE parent_person_id=ANY($1::uuid[]) OR child_person_id=ANY($1::uuid[]) OR created_person_id=ANY($1::uuid[])) AS "linkRequests",
          (SELECT count(*) FROM parent_links WHERE (parent_id=ANY($1::uuid[]) OR child_id=ANY($1::uuid[])) AND NOT (id=ANY($2::uuid[])))
          + (SELECT count(*) FROM spouse_links WHERE (person_id=ANY($1::uuid[]) OR spouse_id=ANY($1::uuid[])) AND NOT (id=ANY($3::uuid[])))
          + (SELECT count(*) FROM family_joins WHERE a_ancestor_person_id=ANY($1::uuid[]) OR b_ancestor_person_id=ANY($1::uuid[])) AS "laterEdges",
          (SELECT count(*) FROM event_invitations WHERE invited_person_id=ANY($1::uuid[]))
          + (SELECT count(*) FROM event_rsvp_history WHERE invited_person_id=ANY($1::uuid[]))
          + (SELECT count(DISTINCT e.id) FROM calendar_events e JOIN calendar_audience_previews cap ON cap.id=e.audience_preview_id
              WHERE e.lifecycle_state='ACTIVE' AND EXISTS (SELECT 1 FROM unnest($1::uuid[]) AS p(id)
                WHERE cap.basis->'nodes' @> jsonb_build_array(jsonb_build_object('id',p.id::text)))) AS "eventReferences",
          (SELECT count(*) FROM notification_follows WHERE person_id=ANY($1::uuid[])) AS "follows"`,
        [personIds, parentLinkIds, spouseLinkIds],
      )
    ).rows[0];
    return {
      claimedPersons: Number(r.claimedPersons),
      profileClaims: Number(r.profileClaims),
      linkInvitations: Number(r.linkInvitations),
      linkRequests: Number(r.linkRequests),
      laterEdges: Number(r.laterEdges),
      eventReferences: Number(r.eventReferences),
      follows: Number(r.follows),
    };
  }

  /**
   * Edges first (their deletes fire the E3-6 cascade), then created persons are archived, not deleted.
   * Existing persons mapped via targetPersonId or SAME are never touched.
   */
  async rollback(userId: string, batchId: string, body: unknown): Promise<GenealogyImportRollbackResult> {
    this.requireSwitch();
    return this.db.transaction(async (tx) => {
      await this.imports.authorize(userId, tx);
      const batch = await this.imports.batch(tx, batchId);
      allowedFields(body, ['sourceHash', 'reason']);
      const input = body as { sourceHash?: unknown; reason?: unknown };
      this.checkHash(input, batch);
      const reason = textField(input.reason, 'Rollback reason', 1000, 10);
      const current = await this.promotionRow(tx, batchId);
      nextPromotionState(current?.state ?? null, 'ROLLBACK');
      if (!current || !rollbackWindowOpen(current.rollback_deadline, new Date())) {
        throw new ConflictException('The rollback window for this batch has closed');
      }
      await tx.query("SELECT pg_advisory_xact_lock(hashtext('kashyap_lineage_graph'))");
      const ids = async (kind: string): Promise<string[]> =>
        (await tx.query<{ entity_id: string }>('SELECT entity_id FROM genealogy_import_entities WHERE batch_id=$1 AND kind=$2 AND created', [batchId, kind])).rows.map(
          (x) => x.entity_id,
        );
      const [persons, parentLinks, spouseLinks] = [await ids('PERSON'), await ids('PARENT_LINK'), await ids('SPOUSE_LINK')];
      // A merge takes this batch's links and records to another person's record; removing them would strip that one.
      if ((await survivorsOf(tx, persons)).size) {
        throw new ConflictException('Some people from this batch have since been merged with other records; it cannot be rolled back');
      }
      const blockers = await this.blockers(tx, persons, parentLinks, spouseLinks);
      if (Object.values(blockers).some((n) => n > 0)) {
        throw new ConflictException({
          statusCode: 409,
          error: 'Conflict',
          message: 'Later data depends on this batch; it cannot be rolled back',
          blockers,
        });
      }
      const removedParent = (await tx.query('DELETE FROM parent_links WHERE id=ANY($1::uuid[])', [parentLinks])).rowCount ?? 0;
      const removedSpouse = (await tx.query('DELETE FROM spouse_links WHERE id=ANY($1::uuid[])', [spouseLinks])).rowCount ?? 0;
      const archived =
        (
          await tx.query(
            `UPDATE persons SET is_archived=TRUE, archive_reason='GENEALOGY_IMPORT_ROLLBACK', updated_at=clock_timestamp(), updated_by=$2
              WHERE id=ANY($1::uuid[]) AND created_via='import' AND is_archived=FALSE`,
            [persons, userId],
          )
        ).rowCount ?? 0;
      await endRequestsWithoutPlace(tx, persons);
      await tx.query(
        `UPDATE genealogy_import_promotions SET state='ROLLED_BACK', rolled_back_by=$2, rolled_back_at=clock_timestamp() WHERE batch_id=$1`,
        [batchId, userId],
      );
      await this.evidence(tx, userId, batchId, 'GENEALOGY_IMPORT_ROLLED_BACK', {
        sourceHash: batch.source_hash,
        reason,
        archivedPersons: archived,
        removedParentLinks: removedParent,
        removedSpouseLinks: removedSpouse,
      });
      return { batchId, state: 'ROLLED_BACK', archivedPersons: archived, removedParentLinks: removedParent, removedSpouseLinks: removedSpouse };
    });
  }
}
