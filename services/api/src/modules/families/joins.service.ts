import { BadRequestException, Injectable, Logger, OnModuleDestroy, OnModuleInit } from '@nestjs/common';
import { createHash, randomBytes } from 'crypto';
import type { PoolClient } from 'pg';
import type {
  AncestorDifferences, AncestorRecordDto, FamilyJoinCompareDto, FamilyJoinDto, FamilyJoinInviteDto, FamilyJoinLookDto,
  FamilyJoinPreviewDto, FamilyJoinsDto, FamilyJoinStatus, FamilyNameDto,
} from '@kashyap/contracts';
import { familyCommonAncestorEnabled } from '../../common/family/common-ancestor';
import { accountMinorSql, livingMinorSql } from '../../common/privacy/known-minor';
import { allowedFields, uuid } from '../../common/validation/request-fields';
import { DatabaseService } from '../../database/database.service';
import { branchHidden, branchMembershipCtes } from '../../database/repositories/branch-wall';
import { blockedBetweenSql } from '../../database/repositories/family-door';
import { CLEAR_APPROVALS_SQL, JoinNotice, tellFamilies, TREE_LOCK_SQL } from '../../database/repositories/family-joins';
import {
  addGroupChildren, childOfKey, familiesInGroups, familyRoots, groupOfKey, rebuildGroups, replayJoins, StandingJoin,
} from '../../database/repositories/family-groups';
import { GenealogyLinkRepository } from '../../database/repositories/genealogy-link.repository';
import { runsBackgroundJobs } from '../../platform/runtime/process-role';
import { stopInterval, trackedInterval } from '../../platform/runtime/drain';
import { after, assertAdult, familyNames, JoinClock, refusal, roleIn } from './join-common';

export const JOIN_INVITES_PER_DAY = 5;
const DUE_TICK_MS = 5 * 60_000;
const DUE_BATCH = 20;
/** No letters or digits that are mistaken for one another; 32 of them, so a random byte picks each evenly. */
const CODE_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

interface Row {
  id: string;
  side_a_family_id: string;
  side_a_root_key: string;
  a_ancestor_person_id: string;
  side_b_family_id: string | null;
  side_b_root_key: string | null;
  b_ancestor_person_id: string | null;
  target_group_id: string | null;
  missing_generations: number;
  status: FamilyJoinStatus;
  has_warnings: boolean;
  asked_by: string | null;
  asked_at: Date;
  expires_at: Date;
  answered_by: string | null;
  approved_a_by: string | null;
  approved_b_by: string | null;
  constituent_family_ids: string[] | null;
  constituent_snapshot_hash: string | null;
  objection_deadline: Date | null;
  activated_at: Date | null;
  separates_at: Date | null;
  separated_at: Date | null;
  version: number;
}
type Side = 'A' | 'B';

/** Sides may see each other's family names only while a join both agreed to compare is going on. */
const REVEALED: FamilyJoinStatus[] = ['COMPARED', 'WAITING_B', 'OBJECTING', 'ACTIVE', 'SEPARATING'];
const PENDING: FamilyJoinStatus[] = ['ASKED', 'COMPARED', 'WAITING_B', 'OBJECTING'];
/** The states in which two sides may have only one join between them (fj_open_root_pair_uidx). */
const ONE_PER_PAIR = ['COMPARED', 'WAITING_B', 'OBJECTING', 'ACTIVE', 'SEPARATING'];

const hash = (value: string) => createHash('sha256').update(value).digest('hex');
const snapshotOf = (familyIds: readonly string[]) => hash([...familyIds].sort().join(','));
const same = (one: readonly string[], two: readonly string[]) => snapshotOf(one) === snapshotOf(two);
const newCode = () => [...randomBytes(10)].map((b) => CODE_ALPHABET[b % CODE_ALPHABET.length]).join('');

/**
 * Joining families under one shared ancestor (docs/22). Nothing is copied, moved or merged: a join adds a group
 * over the two sides and says that two records are one person. Every change takes the lock of the family graph
 * before any row lock, and reads the roots again after it.
 */
@Injectable()
export class FamilyJoinsService implements OnModuleInit, OnModuleDestroy {
  private readonly logger = new Logger(FamilyJoinsService.name);
  private timer?: NodeJS.Timeout;

  constructor(
    private readonly db: DatabaseService,
    private readonly graph: GenealogyLinkRepository,
    private readonly clock: JoinClock,
  ) {}

  onModuleInit(): void {
    if (process.env.NODE_ENV === 'test' || !runsBackgroundJobs() || this.db.getIsMemoryDb()) return;
    this.timer = trackedInterval(() => this.runDue().catch(() => this.logger.warn('Due family joins could not be run')), DUE_TICK_MS);
    this.timer.unref();
  }

  async onModuleDestroy(): Promise<void> {
    if (this.timer) await stopInterval(this.timer);
  }

  // ---------------------------------------------------------------- invite, answer, compare

  async invite(accountId: string, body: unknown): Promise<FamilyJoinInviteDto> {
    allowedFields(body, ['familyId', 'ancestorPersonId', 'missingGenerations']);
    const input = body as Record<string, unknown>;
    const familyId = uuid(input.familyId, 'familyId').toLowerCase();
    const personId = uuid(input.ancestorPersonId, 'ancestorPersonId').toLowerCase();
    const missing = input.missingGenerations ?? 0;
    if (!Number.isInteger(missing) || (missing as number) < 0 || (missing as number) > 50) {
      throw new BadRequestException('missingGenerations must be a whole number from 0 to 50');
    }
    const token = randomBytes(32).toString('base64url');
    const code = newCode();
    return this.change(async (tx) => {
      await this.admin(tx, accountId, familyId);
      await this.assertAncestor(tx, accountId, familyId, personId);
      const now = this.clock.now();
      const today = (await tx.query<{ n: number }>(
        'SELECT count(*)::int AS n FROM family_joins WHERE asked_by = $1 AND asked_at > $2', [accountId, after(now, -1)])).rows[0].n;
      if (today >= JOIN_INVITES_PER_DAY) throw refusal('JOIN_TOO_MANY');
      // A new invitation for the same record ends the unanswered older one.
      await tx.query(
        `UPDATE family_joins SET status = 'WITHDRAWN', version = version + 1
          WHERE side_a_family_id = $1 AND a_ancestor_person_id = $2 AND status = 'ASKED' AND side_b_family_id IS NULL`, [familyId, personId]);
      const root = (await familyRoots(tx, [familyId])).get(familyId)!;
      const expires = after(now);
      const id = (await tx.query<{ id: string }>(
        `INSERT INTO family_joins (side_a_family_id, side_a_group_id, side_a_root_key, a_ancestor_person_id, missing_generations,
           token_hash, code_hash, asked_by, asked_at, expires_at)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10) RETURNING id`,
        [familyId, groupOfKey(root), root, personId, missing, hash(token), hash(code), accountId, now, expires])).rows[0].id;
      await tellFamilies(tx, accountId, [{ action: 'FAMILY_JOIN_ASKED', entityId: id, familyId, status: 'ASKED', version: 1 }]);
      return { joinId: id, token, code, expiresAt: expires.toISOString() };
    });
  }

  /** Nothing of the inviting family: only that the code works, and until when. */
  async look(accountId: string, body: unknown): Promise<FamilyJoinLookDto> {
    allowedFields(body, ['familyId', 'token', 'code']);
    const input = body as Record<string, unknown>;
    const familyId = uuid(input.familyId, 'familyId').toLowerCase();
    return this.change(async (tx) => {
      // The caller's own state first, so that a refusal says nothing about the code.
      await this.admin(tx, accountId, familyId);
      const row = await this.usable(tx, accountId, input);
      return { expiresAt: row.expires_at.toISOString() };
    });
  }

  async accept(accountId: string, body: unknown): Promise<FamilyJoinDto> {
    allowedFields(body, ['familyId', 'token', 'code', 'ancestorPersonId', 'agreeToCompare']);
    const input = body as Record<string, unknown>;
    const familyId = uuid(input.familyId, 'familyId').toLowerCase();
    const personId = uuid(input.ancestorPersonId, 'ancestorPersonId').toLowerCase();
    if (input.agreeToCompare !== true) throw new BadRequestException('Agree to compare the two records first');
    const id = await this.change(async (tx) => {
      await this.admin(tx, accountId, familyId);
      const found = await this.bySecret(tx, input);
      // Pressed twice.
      if (found && found.answered_by === accountId && found.side_b_family_id === familyId && found.b_ancestor_person_id === personId) return found.id;
      const row = await this.usable(tx, accountId, input, found);
      if (familyId === row.side_a_family_id) throw refusal('JOIN_SAME_FAMILY');
      await this.assertAncestor(tx, accountId, familyId, personId);
      const roots = await familyRoots(tx, [row.side_a_family_id, familyId]);
      const [rootA, rootB] = [roots.get(row.side_a_family_id)!, roots.get(familyId)!];
      if (rootA === rootB) throw refusal('JOIN_SAME_FAMILY');
      await this.assertPairFree(tx, row.id, rootA, rootB);
      await tx.query(
        `UPDATE family_joins SET side_a_root_key = $2, side_a_group_id = $3, side_b_family_id = $4, side_b_root_key = $5, side_b_group_id = $6,
           b_ancestor_person_id = $7, answered_by = $8, compare_consented_b_at = $9, version = version + 1 WHERE id = $1`,
        [row.id, rootA, groupOfKey(rootA), familyId, rootB, groupOfKey(rootB), personId, accountId, this.clock.now()]);
      // The inviting side alone hears of it.
      await tellFamilies(tx, accountId, [{ action: 'FAMILY_JOIN_ANSWERED', entityId: row.id, familyId: row.side_a_family_id, status: 'ASKED', version: row.version + 1 }]);
      return row.id;
    });
    return this.one(accountId, familyId, id);
  }

  async compareConsent(accountId: string, joinId: string, body: unknown): Promise<FamilyJoinDto> {
    allowedFields(body, ['familyId', 'agree']);
    const input = body as Record<string, unknown>;
    const familyId = uuid(input.familyId, 'familyId').toLowerCase();
    if (typeof input.agree !== 'boolean') throw new BadRequestException('Say yes or no');
    const agree = input.agree;
    const id = uuid(joinId, 'join');
    await this.change(async (tx) => {
      const { row, side } = await this.party(tx, accountId, familyId, id);
      if (side !== 'A') throw refusal('JOIN_NOT_FOUND');
      if (agree ? row.status === 'COMPARED' : row.status === 'WITHDRAWN') return;
      if (row.status !== 'ASKED' || !row.side_b_family_id) throw refusal('JOIN_NOT_WAITING');
      if (!agree) {
        await this.end(tx, accountId, row, 'WITHDRAWN');
        return;
      }
      const roots = await familyRoots(tx, [row.side_a_family_id, row.side_b_family_id]);
      const [rootA, rootB] = [roots.get(row.side_a_family_id)!, roots.get(row.side_b_family_id)!];
      if (rootA === rootB) throw refusal('JOIN_SAME_FAMILY');
      await this.assertPairFree(tx, id, rootA, rootB);
      const { differences, hasWarnings } = await this.records(tx, row);
      await tx.query(
        `UPDATE family_joins SET status = 'COMPARED', side_a_root_key = $2, side_a_group_id = $3, side_b_root_key = $4, side_b_group_id = $5,
           compare_consented_a_at = $6, has_warnings = $7, diff_snapshot = $8::jsonb, version = version + 1 WHERE id = $1`,
        [id, rootA, groupOfKey(rootA), rootB, groupOfKey(rootB), this.clock.now(), hasWarnings, JSON.stringify(differences)]);
    });
    return this.one(accountId, familyId, id);
  }

  async compare(accountId: string, joinId: string, familyIdValue: unknown): Promise<FamilyJoinCompareDto> {
    const familyId = uuid(familyIdValue, 'familyId').toLowerCase();
    const id = uuid(joinId, 'join');
    return this.db.transaction(async (tx) => {
      const { row, side } = await this.party(tx, accountId, familyId, id, false);
      if (!['COMPARED', 'WAITING_B', 'OBJECTING'].includes(row.status)) throw refusal('JOIN_NOT_COMPARED');
      const { a, b, differences, hasWarnings } = await this.records(tx, row);
      return { joinId: id, mine: side === 'A' ? a : b, theirs: side === 'A' ? b : a, differences, hasWarnings };
    });
  }

  async preview(accountId: string, joinId: string, familyIdValue: unknown): Promise<FamilyJoinPreviewDto> {
    const familyId = uuid(familyIdValue, 'familyId').toLowerCase();
    const id = uuid(joinId, 'join');
    return this.db.transaction(async (tx) => {
      const { row, side } = await this.party(tx, accountId, familyId, id, false);
      if (!['COMPARED', 'WAITING_B', 'OBJECTING'].includes(row.status)) throw refusal('JOIN_NOT_COMPARED');
      const hidden = (await branchHidden(tx, accountId)).persons;
      const count = (await tx.query<{ n: number }>(
        'SELECT count(*)::int AS n FROM persons WHERE family_id = $1 AND is_archived = FALSE AND NOT (id = ANY($2::uuid[]))', [familyId, hidden])).rows[0].n;
      const [mineKey, otherKey] = side === 'A' ? [row.side_a_root_key, row.side_b_root_key!] : [row.side_b_root_key!, row.side_a_root_key];
      const groups = await familiesInGroups(tx, [mineKey, otherKey].map(groupOfKey).filter((g): g is string => !!g));
      const inside = (key: string) => (groupOfKey(key) ? groups.get(groupOfKey(key)!)! : [key.slice(2)]);
      const names = await familyNames(tx, [...inside(mineKey), ...inside(otherKey)]);
      return {
        joinId: id,
        myPeopleCount: count,
        myFamilies: inside(mineKey).map((f) => names.get(f)!),
        otherFamilies: inside(otherKey).map((f) => names.get(f)!),
        upward: !!(groupOfKey(mineKey) || groupOfKey(otherKey)),
        missingGenerations: row.missing_generations,
        staysPrivate: ['POSTS', 'CHATS', 'PHONES', 'PRIVATE_BRANCHES'],
      };
    });
  }

  // ---------------------------------------------------------------- approvals, objection, ending

  /** The inviting side first, then a different person for the other side. */
  async approve(accountId: string, joinId: string, body: unknown): Promise<FamilyJoinDto> {
    const familyId = this.actingFamily(body);
    const id = uuid(joinId, 'join');
    const failed = await this.change(async (tx) => {
      const { row, side } = await this.party(tx, accountId, familyId, id);
      const mine = side === 'A' ? row.approved_a_by : row.approved_b_by;
      // Pressed twice.
      if (mine === accountId && ['WAITING_B', 'OBJECTING', 'ACTIVE'].includes(row.status)) return null;
      if (row.status === 'ASKED') throw refusal('JOIN_NOT_COMPARED');
      if (side === 'A') {
        if (row.status !== 'COMPARED') throw refusal('JOIN_NOT_WAITING');
      } else {
        if (row.status === 'COMPARED') throw refusal('JOIN_NOT_YOUR_TURN');
        if (row.status !== 'WAITING_B') throw refusal('JOIN_NOT_WAITING');
        if (row.approved_a_by === accountId) throw refusal('JOIN_NEEDS_SECOND_PERSON');
      }
      const wrong = await this.stillStands(tx, row);
      if (wrong) return wrong;
      const now = this.clock.now();
      if (side === 'A') {
        await tx.query("UPDATE family_joins SET status = 'WAITING_B', approved_a_by = $2, approved_a_at = $3, version = version + 1 WHERE id = $1", [id, accountId, now]);
        await tellFamilies(tx, accountId, [{ action: 'FAMILY_JOIN_TO_APPROVE', entityId: id, familyId: row.side_b_family_id!, status: 'WAITING_B', version: row.version + 1 }]);
        return null;
      }
      if (await this.blocked(tx, accountId, row.approved_a_by!)) throw refusal('JOIN_NOT_WAITING');
      await tx.query('UPDATE family_joins SET approved_b_by = $2, approved_b_at = $3, version = version + 1 WHERE id = $1', [id, accountId, now]);
      const approved = { ...row, approved_b_by: accountId, version: row.version + 1 };
      if (!groupOfKey(row.side_a_root_key) && !groupOfKey(row.side_b_root_key!)) {
        await this.activate(tx, approved, accountId);
        return null;
      }
      // Upward: every other family of either side has seven days to object.
      const families = await this.familiesOfSides(tx, row);
      await tx.query(
        `UPDATE family_joins SET status = 'OBJECTING', constituent_family_ids = $2::uuid[], constituent_snapshot_hash = $3,
           objection_deadline = $4, version = version + 1 WHERE id = $1`, [id, families, snapshotOf(families), after(now)]);
      await tellFamilies(tx, accountId, families.filter((f) => f !== row.side_a_family_id && f !== row.side_b_family_id).map((f) =>
        ({ action: 'FAMILY_JOIN_TO_OBJECT', entityId: id, familyId: f, ownersOnly: true, status: 'OBJECTING', version: row.version + 2 })));
      return null;
    });
    if (failed) throw refusal(failed);
    return this.one(accountId, familyId, id);
  }

  /** The owner of another family of either side stops an upward join during its seven days. */
  async object(accountId: string, joinId: string, body: unknown): Promise<FamilyJoinDto> {
    const familyId = this.actingFamily(body);
    const id = uuid(joinId, 'join');
    await this.change(async (tx) => {
      const role = await roleIn(tx, accountId, familyId);
      const row = await this.row(tx, id);
      if (!row || !row.constituent_family_ids?.includes(familyId) || familyId === row.side_a_family_id || familyId === row.side_b_family_id) {
        throw refusal('JOIN_NOT_FOUND');
      }
      if (role !== 'OWNER') throw refusal('JOIN_OWNER_REQUIRED');
      await assertAdult(tx, accountId);
      if (row.status === 'OBJECTED') return;
      if (row.status !== 'OBJECTING') throw refusal('JOIN_NOT_WAITING');
      const now = this.clock.now();
      if (row.objection_deadline!.getTime() <= now.getTime()) throw refusal('JOIN_OBJECTION_OVER');
      // Still a family of one of the two sides.
      if (!(await this.familiesOfSides(tx, row)).includes(familyId)) throw refusal('JOIN_NOT_FOUND');
      await tx.query(
        "UPDATE family_joins SET status = 'OBJECTED', objected_by_family_id = $2, objected_by = $3, objected_at = $4, version = version + 1 WHERE id = $1",
        [id, familyId, accountId, now]);
      await tellFamilies(tx, accountId, row.constituent_family_ids.map((f) =>
        ({ action: 'FAMILY_JOIN_OBJECTED', entityId: id, familyId: f, status: 'OBJECTED', version: row.version + 1 })));
    });
    return this.one(accountId, familyId, id);
  }

  /** Either side stops a join that has not happened yet. */
  async cancel(accountId: string, joinId: string, body: unknown): Promise<FamilyJoinDto> {
    const familyId = this.actingFamily(body);
    const id = uuid(joinId, 'join');
    await this.change(async (tx) => {
      const { row, side } = await this.party(tx, accountId, familyId, id);
      if (row.status === 'WITHDRAWN' || row.status === 'DECLINED') return;
      if (!PENDING.includes(row.status)) throw refusal('JOIN_NOT_WAITING');
      await this.end(tx, accountId, row, side === 'A' ? 'WITHDRAWN' : 'DECLINED');
    });
    return this.one(accountId, familyId, id);
  }

  async separate(accountId: string, joinId: string, body: unknown): Promise<FamilyJoinDto> {
    const familyId = this.actingFamily(body);
    const id = uuid(joinId, 'join');
    await this.change(async (tx) => {
      const { row, side } = await this.party(tx, accountId, familyId, id);
      if (row.status === 'SEPARATING') return;
      if (row.status !== 'ACTIVE') throw refusal('JOIN_NOT_ACTIVE');
      const now = this.clock.now();
      await tx.query(
        `UPDATE family_joins SET status = 'SEPARATING', separation_requested_by = $2, separation_side = $3, separates_at = $4,
           version = version + 1 WHERE id = $1`, [id, accountId, side, after(now)]);
      await this.tellTree(tx, accountId, row, 'FAMILY_JOIN_SEPARATION_ASKED', 'SEPARATING');
    });
    return this.one(accountId, familyId, id);
  }

  async cancelSeparation(accountId: string, joinId: string, body: unknown): Promise<FamilyJoinDto> {
    const familyId = this.actingFamily(body);
    const id = uuid(joinId, 'join');
    await this.change(async (tx) => {
      const { row } = await this.party(tx, accountId, familyId, id);
      if (row.status === 'ACTIVE') return;
      if (row.status !== 'SEPARATING' || row.separates_at!.getTime() <= this.clock.now().getTime()) throw refusal('JOIN_SEPARATION_OVER');
      await tx.query(
        `UPDATE family_joins SET status = 'ACTIVE', separation_requested_by = NULL, separation_side = NULL, separates_at = NULL,
           version = version + 1 WHERE id = $1`, [id]);
      await this.tellTree(tx, accountId, row, 'FAMILY_JOIN_SEPARATION_CANCELLED', 'ACTIVE');
    });
    return this.one(accountId, familyId, id);
  }

  // ---------------------------------------------------------------- what time does

  /**
   * Joins whose objection days are over, and separations whose notice is over. Safe with several workers: each one
   * is read again under the lock of the family graph, and only its state at that moment counts.
   */
  async runDue(): Promise<{ joined: number; separated: number }> {
    const done = { joined: 0, separated: 0 };
    if (!familyCommonAncestorEnabled()) return done;
    const now = this.clock.now();
    const due = (await this.db.query<{ id: string; status: string }>(
      `SELECT id, status FROM family_joins
        WHERE (status = 'OBJECTING' AND objection_deadline <= $1) OR (status = 'SEPARATING' AND separates_at <= $1)
        ORDER BY COALESCE(objection_deadline, separates_at), id LIMIT ${DUE_BATCH}`, [now])).rows;
    for (const { id, status } of due) {
      // One join that cannot be carried out does not hold up the others.
      await this.change(async (tx) => {
        const row = await this.row(tx, id);
        if (!row || row.status !== status) return;
        if (row.status === 'SEPARATING') {
          if (row.separates_at!.getTime() > now.getTime()) return;
          await this.cut(tx, row);
          done.separated++;
        } else {
          if (row.objection_deadline!.getTime() > now.getTime()) return;
          if (await this.stillStands(tx, row)) return;
          await this.activate(tx, row, null);
          done.joined++;
        }
      }).catch((error) => this.logger.warn(`A waiting join could not be carried out: ${(error as Error).name}`));
    }
    return done;
  }

  // ---------------------------------------------------------------- reading

  async list(accountId: string, familyIdValue: unknown, only?: string): Promise<FamilyJoinsDto> {
    const familyId = uuid(familyIdValue, 'familyId').toLowerCase();
    return this.db.transaction(async (tx) => {
      const role = await roleIn(tx, accountId, familyId);
      if (role === 'MEMBER') throw refusal('JOIN_ADMIN_REQUIRED');
      const found = (await tx.query<Row>(
        `SELECT * FROM family_joins WHERE (side_a_family_id = $1 OR side_b_family_id = $1
             OR ($1 = ANY(constituent_family_ids) AND status IN ('OBJECTING', 'OBJECTED', 'ACTIVE', 'SEPARATING')))
           AND ($2::uuid IS NULL OR id = $2::uuid) ORDER BY asked_at DESC, id LIMIT 50`, [familyId, only ?? null])).rows;
      const sides = found.flatMap((r) => [r.side_a_family_id, r.side_b_family_id]).filter((f): f is string => !!f);
      const roots = await familyRoots(tx, [...new Set(sides)]);
      const groups = await familiesInGroups(tx, [...new Set([...roots.values()].map(groupOfKey).filter((g): g is string => !!g))]);
      const names = await familyNames(tx, [...new Set([...sides, ...found.flatMap((r) => r.constituent_family_ids ?? []), ...[...groups.values()].flat()])]);
      return { joins: found.map((row) => this.dto(row, familyId, role === 'OWNER', accountId, roots, groups, names)) };
    });
  }

  async one(accountId: string, familyIdValue: unknown, joinId: string): Promise<FamilyJoinDto> {
    const found = (await this.list(accountId, familyIdValue, uuid(joinId, 'join'))).joins[0];
    if (!found) throw refusal('JOIN_NOT_FOUND');
    return found;
  }

  private dto(
    row: Row, familyId: string, owner: boolean, accountId: string, roots: Map<string, string>,
    groups: Map<string, string[]>, names: Map<string, FamilyNameDto>,
  ): FamilyJoinDto {
    const side: Side | null = familyId === row.side_a_family_id ? 'A' : familyId === row.side_b_family_id ? 'B' : null;
    const now = this.clock.now().getTime();
    const status: FamilyJoinStatus = row.status === 'ASKED' && row.expires_at.getTime() <= now ? 'EXPIRED' : row.status;
    // Going on: read as it is now. Over or upward-pending for a bystander: the families the join was about.
    const insideOf = (family: string) => {
      const group = groupOfKey(roots.get(family)!);
      return group ? groups.get(group)! : [family];
    };
    let others: string[] = [];
    if (REVEALED.includes(status)) {
      if (!side) others = (row.constituent_family_ids ?? []).filter((f) => f !== familyId);
      else {
        const other = side === 'A' ? row.side_b_family_id! : row.side_a_family_id;
        // Once joined, both sides are in one big family: the other side of this join is its other family.
        others = status === 'ACTIVE' || status === 'SEPARATING' ? [other] : insideOf(other);
      }
    }
    const upward = !!(groupOfKey(row.side_a_root_key) || groupOfKey(row.side_b_root_key ?? ''));
    const myApproval = side === 'A' ? row.approved_a_by : side === 'B' ? row.approved_b_by : null;
    const theirApproval = side === 'A' ? row.approved_b_by : side === 'B' ? row.approved_a_by : null;
    const open = row.objection_deadline ? row.objection_deadline.getTime() > now : false;
    return {
      joinId: row.id,
      status,
      side,
      otherAnswered: side === 'A' && status === 'ASKED' && !!row.side_b_family_id,
      otherFamilies: others.map((f) => names.get(f)!),
      upward,
      missingGenerations: row.missing_generations,
      hasWarnings: REVEALED.includes(status) && row.has_warnings,
      approvedByMySide: !!myApproval,
      approvedByOtherSide: !!theirApproval,
      askedAt: row.asked_at.toISOString(),
      expiresAt: row.expires_at.toISOString(),
      objectionDeadline: row.objection_deadline?.toISOString() ?? null,
      activatedAt: row.activated_at?.toISOString() ?? null,
      separatesAt: row.separates_at?.toISOString() ?? null,
      separatedAt: row.separated_at?.toISOString() ?? null,
      canConsentToCompare: side === 'A' && status === 'ASKED' && !!row.side_b_family_id,
      canApprove: (side === 'A' && status === 'COMPARED') || (side === 'B' && status === 'WAITING_B' && row.approved_a_by !== accountId),
      canObject: !side && owner && status === 'OBJECTING' && open,
      canCancel: !!side && PENDING.includes(status),
      canSeparate: !!side && status === 'ACTIVE',
      canCancelSeparation: !!side && status === 'SEPARATING' && row.separates_at!.getTime() > now,
    };
  }

  // ---------------------------------------------------------------- the graph

  private async activate(tx: PoolClient, row: Row, actorId: string | null): Promise<void> {
    const now = this.clock.now();
    const groupA = groupOfKey(row.side_a_root_key);
    // The shared name starts as the inviting side's, until an owner of another family agrees to a new one.
    const group = (await tx.query<{ id: string }>(
      `INSERT INTO family_groups (name_nepali, name_english, created_by)
       SELECT name_nepali, name_english, $2::uuid FROM ${groupA ? 'family_groups' : 'families'} WHERE id = $1::uuid RETURNING id`,
      [groupA ?? row.side_a_family_id, actorId])).rows[0].id;
    await addGroupChildren(tx, group, [childOfKey(row.side_a_root_key), childOfKey(row.side_b_root_key!)], row.id);
    await tx.query("UPDATE family_joins SET status = 'ACTIVE', target_group_id = $2, activated_at = $3, version = version + 1 WHERE id = $1",
      [row.id, group, now]);
    await tx.query(
      'INSERT INTO family_ancestor_links (join_id, family_a, person_a_id, family_b, person_b_id) VALUES ($1, $2, $3, $4, $5)',
      [row.id, row.side_a_family_id, row.a_ancestor_person_id, row.side_b_family_id, row.b_ancestor_person_id]);
    const families = (await familiesInGroups(tx, [group])).get(group)!;
    // Proposals about the smaller big families no longer apply.
    await tx.query(
      `UPDATE family_group_change_proposals SET status = 'SUPERSEDED', decided_at = $2 WHERE status = 'PENDING' AND group_id = ANY($1::uuid[])`,
      [[groupA, groupOfKey(row.side_b_root_key!)].filter(Boolean), now]);
    await this.resetPending(tx, families, actorId);
    await tellFamilies(tx, actorId, families.map((f) => ({ action: 'FAMILY_JOIN_ACTIVATED', entityId: row.id, familyId: f, status: 'ACTIVE', version: row.version + 1 })));
  }

  /** Separation: the join's edge goes, and what the other joins still hold together stays. */
  private async cut(tx: PoolClient, row: Row): Promise<void> {
    const now = this.clock.now();
    const top = groupOfKey((await familyRoots(tx, [row.side_a_family_id])).get(row.side_a_family_id)!)!;
    const families = (await familiesInGroups(tx, [top])).get(top)!;
    await tx.query('SELECT 1 FROM families WHERE id = ANY($1::uuid[]) ORDER BY id FOR UPDATE', [families]);
    await tx.query("UPDATE family_joins SET status = 'SEPARATED', separated_at = $2, version = version + 1 WHERE id = $1", [row.id, now]);
    const standing = (await tx.query<StandingJoin>(
      `SELECT j.id, j.target_group_id, j.side_a_family_id, j.side_b_family_id FROM family_joins j
         JOIN family_groups g ON g.id = j.target_group_id
        WHERE j.status IN ('ACTIVE', 'SEPARATING') AND j.side_a_family_id = ANY($1::uuid[])
        ORDER BY j.activated_at, g.created_at, j.id`, [families])).rows;
    const groups = [...standing.map((j) => j.target_group_id), row.target_group_id!];
    await rebuildGroups(tx, groups, standing, now);
    // Two records stay one person only while their families are still joined.
    const roots = replayJoins(standing).roots;
    const parts = families.map((f) => ({ f, k: roots.get(f) ?? `F:${f}` }));
    await tx.query(
      `UPDATE family_ancestor_links l SET status = 'ENDED', ended_at = $2
         FROM jsonb_to_recordset($1::jsonb) AS a(f uuid, k text), jsonb_to_recordset($1::jsonb) AS b(f uuid, k text)
        WHERE l.status = 'ACTIVE' AND l.family_a = a.f AND l.family_b = b.f AND a.k <> b.k`, [JSON.stringify(parts), now]);
    const now_ = await familyRoots(tx, families);
    const left = families.filter((f) => now_.get(f) !== `G:${top}`);
    await tx.query(
      `UPDATE family_group_change_proposals SET status = CASE WHEN proposed_by_family_id = ANY($2::uuid[]) THEN 'WITHDRAWN' ELSE 'SUPERSEDED' END, decided_at = $3
        WHERE status = 'PENDING' AND group_id = ANY($1::uuid[])`, [groups, left, now]);
    await this.resetPending(tx, families, null, left);
    await tellFamilies(tx, null, families.map((f) => ({ action: 'FAMILY_JOIN_SEPARATED', entityId: row.id, familyId: f, status: 'SEPARATED', version: row.version + 1 })));
  }

  /**
   * After families joined or separated: every join still waiting that names one of them needs a new yes. One that
   * would now join a big family to itself, or repeat another, ends. An unanswered invitation follows its side,
   * except that it ends when that side was separated from others (`detached`).
   */
  private async resetPending(tx: PoolClient, families: readonly string[], actorId: string | null, detached: readonly string[] = []): Promise<void> {
    const waiting = (await tx.query<Row>(
      `SELECT * FROM family_joins WHERE status = ANY($2::text[]) AND (side_a_family_id = ANY($1::uuid[]) OR side_b_family_id = ANY($1::uuid[]))
        ORDER BY asked_at, id FOR UPDATE`, [families, PENDING])).rows;
    if (!waiting.length) return;
    const roots = await familyRoots(tx, [...new Set(waiting.flatMap((r) => [r.side_a_family_id, r.side_b_family_id]).filter((f): f is string => !!f))]);
    const pairs = new Set<string>();
    const ended: string[] = [];
    const kept: Array<{ id: string; a: string; b: string | null; ga: string | null; gb: string | null; status: string }> = [];
    const notices: JoinNotice[] = [];
    for (const row of waiting) {
      const a = roots.get(row.side_a_family_id)!;
      const b = row.side_b_family_id ? roots.get(row.side_b_family_id)! : null;
      const status = row.status === 'ASKED' ? 'ASKED' : 'COMPARED';
      const pair = b && status === 'COMPARED' ? [a, b].sort().join('|') : null;
      const over = a === b || (!!pair && pairs.has(pair))
        || (row.status === 'ASKED' && [row.side_a_family_id, row.side_b_family_id].some((f) => !!f && detached.includes(f)));
      if (pair) pairs.add(pair);
      if (over) ended.push(row.id);
      else kept.push({ id: row.id, a, b, ga: groupOfKey(a), gb: b ? groupOfKey(b) : null, status });
      if (over || (status === 'COMPARED' && row.status !== 'COMPARED')) {
        notices.push(...[row.side_a_family_id, row.side_b_family_id].filter((f): f is string => !!f).map((familyId) => ({
          action: over ? 'FAMILY_JOIN_ENDED' : 'FAMILY_JOIN_RESET', entityId: row.id, familyId, status: over ? 'WITHDRAWN' : status, version: row.version + 1,
        })));
      }
    }
    if (ended.length) await tx.query("UPDATE family_joins SET status = 'WITHDRAWN', version = version + 1 WHERE id = ANY($1::uuid[])", [ended]);
    if (kept.length) {
      await tx.query(
        `UPDATE family_joins j SET status = k.status, side_a_root_key = k.a, side_b_root_key = k.b, side_a_group_id = k.ga, side_b_group_id = k.gb,
           ${CLEAR_APPROVALS_SQL}, version = j.version + 1
           FROM jsonb_to_recordset($1::jsonb) AS k(id uuid, a text, b text, ga uuid, gb uuid, status text) WHERE j.id = k.id`, [JSON.stringify(kept)]);
    }
    await tellFamilies(tx, actorId, notices);
  }

  /**
   * Everything a yes was given for, read again under the lock. Answers null, or why not; a change of families,
   * records or approvers also takes the earlier yes back.
   */
  private async stillStands(tx: PoolClient, row: Row): Promise<'JOIN_CHANGED' | 'JOIN_ANCESTRY_CYCLE' | null> {
    const roots = await familyRoots(tx, [row.side_a_family_id, row.side_b_family_id!]);
    const families = await this.familiesOfSides(tx, row);
    await tx.query('SELECT 1 FROM families WHERE id = ANY($1::uuid[]) ORDER BY id FOR SHARE', [families]);
    let changed = roots.get(row.side_a_family_id) !== row.side_a_root_key || roots.get(row.side_b_family_id!) !== row.side_b_root_key
      || (!!row.constituent_family_ids && !same(row.constituent_family_ids, families))
      || !(await this.availableRecords(tx, row));
    for (const [account, family] of [[row.approved_a_by, row.side_a_family_id], [row.approved_b_by, row.side_b_family_id!]] as const) {
      // A join that is waiting has its yes from the inviting side, and later both.
      if (!account) { if (row.status === 'OBJECTING') changed = true; continue; }
      changed = changed || !(await this.stillAdmin(tx, account, family));
    }
    if (row.status === 'WAITING_B' && !row.approved_a_by) changed = true;
    if (changed) {
      // The sides as they are now, so that a new yes is asked about these.
      const [a, b] = [roots.get(row.side_a_family_id)!, roots.get(row.side_b_family_id!)!];
      if (a === b) {
        await this.end(tx, null, row, 'WITHDRAWN');
        return 'JOIN_CHANGED';
      }
      await this.assertPairFree(tx, row.id, a, b);
      await tx.query(
        `UPDATE family_joins SET status = 'COMPARED', side_a_root_key = $2, side_b_root_key = $3, side_a_group_id = $4, side_b_group_id = $5,
           ${CLEAR_APPROVALS_SQL}, version = version + 1 WHERE id = $1`, [row.id, a, b, groupOfKey(a), groupOfKey(b)]);
      await tellFamilies(tx, null, [row.side_a_family_id, row.side_b_family_id!].map((familyId) =>
        ({ action: 'FAMILY_JOIN_RESET', entityId: row.id, familyId, status: 'COMPARED', version: row.version + 1 })));
      return 'JOIN_CHANGED';
    }
    if (await this.graph.wouldLinkCreateCycle(row.a_ancestor_person_id, row.b_ancestor_person_id!, tx)) {
      if (row.status === 'OBJECTING') await this.end(tx, null, row, 'WITHDRAWN');
      return 'JOIN_ANCESTRY_CYCLE';
    }
    return null;
  }

  private async stillAdmin(tx: PoolClient, accountId: string, familyId: string): Promise<boolean> {
    return (await tx.query(
      `SELECT 1 FROM family_memberships m JOIN user_accounts u ON u.id = m.account_id
        WHERE m.account_id = $1 AND m.family_id = $2 AND m.status = 'ACTIVE' AND m.role IN ('OWNER', 'ADMIN')
          AND u.is_active AND NOT u.is_suspended AND u.deleted_at IS NULL AND u.deletion_effective_at IS NULL FOR SHARE OF m`,
      [accountId, familyId])).rows.length > 0;
  }

  private async familiesOfSides(tx: PoolClient, row: Row): Promise<string[]> {
    const roots = await familyRoots(tx, [row.side_a_family_id, row.side_b_family_id!]);
    const groups = await familiesInGroups(tx, [...roots.values()].map(groupOfKey).filter((g): g is string => !!g));
    return [...new Set([...roots].flatMap(([family, key]) => (groupOfKey(key) ? groups.get(groupOfKey(key)!)! : [family])))].sort();
  }

  private async tellTree(tx: PoolClient, actorId: string, row: Row, action: string, status: string): Promise<void> {
    const families = await this.familiesOfSides(tx, row);
    await tellFamilies(tx, actorId, families.map((familyId) => ({ action, entityId: row.id, familyId, status, version: row.version + 1 })));
  }

  private async end(tx: PoolClient, actorId: string | null, row: Row, status: 'WITHDRAWN' | 'DECLINED'): Promise<void> {
    await tx.query('UPDATE family_joins SET status = $2, version = version + 1 WHERE id = $1', [row.id, status]);
    await tellFamilies(tx, actorId, [row.side_a_family_id, row.side_b_family_id].filter((f): f is string => !!f).map((familyId) =>
      ({ action: 'FAMILY_JOIN_ENDED', entityId: row.id, familyId, status, version: row.version + 1 })));
  }

  // ---------------------------------------------------------------- the two records

  /** Of this family, shown, not a living child, and in no private branch. */
  private async recordAvailable(tx: PoolClient, familyId: string, personId: string): Promise<boolean> {
    const usable = (await tx.query(
      `SELECT 1 FROM persons x LEFT JOIN user_accounts xa ON xa.id = x.claimed_user_id
        WHERE x.id = $2 AND x.family_id = $1 AND x.is_archived = FALSE AND x.privacy_redacted_at IS NULL
          AND NOT ${livingMinorSql('x')} AND NOT (x.living_status <> 'DECEASED' AND ${accountMinorSql('xa')})
        FOR SHARE OF x`, [familyId, personId])).rows.length > 0;
    return usable && !(await this.inPrivateBranch(tx, [familyId])).includes(personId);
  }

  /** People of these families whom a private branch keeps to itself. A branch's first ancestor is never one. */
  private async inPrivateBranch(tx: PoolClient, familyIds: string[]): Promise<string[]> {
    return (await tx.query<{ person_id: string }>(
      `WITH RECURSIVE ${branchMembershipCtes('SELECT unnest($1::uuid[])')}
       SELECT DISTINCT m.person_id FROM bmembers m WHERE m.private
          AND NOT EXISTS (SELECT 1 FROM broots r WHERE r.person_id = m.person_id AND r.is_first)`, [familyIds])).rows.map((r) => r.person_id);
  }

  private async availableRecords(tx: PoolClient, row: Row): Promise<boolean> {
    return (await this.recordAvailable(tx, row.side_a_family_id, row.a_ancestor_person_id))
      && (await this.recordAvailable(tx, row.side_b_family_id!, row.b_ancestor_person_id!));
  }

  private async assertAncestor(tx: PoolClient, accountId: string, familyId: string, personId: string): Promise<void> {
    if ((await branchHidden(tx, accountId)).persons.includes(personId) || !(await this.recordAvailable(tx, familyId, personId))) {
      throw refusal('JOIN_ANCESTOR_NOT_AVAILABLE');
    }
  }

  private async records(tx: PoolClient, row: Row): Promise<{ a: AncestorRecordDto; b: AncestorRecordDto; differences: AncestorDifferences; hasWarnings: boolean }> {
    if (!(await this.availableRecords(tx, row))) throw refusal('JOIN_ANCESTOR_NOT_AVAILABLE');
    const hidden = await this.inPrivateBranch(tx, [row.side_a_family_id, row.side_b_family_id!]);
    const name = (person: string, language: string) =>
      `(SELECT full_name FROM person_names n WHERE n.person_id = ${person} AND n.language = '${language}' ORDER BY is_primary DESC, created_at LIMIT 1)`;
    const found = (await tx.query<{
      id: string; gender: AncestorRecordDto['gender']; deceased: boolean; ne: string | null; en: string | null;
      birth_bs: number | null; birth_ad: number | null; death_bs: number | null; death_ad: number | null; spouses: Array<{ ne: string | null; en: string | null }>;
    }>(
      `SELECT p.id, p.gender, p.living_status = 'DECEASED' AS deceased, ${name('p.id', 'ne')} AS ne, ${name('p.id', 'en')} AS en,
              p.birth_year_bs AS birth_bs, EXTRACT(YEAR FROM p.birth_date_ad)::int AS birth_ad,
              p.death_year_bs AS death_bs, EXTRACT(YEAR FROM p.death_date_ad)::int AS death_ad,
              COALESCE((SELECT jsonb_agg(jsonb_build_object('ne', ${name('q.id', 'ne')}, 'en', ${name('q.id', 'en')}))
                  FROM spouse_links s JOIN persons q ON q.id = s.spouse_id AND q.is_archived = FALSE AND NOT ${livingMinorSql('q')}
                 WHERE s.person_id = p.id AND (s.status IS NULL OR s.status <> 'CANCELLED') AND NOT (q.id = ANY($2::uuid[]))), '[]'::jsonb) AS spouses
         FROM persons p WHERE p.id = ANY($1::uuid[])`, [[row.a_ancestor_person_id, row.b_ancestor_person_id], hidden])).rows;
    const [one, two] = [row.a_ancestor_person_id, row.b_ancestor_person_id].map((id) => found.find((f) => f.id === id)!);
    const dto = (p: typeof one): AncestorRecordDto => ({
      nameNepali: p.ne, nameEnglish: p.en, gender: p.gender, deceased: p.deceased,
      birthYearBs: p.deceased ? p.birth_bs : null, birthYearAd: p.deceased ? p.birth_ad : null,
      deathYearBs: p.deceased ? p.death_bs : null, deathYearAd: p.deceased ? p.death_ad : null,
    });
    const [a, b] = [dto(one), dto(two)];
    const text = (v: string | null) => (v ?? '').normalize('NFC').replace(/\s+/g, ' ').trim().toLowerCase();
    const differs = (x: unknown, y: unknown) => x !== null && y !== null && x !== y;
    const names = (x: { ne: string | null; en: string | null }, y: { ne: string | null; en: string | null }) =>
      (!!x.ne && !!y.ne && text(x.ne) !== text(y.ne)) || (!!x.en && !!y.en && text(x.en) !== text(y.en));
    const match = (x: { ne: string | null; en: string | null }, y: { ne: string | null; en: string | null }) =>
      (!!x.ne && text(x.ne) === text(y.ne)) || (!!x.en && text(x.en) === text(y.en));
    const differences: AncestorDifferences = {
      name: names(one, two),
      gender: a.gender !== 'UNKNOWN' && b.gender !== 'UNKNOWN' && a.gender !== b.gender,
      birthYear: differs(a.birthYearBs, b.birthYearBs) || differs(a.birthYearAd, b.birthYearAd),
      deathYear: differs(a.deathYearBs, b.deathYearBs) || differs(a.deathYearAd, b.deathYearAd),
      deceased: a.deceased !== b.deceased,
      spouses: one.spouses.length !== two.spouses.length || !one.spouses.every((s) => two.spouses.some((o) => match(s, o))),
    };
    return { a, b, differences, hasWarnings: Object.values(differences).some(Boolean) };
  }

  // ---------------------------------------------------------------- who

  private actingFamily(body: unknown): string {
    allowedFields(body, ['familyId']);
    return uuid((body as { familyId?: unknown }).familyId, 'familyId').toLowerCase();
  }

  private async admin(tx: PoolClient, accountId: string, familyId: string): Promise<void> {
    if ((await roleIn(tx, accountId, familyId)) === 'MEMBER') throw refusal('JOIN_ADMIN_REQUIRED');
    await assertAdult(tx, accountId);
  }

  /** An admin of one of the two families, and which; anybody else hears that there is no such join. */
  private async party(tx: PoolClient, accountId: string, familyId: string, id: string, lock = true): Promise<{ row: Row; side: Side }> {
    await this.admin(tx, accountId, familyId);
    const row = await this.row(tx, id, lock);
    const side: Side | null = row?.side_a_family_id === familyId ? 'A' : row?.side_b_family_id === familyId ? 'B' : null;
    if (!row || !side) throw refusal('JOIN_NOT_FOUND');
    return { row, side };
  }

  private async row(tx: PoolClient, id: string, lock = true): Promise<Row | undefined> {
    return (await tx.query<Row>(`SELECT * FROM family_joins WHERE id = $1${lock ? ' FOR UPDATE' : ''}`, [id])).rows[0];
  }

  private async bySecret(tx: PoolClient, input: Record<string, unknown>): Promise<Row | undefined> {
    const { token, code } = input;
    if (typeof token === 'string' && /^[A-Za-z0-9_-]{43}$/.test(token)) {
      return (await tx.query<Row>('SELECT * FROM family_joins WHERE token_hash = $1 FOR UPDATE', [hash(token)])).rows[0];
    }
    const plain = typeof code === 'string' ? code.replace(/[\s-]/g, '').toUpperCase() : '';
    if (plain.length !== 10) return undefined;
    return (await tx.query<Row>('SELECT * FROM family_joins WHERE code_hash = $1 FOR UPDATE', [hash(plain)])).rows[0];
  }

  /** An unanswered invitation, still in time, whose sender still may send it and stands in no block with the caller. */
  private async usable(tx: PoolClient, accountId: string, input: Record<string, unknown>, known?: Row): Promise<Row> {
    const row = known ?? (await this.bySecret(tx, input));
    if (!row || row.status !== 'ASKED' || row.side_b_family_id || row.expires_at.getTime() <= this.clock.now().getTime()
      || !row.asked_by || !(await this.stillAdmin(tx, row.asked_by, row.side_a_family_id))
      || !(await this.recordAvailable(tx, row.side_a_family_id, row.a_ancestor_person_id))
      || (await this.blocked(tx, accountId, row.asked_by))) {
      throw refusal('JOIN_CODE_UNAVAILABLE');
    }
    return row;
  }

  private async assertPairFree(tx: PoolClient, id: string, rootA: string, rootB: string): Promise<void> {
    const taken = (await tx.query(
      `SELECT 1 FROM family_joins WHERE id <> $1 AND status = ANY($4::text[])
          AND LEAST(side_a_root_key, side_b_root_key) = LEAST($2::text, $3::text)
          AND GREATEST(side_a_root_key, side_b_root_key) = GREATEST($2::text, $3::text)`, [id, rootA, rootB, ONE_PER_PAIR])).rows.length;
    if (taken) throw refusal('JOIN_ALREADY');
  }

  private async blocked(tx: PoolClient, one: string, two: string): Promise<boolean> {
    return (await tx.query<{ blocked: boolean }>(
      `SELECT ${blockedBetweenSql('(SELECT $1::uuid)', '(SELECT $2::uuid)')} AS blocked`, [one, two])).rows[0].blocked;
  }

  private change<T>(run: (tx: PoolClient) => Promise<T>): Promise<T> {
    return this.db.transaction(async (tx) => {
      await tx.query(TREE_LOCK_SQL);
      return run(tx);
    });
  }
}
