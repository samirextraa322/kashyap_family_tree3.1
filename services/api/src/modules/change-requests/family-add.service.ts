import { ConflictException, Inject, Injectable, NotFoundException, forwardRef } from '@nestjs/common';
import { isUuid } from '../../common/validation/request-fields';
import type { PoolClient } from 'pg';
import { Gender } from '@kashyap/contracts';
import { getCurrentBsDate } from '@kashyap/localization';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { GenealogyLinkRepository } from '../../database/repositories/genealogy-link.repository';
import { accountBirthRange, DuplicateService, LinkService } from '../genealogy';
import { isMinor, todayInNepal } from '../profile';
import { applyAddition, finalizeApproval, type AdditionChanges } from './apply-addition';
import type { ChangeRequestRecord } from './change-requests.service';

/**
 * FAMILY-ADD: a new relative (no account) may be added once a second close relative confirms it.
 * Nobody changes the tree alone. Everything doubtful stays with an admin, which is always open.
 */
export const OPEN_ADDITION_LIMIT = 20;
export const CONFIRMATION_DAYS = 30;
export const NOTICE_LIMIT = 10;
/** Past this, further additions by one member go to an admin: two friendly accounts cannot fill the tree. */
export const CONFIRMED_PER_MONTH = 30;
/** Sending and withdrawing again and again does not keep buzzing the relatives. */
export const NOTICES_PER_DAY = 20;
/** A person who joined by a link with the other account may confirm it only after this, or after review. */
const NEW_MEMBER_DAYS = 7;

const CONFIRMABLE_TYPES = ['ADD_PARENT', 'ADD_CHILD', 'ADD_SPOUSE'];
const FACT_KEYS = new Set([
  'primaryNameNepali', 'primaryNameEnglish', 'gender', 'livingStatus',
  'birthDateBs', 'birthYearBs', 'birthDateAd', 'deathDateBs', 'deathYearBs',
]);

interface Member {
  userId: string;
  personId: string;
}

interface Proposal {
  id: string;
  type: string;
  requesterUserId: string;
  targetPersonId: string | null;
  changes: AdditionChanges;
}

type Query = Pick<PoolClient, 'query'>;

/** Verified, live parent/child/spouse steps in both directions. `rel` is what `b` is to `a`. */
const EDGES = `
  SELECT e.a, e.b, e.rel FROM (
    SELECT child_id AS a, parent_id AS b, 'PARENT' AS rel FROM parent_links WHERE confidence = 'VERIFIED'
    UNION ALL SELECT parent_id, child_id, 'CHILD' FROM parent_links WHERE confidence = 'VERIFIED'
    UNION ALL SELECT person_id, spouse_id, 'SPOUSE' FROM spouse_links WHERE confidence = 'VERIFIED' AND status <> 'DIVORCED'
    UNION ALL SELECT spouse_id, person_id, 'SPOUSE' FROM spouse_links WHERE confidence = 'VERIFIED' AND status <> 'DIVORCED'
  ) e
  JOIN persons pa ON pa.id = e.a AND pa.is_archived = FALSE
  JOIN persons pb ON pb.id = e.b AND pb.is_archived = FALSE`;

const nameKey = (name: unknown) => String(name ?? '').normalize('NFC').trim().toLowerCase().split(/\s+/)[0] ?? '';
const bsYear = (date: unknown, year: unknown): number | null => {
  const value = Number(year ?? (typeof date === 'string' ? date.slice(0, 4) : NaN));
  return Number.isInteger(value) && value > 0 ? value : null;
};
/** For age bounds only. It is never stored or shown. */
const roughBsYear = (facts: { birthDateBs?: unknown; birthYearBs?: unknown; birthDateAd?: unknown }): number | null =>
  bsYear(facts.birthDateBs, facts.birthYearBs) ??
  (typeof facts.birthDateAd === 'string' ? Number(facts.birthDateAd.slice(0, 4)) + 57 : null);

/** true/false when the age is certain from what is recorded, null when it cannot be known. */
function minorFromFacts(profile: unknown, adDate: string | null, birthYearBs: number | null): boolean | null {
  const today = todayInNepal();
  const range = accountBirthRange(profile, { birth_date_ad_text: adDate, birth_year_bs: birthYearBs });
  if (range) {
    if (isMinor(range.latest, today) === false) return false;
    return isMinor(range.earliest, today) === true ? true : null;
  }
  if (!birthYearBs) return null;
  // A BS year without an approved calendar table: only the clear cases are decided.
  const age = Number(today.slice(0, 4)) - (birthYearBs - 56);
  return age >= 19 ? false : age <= 17 ? true : null;
}

@Injectable()
export class FamilyAddService {
  constructor(
    private readonly db: DatabaseService,
    private readonly linkRepo: GenealogyLinkRepository,
    private readonly audit: AuditOutboxRepository,
    @Inject(forwardRef(() => DuplicateService))
    private readonly duplicates: DuplicateService,
    @Inject(forwardRef(() => LinkService))
    private readonly links: LinkService,
  ) {}

  /** Held while a submit counts and inserts, so two at once cannot pass the limit. */
  async assertUnderLimit(client: PoolClient, requesterUserId: string): Promise<void> {
    await client.query("SELECT pg_advisory_xact_lock(hashtext('family-add:' || $1))", [requesterUserId]);
    const open = await client.query(
      `SELECT count(*)::int AS n FROM genealogy_change_requests
        WHERE requester_user_id = $1 AND request_type LIKE 'ADD%'
          AND status IN ('PENDING', 'CORRECTION_REQUESTED', 'RESUBMITTED', 'ESCALATED')`,
      [requesterUserId],
    );
    if (open.rows[0].n >= OPEN_ADDITION_LIMIT) {
      throw new ConflictException({
        errorCode: 'TOO_MANY_OPEN_ADDITIONS',
        message: 'Too many additions are waiting. Withdraw one or wait for them to be checked.',
      });
    }
  }

  /** The same person asked for twice would be added twice. Runs under the lock taken by assertUnderLimit. */
  async assertNotWaiting(
    client: PoolClient, requesterUserId: string, type: string, targetPersonId: string | undefined, changes: Record<string, unknown>,
  ): Promise<void> {
    const name = (key: string) => String(changes[key] ?? '').trim().replace(/\s+/g, ' ').toLowerCase();
    const wanted = [name('primaryNameNepali'), name('primaryNameEnglish')];
    if (!wanted.some(Boolean)) return;
    const waiting = await client.query(
      `SELECT proposed_changes FROM genealogy_change_requests
        WHERE requester_user_id = $1 AND request_type = $2 AND target_person_id = $3
          AND status IN ('PENDING', 'CORRECTION_REQUESTED', 'RESUBMITTED', 'ESCALATED')`,
      [requesterUserId, type, targetPersonId],
    );
    const same = waiting.rows.some(({ proposed_changes: old }) =>
      ['primaryNameNepali', 'primaryNameEnglish'].every((key, index) =>
        String(old?.[key] ?? '').trim().replace(/\s+/g, ' ').toLowerCase() === wanted[index]));
    if (same) {
      throw new ConflictException({
        errorCode: 'ADDITION_ALREADY_WAITING',
        message: 'You already asked to add this person. It is waiting to be confirmed.',
      });
    }
  }

  /**
   * Decides who can finish a new request, and tells the relatives who can.
   * A similar person the requester cannot see is never mentioned here; it is checked at confirmation.
   */
  async route(client: PoolClient, proposal: Proposal): Promise<{ confirmation: 'RELATIVE' | 'ADMIN'; similarPersonExists: boolean }> {
    const admin = { confirmation: 'ADMIN' as const, similarPersonExists: false };
    if (!this.confirmableShape(proposal)) return admin;
    const requester = await this.adultMember(client, proposal.requesterUserId);
    if (!requester || !(await this.requesterMayPropose(client, requester, proposal.targetPersonId!))) return admin;
    const similar = await this.similarPeople(client, proposal);
    let visibleSimilar = false;
    for (const id of similar) {
      if (await this.links.canSeePerson(client, proposal.requesterUserId, id)) visibleSimilar = true;
    }
    if (visibleSimilar || !(await this.allowedInTree(client, proposal))) {
      await client.query("UPDATE genealogy_change_requests SET relative_state = 'ADMIN' WHERE id = $1", [proposal.id]);
      return { confirmation: 'ADMIN', similarPersonExists: visibleSimilar };
    }
    const recipients = await this.confirmers(client, proposal, NOTICE_LIMIT);
    if (recipients.length === 0) return admin;
    await client.query(
      `UPDATE genealogy_change_requests
          SET relative_state = 'OPEN', relative_expires_at = NOW() + make_interval(days => $2) WHERE id = $1`,
      [proposal.id, CONFIRMATION_DAYS],
    );
    const sent = await client.query(
      "SELECT count(*)::int AS n FROM audit_outbox WHERE actor_id = $1 AND action = 'FAMILY_ADD_TO_CONFIRM' AND created_at > NOW() - INTERVAL '1 day'",
      [proposal.requesterUserId],
    );
    // It still waits in the relatives' list; only the notice is left out.
    if (sent.rows[0].n >= NOTICES_PER_DAY) return { confirmation: 'RELATIVE', similarPersonExists: false };
    await this.audit.recordAuditIntent(
      {
        action: 'FAMILY_ADD_TO_CONFIRM',
        entityType: 'CHANGE_REQUEST',
        entityId: proposal.id,
        actorId: proposal.requesterUserId,
        actorRole: 'MEMBER',
        oldValue: null,
        newValue: { recipientIds: recipients },
      },
      client,
    );
    return { confirmation: 'RELATIVE', similarPersonExists: false };
  }

  /** Only what the viewer may confirm now, and only what they need to recognise it. */
  async toConfirm(userId: string) {
    return this.db.transaction(async (client) => {
      const viewer = await this.adultMember(client, userId);
      if (!viewer) return [];
      const rows = (await client.query<ChangeRequestRecord>(
        `SELECT r.* FROM genealogy_change_requests r
          WHERE r.relative_state = 'OPEN' AND r.status = 'PENDING' AND r.relative_expires_at > NOW()
            AND r.requester_user_id <> $2
            AND r.target_person_id IN (
              WITH edges AS (${EDGES}),
                   near AS (SELECT b AS id FROM edges WHERE a = $1)
              SELECT $1::uuid UNION SELECT id FROM near UNION SELECT e.b FROM edges e JOIN near n ON e.a = n.id)
          ORDER BY r.created_at LIMIT 100`,
        [viewer.personId, userId],
      )).rows;
      const items = [];
      for (const row of rows) {
        const proposal = toProposal(row);
        if (!(await this.mayConfirm(client, viewer, proposal))) continue;
        const requester = await this.adultMember(client, proposal.requesterUserId);
        if (!requester) continue;
        const changes = proposal.changes;
        items.push({
          id: proposal.id,
          type: proposal.type,
          requesterName: await this.names(client, requester.personId),
          personName: {
            ...(changes.primaryNameNepali ? { ne: changes.primaryNameNepali } : {}),
            ...(changes.primaryNameEnglish ? { en: changes.primaryNameEnglish } : {}),
          },
          // Whom the new person is added to: named only if this viewer can see that person.
          targetName: (await this.links.canSeePerson(client, userId, proposal.targetPersonId!))
            ? await this.names(client, proposal.targetPersonId!)
            : null,
          birthYearBs: bsYear(changes.birthDateBs, changes.birthYearBs),
          livingStatus: changes.livingStatus ?? 'UNKNOWN',
        });
      }
      return items;
    });
  }

  async confirm(id: string, userId: string): Promise<{ status: 'CONFIRMED' | 'ALREADY_DONE' | 'NEEDS_ADMIN' }> {
    if (!isUuid(id)) throw unknownRequest();
    return this.db.transaction(async (client) => {
      await client.query("SELECT pg_advisory_xact_lock(hashtext('kashyap_lineage_graph'))");
      const row = (await client.query('SELECT * FROM genealogy_change_requests WHERE id = $1 FOR UPDATE', [id])).rows[0] as
        ChangeRequestRecord & { relative_decided_by?: string | null } | undefined;
      if (!row) throw unknownRequest();
      const viewer = await this.adultMember(client, userId, true);
      if (!viewer) throw unknownRequest();
      const proposal = toProposal(row);
      if (!(await this.mayConfirm(client, viewer, proposal))) throw unknownRequest();
      if (row.status === 'APPROVED' && row.relative_state !== null) return { status: 'ALREADY_DONE' as const };
      if (!isOpen(row)) throw unknownRequest();

      const target = (await client.query('SELECT * FROM persons WHERE id = $1 AND is_archived = FALSE FOR UPDATE', [proposal.targetPersonId])).rows[0];
      // Checked again now: the tree may have changed since it was sent, and hidden records count here.
      const recent = await client.query(
        `SELECT count(*)::int AS n FROM genealogy_change_requests
          WHERE requester_user_id = $1 AND relative_state = 'CONFIRMED' AND relative_decided_at > NOW() - INTERVAL '30 days'`,
        [proposal.requesterUserId],
      );
      if (recent.rows[0].n >= CONFIRMED_PER_MONTH ||
          !target || target.version !== row.base_version || !(await this.allowedInTree(client, proposal)) ||
          (await this.similarPeople(client, proposal)).length > 0) {
        await client.query("UPDATE genealogy_change_requests SET relative_state = 'ADMIN', updated_at = NOW() WHERE id = $1", [id]);
        await this.record(client, 'FAMILY_ADD_REFERRED', id, userId);
        return { status: 'NEEDS_ADMIN' as const };
      }

      const changes = proposal.changes;
      await applyAddition(client, this.linkRepo, {
        requestType: proposal.type,
        changes,
        targetPerson: target,
        changeRequestId: id,
        actor: { id: userId, roles: [], roleAssignments: [] },
        notes: 'Confirmed by a relative',
        origin: {
          createdVia: 'proposal',
          birthSource: 'self_reported',
          trust: 'mutual_consent',
          minorProtected:
            proposal.type !== 'ADD_PARENT' && changes.livingStatus !== 'DECEASED' &&
            minorFromFacts({}, changes.birthDateAd ?? null, bsYear(changes.birthDateBs, changes.birthYearBs)) !== false,
        },
      });
      await client.query(
        "UPDATE genealogy_change_requests SET relative_state = 'CONFIRMED', relative_decided_by = $2, relative_decided_at = NOW() WHERE id = $1",
        [id, userId],
      );
      await finalizeApproval(client, this.audit, {
        gcr: row,
        requestType: proposal.type,
        reviewerId: null,
        actorId: userId,
        actorRole: 'MEMBER',
        reviewNotes: null,
        transitionNote: 'Confirmed by a relative',
        action: 'CHANGE_REQUEST_CONFIRMED_BY_RELATIVE',
      });
      return { status: 'CONFIRMED' as const };
    });
  }

  /** "This is not right": it waits for an admin. The sender is not told who said so. */
  async object(id: string, userId: string): Promise<{ status: 'SENT_TO_ADMIN' }> {
    if (!isUuid(id)) throw unknownRequest();
    return this.db.transaction(async (client) => {
      const row = (await client.query('SELECT * FROM genealogy_change_requests WHERE id = $1 FOR UPDATE', [id])).rows[0] as
        ChangeRequestRecord & { relative_decided_by?: string | null } | undefined;
      const viewer = row ? await this.adultMember(client, userId, true) : null;
      if (!row || !viewer || !(await this.mayConfirm(client, viewer, toProposal(row)))) throw unknownRequest();
      if (row.relative_state === 'OBJECTED' && row.relative_decided_by === userId) return { status: 'SENT_TO_ADMIN' as const };
      if (!isOpen(row)) throw unknownRequest();
      await client.query(
        `UPDATE genealogy_change_requests
            SET relative_state = 'OBJECTED', relative_decided_by = $2, relative_decided_at = NOW(), updated_at = NOW() WHERE id = $1`,
        [id, userId],
      );
      await this.record(client, 'FAMILY_ADD_OBJECTED', id, userId);
      return { status: 'SENT_TO_ADMIN' as const };
    });
  }

  private record(client: PoolClient, action: string, id: string, actorId: string) {
    return this.audit.recordAuditIntent(
      { action, entityType: 'CHANGE_REQUEST', entityId: id, actorId, actorRole: 'MEMBER', oldValue: null, newValue: null },
      client,
    );
  }

  private confirmableShape(p: Proposal): boolean {
    return CONFIRMABLE_TYPES.includes(p.type) && !!p.targetPersonId &&
      // Only a new record with plain facts: naming an existing person, or anything else, is an admin's job.
      Object.entries(p.changes).every(([key, value]) => FACT_KEYS.has(key) || value === undefined || value === null || value === '');
  }

  /** An active, verified member in the tree who is certainly an adult. */
  private async adultMember(client: Query, userId: string, lock = false): Promise<Member | null> {
    const row = (await client.query(
      `SELECT u.id, u.unlinked_profile, p.id AS person_id, p.birth_date_ad::text AS birth_date_ad_text, p.birth_year_bs, p.birth_date_bs
         FROM user_accounts u
         JOIN persons p ON p.id = u.person_id AND p.claimed_user_id = u.id
        WHERE u.id = $1 AND u.is_active = TRUE AND u.is_suspended = FALSE AND u.deleted_at IS NULL
          AND (u.is_phone_verified OR EXISTS (SELECT 1 FROM account_email_identities e
                                           WHERE e.user_id = u.id AND e.verified_at IS NOT NULL))
          AND p.is_claimed = TRUE AND p.is_archived = FALSE AND p.living_status <> 'DECEASED'
        ${lock ? 'FOR SHARE OF u, p' : ''}`,
      [userId],
    )).rows[0];
    if (!row) return null;
    const year = bsYear(row.birth_date_bs, row.birth_year_bs);
    return minorFromFacts(row.unlinked_profile, row.birth_date_ad_text, year) === false
      ? { userId: row.id, personId: row.person_id }
      : null;
  }

  /** The requester is the person added to, or their parent, child, spouse or sibling. */
  private async requesterMayPropose(client: Query, requester: Member, targetPersonId: string): Promise<boolean> {
    if (requester.personId === targetPersonId) return true;
    const found = await client.query(
      `WITH edges AS (${EDGES})
       SELECT 1 FROM edges WHERE a = $1 AND b = $2
       UNION SELECT 1 FROM edges x JOIN edges y ON y.a = x.b AND y.rel = 'CHILD'
              WHERE x.a = $1 AND x.rel = 'PARENT' AND y.b = $2
       LIMIT 1`,
      [targetPersonId, requester.personId],
    );
    return (found.rowCount ?? 0) > 0;
  }

  private async mayConfirm(client: Query, viewer: Member, p: Proposal): Promise<boolean> {
    if (viewer.userId === p.requesterUserId || !this.confirmableShape(p)) return false;
    const requester = await this.adultMember(client, p.requesterUserId);
    if (!requester || !(await this.requesterMayPropose(client, requester, p.targetPersonId!))) return false;
    const found = await client.query(
      `WITH edges AS (${EDGES}), near AS (SELECT b AS id FROM edges WHERE a = $1)
       SELECT 1 WHERE $2::uuid IN (SELECT $1::uuid UNION SELECT id FROM near UNION SELECT e.b FROM edges e JOIN near n ON e.a = n.id)`,
      [p.targetPersonId, viewer.personId],
    );
    if (!found.rowCount) return false;
    // Nobody is given a child or spouse over their head: a member someone else names must confirm it.
    // A parent may be confirmed by a sibling or child, who know that person too.
    if (p.type !== 'ADD_PARENT' && viewer.personId !== p.targetPersonId) {
      const spoken = await client.query(
        'SELECT 1 FROM persons WHERE id = $1 AND claimed_user_id IS NOT NULL AND claimed_user_id <> $2',
        [p.targetPersonId, p.requesterUserId],
      );
      if (spoken.rowCount) return false;
    }
    return this.independent(client, p.requesterUserId, viewer.userId);
  }

  /** Not blocked either way, and not an account the other has only just brought into the tree. */
  private async independent(client: Query, requesterUserId: string, viewerUserId: string): Promise<boolean> {
    const found = await client.query(
      `SELECT 1 FROM chat_blocks
        WHERE (blocker_id = $1 AND blocked_id = $2) OR (blocker_id = $2 AND blocked_id = $1)
       UNION ALL
       SELECT 1 FROM link_requests lr
        WHERE lr.status = 'committed' AND lr.created_person_id IS NOT NULL
          AND ((lr.parent_account_id = $1 AND lr.child_account_id = $2) OR (lr.parent_account_id = $2 AND lr.child_account_id = $1))
          AND lr.updated_at > NOW() - make_interval(days => $3)
          AND NOT EXISTS (SELECT 1 FROM link_samples s WHERE s.link_request_id = lr.id AND s.status = 'kept')
       LIMIT 1`,
      [requesterUserId, viewerUserId, NEW_MEMBER_DAYS],
    );
    return !found.rowCount;
  }

  /** The closest eligible relatives first. */
  private async confirmers(client: PoolClient, p: Proposal, limit: number): Promise<string[]> {
    const rows = (await client.query(
      `WITH edges AS (${EDGES}),
            near AS (SELECT b AS id FROM edges WHERE a = $1),
            all_near AS (
              SELECT $1::uuid AS id, 0 AS d
              UNION ALL SELECT id, 1 FROM near
              UNION ALL SELECT e.b, 2 FROM edges e JOIN near n ON e.a = n.id)
       SELECT u.id FROM (SELECT id, min(d) AS d FROM all_near GROUP BY id) x
         JOIN persons p ON p.id = x.id AND p.claimed_user_id IS NOT NULL
         JOIN user_accounts u ON u.id = p.claimed_user_id AND u.person_id = p.id
        WHERE u.id <> $2
        ORDER BY x.d, u.id`,
      [p.targetPersonId, p.requesterUserId],
    )).rows;
    const out: string[] = [];
    for (const row of rows) {
      if (out.length >= limit) break;
      const member = await this.adultMember(client, row.id);
      if (member && (await this.mayConfirm(client, member, p))) out.push(row.id);
    }
    return out;
  }

  /** Rules that send an addition to an admin: a second birth parent, ages, spouses, repeats. */
  private async allowedInTree(client: PoolClient, p: Proposal): Promise<boolean> {
    const changes = p.changes;
    const target = (await client.query(
      `SELECT p.gender, p.living_status, p.birth_date_bs, p.birth_year_bs, p.birth_date_ad::text AS birth_date_ad,
              u.unlinked_profile
         FROM persons p LEFT JOIN user_accounts u ON u.id = p.claimed_user_id
        WHERE p.id = $1 AND p.is_archived = FALSE`,
      [p.targetPersonId],
    )).rows[0];
    if (!target) return false;

    const born = roughBsYear(changes);
    const died = bsYear(changes.deathDateBs, changes.deathYearBs);
    const thisYear = getCurrentBsDate()?.year ?? Number(todayInNepal().slice(0, 4)) + 57;
    if ((born && born > thisYear) || (died && died > thisYear) || (born && died && died < born)) return false;
    if (born && changes.livingStatus !== 'DECEASED' && thisYear - born > 120) return false;

    const targetBorn = roughBsYear({
      birthDateBs: target.birth_date_bs, birthYearBs: target.birth_year_bs, birthDateAd: target.birth_date_ad,
    });
    if (born && targetBorn && p.type !== 'ADD_SPOUSE') {
      const gap = p.type === 'ADD_CHILD' ? born - targetBorn : targetBorn - born;
      if (gap < 15 || gap > 60) return false;
    }

    if (p.type === 'ADD_PARENT') {
      const parents = (await client.query(
        `SELECT p.gender FROM parent_links l JOIN persons p ON p.id = l.parent_id
          WHERE l.child_id = $1 AND l.parent_type = 'BIOLOGICAL'`,
        [p.targetPersonId],
      )).rows;
      const known = [Gender.MALE, Gender.FEMALE] as string[];
      // A second birth parent is clear only when one is known to be of the other kind.
      if (parents.length > 1 || (parents.length === 1 &&
          (!known.includes(parents[0].gender) || !known.includes(changes.gender) || parents[0].gender === changes.gender))) {
        return false;
      }
    }

    if (p.type === 'ADD_SPOUSE') {
      const married = await client.query(
        "SELECT 1 FROM spouse_links WHERE (person_id = $1 OR spouse_id = $1) AND status = 'CURRENT' LIMIT 1",
        [p.targetPersonId],
      );
      if (married.rowCount) return false;
      const targetMinor = minorFromFacts(
        target.unlinked_profile, target.birth_date_ad, bsYear(target.birth_date_bs, target.birth_year_bs));
      const newMinor = minorFromFacts({}, changes.birthDateAd ?? null, bsYear(changes.birthDateBs, changes.birthYearBs));
      if (targetMinor === true || newMinor === true) return false;
    }

    // The same first name already close to them in the same role is probably the same person.
    const role = p.type === 'ADD_PARENT' ? 'PARENT' : p.type === 'ADD_CHILD' ? 'CHILD' : 'SPOUSE';
    const wanted = new Set([changes.primaryNameNepali, changes.primaryNameEnglish].map(nameKey).filter(Boolean));
    const close = (await client.query(
      `WITH edges AS (${EDGES})
       SELECT n.full_name FROM edges e JOIN person_names n ON n.person_id = e.b WHERE e.a = $1 AND e.rel = $2`,
      [p.targetPersonId, role],
    )).rows;
    if (close.some((row) => wanted.has(nameKey(row.full_name)))) return false;

    // Refused or objected to before: sending it again does not go round that.
    const earlier = (await client.query(
      `SELECT proposed_changes, target_person_id, requester_user_id FROM genealogy_change_requests
        WHERE id <> $1 AND request_type = $2 AND (relative_state IN ('OBJECTED', 'ADMIN') OR status = 'REJECTED')
          AND (target_person_id = $3 OR requester_user_id = $4)`,
      [p.id, p.type, p.targetPersonId, p.requesterUserId],
    )).rows;
    return !earlier.some((row) =>
      [row.proposed_changes?.primaryNameNepali, row.proposed_changes?.primaryNameEnglish]
        .map(nameKey).some((key) => key && wanted.has(key)));
  }

  private async similarPeople(client: PoolClient, p: Proposal): Promise<string[]> {
    const changes = p.changes;
    const names = ([['ne', changes.primaryNameNepali], ['en', changes.primaryNameEnglish]] as const)
      .filter(([, fullName]) => !!fullName)
      .map(([language, fullName], index) => ({ language, fullName: String(fullName), isPrimary: index === 0 }));
    const branch = (await client.query('SELECT branch_id FROM persons WHERE id = $1', [p.targetPersonId])).rows[0]?.branch_id;
    const found = await this.duplicates.evaluateProposedPerson(
      {
        names,
        gender: changes.gender || Gender.UNKNOWN,
        branchId: branch,
        birthYearBs: bsYear(changes.birthDateBs, changes.birthYearBs) ?? undefined,
        birthDateAd: changes.birthDateAd,
      } as unknown as Parameters<DuplicateService['evaluateProposedPerson']>[0],
      undefined,
      client,
      { scope: 'system', crossBranch: true },
    );
    return found
      .filter((candidate) => candidate.score >= 0.7)
      .map((candidate) => candidate.person.id)
      .filter((id) => id !== p.targetPersonId);
  }

  private async names(client: Query, personId: string): Promise<{ ne?: string; en?: string }> {
    const rows = (await client.query(
      'SELECT language, full_name FROM person_names WHERE person_id = $1 AND is_primary = TRUE', [personId],
    )).rows;
    return Object.fromEntries(rows.map((row) => [row.language, row.full_name]));
  }
}

function toProposal(row: ChangeRequestRecord): Proposal {
  return {
    id: row.id,
    type: row.request_type as string,
    requesterUserId: row.requester_user_id,
    targetPersonId: row.target_person_id ?? null,
    changes: row.proposed_changes ?? {},
  };
}

function isOpen(row: ChangeRequestRecord): boolean {
  return row.status === 'PENDING' && row.relative_state === 'OPEN' && new Date(row.relative_expires_at ?? 0) > new Date();
}

/** The same answer for an unknown request and one the viewer may not decide. */
function unknownRequest(): NotFoundException {
  return new NotFoundException({ errorCode: 'CHANGE_REQUEST_NOT_FOUND', message: 'Change request not found' });
}
