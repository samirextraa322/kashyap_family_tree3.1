import { randomUUID } from 'crypto';
import { ForbiddenException, HttpException, Injectable, NotFoundException } from '@nestjs/common';
import type { PoolClient } from 'pg';
import type {
  FamilyBranchAdminOffersDto, FamilyBranchChangeKind, FamilyBranchPersonDto, FamilyBranchChangesDto, FamilyBranchDetailDto, FamilyBranchDto, FamilyBranchesDto, FamilyBranchPreviewDto,
} from '@kashyap/contracts';
import { livingMinorSql } from '../../common/privacy/known-minor';
import { allowedFields, uuid } from '../../common/validation/request-fields';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { branchHidden, branchMembershipCtes } from '../../database/repositories/branch-wall';
import { isMinor, loadAccountBirthDate, todayInNepal } from '../profile';

export const BRANCH_NAME_LENGTH = 60;
const BRANCHES_PER_FAMILY = 40;
const ADMINS_PER_BRANCH = 4;
export const PRIVACY_CHANGE_MS = 24 * 3_600_000;
export const UNDO_MS = 7 * 86_400_000;

const notFound = () => new NotFoundException({ errorCode: 'FAMILY_BRANCH_NOT_FOUND', message: 'Branch not found' });
export const branchRefusal = (status: number, errorCode: string, message: string, messageNepali: string) =>
  new HttpException({ statusCode: status, code: errorCode, errorCode, message, messageNepali }, status);
const ownerOnly = () => new ForbiddenException({ errorCode: 'FAMILY_OWNER_REQUIRED', message: 'Only the family owner can do this' });
const adminsDecide = () => branchRefusal(403, 'BRANCH_ADMINS_DECIDE',
  'This branch is private. Only its own admins choose its admins.', 'यो निजी शाखा हो। यसका व्यवस्थापक यसकै व्यवस्थापकले मात्र छान्छन्।');
const privateInTheWay = () => branchRefusal(409, 'BRANCH_PRIVATE',
  'A private branch is in the way. Its admins have to open it first.',
  'निजी शाखाका कारण यो मिल्दैन। पहिले त्यस शाखाका व्यवस्थापकले खुला गर्नुपर्छ।');

interface Me { accountId: string; familyId: string; role: 'OWNER' | 'ADMIN' | 'MEMBER'; personId: string | null }
export interface BranchRow {
  id: string; family_id: string; name_nepali: string | null; name_english: string | null; status: string;
  is_private: boolean; privacy_changed_at: Date | null; version: number;
}
interface Name { ne: string; en: string }
interface Snapshot {
  branches: Array<{ id: string; status: string; joined_into: string | null; name_nepali: string | null; name_english: string | null; is_private: boolean }>;
  roots: Array<{ person_id: string; branch_id: string; is_first: boolean }>;
  admins: Array<{ branch_id: string; account_id: string }>;
}
interface ChangeRow {
  id: string; family_id: string; kind: 'CREATE' | 'MOVE' | 'JOIN' | 'ARCHIVE'; branch_id: string; other_branch_id: string | null;
  made_at: Date; moved: number; before: Snapshot; after: Snapshot; undone_at: Date | null;
}
/** The same text for the same snapshot: the database does not keep the order of an object's keys. */
const same = (s: Snapshot) => JSON.stringify([
  s.branches.map((b) => [b.id, b.status, b.joined_into, b.name_nepali, b.name_english, b.is_private]),
  s.roots.map((r) => [r.person_id, r.branch_id, r.is_first]),
  s.admins.map((a) => [a.branch_id, a.account_id]),
]);

/** A name of a branch: the same plain characters as the name of a family. */
function branchName(value: unknown, field: string): string | null {
  if (value === undefined || value === null) return null;
  const text = typeof value === 'string' ? value.normalize('NFC').replace(/\s+/g, ' ').trim() : null;
  if (text === '') return null;
  if (text === null || [...text].length > BRANCH_NAME_LENGTH ||
      !/^(?:[\p{L}\p{M}\p{N} .,'’()\-&/।]|‌|‍)+$/u.test(text) || !/\p{L}/u.test(text)) {
    throw new HttpException({ statusCode: 400, errorCode: 'NAME_INVALID', field, message: 'Use a short name with letters, numbers and simple marks.',
      messageNepali: 'अक्षर, अंक र साधारण चिह्न भएको छोटो नाम राख्नुहोस्।' }, 400);
  }
  return text;
}

/**
 * Making and looking after family branches. Who belongs to one and what a private one hides is decided in
 * database/repositories/branch-wall.ts, never here. Every change holds the family's row, so changes take turns.
 *
 * The family owner manages open branches. No change that the owner makes may put anybody into, or take anybody out
 * of, a private branch ({@link keepingPrivate}): that is how the owner cannot look inside one by moving people.
 */
@Injectable()
export class FamilyBranchesService {
  constructor(private readonly db: DatabaseService, private readonly audit: AuditOutboxRepository) {}

  // ---- Reading

  async list(accountId: string, familyId: string): Promise<FamilyBranchesDto> {
    const id = uuid(familyId, 'family');
    return this.db.transaction(async (tx) => {
      const me = await this.member(tx, accountId, id);
      return { familyId: id, branches: await this.views(tx, me), canCreate: me.role === 'OWNER' };
    });
  }

  async one(accountId: string, branchId: string): Promise<FamilyBranchDetailDto> {
    const id = uuid(branchId, 'branch');
    return this.db.transaction(async (tx) => {
      const { me } = await this.branch(tx, accountId, id);
      return this.detail(tx, me, id);
    });
  }

  // ---- Making and naming

  async preview(accountId: string, familyId: string, body: unknown): Promise<FamilyBranchPreviewDto> {
    const id = uuid(familyId, 'family');
    allowedFields(body, ['personId']);
    const personId = uuid((body as { personId?: unknown }).personId, 'personId').toLowerCase();
    let preview: FamilyBranchPreviewDto | undefined;
    const undone = new Error('preview');
    // Made exactly as the real one would be, counted, and rolled back.
    await this.db.transaction(async (tx) => {
      const me = await this.owner(tx, accountId, id);
      const { branchId } = await this.make(tx, me, personId, 'Preview', 'Preview');
      const members = new Set((await this.visible(tx, me, (await this.members(tx, id)).get(branchId))));
      const children = (await tx.query<{ id: string }>(
        `SELECT DISTINCT l.child_id AS id FROM parent_links l JOIN persons p ON p.id = l.child_id AND p.is_archived = FALSE
          WHERE l.parent_id = $1 AND l.confidence = 'VERIFIED'`, [personId])).rows.map((r) => r.id).filter((c) => members.has(c));
      const names = await this.names(tx, children);
      const byChild = [];
      for (const child of children) {
        const below = (await tx.query<{ id: string }>(
          `WITH RECURSIVE down(id) AS (SELECT $1::uuid UNION SELECT l.child_id FROM down JOIN parent_links l ON l.parent_id = down.id AND l.confidence = 'VERIFIED')
           SELECT id FROM down UNION SELECT s.spouse_id FROM down JOIN spouse_links s ON s.person_id = down.id
           UNION SELECT s.person_id FROM down JOIN spouse_links s ON s.spouse_id = down.id`, [child])).rows;
        byChild.push({ personId: child, nameNepali: names.get(child)!.ne, nameEnglish: names.get(child)!.en, peopleCount: below.filter((b) => members.has(b.id)).length });
      }
      preview = { peopleCount: members.size, byChild };
      throw undone;
    }).catch((error) => { if (error !== undone) throw error; });
    return preview!;
  }

  async create(accountId: string, familyId: string, body: unknown): Promise<FamilyBranchDetailDto & { changeId: string }> {
    const id = uuid(familyId, 'family');
    allowedFields(body, ['personId', 'nameNepali', 'nameEnglish', 'adminPersonIds']);
    const input = body as Record<string, unknown>;
    const personId = uuid(input.personId, 'personId').toLowerCase();
    const [ne, en] = this.namePair(input);
    const admins = this.personIds(input.adminPersonIds, 2);
    return this.db.transaction(async (tx) => {
      const me = await this.owner(tx, accountId, id);
      const { branchId, changeId, ids } = await this.make(tx, me, personId, ne, en);
      await this.record(tx, 'FAMILY_BRANCH_MADE', branchId, accountId, {});
      if (admins.length) {
        for (const admin of admins) await this.appoint(tx, me, branchId, admin);
        await tx.query('UPDATE family_branch_changes SET after = $2 WHERE id = $1', [changeId, JSON.stringify(await this.snapshot(tx, ids))]);
      }
      return { ...await this.detail(tx, me, branchId), changeId };
    });
  }

  async rename(accountId: string, branchId: string, body: unknown): Promise<FamilyBranchDetailDto> {
    const id = uuid(branchId, 'branch');
    allowedFields(body, ['nameNepali', 'nameEnglish', 'version']);
    const input = body as Record<string, unknown>;
    const [ne, en] = this.namePair(input);
    return this.db.transaction(async (tx) => {
      const { me, branch } = await this.branch(tx, accountId, id);
      if (me.role !== 'OWNER') throw ownerOnly();
      if (input.version !== branch.version) {
        throw branchRefusal(409, 'BRANCH_CHANGED', 'This branch has changed. Look again before saving.', 'यो शाखा फेरिएको छ। फेरि हेरेर मात्र राख्नुहोस्।');
      }
      await tx.query('UPDATE family_branches SET name_nepali = $2, name_english = $3, version = version + 1, updated_at = NOW() WHERE id = $1', [id, ne, en]);
      await this.record(tx, 'FAMILY_BRANCH_RENAMED', id, accountId, {});
      return this.detail(tx, me, id);
    });
  }

  // ---- Admins. The owner chooses them while the branch is open; while it is private only its own admins do.

  async addAdmin(accountId: string, branchId: string, body: unknown): Promise<FamilyBranchDetailDto> {
    const id = uuid(branchId, 'branch');
    allowedFields(body, ['personId']);
    const personId = uuid((body as { personId?: unknown }).personId, 'personId').toLowerCase();
    return this.db.transaction(async (tx) => {
      const { me, branch } = await this.branch(tx, accountId, id);
      if (branch.is_private) {
        if (!(await this.isAdmin(tx, me, id))) throw adminsDecide();
      } else if (me.role !== 'OWNER') throw ownerOnly();
      await this.appoint(tx, me, id, personId);
      return this.detail(tx, me, id);
    });
  }

  /** An admin may always step down. The owner removes others, but not from a private branch. */
  async removeAdmin(accountId: string, branchId: string, personId: string): Promise<FamilyBranchDetailDto> {
    const id = uuid(branchId, 'branch');
    const person = uuid(personId, 'person').toLowerCase();
    return this.db.transaction(async (tx) => {
      const { me, branch } = await this.branch(tx, accountId, id);
      const self = me.personId === person;
      if (!self) {
        if (me.role !== 'OWNER') throw ownerOnly();
        if (branch.is_private) throw adminsDecide();
      }
      const gone = (await tx.query(
        `DELETE FROM family_branch_admins a USING family_memberships m WHERE a.branch_id = $1 AND m.account_id = a.account_id
            AND m.family_id = $2 AND m.person_id = $3 RETURNING a.account_id`, [id, me.familyId, person])).rows[0];
      if (gone) {
        const left = await this.admins(tx, id, (await this.members(tx, me.familyId)).get(id) ?? []);
        await this.tell(tx, 'FAMILY_BRANCH_ADMIN_REMOVED', id, accountId, self ? [...left.map((a) => a.account_id), await this.ownerAccount(tx, me.familyId)] : [gone.account_id]);
        if (!left.length) await this.tell(tx, 'FAMILY_BRANCH_NEEDS_ADMIN', id, accountId, [...(await this.memberAccounts(tx, id, me.familyId)), await this.ownerAccount(tx, me.familyId)]);
      }
      return this.detail(tx, me, id);
    });
  }

  /** Makes this member of the branch one of its admins. The caller has decided that the actor may. */
  private async appoint(tx: PoolClient, me: Me, branchId: string, personId: string): Promise<void> {
    const members = (await this.members(tx, me.familyId)).get(branchId) ?? [];
    const found = members.includes(personId) ? (await tx.query<{ account_id: string }>(
      `SELECT m.account_id FROM family_memberships m JOIN user_accounts u ON u.id = m.account_id JOIN persons p ON p.id = m.person_id
        WHERE m.family_id = $1 AND m.person_id = $2 AND m.status = 'ACTIVE' AND u.is_active AND NOT u.is_suspended AND u.deleted_at IS NULL
          AND u.deletion_effective_at IS NULL AND p.living_status = 'LIVING' AND p.is_archived = FALSE FOR SHARE OF m`, [me.familyId, personId])).rows[0] : undefined;
    if (!found) {
      throw branchRefusal(409, 'NOT_A_BRANCH_MEMBER', 'Only somebody of this branch who has joined with their own account can look after it.',
        'आफ्नै खाताबाट जोडिएका यस शाखाका व्यक्तिले मात्र यसको हेरचाह गर्न सक्छन्।');
    }
    await this.assertAdult(tx, found.account_id, personId);
    if ((await this.admins(tx, branchId, members)).length >= ADMINS_PER_BRANCH) {
      throw branchRefusal(409, 'TOO_MANY_ADMINS', 'This branch has enough admins.', 'यस शाखामा पर्याप्त व्यवस्थापक छन्।');
    }
    const added = (await tx.query('INSERT INTO family_branch_admins (branch_id, account_id) VALUES ($1, $2) ON CONFLICT DO NOTHING RETURNING account_id',
      [branchId, found.account_id])).rows[0];
    if (added) await this.tell(tx, 'FAMILY_BRANCH_ADMIN_ADDED', branchId, me.accountId, [found.account_id]);
  }

  /** Whoever looks after a branch decides for others, so only somebody known to be an adult does. */
  private async assertAdult(tx: PoolClient, accountId: string, personId: string): Promise<void> {
    if (isMinor((await loadAccountBirthDate(tx, accountId)).birthDate, todayInNepal()) !== false ||
        (await tx.query(`SELECT 1 FROM persons p WHERE p.id = $1 AND ${livingMinorSql('p')}`, [personId])).rows.length) {
      throw branchRefusal(403, 'MINOR_NOT_ALLOWED', 'This action is available from age 18.', 'यो काम १८ वर्ष पुगेपछि मात्र गर्न सकिन्छ।');
    }
  }

  private personIds(value: unknown, most: number): string[] {
    if (value === undefined || value === null) return [];
    if (!Array.isArray(value) || value.length > most) throw branchRefusal(400, 'TOO_MANY_ADMINS', `Choose at most ${most} admins.`, 'व्यवस्थापक धेरै भए।');
    return [...new Set(value.map((v) => uuid(v, 'adminPersonIds').toLowerCase()))];
  }

  /** The caller is an admin of this branch and still one of its people. */
  async isAdmin(tx: PoolClient, me: Me, branchId: string): Promise<boolean> {
    return (await this.admins(tx, branchId, (await this.members(tx, me.familyId)).get(branchId) ?? [])).some((a) => a.account_id === me.accountId);
  }

  async ownerAccount(tx: PoolClient, familyId: string): Promise<string> {
    return (await tx.query("SELECT account_id FROM family_memberships WHERE family_id = $1 AND role = 'OWNER' AND status = 'ACTIVE' LIMIT 1", [familyId])).rows[0]?.account_id;
  }

  /** The accounts of the branch's own people. */
  async memberAccounts(tx: PoolClient, branchId: string, familyId: string): Promise<string[]> {
    return (await tx.query<{ account_id: string }>(
      "SELECT account_id FROM family_memberships WHERE family_id = $1 AND status = 'ACTIVE' AND person_id = ANY($2::uuid[])",
      [familyId, (await this.members(tx, familyId)).get(branchId) ?? []])).rows.map((r) => r.account_id);
  }

  /** A notice in both languages (family-notices.ts), without names; never to the one who acted. */
  async tell(tx: PoolClient, action: string, branchId: string, actorId: string, recipients: Array<string | undefined>): Promise<void> {
    const recipientIds = [...new Set(recipients.filter((r): r is string => !!r && r !== actorId))];
    if (recipientIds.length) await this.record(tx, action, branchId, actorId, { recipientIds });
  }

  // ---- Private or open. One admin of the branch decides; the owner and everybody else cannot.

  async setPrivacy(accountId: string, branchId: string, body: unknown): Promise<FamilyBranchDetailDto> {
    const id = uuid(branchId, 'branch');
    allowedFields(body, ['private']);
    const wanted = (body as { private?: unknown }).private;
    if (typeof wanted !== 'boolean') throw branchRefusal(400, 'PRIVATE_REQUIRED', 'Choose private or open.', 'निजी वा खुला रोज्नुहोस्।');
    return this.db.transaction(async (tx) => {
      const { me, branch } = await this.branch(tx, accountId, id);
      if (!(await this.isAdmin(tx, me, id))) {
        throw new ForbiddenException({ errorCode: 'BRANCH_ADMIN_REQUIRED', message: 'An admin of this branch can change this' });
      }
      if (branch.is_private === wanted) return this.detail(tx, me, id);
      // Once a day. Closing again after it was opened waits too, so nobody is sent notices all day.
      if (branch.privacy_changed_at && Date.now() - new Date(branch.privacy_changed_at).getTime() < PRIVACY_CHANGE_MS) {
        throw branchRefusal(429, 'BRANCH_PRIVACY_TOO_SOON', 'This can be changed once a day. Try again tomorrow.', 'यो दिनमा एक पटक मात्र फेर्न मिल्छ। भोलि प्रयास गर्नुहोस्।');
      }
      await tx.query('UPDATE family_branches SET is_private = $2, privacy_changed_at = NOW(), version = version + 1, updated_at = NOW() WHERE id = $1', [id, wanted]);
      if (!wanted) await tx.query('DELETE FROM family_branch_admin_offers WHERE branch_id = $1', [id]);
      await this.record(tx, wanted ? 'FAMILY_BRANCH_MADE_PRIVATE' : 'FAMILY_BRANCH_MADE_OPEN', id, accountId, {});
      const members = (await this.members(tx, me.familyId)).get(id) ?? [];
      await this.tell(tx, wanted ? 'FAMILY_BRANCH_PRIVATE' : 'FAMILY_BRANCH_OPEN', id, accountId,
        [...await this.memberAccounts(tx, id, me.familyId), ...(await this.admins(tx, id, members)).map((a) => a.account_id), await this.ownerAccount(tx, me.familyId)]);
      return this.detail(tx, me, id);
    });
  }

  // ---- Moving, joining and putting away. Only the owner, never with a private branch, each undoable for 7 days.

  async move(accountId: string, branchId: string, body: unknown): Promise<FamilyBranchDetailDto> {
    const id = uuid(branchId, 'branch');
    allowedFields(body, ['personId']);
    const personId = uuid((body as { personId?: unknown }).personId, 'personId').toLowerCase();
    return this.db.transaction(async (tx) => {
      const me = await this.openForOwner(tx, accountId, id);
      if (!(await tx.query('SELECT 1 FROM persons WHERE id = $1 AND family_id = $2 AND is_archived = FALSE FOR SHARE', [personId, me.familyId])).rows.length) {
        throw new NotFoundException({ errorCode: 'PERSON_NOT_FOUND', message: 'Person not found' });
      }
      const root = (await tx.query('SELECT branch_id, is_first FROM family_branch_roots WHERE person_id = $1', [personId])).rows[0];
      if (root?.branch_id === id) return this.detail(tx, me, id);
      if (root?.is_first) {
        throw branchRefusal(409, 'BRANCH_FIRST_ANCESTOR', 'A branch starts from this person. Join the two branches instead.',
          'यस व्यक्तिबाट एउटा शाखा सुरु हुन्छ। बरु दुई शाखा जोड्नुहोस्।');
      }
      await this.change(tx, me, 'MOVE', id, root?.branch_id ?? null, () => tx.query(
        `INSERT INTO family_branch_roots (person_id, branch_id, family_id) VALUES ($1, $2, $3)
         ON CONFLICT (person_id) DO UPDATE SET branch_id = EXCLUDED.branch_id, added_at = NOW()`, [personId, id, me.familyId]));
      return this.detail(tx, me, id);
    });
  }

  async join(accountId: string, branchId: string, body: unknown): Promise<FamilyBranchDetailDto> {
    const id = uuid(branchId, 'branch');
    allowedFields(body, ['intoBranchId', 'adminPersonIds']);
    const input = body as Record<string, unknown>;
    const into = uuid(input.intoBranchId, 'intoBranchId').toLowerCase();
    const keep = input.adminPersonIds === undefined ? null : this.personIds(input.adminPersonIds, 2);
    if (into === id.toLowerCase()) throw branchRefusal(400, 'SAME_BRANCH', 'Choose two different branches.', 'दुई फरक शाखा रोज्नुहोस्।');
    return this.db.transaction(async (tx) => {
      const me = await this.openForOwner(tx, accountId, id);
      if ((await this.openForOwner(tx, accountId, into)).familyId !== me.familyId) throw notFound();
      await this.joinOpen(tx, me, id, into, keep);
      return this.detail(tx, me, into);
    });
  }

  /**
   * Joins the open branch `id` into the open branch `into`, with history and undo. The caller holds the family's
   * row and has decided that the actor may: the owner above, or a merge of the two records they start from.
   */
  async joinOpen(tx: PoolClient, me: Pick<Me, 'accountId' | 'familyId'>, id: string, into: string, keep: string[] | null = null): Promise<void> {
    await this.change(tx, me, 'JOIN', into, id, async () => {
      const members = await this.members(tx, me.familyId);
      const both = [...await this.admins(tx, into, members.get(into) ?? []), ...await this.admins(tx, id, members.get(id) ?? [])];
      if (keep && keep.some((person) => !both.some((a) => a.person_id === person))) {
        throw branchRefusal(409, 'NOT_A_BRANCH_ADMIN', 'Choose from the admins of the two branches.', 'दुई शाखाका व्यवस्थापकमध्येबाट रोज्नुहोस्।');
      }
      await tx.query('UPDATE family_branch_roots SET branch_id = $2, is_first = FALSE WHERE branch_id = $1', [id, into]);
      await tx.query("UPDATE family_branches SET status = 'JOINED', joined_into = $2, version = version + 1, updated_at = NOW() WHERE id = $1", [id, into]);
      await tx.query('DELETE FROM family_branch_admins WHERE branch_id = $1', [id]);
      await tx.query('DELETE FROM family_branch_admin_offers WHERE branch_id = $1', [id]);
      if (!keep) return;
      await tx.query('DELETE FROM family_branch_admins WHERE branch_id = $1', [into]);
      for (const admin of both.filter((a) => keep.includes(a.person_id))) {
        await tx.query('INSERT INTO family_branch_admins (branch_id, account_id) VALUES ($1, $2) ON CONFLICT DO NOTHING', [into, admin.account_id]);
      }
    });
  }

  async archive(accountId: string, branchId: string): Promise<{ success: true }> {
    const id = uuid(branchId, 'branch');
    return this.db.transaction(async (tx) => {
      const me = await this.openForOwner(tx, accountId, id);
      await this.change(tx, me, 'ARCHIVE', id, null, async () => {
        await tx.query('DELETE FROM family_branch_roots WHERE branch_id = $1', [id]);
        await tx.query('DELETE FROM family_branch_admins WHERE branch_id = $1', [id]);
        await tx.query('DELETE FROM family_branch_admin_offers WHERE branch_id = $1', [id]);
        await tx.query("UPDATE family_branches SET status = 'ARCHIVED', version = version + 1, updated_at = NOW() WHERE id = $1", [id]);
      });
      return { success: true as const };
    });
  }

  /** Recorded earlier generations first; suggestions never constrain the normal picker. */
  async ancestors(accountId: string, familyId: string): Promise<{ ancestors: FamilyBranchPersonDto[] }> {
    const id = uuid(familyId, 'family');
    return this.db.transaction(async (tx) => {
      const me = await this.owner(tx, accountId, id);
      const rows = (await tx.query<{ id: string }>(
        `SELECT p.id FROM persons p
          WHERE p.family_id = $1 AND NOT p.is_archived AND NOT (${livingMinorSql('p')})
            AND EXISTS (SELECT 1 FROM parent_links l JOIN persons child ON child.id = l.child_id
              WHERE l.parent_id = p.id AND l.confidence = 'VERIFIED'
                AND l.parent_type IN ('BIOLOGICAL', 'ADOPTIVE')
                AND child.family_id = $1 AND NOT child.is_archived)
          ORDER BY p.generation ASC NULLS LAST, p.birth_date_ad ASC NULLS LAST, p.id`, [id])).rows;
      const visible = (await this.visible(tx, me, rows.map((r) => r.id))).slice(0, 6);
      const names = await this.names(tx, visible);
      return { ancestors: visible.map((personId) => ({
        personId, nameNepali: names.get(personId)!.ne, nameEnglish: names.get(personId)!.en,
      })) };
    });
  }

  /** The owner sees every change of the family; a branch admin those of their own branch. */
  async changes(accountId: string, familyId: string): Promise<FamilyBranchChangesDto> {
    const id = uuid(familyId, 'family');
    return this.db.transaction(async (tx) => {
      const me = await this.member(tx, accountId, id);
      const members = await this.members(tx, id);
      const mine: string[] = [];
      for (const [branchId, people] of members) {
        if ((await this.admins(tx, branchId, people)).some((a) => a.account_id === accountId)) mine.push(branchId);
      }
      if (me.role !== 'OWNER' && !mine.length) throw ownerOnly();
      const rows = (await tx.query<Omit<ChangeRow, 'kind'> & { kind: FamilyBranchChangeKind; ne: string | null; en: string | null; one_private: boolean; other_ne: string | null; other_en: string | null; other_private: boolean | null; actor_person: string | null }>(
        // Read the existing durable intents, including ones still awaiting audit delivery.
        // Their IDs keep privacy changes separate from the undoable move records.
        `WITH history AS (
           SELECT id, family_id, kind::text, branch_id, other_branch_id, actor_id::text AS actor_id, made_at, moved, before, after, undone_at
             FROM family_branch_changes WHERE family_id = $1
           UNION ALL
           SELECT a.id, b.family_id,
                  CASE a.action WHEN 'FAMILY_BRANCH_MADE_PRIVATE' THEN 'MADE_PRIVATE' ELSE 'MADE_OPEN' END,
                  b.id, NULL::uuid, a.actor_id, a.created_at, 0, '{}'::jsonb, '{}'::jsonb, NULL::timestamptz
             FROM audit_outbox a JOIN family_branches b ON b.id::text = a.entity_id
            WHERE a.entity_type = 'FAMILY_BRANCH'
              AND a.action IN ('FAMILY_BRANCH_MADE_PRIVATE', 'FAMILY_BRANCH_MADE_OPEN')
              AND b.family_id = $1
         )
         SELECT c.*, b.name_nepali AS ne, b.name_english AS en, b.is_private AS one_private, o.name_nepali AS other_ne, o.name_english AS other_en,
                o.is_private AS other_private, m.person_id AS actor_person
           FROM history c JOIN family_branches b ON b.id = c.branch_id
           LEFT JOIN family_branches o ON o.id = c.other_branch_id
           LEFT JOIN family_memberships m ON m.account_id::text = c.actor_id AND m.family_id = c.family_id AND m.status = 'ACTIVE'
          WHERE c.family_id = $1 AND ($2::boolean OR c.branch_id = ANY($3::uuid[]) OR c.other_branch_id = ANY($3::uuid[]))
          ORDER BY c.made_at DESC, c.id LIMIT 100`, [id, me.role === 'OWNER', mine])).rows;
      const names = await this.names(tx, rows.flatMap((r) => (r.actor_person ? [r.actor_person] : [])));
      const shut = (branchId: string | null, isPrivate: boolean | null) =>
        !!branchId && !!isPrivate && !(me.personId && (members.get(branchId) ?? []).includes(me.personId));
      const changes = [];
      for (const row of rows) {
        const private_ = shut(row.branch_id, row.one_private) || shut(row.other_branch_id, row.other_private);
        const privacyChange = row.kind === 'MADE_PRIVATE' || row.kind === 'MADE_OPEN';
        const until = new Date(new Date(row.made_at).getTime() + (privacyChange ? 0 : UNDO_MS));
        changes.push({
          changeId: row.id, branchId: row.branch_id, kind: row.kind, branchNameNepali: row.ne, branchNameEnglish: row.en,
          otherBranchNameNepali: row.other_ne, otherBranchNameEnglish: row.other_en, peopleCount: privacyChange || private_ ? null : row.moved,
          byNameNepali: row.actor_person ? names.get(row.actor_person)!.ne : null,
          byNameEnglish: row.actor_person ? names.get(row.actor_person)!.en : null,
          madeAt: new Date(row.made_at).toISOString(), undoUntil: until.toISOString(),
          undoneAt: row.undone_at ? new Date(row.undone_at).toISOString() : null,
          canUndo: !privacyChange && me.role === 'OWNER' && !row.undone_at && until.getTime() > Date.now() &&
            await this.standsAsMade(tx, row),
        });
      }
      return { changes };
    });
  }

  /** Puts the branches back as they were, only while nothing has touched them since. */
  async undo(accountId: string, changeId: string): Promise<{ success: true }> {
    const id = uuid(changeId, 'change');
    const gone = () => new NotFoundException({ errorCode: 'BRANCH_CHANGE_NOT_FOUND', message: 'Change not found' });
    return this.db.transaction(async (tx) => {
      const of = (await tx.query('SELECT family_id FROM family_branch_changes WHERE id = $1', [id])).rows[0];
      if (!of) throw gone();
      const me = await this.member(tx, accountId, of.family_id).catch(() => { throw gone(); });
      if (me.role !== 'OWNER') throw ownerOnly();
      const row = (await tx.query<ChangeRow>('SELECT * FROM family_branch_changes WHERE id = $1 FOR UPDATE', [id])).rows[0];
      if (row.undone_at) return { success: true as const };
      if (new Date(row.made_at).getTime() + UNDO_MS <= Date.now()) {
        throw branchRefusal(409, 'UNDO_CLOSED', 'This can no longer be undone. Undo is open for 7 days.', 'अब फिर्ता गर्न मिल्दैन। ७ दिनसम्म मात्र फिर्ता गर्न सकिन्छ।');
      }
      if (!(await this.standsAsMade(tx, row))) {
        throw branchRefusal(409, 'BRANCH_CHANGED_SINCE', 'Something has changed since. Undoing would lose that, so nothing was done.',
          'त्यसपछि केही फेरिएको छ। फिर्ता गर्दा त्यो हराउने भएकाले केही गरिएन।');
      }
      const { before, after } = row;
      await this.keepingPrivate(tx, me.familyId, async () => {
        const touched = after.branches.map((b) => b.id);
        await tx.query('DELETE FROM family_branch_admins WHERE branch_id = ANY($1::uuid[])', [touched]);
        await tx.query('DELETE FROM family_branch_roots WHERE branch_id = ANY($1::uuid[])', [touched]);
        for (const branchId of touched) {
          const was = before.branches.find((b) => b.id === branchId);
          // A branch that the change made is put away, not deleted: its history stays.
          await tx.query(
            `UPDATE family_branches SET status = $2, joined_into = $3, version = version + 1, updated_at = NOW() WHERE id = $1`,
            [branchId, was?.status ?? 'ARCHIVED', was?.joined_into ?? null]);
        }
        for (const root of before.roots) {
          await tx.query('INSERT INTO family_branch_roots (person_id, branch_id, family_id, is_first) VALUES ($1, $2, $3, $4)',
            [root.person_id, root.branch_id, me.familyId, root.is_first]);
        }
        for (const admin of before.admins) {
          await tx.query('INSERT INTO family_branch_admins (branch_id, account_id) SELECT $1, id FROM user_accounts WHERE id = $2', [admin.branch_id, admin.account_id]);
        }
      });
      await tx.query('UPDATE family_branch_changes SET undone_at = NOW(), undone_by = $2 WHERE id = $1', [id, accountId]);
      await this.record(tx, 'FAMILY_BRANCH_CHANGE_UNDONE', row.branch_id, accountId, { changeId: id });
      await this.tell(tx, 'FAMILY_BRANCH_MOVE_UNDONE', row.branch_id, accountId, await this.adminAccounts(tx, after.branches.map((b) => b.id)));
      return { success: true as const };
    });
  }

  /** The owner, on a branch that is open. */
  private async openForOwner(tx: PoolClient, accountId: string, branchId: string): Promise<Me> {
    const { me, branch } = await this.branch(tx, accountId, branchId);
    if (me.role !== 'OWNER') throw ownerOnly();
    if (branch.is_private) throw privateInTheWay();
    return me;
  }

  /** The named branches, where they start and who looks after them, in one fixed order so that two can be compared. */
  private async snapshot(tx: PoolClient, ids: string[]): Promise<Snapshot> {
    return {
      branches: (await tx.query<Snapshot['branches'][number]>(
        'SELECT id, status, joined_into, name_nepali, name_english, is_private FROM family_branches WHERE id = ANY($1::uuid[]) ORDER BY id', [ids])).rows,
      roots: (await tx.query<Snapshot['roots'][number]>(
        'SELECT person_id, branch_id, is_first FROM family_branch_roots WHERE branch_id = ANY($1::uuid[]) ORDER BY person_id', [ids])).rows,
      admins: (await tx.query<Snapshot['admins'][number]>(
        'SELECT branch_id, account_id FROM family_branch_admins WHERE branch_id = ANY($1::uuid[]) ORDER BY branch_id, account_id', [ids])).rows,
    };
  }

  private async standsAsMade(tx: PoolClient, row: Pick<ChangeRow, 'before' | 'after'>): Promise<boolean> {
    const now = await this.snapshot(tx, row.after.branches.map((b) => b.id));
    if (same(now) !== same(row.after)) return false;
    // Nothing starts again from a record that a merge has closed.
    if ((await tx.query("SELECT 1 FROM persons WHERE id = ANY($1::uuid[]) AND is_archived AND archive_reason LIKE 'MERGED_INTO:%'",
      [row.before.roots.map((r) => r.person_id)])).rows.length) return false;
    // A starting person who has since been put somewhere else would be taken back from there.
    const elsewhere = (await tx.query('SELECT 1 FROM family_branch_roots WHERE person_id = ANY($1::uuid[]) AND NOT (branch_id = ANY($2::uuid[]))',
      [row.before.roots.map((r) => r.person_id), row.after.branches.map((b) => b.id)])).rows;
    return !elsewhere.length;
  }

  /** One change of the branches, remembered so that it can be undone. */
  private async change(tx: PoolClient, me: Pick<Me, 'accountId' | 'familyId'>, kind: ChangeRow['kind'], branchId: string, other: string | null, work: () => Promise<unknown>): Promise<string> {
    const ids = [branchId, ...(other ? [other] : [])];
    const count = async () => new Set([...await this.members(tx, me.familyId)].flatMap(([b, people]) => people.map((p) => `${b} ${p}`)));
    const before = await this.snapshot(tx, ids);
    const was = await count();
    await this.keepingPrivate(tx, me.familyId, work);
    const after = await this.snapshot(tx, ids);
    const is = await count();
    // People who are somewhere they were not before; for a branch put away, those who left it.
    const person = (entry: string) => entry.split(' ')[1];
    const entered = [...is].filter((e) => !was.has(e)), left = [...was].filter((e) => !is.has(e));
    const moved = new Set((entered.length ? entered : left).map(person)).size;
    const changeId = (await tx.query(
      `INSERT INTO family_branch_changes (family_id, kind, branch_id, other_branch_id, actor_id, moved, before, after)
       VALUES ($1, $2, $3, $4, $5, $6, $7, $8) RETURNING id`,
      [me.familyId, kind, branchId, other, me.accountId, moved, JSON.stringify(before), JSON.stringify(after)])).rows[0].id as string;
    await this.record(tx, 'FAMILY_BRANCH_CHANGED', branchId, me.accountId, { changeId, kind });
    await this.tell(tx, 'FAMILY_BRANCH_MOVED', branchId, me.accountId,
      [...await this.adminAccounts(tx, ids), ...before.admins.map((a) => a.account_id)]);
    return changeId;
  }

  private async adminAccounts(tx: PoolClient, branchIds: string[]): Promise<string[]> {
    return (await tx.query<{ account_id: string }>('SELECT DISTINCT account_id FROM family_branch_admins WHERE branch_id = ANY($1::uuid[])', [branchIds])).rows.map((r) => r.account_id);
  }

  // ---- A private branch with no admin left. The owner chooses among its members who offer, and still sees nothing.

  async offerToLookAfter(accountId: string, branchId: string): Promise<FamilyBranchDetailDto> {
    const id = uuid(branchId, 'branch');
    return this.db.transaction(async (tx) => {
      const { me, branch } = await this.branch(tx, accountId, id);
      const members = (await this.members(tx, me.familyId)).get(id) ?? [];
      if (!me.personId || !members.includes(me.personId)) {
        throw new ForbiddenException({ errorCode: 'NOT_A_BRANCH_MEMBER', message: 'Only somebody of this branch can offer' });
      }
      await this.withoutAdmin(tx, branch, members);
      await this.assertAdult(tx, accountId, me.personId);
      const added = (await tx.query('INSERT INTO family_branch_admin_offers (branch_id, account_id) VALUES ($1, $2) ON CONFLICT DO NOTHING RETURNING id', [id, accountId])).rows[0];
      if (added) await this.tell(tx, 'FAMILY_BRANCH_ADMIN_OFFERED', id, accountId, [await this.ownerAccount(tx, me.familyId)]);
      return this.detail(tx, me, id);
    });
  }

  /** Names only: no id that opens a person. */
  async offers(accountId: string, branchId: string): Promise<FamilyBranchAdminOffersDto> {
    const id = uuid(branchId, 'branch');
    return this.db.transaction(async (tx) => {
      const { me, branch } = await this.branch(tx, accountId, id);
      if (me.role !== 'OWNER') throw ownerOnly();
      const members = (await this.members(tx, me.familyId)).get(id) ?? [];
      await this.withoutAdmin(tx, branch, members);
      const rows = (await tx.query<{ id: string; person_id: string; offered_at: Date }>(
        `SELECT o.id, m.person_id, o.offered_at FROM family_branch_admin_offers o
           JOIN family_memberships m ON m.account_id = o.account_id AND m.family_id = $2 AND m.status = 'ACTIVE'
           JOIN user_accounts u ON u.id = o.account_id AND u.is_active AND NOT u.is_suspended AND u.deleted_at IS NULL
          WHERE o.branch_id = $1 AND o.account_id <> $3 AND m.person_id = ANY($4::uuid[]) ORDER BY o.offered_at, o.id`,
        [id, me.familyId, accountId, members])).rows;
      const names = await this.names(tx, rows.map((r) => r.person_id));
      return { offers: rows.map((r) => ({
        offerId: r.id, nameNepali: names.get(r.person_id)!.ne, nameEnglish: names.get(r.person_id)!.en, offeredAt: new Date(r.offered_at).toISOString(),
      })) };
    });
  }

  async acceptOffer(accountId: string, branchId: string, offerId: string): Promise<FamilyBranchDetailDto> {
    const id = uuid(branchId, 'branch');
    const offer = uuid(offerId, 'offer');
    return this.db.transaction(async (tx) => {
      const { me, branch } = await this.branch(tx, accountId, id);
      if (me.role !== 'OWNER') throw ownerOnly();
      await this.withoutAdmin(tx, branch, (await this.members(tx, me.familyId)).get(id) ?? []);
      const found = (await tx.query<{ person_id: string }>(
        `SELECT m.person_id FROM family_branch_admin_offers o
           JOIN family_memberships m ON m.account_id = o.account_id AND m.family_id = $3 AND m.status = 'ACTIVE'
          WHERE o.id = $1 AND o.branch_id = $2 AND o.account_id <> $4`, [offer, id, me.familyId, accountId])).rows[0];
      if (!found) throw new NotFoundException({ errorCode: 'BRANCH_OFFER_NOT_FOUND', message: 'Offer not found' });
      await this.appoint(tx, me, id, found.person_id);
      await tx.query('DELETE FROM family_branch_admin_offers WHERE branch_id = $1', [id]);
      await this.tell(tx, 'FAMILY_BRANCH_NEW_ADMIN', id, accountId, await this.memberAccounts(tx, id, me.familyId));
      return this.detail(tx, me, id);
    });
  }

  private async withoutAdmin(tx: PoolClient, branch: BranchRow, members: string[]): Promise<void> {
    if (!branch.is_private || (await this.admins(tx, branch.id, members)).length) {
      throw branchRefusal(409, 'BRANCH_HAS_ADMIN', 'This is only for a private branch without an admin.', 'यो व्यवस्थापक नभएको निजी शाखाका लागि मात्र हो।');
    }
  }

  private namePair(input: Record<string, unknown>): [string | null, string | null] {
    const pair: [string | null, string | null] = [branchName(input.nameNepali, 'nameNepali'), branchName(input.nameEnglish, 'nameEnglish')];
    if (!pair[0] && !pair[1]) {
      throw branchRefusal(400, 'NAME_REQUIRED', 'A branch needs a name.', 'शाखाको नाम चाहिन्छ।');
    }
    return pair;
  }

  /** A new branch from this ancestor, inside the caller's transaction. */
  private async make(tx: PoolClient, me: Me, personId: string, ne: string | null, en: string | null): Promise<{ branchId: string; changeId: string; ids: string[] }> {
    const many = (await tx.query("SELECT count(*)::int AS n FROM family_branches WHERE family_id = $1 AND status = 'ACTIVE'", [me.familyId])).rows[0];
    if (many.n >= BRANCHES_PER_FAMILY) throw branchRefusal(409, 'TOO_MANY_BRANCHES', 'This family has enough branches.', 'यस परिवारमा धेरै शाखा भइसके।');
    await this.startingPerson(tx, me.familyId, personId);
    if ((await tx.query('SELECT 1 FROM family_branch_roots WHERE person_id = $1 AND is_first', [personId])).rows.length) {
      throw branchRefusal(409, 'BRANCH_STARTS_THERE', 'A branch already starts from this person.', 'यस व्यक्तिबाट एउटा शाखा पहिले नै सुरु भएको छ।');
    }
    const branchId = randomUUID();
    const from = (await tx.query<{ branch_id: string }>('SELECT branch_id FROM family_branch_roots WHERE person_id = $1', [personId])).rows[0]?.branch_id;
    const changeId = await this.change(tx, me, 'CREATE', branchId, from ?? null, async () => {
      await tx.query('INSERT INTO family_branches (id, family_id, name_nepali, name_english, created_by) VALUES ($1, $2, $3, $4, $5)',
        [branchId, me.familyId, ne, en, me.accountId]);
      // A line that was moved into another branch starts its own from now.
      await tx.query('DELETE FROM family_branch_roots WHERE person_id = $1', [personId]);
      await tx.query('INSERT INTO family_branch_roots (person_id, branch_id, family_id, is_first) VALUES ($1, $2, $3, TRUE)', [personId, branchId, me.familyId]);
    });
    return { branchId, changeId, ids: [branchId, ...(from ? [from] : [])] };
  }

  /** Somebody of this family with at least one child recorded; a branch of nobody below is not a branch. */
  private async startingPerson(tx: PoolClient, familyId: string, personId: string): Promise<void> {
    const found = (await tx.query<{ children: boolean }>(
      `SELECT EXISTS(SELECT 1 FROM parent_links l JOIN persons c ON c.id = l.child_id AND c.is_archived = FALSE
              WHERE l.parent_id = p.id AND l.confidence = 'VERIFIED' AND l.parent_type IN ('BIOLOGICAL', 'ADOPTIVE')) AS children
         FROM persons p WHERE p.id = $1 AND p.family_id = $2 AND p.is_archived = FALSE FOR SHARE OF p`, [personId, familyId])).rows[0];
    if (!found) throw new NotFoundException({ errorCode: 'PERSON_NOT_FOUND', message: 'Person not found' });
    if (!found.children) {
      throw branchRefusal(409, 'BRANCH_NEEDS_DESCENDANTS', 'A branch starts from somebody with children in the tree.',
        'वंशवृक्षमा सन्तान भएका व्यक्तिबाट मात्र शाखा सुरु हुन्छ।');
    }
  }

  /** Runs a change and refuses it (rolling everything back) if anybody entered or left a private branch by it. */
  async keepingPrivate<T>(tx: PoolClient, familyId: string, change: () => Promise<T>): Promise<T> {
    const inside = async () => (await tx.query<{ of: string }>(
      `WITH RECURSIVE ${branchMembershipCtes('$1::uuid')}
       SELECT DISTINCT branch_id::text || ' ' || person_id::text || ' ' || sure::text AS of FROM bmembers WHERE private ORDER BY 1`, [familyId]))
      .rows.map((r) => r.of).join(',');
    const before = await inside();
    const result = await change();
    if (await inside() !== before) throw privateInTheWay();
    return result;
  }

  // ---- Shared

  async member(tx: PoolClient, accountId: string, familyId: string): Promise<Me> {
    // One change of a family's branches at a time.
    await tx.query('SELECT 1 FROM families WHERE id = $1 FOR UPDATE', [familyId]);
    const found = (await tx.query(
      `SELECT m.role, m.person_id FROM family_memberships m JOIN families f ON f.id = m.family_id AND f.status = 'ACTIVE'
        WHERE m.account_id = $1 AND m.family_id = $2 AND m.status = 'ACTIVE' FOR SHARE OF m`, [accountId, familyId])).rows[0];
    // Somebody who has only signed in belongs to nobody's branches.
    if (!found || !(await tx.query("SELECT 1 FROM user_roles WHERE user_id = $1 AND role NOT IN ('GUEST', 'REGISTERED_USER')", [accountId])).rows.length) {
      throw new NotFoundException({ errorCode: 'FAMILY_NOT_FOUND', message: 'Family not found' });
    }
    return { accountId, familyId, role: found.role, personId: found.person_id };
  }

  async owner(tx: PoolClient, accountId: string, familyId: string): Promise<Me> {
    const me = await this.member(tx, accountId, familyId);
    if (me.role !== 'OWNER') throw ownerOnly();
    return me;
  }

  /** A branch in use, of a family the caller is in; else the answer for a branch that does not exist. */
  async branch(tx: PoolClient, accountId: string, branchId: string): Promise<{ me: Me; branch: BranchRow }> {
    const of = (await tx.query('SELECT family_id FROM family_branches WHERE id = $1', [branchId])).rows[0];
    if (!of) throw notFound();
    const me = await this.member(tx, accountId, of.family_id).catch(() => { throw notFound(); });
    const branch = (await tx.query<BranchRow>("SELECT * FROM family_branches WHERE id = $1 AND status = 'ACTIVE' FOR UPDATE", [branchId])).rows[0];
    if (!branch) throw notFound();
    return { me, branch };
  }

  /** For each branch in use: the people who belong to it by verified links and are still in the tree. */
  async members(tx: PoolClient, familyId: string): Promise<Map<string, string[]>> {
    const rows = (await tx.query<{ branch_id: string; person_id: string }>(
      `WITH RECURSIVE ${branchMembershipCtes('$1::uuid')}
       SELECT DISTINCT m.branch_id, m.person_id FROM bmembers m JOIN persons p ON p.id = m.person_id AND p.is_archived = FALSE
        WHERE m.sure ORDER BY 1, 2`, [familyId])).rows;
    const by = new Map<string, string[]>();
    for (const row of rows) by.set(row.branch_id, [...(by.get(row.branch_id) ?? []), row.person_id]);
    return by;
  }

  /** Without whom the wall keeps from this viewer. */
  private async visible(tx: PoolClient, me: Me, ids: readonly string[] = []): Promise<string[]> {
    const hidden = new Set((await branchHidden(tx, me.accountId)).persons);
    return ids.filter((id) => !hidden.has(id));
  }

  async names(tx: PoolClient, ids: readonly string[]): Promise<Map<string, Name>> {
    const rows = (await tx.query<{ person_id: string; language: string; full_name: string }>(
      'SELECT person_id, language, full_name FROM person_names WHERE person_id = ANY($1::uuid[]) ORDER BY is_primary DESC, created_at', [ids])).rows;
    return new Map(ids.map((id) => {
      const mine = rows.filter((r) => r.person_id === id);
      const named = (language: string) => mine.find((r) => r.language === language)?.full_name ?? mine[0]?.full_name;
      return [id, { ne: named('ne') ?? 'अज्ञात', en: named('en') ?? 'Unknown' }];
    }));
  }

  /** The admins who still count: a member of the branch, with a working account. */
  async admins(tx: PoolClient, branchId: string, members: readonly string[]): Promise<Array<{ account_id: string; person_id: string }>> {
    return (await tx.query<{ account_id: string; person_id: string }>(
      `SELECT a.account_id, m.person_id FROM family_branch_admins a
         JOIN family_branches b ON b.id = a.branch_id
         JOIN family_memberships m ON m.account_id = a.account_id AND m.family_id = b.family_id AND m.status = 'ACTIVE'
         JOIN user_accounts u ON u.id = a.account_id AND u.is_active AND NOT u.is_suspended AND u.deleted_at IS NULL
        WHERE a.branch_id = $1 AND m.person_id = ANY($2::uuid[]) ORDER BY a.added_at, a.account_id`, [branchId, members])).rows;
  }

  private async views(tx: PoolClient, me: Me, only: string | null = null): Promise<FamilyBranchDto[]> {
    const branches = (await tx.query<BranchRow & { first: string | null }>(
      `SELECT b.*, r.person_id AS first FROM family_branches b LEFT JOIN family_branch_roots r ON r.branch_id = b.id AND r.is_first
        WHERE b.family_id = $1 AND b.status = 'ACTIVE' AND ($2::uuid IS NULL OR b.id = $2::uuid) ORDER BY b.created_at, b.id`, [me.familyId, only])).rows;
    if (!branches.length) return [];
    const members = await this.members(tx, me.familyId);
    const hidden = new Set((await branchHidden(tx, me.accountId)).persons);
    const out: FamilyBranchDto[] = [];
    for (const branch of branches) {
      const people = members.get(branch.id) ?? [];
      const isMember = !!me.personId && people.includes(me.personId);
      const inside = !branch.is_private || isMember;
      const admins = await this.admins(tx, branch.id, people);
      // The owner sees who looks after a private branch, by name only: nothing that opens a person.
      const listed = inside || me.role === 'OWNER' ? admins : [];
      const names = await this.names(tx, [...listed.map((a) => a.person_id), ...(branch.first ? [branch.first] : [])]);
      const person = (id: string) => ({ nameNepali: names.get(id)!.ne, nameEnglish: names.get(id)!.en });
      out.push({
        branchId: branch.id, familyId: branch.family_id, nameNepali: branch.name_nepali, nameEnglish: branch.name_english,
        isPrivate: branch.is_private,
        firstAncestor: branch.first ? { personId: branch.first, ...person(branch.first) } : null,
        peopleCount: inside ? people.filter((id) => !hidden.has(id)).length : null,
        isMember,
        admins: listed.map((a) => ({
          ...(inside && !hidden.has(a.person_id) ? { personId: a.person_id } : {}), ...person(a.person_id), me: a.account_id === me.accountId,
        })),
        needsSecondAdmin: (inside || me.role === 'OWNER') && admins.length < 2,
        isAdmin: admins.some((a) => a.account_id === me.accountId),
        canOfferToLookAfter: branch.is_private && isMember && !admins.length,
        canManage: me.role === 'OWNER',
        version: branch.version,
      });
    }
    return out;
  }

  async detail(tx: PoolClient, me: Me, branchId: string): Promise<FamilyBranchDetailDto> {
    const [view] = await this.views(tx, me, branchId);
    if (!view) throw notFound();
    const people = view.isPrivate && !view.isMember ? [] : await this.visible(tx, me, (await this.members(tx, me.familyId)).get(branchId));
    const names = await this.names(tx, people);
    return { ...view, members: people.map((id) => ({ personId: id, nameNepali: names.get(id)!.ne, nameEnglish: names.get(id)!.en })) };
  }

  /** Ids only: the audit trail is read by the app's own admins, who do not look inside a family. */
  async record(tx: PoolClient, action: string, branchId: string, actorId: string, value: Record<string, unknown>): Promise<void> {
    await this.audit.recordAuditIntent({
      action, entityType: 'FAMILY_BRANCH', entityId: branchId, actorId, actorRole: 'MEMBER', oldValue: null, newValue: value,
    }, tx);
  }
}
