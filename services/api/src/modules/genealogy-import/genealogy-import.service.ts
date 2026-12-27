import { anyPrivateBranch, branchHidden, guardedAncestorsSql } from '../../database/repositories/branch-wall';
import { inFamilySql } from '../../database/repositories/families';
import { BadRequestException, ConflictException, ForbiddenException, Injectable, NotFoundException } from '@nestjs/common';
import { createHash } from 'crypto';
import { PoolClient } from 'pg';
import {
  GenealogyImportBatch,
  GenealogyImportDetail,
  GenealogyImportDuplicateCandidate,
  GenealogyImportDuplicateMatch,
  GenealogyImportIssue,
  GenealogyImportMatchDecision,
  GenealogyImportMatchDecisionValue,
  GenealogyImportPayload,
  GenealogyImportReport,
  GenealogyImportReportDuplicateMatch,
  GenealogyImportRun,
} from '@kashyap/contracts';
import { bsToAdApproved } from '@kashyap/localization';
import { requireCurrentSuperAdmin } from '../../common/authority/super-admin';
import { allowedFields, textField, uuid } from '../../common/validation/request-fields';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { todayInNepal } from '../profile';
import { reconcileSourceBranchHierarchy } from './import-branch-hierarchy';
import { openImportContacts, sealImportContacts } from './import-contact-storage';
import { validateImportPeers } from './import-peer-validation';
import { validateTargetFields } from './import-target-fields';
import { validateTargetGraph } from './import-target-graph';
import { importHash, isOrdinarySpouseUnion, MAX_IMPORT_PAYLOAD_BYTES, parseImportPayload, validateImport } from './import-validation';

export const VALIDATOR_VERSION = 'staging-16-family-import-v2';
export const CLAIMED_SAME_REFUSAL =
  'This person has already claimed their own record. A member must confirm new parent, child, or spouse links themselves, so this row cannot be linked as the same person here.';

const gates = [
  'APPROVED_FIELD_MAPPING',
  'ACCEPTED_SOURCE_EVIDENCE',
  'BRANCH_AUTHORITY_SAMPLING',
  'INDEPENDENT_PRIVACY_REVIEW',
  'DUPLICATE_RECONCILIATION',
  'TWO_ISOLATED_IMPORT_REHEARSALS',
  'BACKUP_AND_ROLLBACK_REHEARSAL',
  'PRODUCTION_WINDOW_APPROVAL',
  'DATA_STEWARD_REVIEW',
  'SUPER_ADMIN_APPROVAL',
];

export interface ImportActorAuthority {
  isSuperAdmin: boolean;
  branchIds: string[];
}

interface BatchRow {
  id: string;
  dataset_key: string;
  branch_id: string;
  source_hash: string;
  source_description: string;
  payload: unknown;
  created_by: string;
  created_at: string;
  person_count: number;
  parent_count: number;
}

interface MatchDecisionRow {
  source_id: string;
  decision: GenealogyImportMatchDecisionValue;
  target_person_id: string | null;
  decided_by: string;
  decided_at: string;
}

interface LivePersonSummary {
  id: string;
  branch_id: string;
  is_archived: boolean;
  generation: number | null;
  gender: string;
  living_status: string;
  birth_date_ad: string | null;
  death_date_ad: string | null;
  birth_date_bs: string | null;
  birth_year_bs: number | null;
  is_claimed: boolean;
  claimed_user_id: string | null;
  nepali_names: string[];
  english_names: string[];
  parent_names: string[];
}

interface ReportWithDecisions {
  report: GenealogyImportReport;
  sameTargets: Map<string, string>;
  decisionsHash: string;
}

function normalizeNameSqlExpr(expr: string): string {
  return `lower(btrim(regexp_replace(normalize(${expr}, NFKC), '[[:space:]]+', ' ', 'g')))`;
}

export function computeDecisionsHash(
  decisions: Array<{ sourceId: string; decision: GenealogyImportMatchDecisionValue; targetPersonId: string | null }>,
): string {
  const sorted = decisions
    .map((d) => ({ sourceId: d.sourceId, decision: d.decision, targetPersonId: d.targetPersonId?.toLowerCase() ?? null }))
    .sort((a, b) => (a.sourceId < b.sourceId ? -1 : a.sourceId > b.sourceId ? 1 : 0));
  return createHash('sha256').update(JSON.stringify(sorted)).digest('hex');
}

/** Approximate BS year ONLY for parent-child age gap checks. Never stored or returned. */
function comparableYearForGap(facts: {
  birthYearBs?: number | null;
  birthDateBs?: string | null;
  birthDateAd?: string | null;
}): number | null {
  if (facts.birthYearBs && Number.isInteger(facts.birthYearBs)) return facts.birthYearBs;
  if (facts.birthDateBs && /^\d{4}/.test(facts.birthDateBs)) return Number(facts.birthDateBs.slice(0, 4));
  if (facts.birthDateAd && /^\d{4}/.test(facts.birthDateAd)) return Number(facts.birthDateAd.slice(0, 4)) + 57;
  return null;
}

function personBirthFactsForGap(p: GenealogyImportPayload['persons'][number]): {
  birthYearBs: number | null;
  birthDateBs: string | null;
  birthDateAd: string | null;
} {
  if (!p.birth) return { birthYearBs: null, birthDateBs: null, birthDateAd: null };
  if (p.birth.calendar === 'BS') {
    const year = /^\d{4}/.test(p.birth.value) ? Number(p.birth.value.slice(0, 4)) : null;
    return { birthYearBs: year, birthDateBs: p.birth.precision === 'EXACT' ? p.birth.value : null, birthDateAd: null };
  }
  if (p.birth.calendar === 'AD' && p.birth.precision === 'EXACT') {
    return { birthYearBs: null, birthDateBs: null, birthDateAd: p.birth.value };
  }
  return { birthYearBs: null, birthDateBs: null, birthDateAd: null };
}

function isAgeGapOutOfRange(
  parentFacts: { birthYearBs: number | null; birthDateBs: string | null; birthDateAd: string | null },
  childFacts: { birthYearBs: number | null; birthDateBs: string | null; birthDateAd: string | null },
): boolean {
  // Exact AD comparison when both convert cleanly; otherwise comparable BS year bounds.
  const exactAd = (f: typeof parentFacts): string | null => {
    if (f.birthDateAd && /^\d{4}-\d{2}-\d{2}$/.test(f.birthDateAd)) return f.birthDateAd;
    if (f.birthDateBs && /^\d{4}-\d{2}-\d{2}$/.test(f.birthDateBs)) {
      const [y, m, d] = f.birthDateBs.split('-').map(Number);
      const conv = bsToAdApproved(y, m, d);
      return conv ? todayInNepal(conv) : null;
    }
    return null;
  };
  const pAd = exactAd(parentFacts);
  const cAd = exactAd(childFacts);
  if (pAd && cAd) {
    const cYear = Number(cAd.slice(0, 4));
    const cMd = cAd.slice(4);
    const min15 = `${String(cYear - 15).padStart(4, '0')}${cMd}`;
    const max60 = `${String(cYear - 60).padStart(4, '0')}${cMd}`;
    return pAd > min15 || pAd < max60;
  }
  const py = comparableYearForGap(parentFacts);
  const cy = comparableYearForGap(childFacts);
  if (py === null || cy === null) return false;
  const gap = cy - py;
  return gap < 15 || gap > 60;
}

@Injectable()
export class GenealogyImportService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditOutboxRepository,
  ) {}

  async authorize(userId: string, tx: PoolClient): Promise<void> {
    await requireCurrentSuperAdmin(tx, userId);
  }

  async actorAuthority(tx: PoolClient, userId: string): Promise<ImportActorAuthority> {
    const rows = (
      await tx.query<{ role: string; branch_id: string | null }>(
        `SELECT r.role, r.branch_id
           FROM user_accounts u
           JOIN user_roles r ON r.user_id = u.id AND r.role IN ('SUPER_ADMIN', 'BRANCH_ADMIN')
          WHERE u.id = $1
            AND u.is_active = TRUE
            AND u.is_suspended = FALSE
            AND u.deleted_at IS NULL
            AND (
              u.is_phone_verified = TRUE
              OR EXISTS (SELECT 1 FROM account_email_identities e WHERE e.user_id = u.id AND e.verified_at IS NOT NULL)
            )
          FOR SHARE OF u, r`,
        [userId],
      )
    ).rows;
    if (rows.length === 0) throw new ForbiddenException('Import authority required');
    const isSuperAdmin = rows.some((r) => r.role === 'SUPER_ADMIN');
    const branchIds = rows
      .filter((r) => r.role === 'BRANCH_ADMIN' && r.branch_id !== null)
      .map((r) => r.branch_id as string);
    if (!isSuperAdmin && branchIds.length === 0) {
      throw new ForbiddenException('Import authority required');
    }
    return { isSuperAdmin, branchIds };
  }

  private async evidence(tx: PoolClient, userId: string, id: string, action: string, data: Record<string, unknown>): Promise<void> {
    await this.audit.recordAuditIntent({ action, entityType: 'GENEALOGY_IMPORT', entityId: id, actorId: userId, newValue: data }, tx);
  }

  private dto(r: BatchRow): GenealogyImportBatch {
    return {
      id: r.id,
      datasetKey: r.dataset_key,
      branchId: r.branch_id,
      sourceHash: r.source_hash,
      sourceDescription: r.source_description,
      createdBy: r.created_by,
      createdAt: r.created_at,
      persons: r.person_count,
      parentLinks: r.parent_count,
    };
  }

  private run(r: { id: string; sequence: number; created_at: string; actor_id: string; reason: string; report: GenealogyImportReport }): GenealogyImportRun {
    return { id: r.id, sequence: r.sequence, createdAt: r.created_at, actorId: r.actor_id, reason: r.reason, report: r.report };
  }

  async batch(tx: PoolClient, id: string): Promise<BatchRow> {
    const row = (await tx.query<BatchRow>('SELECT * FROM genealogy_import_batches WHERE id = $1 FOR UPDATE', [uuid(id, 'batch ID')])).rows[0];
    if (!row) throw new NotFoundException('Staged batch not found');
    return row;
  }

  /**
   * Loads and locks a batch for an actor (Super Admin or Branch Admin of the batch's branch).
   * Returns the exact same 404 when the batch does not exist or belongs to another branch,
   * so refusals never reveal whether another branch has a batch with that ID.
   */
  async batchForActor(tx: PoolClient, userId: string, id: string): Promise<{ batch: BatchRow; actor: ImportActorAuthority }> {
    const actor = await this.actorAuthority(tx, userId);
    const batchId = uuid(id, 'batch ID');
    const row = (await tx.query<BatchRow>('SELECT * FROM genealogy_import_batches WHERE id = $1 FOR UPDATE', [batchId])).rows[0];
    if (!row || (!actor.isSuperAdmin && !actor.branchIds.includes(row.branch_id))) {
      throw new NotFoundException('Staged batch not found');
    }
    return { batch: row, actor };
  }

  async loadDecisions(tx: PoolClient, batchId: string): Promise<MatchDecisionRow[]> {
    return (
      await tx.query<MatchDecisionRow>(
        `SELECT source_id, decision, target_person_id, decided_by, decided_at
           FROM genealogy_import_match_decisions
          WHERE batch_id = $1
          ORDER BY source_id`,
        [batchId],
      )
    ).rows;
  }

  async stage(userId: string, body: unknown): Promise<GenealogyImportBatch> {
    return this.db.transaction(async (tx) => {
      await this.authorize(userId, tx);
      const payload = parseImportPayload(body);
      const hash = importHash(payload);
      if (!(await tx.query('SELECT id FROM branches WHERE id = $1 FOR SHARE', [payload.branchId])).rows.length) {
        throw new BadRequestException('Existing branch catalogue entry required');
      }
      const stored = sealImportContacts(payload, hash);
      const serialized = JSON.stringify(stored);
      const size = (await tx.query<{ bytes: string }>('SELECT octet_length($1::jsonb::text) AS bytes', [serialized])).rows[0];
      if (Number(size.bytes) > MAX_IMPORT_PAYLOAD_BYTES) {
        throw new BadRequestException('Protected staged payload exceeds 8 MiB');
      }
      // Serialize concurrent staging for the same file so two simultaneous uploads yield one active batch,
      // while allowing a fresh batch once an earlier batch has been rolled back.
      await tx.query(
        "SELECT pg_advisory_xact_lock(hashtextextended('genealogy-import:stage:' || $1 || ':' || $2, 0))",
        [payload.datasetKey, hash],
      );
      const existing = (
        await tx.query<BatchRow>(
          `SELECT b.* FROM genealogy_import_batches b
            WHERE b.dataset_key = $1 AND b.source_hash = $2
              AND NOT EXISTS (
                SELECT 1 FROM genealogy_import_promotions pr
                 WHERE pr.batch_id = b.id AND pr.state = 'ROLLED_BACK'
              )
            ORDER BY b.created_at DESC, b.id DESC
            LIMIT 1
            FOR SHARE OF b`,
          [payload.datasetKey, hash],
        )
      ).rows[0];
      const inserted = existing
        ? undefined
        : (
            await tx.query<BatchRow>(
              `INSERT INTO genealogy_import_batches(dataset_key,branch_id,source_hash,source_description,payload,created_by,person_count,parent_count)
               VALUES($1,$2,$3,$4,$5,$6,$7,$8)
               RETURNING *`,
              [payload.datasetKey, payload.branchId, hash, payload.sourceDescription, serialized, userId, payload.persons.length, payload.parentLinks.length],
            )
          ).rows[0];
      const row = inserted || existing!;
      if (!row.payload) throw new ConflictException('Source payload was erased; it cannot be restored by retry');
      await this.evidence(tx, userId, row.id, inserted ? 'GENEALOGY_IMPORT_STAGED' : 'GENEALOGY_IMPORT_STAGE_REPLAY', {
        sourceHash: hash,
        persons: payload.persons.length,
        parentLinks: payload.parentLinks.length,
      });
      return this.dto(row);
    });
  }

  async list(userId: string, query: Record<string, unknown>): Promise<{ items: GenealogyImportBatch[]; nextAfter: string | null }> {
    return this.db.transaction(async (tx) => {
      const actor = await this.actorAuthority(tx, userId);
      allowedFields(query, ['after']);
      const after = query.after === undefined ? null : uuid(query.after, 'batch cursor');
      const rows = actor.isSuperAdmin
        ? (
            await tx.query<BatchRow>(
              `SELECT id,dataset_key,branch_id,source_hash,source_description,created_by,created_at,person_count,parent_count
                 FROM genealogy_import_batches
                WHERE ($1::uuid IS NULL OR id > $1)
                  AND ${inFamilySql('$2::uuid', '(SELECT family_id FROM branches WHERE id = genealogy_import_batches.branch_id)')}
                ORDER BY id
                LIMIT 51`,
              [after, userId],
            )
          ).rows
        : (
            await tx.query<BatchRow>(
              `SELECT id,dataset_key,branch_id,source_hash,source_description,created_by,created_at,person_count,parent_count
                 FROM genealogy_import_batches
                WHERE branch_id = ANY($2::uuid[])
                  AND ($1::uuid IS NULL OR id > $1)
                ORDER BY id
                LIMIT 51`,
              [after, actor.branchIds],
            )
          ).rows;
      for (const r of rows.slice(0, 50)) {
        await this.evidence(tx, userId, r.id, 'GENEALOGY_IMPORT_LIST_READ', { sourceHash: r.source_hash });
      }
      return {
        items: rows.slice(0, 50).map((r) => this.dto(r)),
        nextAfter: rows.length > 50 ? rows[49].id : null,
      };
    });
  }

  async detail(userId: string, id: string): Promise<GenealogyImportDetail> {
    return this.db.transaction(async (tx) => {
      const { batch: row } = await this.batchForActor(tx, userId, id);
      if (!row.payload) throw new ConflictException('Source payload erased; retained reports remain available');
      const runs = (
        await tx.query<{ id: string; sequence: number; created_at: string; actor_id: string; reason: string; report: GenealogyImportReport }>(
          'SELECT * FROM genealogy_import_runs WHERE batch_id = $1 ORDER BY sequence DESC LIMIT 50',
          [id],
        )
      ).rows;
      await this.evidence(tx, userId, id, 'GENEALOGY_IMPORT_DETAIL_READ', { sourceHash: row.source_hash });
      return { ...this.dto(row), payload: openImportContacts(row.payload, row.source_hash), runs: runs.map((r) => this.run(r)) };
    });
  }

  async runs(userId: string, id: string, query: Record<string, unknown>): Promise<{ items: GenealogyImportRun[]; nextBefore: number | null }> {
    return this.db.transaction(async (tx) => {
      await this.batchForActor(tx, userId, id);
      allowedFields(query, ['before']);
      if (
        query.before !== undefined &&
        (typeof query.before !== 'string' || !/^\d{1,10}$/.test(query.before) || Number(query.before) < 1 || Number(query.before) > 2147483647)
      ) {
        throw new BadRequestException('Invalid report cursor');
      }
      const rows = (
        await tx.query<{ id: string; sequence: number; created_at: string; actor_id: string; reason: string; report: GenealogyImportReport }>(
          'SELECT * FROM genealogy_import_runs WHERE batch_id = $1 AND ($2::int IS NULL OR sequence < $2) ORDER BY sequence DESC LIMIT 51',
          [id, query.before === undefined ? null : Number(query.before)],
        )
      ).rows;
      await this.evidence(tx, userId, id, 'GENEALOGY_IMPORT_REPORTS_READ', {});
      return { items: rows.slice(0, 50).map((r) => this.run(r)), nextBefore: rows.length > 50 ? rows[49].sequence : null };
    });
  }

  /** Set-based lookup of duplicate candidates in the batch branch (hash join, O(N + M)). */
  private async findDuplicateCandidates(
    tx: PoolClient,
    payload: GenealogyImportPayload,
  ): Promise<Map<string, string[]>> {
    const input = payload.persons.map((p) => ({
      sourceId: p.sourceId,
      nameNepali: p.nameNepali,
      targetPersonId: p.targetPersonId?.toLowerCase() ?? null,
    }));
    // The people of a private branch are never offered as a match, whoever runs the import: the answer is the
    // same for every admin, so a review and its approval still agree (branch-wall.ts).
    const behind = (await branchHidden(tx, null)).persons;
    const rows = (
      await tx.query<{ source_id: string; person_id: string }>(
        `WITH input_rows AS (
           SELECT
             x->>'sourceId' AS source_id,
             (x->>'targetPersonId')::uuid AS target_person_id,
             ${normalizeNameSqlExpr("x->>'nameNepali'")} AS norm_name
           FROM jsonb_array_elements($1::jsonb) AS x
         ),
         branch_names AS (
           SELECT
             p.id AS person_id,
             ${normalizeNameSqlExpr('n.full_name')} AS norm_name
           FROM persons p
           JOIN person_names n ON n.person_id = p.id
           WHERE p.branch_id = $2 AND p.is_archived = FALSE AND NOT (p.id = ANY($3::uuid[]))
         )
         SELECT DISTINCT ir.source_id, bn.person_id
           FROM input_rows ir
           JOIN branch_names bn ON bn.norm_name = ir.norm_name
          WHERE ir.target_person_id IS NULL OR bn.person_id <> ir.target_person_id
          ORDER BY ir.source_id, bn.person_id`,
        [JSON.stringify(input), payload.branchId, behind],
      )
    ).rows;
    const map = new Map<string, string[]>();
    for (const r of rows) {
      const list = map.get(r.source_id);
      if (list) list.push(r.person_id);
      else map.set(r.source_id, [r.person_id]);
    }
    return map;
  }

  /** People inside any private branch plus its guarded first ancestor (branch-wall.ts); empty while none is private. */
  private async walledTargets(tx: PoolClient): Promise<Set<string>> {
    if (!(await anyPrivateBranch(tx))) return new Set();
    const hidden = (await branchHidden(tx, null, true)).persons;
    const guarded = (await tx.query<{ person_id: string }>(guardedAncestorsSql('NULL::uuid'))).rows.map((r) => r.person_id);
    return new Set([...hidden, ...guarded].map((v) => v.toLowerCase()));
  }

  /** Set-based lookup of live person details (including parent names) for a list of UUIDs. */
  private async loadLivePersons(tx: PoolClient, ids: string[]): Promise<Map<string, LivePersonSummary>> {
    const unique = Array.from(new Set(ids));
    if (unique.length === 0) return new Map();
    const rows = (
      await tx.query<LivePersonSummary>(
        `SELECT
           t.id,
           t.branch_id,
           t.is_archived,
           t.generation,
           t.gender,
           t.living_status,
           to_char(t.birth_date_ad, 'YYYY-MM-DD') AS birth_date_ad,
           to_char(t.death_date_ad, 'YYYY-MM-DD') AS death_date_ad,
           t.birth_date_bs,
           t.birth_year_bs,
           t.is_claimed,
           t.claimed_user_id,
           ARRAY(SELECT full_name FROM person_names WHERE person_id = t.id AND language = 'ne' ORDER BY is_primary DESC, created_at) AS nepali_names,
           ARRAY(SELECT full_name FROM person_names WHERE person_id = t.id AND language = 'en' ORDER BY is_primary DESC, created_at) AS english_names,
           ARRAY(
             SELECT COALESCE(
               (SELECT full_name FROM person_names WHERE person_id = pl.parent_id AND language = 'ne' ORDER BY is_primary DESC, created_at LIMIT 1),
               (SELECT full_name FROM person_names WHERE person_id = pl.parent_id AND language = 'en' ORDER BY is_primary DESC, created_at LIMIT 1)
             )
               FROM parent_links pl
               JOIN persons pp ON pp.id = pl.parent_id AND pp.is_archived = FALSE
              WHERE pl.child_id = t.id AND NOT (pp.id = ANY($2::uuid[]))
              ORDER BY pp.gender, pl.created_at
           ) AS parent_names
         FROM persons t
        WHERE t.id = ANY($1::uuid[])`,
        [unique, (await branchHidden(tx, null)).persons],
      )
    ).rows;
    const map = new Map<string, LivePersonSummary>();
    for (const r of rows) {
      map.set(r.id.toLowerCase(), {
        ...r,
        parent_names: (r.parent_names ?? []).filter((n): n is string => Boolean(n)),
      });
    }
    return map;
  }

  /**
   * Recomputes the validation report against the current target snapshot + saved match decisions.
   * Writes nothing; promotion re-runs it inside its own transaction under the graph lock.
   */
  async buildReport(tx: PoolClient, id: string, row: { source_hash: string; payload: unknown }): Promise<GenealogyImportReport> {
    return (await this.buildReportDetailed(tx, id, row)).report;
  }

  async buildReportDetailed(
    tx: PoolClient,
    id: string,
    row: { source_hash: string; payload: unknown },
  ): Promise<ReportWithDecisions> {
    if (!row.payload) throw new ConflictException('Source payload erased; cannot revalidate');
    const payload = parseImportPayload(openImportContacts(row.payload as GenealogyImportPayload, row.source_hash));
    if (importHash(payload) !== row.source_hash) throw new ConflictException('Source integrity check failed');

    let issues: GenealogyImportIssue[] = validateImport(payload);
    const decisions = await this.loadDecisions(tx, id);
    const decisionsBySource = new Map<string, MatchDecisionRow>();
    for (const d of decisions) decisionsBySource.set(d.source_id, d);
    const decisionsHash = computeDecisionsHash(
      decisions.map((d) => ({ sourceId: d.source_id, decision: d.decision, targetPersonId: d.target_person_id })),
    );

    const dupMap = await this.findDuplicateCandidates(tx, payload);
    const explicitTargetIds = payload.persons
      .map((p) => p.targetPersonId?.toLowerCase())
      .filter((v): v is string => Boolean(v));
    const sameDecisionTargetIds = decisions
      .filter((d) => d.decision === 'SAME' && d.target_person_id)
      .map((d) => d.target_person_id!.toLowerCase());
    const livePersons = await this.loadLivePersons(tx, [...explicitTargetIds, ...sameDecisionTargetIds]);
    const walled = explicitTargetIds.length > 0 || sameDecisionTargetIds.length > 0 ? await this.walledTargets(tx) : new Set<string>();

    const personBySourceId = new Map(payload.persons.map((p) => [p.sourceId, p]));
    const sameTargets = new Map<string, string>();
    const resolvedTargets = new Map<string, string>(); // explicit targetPersonId OR SAME targetPersonId
    const seenResolvedTargets = new Set<string>();
    const duplicateMatches: GenealogyImportReportDuplicateMatch[] = [];
    let mappedTargets = 0;
    let duplicates = 0;

    // Precompute which source IDs participate in any parent link or ordinary spouse union.
    const linkedSourceIds = new Set<string>();
    for (const e of payload.parentLinks) {
      linkedSourceIds.add(e.parentSourceId);
      linkedSourceIds.add(e.childSourceId);
    }
    for (const u of payload.unions ?? []) {
      if (isOrdinarySpouseUnion(u)) {
        linkedSourceIds.add(u.partner1SourceId);
        linkedSourceIds.add(u.partner2SourceId);
      }
    }

    for (const p of payload.persons) {
      const explicitTarget = p.targetPersonId?.toLowerCase();
      const decisionRow = decisionsBySource.get(p.sourceId);

      if (explicitTarget) {
        const live = livePersons.get(explicitTarget);
        if (!live || walled.has(explicitTarget)) {
          issues.push({ entity: 'PERSON', sourceId: p.sourceId, code: 'TARGET_NOT_FOUND' });
        } else if (live.branch_id !== payload.branchId || live.is_archived) {
          issues.push({ entity: 'PERSON', sourceId: p.sourceId, code: 'TARGET_INELIGIBLE' });
        } else {
          mappedTargets++;
          resolvedTargets.set(p.sourceId, explicitTarget);
          seenResolvedTargets.add(explicitTarget);
          issues.push(
            ...validateTargetFields(p, {
              generation: live.generation,
              gender: live.gender,
              living_status: live.living_status,
              birth_date: live.birth_date_ad,
              death_date: live.death_date_ad,
              nepali_names: live.nepali_names,
              english_names: live.english_names,
            }),
          );
        }
      }

      const candidateIds = dupMap.get(p.sourceId) ?? [];
      if (candidateIds.length > 0 || decisionRow) {
        duplicateMatches.push({
          sourceId: p.sourceId,
          candidateIds,
          decision: decisionRow?.decision ?? null,
          targetPersonId: decisionRow?.target_person_id?.toLowerCase() ?? null,
        });
      }

      if (decisionRow?.decision === 'SAME' && decisionRow.target_person_id) {
        const tid = decisionRow.target_person_id.toLowerCase();
        if (seenResolvedTargets.has(tid) && explicitTarget !== tid) {
          issues.push({ entity: 'PERSON', sourceId: p.sourceId, code: 'DUPLICATE_TARGET_MAPPING' });
        }
        seenResolvedTargets.add(tid);
        const live = livePersons.get(tid);
        if (!live || walled.has(tid)) {
          issues.push({ entity: 'PERSON', sourceId: p.sourceId, code: 'TARGET_NOT_FOUND' });
        } else if (live.branch_id !== payload.branchId || live.is_archived) {
          issues.push({ entity: 'PERSON', sourceId: p.sourceId, code: 'TARGET_INELIGIBLE' });
        } else if ((live.is_claimed || live.claimed_user_id !== null) && linkedSourceIds.has(p.sourceId)) {
          issues.push({ entity: 'PERSON', sourceId: p.sourceId, code: 'SAME_TARGET_CLAIMED' });
        } else {
          sameTargets.set(p.sourceId, tid);
          resolvedTargets.set(p.sourceId, tid);
          mappedTargets++;
        }
      } else if (candidateIds.length > 0 && decisionRow?.decision !== 'DIFFERENT') {
        duplicates++;
        issues.push({ entity: 'PERSON', sourceId: p.sourceId, code: 'TARGET_NAME_DUPLICATE_CANDIDATE' });
      }
    }

    // Check links touching resolved existing targets (SAME or targetPersonId) against live DB rules.
    const existingIds = Array.from(new Set(resolvedTargets.values()));
    if (existingIds.length > 0 || (payload.unions ?? []).some(isOrdinarySpouseUnion)) {
      const liveParentRows =
        existingIds.length > 0
          ? (
              await tx.query<{ parent_id: string; child_id: string; parent_type: string; parent_gender: string }>(
                `SELECT pl.parent_id, pl.child_id, pl.parent_type, p.gender AS parent_gender
                   FROM parent_links pl
                   JOIN persons p ON p.id = pl.parent_id
                  WHERE pl.parent_id = ANY($1::uuid[]) OR pl.child_id = ANY($1::uuid[])`,
                [existingIds],
              )
            ).rows
          : [];
      const liveSpouseRows =
        existingIds.length > 0
          ? (
              await tx.query<{ person_id: string; spouse_id: string; status: string }>(
                `SELECT person_id, spouse_id, status
                   FROM spouse_links
                  WHERE person_id = ANY($1::uuid[]) OR spouse_id = ANY($1::uuid[])`,
                [existingIds],
              )
            ).rows
          : [];

      const liveParentPairs = new Set<string>();
      const bioParentsByChild = new Map<string, Array<{ parentId: string; gender: string; fromLive: boolean }>>();
      for (const r of liveParentRows) {
        const pid = r.parent_id.toLowerCase();
        const cid = r.child_id.toLowerCase();
        liveParentPairs.add(`${pid}\0${cid}`);
        if (r.parent_type === 'BIOLOGICAL') {
          const list = bioParentsByChild.get(cid);
          const entry = { parentId: pid, gender: r.parent_gender, fromLive: true };
          if (list) list.push(entry);
          else bioParentsByChild.set(cid, [entry]);
        }
      }

      const resolveNode = (sid: string) => resolvedTargets.get(sid) ?? `S:${sid}`;
      const gapFor = (sid: string) => {
        const tid = resolvedTargets.get(sid);
        if (tid) {
          const live = livePersons.get(tid);
          if (live) {
            return {
              birthYearBs: live.birth_year_bs,
              birthDateBs: live.birth_date_bs,
              birthDateAd: live.birth_date_ad,
            };
          }
        }
        const p = personBySourceId.get(sid);
        return p ? personBirthFactsForGap(p) : { birthYearBs: null, birthDateBs: null, birthDateAd: null };
      };
      const genderFor = (sid: string) => {
        const tid = resolvedTargets.get(sid);
        if (tid) {
          const live = livePersons.get(tid);
          if (live) return live.gender;
        }
        return personBySourceId.get(sid)?.gender ?? 'UNKNOWN';
      };

      const stagedParentPairs = new Set<string>();
      const issueDedup = new Set<string>(issues.map((i) => `${i.entity}\0${i.sourceId}\0${i.code}`));
      const addUnique = (entity: GenealogyImportIssue['entity'], sourceId: string, code: string) => {
        const k = `${entity}\0${sourceId}\0${code}`;
        if (!issueDedup.has(k)) {
          issueDedup.add(k);
          issues.push({ entity, sourceId, code });
        }
      };

      const knownGenders = new Set(['MALE', 'FEMALE']);

      for (const e of payload.parentLinks) {
        const rParent = resolveNode(e.parentSourceId);
        const rChild = resolveNode(e.childSourceId);
        stagedParentPairs.add(`${rParent}\0${rChild}`);
        if (rParent === rChild) {
          addUnique('PARENT_LINK', e.sourceId, 'SELF_PARENT');
          continue;
        }

        const touchesSame = sameTargets.has(e.parentSourceId) || sameTargets.has(e.childSourceId);
        if (touchesSame && isAgeGapOutOfRange(gapFor(e.parentSourceId), gapFor(e.childSourceId))) {
          addUnique('PARENT_LINK', e.sourceId, 'PARENT_CHILD_AGE_GAP');
        }

        if (e.type === 'BIOLOGICAL') {
          const existing = bioParentsByChild.get(rChild) ?? [];
          if (!existing.some((x) => x.parentId === rParent)) {
            const newGender = genderFor(e.parentSourceId);
            if (existing.length >= 2) {
              addUnique('PARENT_LINK', e.sourceId, 'TOO_MANY_PARENTS');
            } else if (existing.length === 1) {
              const other = existing[0];
              if (touchesSame || other.fromLive) {
                if (knownGenders.has(other.gender) && knownGenders.has(newGender) && other.gender === newGender) {
                  addUnique('PARENT_LINK', e.sourceId, 'SAME_SEX_BIOLOGICAL_PARENT');
                } else if (other.fromLive && (!knownGenders.has(other.gender) || !knownGenders.has(newGender))) {
                  addUnique('PARENT_LINK', e.sourceId, 'SECOND_BIOLOGICAL_PARENT_UNCERTAIN');
                }
              }
            }
            existing.push({ parentId: rParent, gender: newGender, fromLive: false });
            bioParentsByChild.set(rChild, existing);
          }
        }
      }

      // Check ordinary spouse links against resolved IDs and live spouse/parent links.
      const seenResolvedSpousePairs = new Set<string>();
      const liveSpousePairs = new Set<string>();
      const liveCurrentSpouse = new Map<string, Set<string>>();
      for (const s of liveSpouseRows) {
        const a = s.person_id.toLowerCase();
        const b = s.spouse_id.toLowerCase();
        const lo = a < b ? a : b;
        const hi = a < b ? b : a;
        liveSpousePairs.add(`${lo}\0${hi}`);
        if (s.status === 'CURRENT') {
          if (!liveCurrentSpouse.has(a)) liveCurrentSpouse.set(a, new Set());
          if (!liveCurrentSpouse.has(b)) liveCurrentSpouse.set(b, new Set());
          liveCurrentSpouse.get(a)!.add(b);
          liveCurrentSpouse.get(b)!.add(a);
        }
      }
      const batchCurrentSpouse = new Map<string, string>();
      for (const u of payload.unions ?? []) {
        if (!isOrdinarySpouseUnion(u)) continue;
        const a = resolveNode(u.partner1SourceId);
        const b = resolveNode(u.partner2SourceId);
        if (a === b) {
          addUnique('UNION', u.sourceId, 'SELF_UNION');
          continue;
        }
        const lo = a < b ? a : b;
        const hi = a < b ? b : a;
        const pairKey = `${lo}\0${hi}`;
        if (seenResolvedSpousePairs.has(pairKey) || liveSpousePairs.has(pairKey)) {
          addUnique('UNION', u.sourceId, 'DUPLICATE_UNION_PAIR');
        }
        seenResolvedSpousePairs.add(pairKey);

        if (
          stagedParentPairs.has(`${a}\0${b}`) ||
          stagedParentPairs.has(`${b}\0${a}`) ||
          liveParentPairs.has(`${a}\0${b}`) ||
          liveParentPairs.has(`${b}\0${a}`)
        ) {
          addUnique('UNION', u.sourceId, 'SPOUSE_IS_PARENT_CHILD');
        }

        for (const [person, partner] of [[a, b], [b, a]] as const) {
          const liveOthers = liveCurrentSpouse.get(person);
          if (liveOthers && Array.from(liveOthers).some((other) => other !== partner)) {
            addUnique('UNION', u.sourceId, 'MULTIPLE_CURRENT_SPOUSES');
          }
          const batchOther = batchCurrentSpouse.get(person);
          if (batchOther && batchOther !== partner) {
            addUnique('UNION', u.sourceId, 'MULTIPLE_CURRENT_SPOUSES');
          } else {
            batchCurrentSpouse.set(person, partner);
          }
        }
      }
    }

    const peers = await validateImportPeers(tx, id, payload);
    if (!peers.issues.some((iss) => ['PEER_SOURCE_ERASED_RECONCILIATION_REQUIRED', 'PEER_BATCH_VALIDATION_LIMIT_REACHED'].includes(iss.code))) {
      issues = reconcileSourceBranchHierarchy(payload, peers.graphSources, issues);
    }
    issues.push(...peers.issues);
    issues.push(...(await validateTargetGraph(tx, payload, peers.graphSources, sameTargets)));

    const report: GenealogyImportReport = {
      validatorVersion: VALIDATOR_VERSION,
      sourceHash: row.source_hash,
      peerBatches: peers.peerBatches,
      persons: payload.persons.length,
      parentLinks: payload.parentLinks.length,
      mappedTargets,
      unmappedPersons: payload.persons.length - mappedTargets,
      duplicateCandidatePersons: duplicates,
      issues,
      validationPassed: issues.length === 0,
      promotionAllowed: false,
      gates: [...gates],
      ...(duplicateMatches.length > 0 ? { duplicateMatches } : {}),
      decisionsHash,
    };
    return { report, sameTargets, decisionsHash };
  }

  /** Returns live side-by-side duplicate candidates for authorized admins (Branch Admin of this branch or Super Admin). */
  async duplicates(userId: string, id: string): Promise<{ batchId: string; sourceHash: string; items: GenealogyImportDuplicateMatch[] }> {
    return this.db.transaction(async (tx) => {
      const { batch: row } = await this.batchForActor(tx, userId, id);
      if (!row.payload) throw new ConflictException('Source payload erased; duplicate comparison unavailable');
      const payload = parseImportPayload(openImportContacts(row.payload as GenealogyImportPayload, row.source_hash));
      if (importHash(payload) !== row.source_hash) throw new ConflictException('Source integrity check failed');

      const dupMap = await this.findDuplicateCandidates(tx, payload);
      const decisions = await this.loadDecisions(tx, id);
      const decisionBySource = new Map(decisions.map((d) => [d.source_id, d]));

      const allCandidateIds = Array.from(dupMap.values()).flat();
      const selectedTargetIds = decisions.filter((d) => d.target_person_id).map((d) => d.target_person_id!);
      const liveMap = await this.loadLivePersons(tx, [...allCandidateIds, ...selectedTargetIds]);
      const personBySourceId = new Map(payload.persons.map((p) => [p.sourceId, p]));

      const items: GenealogyImportDuplicateMatch[] = [];
      for (const p of payload.persons) {
        const candIds = dupMap.get(p.sourceId) ?? [];
        const dec = decisionBySource.get(p.sourceId);
        if (candIds.length === 0 && !dec) continue;

        const parentNames = payload.parentLinks
          .filter((l) => l.childSourceId === p.sourceId)
          .map((l) => personBySourceId.get(l.parentSourceId)?.nameNepali)
          .filter((n): n is string => Boolean(n));

        const candidateSet = new Set(candIds);
        if (dec?.target_person_id) candidateSet.add(dec.target_person_id.toLowerCase());
        const candidates: GenealogyImportDuplicateCandidate[] = [];
        for (const cid of candidateSet) {
          const live = liveMap.get(cid.toLowerCase());
          if (!live || live.branch_id !== row.branch_id || live.is_archived) continue;
          candidates.push({
            personId: live.id,
            nameNepali: live.nepali_names[0] ?? null,
            nameEnglish: live.english_names[0] ?? null,
            birthYearBs: live.birth_year_bs,
            birthYearAd: live.birth_date_ad ? Number(live.birth_date_ad.slice(0, 4)) : null,
            livingStatus: live.living_status,
            gender: live.gender,
            parentNames: live.parent_names,
            isClaimed: Boolean(live.is_claimed || live.claimed_user_id !== null),
          });
        }

        const birthYearBs = p.birth?.calendar === 'BS' && /^\d{4}/.test(p.birth.value) ? Number(p.birth.value.slice(0, 4)) : null;
        const birthDateBs = p.birth?.calendar === 'BS' && p.birth.precision === 'EXACT' ? p.birth.value : null;
        const birthDateAd = p.birth?.calendar === 'AD' && p.birth.precision === 'EXACT' ? p.birth.value : null;

        items.push({
          sourceId: p.sourceId,
          sourceRow: {
            sourceId: p.sourceId,
            nameNepali: p.nameNepali,
            nameEnglish: p.nameEnglish ?? null,
            birthYearBs,
            birthDateBs,
            birthDateAd,
            gender: p.gender,
            livingStatus: p.livingStatus,
            parentNames,
            notes: p.sourceMetadata?.lineageNotes ?? null,
          },
          candidates,
          decision: dec?.decision ?? null,
          selectedTargetPersonId: dec?.target_person_id?.toLowerCase() ?? null,
          decidedBy: dec?.decided_by ?? null,
          decidedAt: dec?.decided_at ?? null,
        });
      }

      await this.evidence(tx, userId, id, 'GENEALOGY_IMPORT_DUPLICATES_READ', {
        sourceHash: row.source_hash,
        count: items.length,
      });
      return { batchId: id, sourceHash: row.source_hash, items };
    });
  }

  /** Saves SAME / DIFFERENT decisions for possible duplicate rows. Audited without names. */
  async saveMatchDecisions(
    userId: string,
    id: string,
    body: unknown,
  ): Promise<{ batchId: string; decisions: GenealogyImportMatchDecision[]; decisionsHash: string }> {
    return this.db.transaction(async (tx) => {
      const { batch: row } = await this.batchForActor(tx, userId, id);
      allowedFields(body, ['sourceHash', 'decisions']);
      const input = body as { sourceHash?: unknown; decisions?: unknown };
      if (input.sourceHash !== row.source_hash) {
        throw new ConflictException('Source changed; select and review its retained hash');
      }
      if (!row.payload) throw new ConflictException('Source payload erased; decisions cannot be changed');

      const promo = (
        await tx.query<{ state: string }>('SELECT state FROM genealogy_import_promotions WHERE batch_id = $1 FOR SHARE', [id])
      ).rows[0];
      if (promo && (promo.state === 'PROMOTED' || promo.state === 'ROLLED_BACK')) {
        throw new ConflictException('Batch has already been promoted; match decisions are locked');
      }

      if (!Array.isArray(input.decisions) || input.decisions.length === 0 || input.decisions.length > 2000) {
        throw new BadRequestException('Provide 1 to 2,000 match decisions');
      }

      const payload = parseImportPayload(openImportContacts(row.payload as GenealogyImportPayload, row.source_hash));
      const validSourceIds = new Set(payload.persons.map((p) => p.sourceId));
      const parsedDecisions: Array<{ sourceId: string; decision: GenealogyImportMatchDecisionValue; targetPersonId: string | null }> = [];
      const seenSourceIds = new Set<string>();
      const seenTargets = new Set<string>();

      for (const raw of input.decisions) {
        allowedFields(raw, ['sourceId', 'decision', 'targetPersonId']);
        const item = raw as { sourceId?: unknown; decision?: unknown; targetPersonId?: unknown };
        if (typeof item.sourceId !== 'string' || !validSourceIds.has(item.sourceId)) {
          throw new BadRequestException('Match decision references an unknown spreadsheet row');
        }
        if (seenSourceIds.has(item.sourceId)) {
          throw new BadRequestException('Each row may appear only once in the decisions list');
        }
        seenSourceIds.add(item.sourceId);
        if (item.decision !== 'SAME' && item.decision !== 'DIFFERENT') {
          throw new BadRequestException('Decision must be SAME or DIFFERENT');
        }
        let targetPersonId: string | null = null;
        if (item.decision === 'SAME') {
          targetPersonId = uuid(item.targetPersonId, 'existing person ID').toLowerCase();
          if (seenTargets.has(targetPersonId)) {
            throw new ConflictException('Two rows cannot be linked as the same existing person');
          }
          seenTargets.add(targetPersonId);
        } else if (item.targetPersonId !== undefined && item.targetPersonId !== null) {
          throw new BadRequestException('A DIFFERENT decision must not specify an existing person ID');
        }
        parsedDecisions.push({ sourceId: item.sourceId, decision: item.decision, targetPersonId });
      }

      // Check existing target persons belong to this branch, are not archived, and are not claimed.
      const sameTargetIds = parsedDecisions.filter((d) => d.targetPersonId).map((d) => d.targetPersonId!);
      if (sameTargetIds.length > 0) {
        const walled = await this.walledTargets(tx);
        const liveRows = (
          await tx.query<{ id: string; branch_id: string; is_archived: boolean; is_claimed: boolean; claimed_user_id: string | null }>(
            'SELECT id, branch_id, is_archived, is_claimed, claimed_user_id FROM persons WHERE id = ANY($1::uuid[]) FOR SHARE',
            [sameTargetIds],
          )
        ).rows;
        const liveMap = new Map(liveRows.map((r) => [r.id.toLowerCase(), r]));
        for (const d of parsedDecisions) {
          if (!d.targetPersonId) continue;
          const live = liveMap.get(d.targetPersonId);
          if (!live || walled.has(d.targetPersonId) || live.branch_id !== row.branch_id || live.is_archived) {
            throw new NotFoundException('Selected person was not found in this branch');
          }
          if (live.is_claimed || live.claimed_user_id !== null) {
            throw new ConflictException(CLAIMED_SAME_REFUSAL);
          }
        }
      }

      // Check existing SAME decisions in this batch for target conflict with another row.
      const existingDecisions = await this.loadDecisions(tx, id);
      for (const existing of existingDecisions) {
        if (seenSourceIds.has(existing.source_id)) continue;
        if (existing.decision === 'SAME' && existing.target_person_id && seenTargets.has(existing.target_person_id.toLowerCase())) {
          throw new ConflictException('Two rows cannot be linked as the same existing person');
        }
      }

      // Every row lets go of its person first, so two rows can trade theirs. The batch row is locked.
      await tx.query('UPDATE genealogy_import_match_decisions SET decision=$3, target_person_id=NULL WHERE batch_id=$1 AND source_id=ANY($2::text[])', [
        id,
        parsedDecisions.map((d) => d.sourceId),
        'DIFFERENT',
      ]);
      await tx.query(
        `INSERT INTO genealogy_import_match_decisions(batch_id, source_id, decision, target_person_id, decided_by, decided_at)
         SELECT $1, d."sourceId", d.decision, d."targetPersonId", $2, clock_timestamp()
           FROM jsonb_to_recordset($3::jsonb) AS d("sourceId" text, decision text, "targetPersonId" uuid)
         ON CONFLICT (batch_id, source_id) DO UPDATE SET
           decision = EXCLUDED.decision,
           target_person_id = EXCLUDED.target_person_id,
           decided_by = EXCLUDED.decided_by,
           decided_at = clock_timestamp()`,
        [id, userId, JSON.stringify(parsedDecisions)],
      );

      const allDecisions = await this.loadDecisions(tx, id);
      const decisionsHash = computeDecisionsHash(
        allDecisions.map((d) => ({ sourceId: d.source_id, decision: d.decision, targetPersonId: d.target_person_id })),
      );
      await this.evidence(tx, userId, id, 'GENEALOGY_IMPORT_MATCH_DECISIONS_SAVED', {
        sourceHash: row.source_hash,
        count: parsedDecisions.length,
        sameCount: parsedDecisions.filter((d) => d.decision === 'SAME').length,
        differentCount: parsedDecisions.filter((d) => d.decision === 'DIFFERENT').length,
        decisionsHash,
      });

      return {
        batchId: id,
        decisionsHash,
        decisions: allDecisions.map((d) => ({
          sourceId: d.source_id,
          decision: d.decision,
          targetPersonId: d.target_person_id?.toLowerCase() ?? null,
          decidedBy: d.decided_by,
          decidedAt: d.decided_at,
        })),
      };
    });
  }

  async dryRun(userId: string, id: string, body: Record<string, unknown>): Promise<GenealogyImportRun> {
    return this.db.transaction(async (tx) => {
      const { batch: row } = await this.batchForActor(tx, userId, id);
      allowedFields(body, ['sourceHash', 'requestKey', 'reason']);
      const requestKey = uuid(body.requestKey, 'request key');
      const reason = textField(body.reason, 'Dry-run reason', 1000, 10);
      if (body.sourceHash !== row.source_hash) {
        throw new ConflictException('Source changed; select and review its retained hash');
      }
      const existing = (
        await tx.query<{ id: string; sequence: number; created_at: string; actor_id: string; reason: string; report: GenealogyImportReport }>(
          'SELECT * FROM genealogy_import_runs WHERE batch_id = $1 AND request_key = $2',
          [id, requestKey],
        )
      ).rows[0];
      if (existing) {
        if (existing.actor_id !== userId || existing.reason !== reason) {
          throw new ConflictException('Request key already used for a different request');
        }
        await this.evidence(tx, userId, id, 'GENEALOGY_IMPORT_DRY_RUN_REPLAY', { runId: existing.id });
        return this.run(existing);
      }
      if (!row.payload) throw new ConflictException('Source payload erased; cannot revalidate');
      const report = await this.buildReport(tx, id, row);
      const r = (
        await tx.query<{ id: string; sequence: number; created_at: string; actor_id: string; reason: string; report: GenealogyImportReport }>(
          `INSERT INTO genealogy_import_runs(batch_id,sequence,request_key,actor_id,reason,report)
           SELECT $1,COALESCE(MAX(sequence),0)+1,$2,$3,$4,$5 FROM genealogy_import_runs WHERE batch_id = $1
           RETURNING *`,
          [id, requestKey, userId, reason, JSON.stringify(report)],
        )
      ).rows[0];
      await this.evidence(tx, userId, id, 'GENEALOGY_IMPORT_DRY_RUN_COMPLETED', {
        runId: r.id,
        sourceHash: row.source_hash,
        issues: report.issues.length,
        mappedTargets: report.mappedTargets,
      });
      return this.run(r);
    });
  }

  async erase(userId: string, id: string, body: Record<string, unknown>): Promise<{ id: string; sourceHash: string; erased: true }> {
    return this.db.transaction(async (tx) => {
      await this.authorize(userId, tx);
      allowedFields(body, ['sourceHash', 'reason']);
      const reason = textField(body.reason, 'Erasure reason', 1000, 10);
      const row = await this.batch(tx, id);
      if (body.sourceHash !== row.source_hash) throw new ConflictException('Source hash must match');
      await tx.query('UPDATE genealogy_import_batches SET payload = NULL WHERE id = $1', [id]);
      await this.evidence(tx, userId, id, 'GENEALOGY_IMPORT_PAYLOAD_ERASED', { sourceHash: row.source_hash, reason });
      return { id, sourceHash: row.source_hash, erased: true };
    });
  }
}
