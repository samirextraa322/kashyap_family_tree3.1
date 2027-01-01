import { trackedInterval, stopInterval } from '../../platform/runtime/drain';
import { BadRequestException, HttpException, Injectable, Logger, NotFoundException, OnModuleDestroy, OnModuleInit } from '@nestjs/common';
import { createHash, randomBytes } from 'crypto';
import type { PoolClient } from 'pg';
import {
  ConnectedPersonDto, FamilyConnectionCodeDto, FamilyConnectionDto, FamilyConnectionOtherSideDto, FamilyConnectionPreviewDto, FamilyConnectionsDto, FamilyConnectionState,
} from '@kashyap/contracts';
import { accountMinorSql, livingMinorSql } from '../../common/privacy/known-minor';
import { allowedFields, uuid } from '../../common/validation/request-fields';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { branchHidden, type BranchHidden } from '../../database/repositories/branch-wall';
import {
  accountsOfPersonsSql, beingDeletedSql, blockedBetweenSql, connectedPeople, openConnectionSql, standingMarriageSql,
} from '../../database/repositories/family-door';
import { GenealogyLinkRepository } from '../../database/repositories/genealogy-link.repository';
import { disputedMarriageSql } from '../../database/repositories/marriages';
import { familiesConnectEnabled } from '../../platform/config/families-connect';
import { runsBackgroundJobs } from '../../platform/runtime/process-role';
import { isMinor, loadAccountBirthDate, todayInNepal } from '../profile';

export const CONNECT_CODE_HOURS = 72;
export const CONNECT_OBJECTION_DAYS = 7;
export const CONNECT_ASKS_PER_DAY = 5;
/** How often connections that have opened by time alone are looked for, to tell of them. */
const OPENED_TICK_MS = 5 * 60_000;

export const CONNECTION_ANSWERED = 'FAMILY_CONNECTION_ANSWERED';
export const CONNECTION_TO_REVIEW = 'FAMILY_CONNECTION_TO_REVIEW';
export const CONNECTION_DECLINED = 'FAMILY_CONNECTION_DECLINED';
export const CONNECTION_OBJECTED = 'FAMILY_CONNECTION_OBJECTED';
export const CONNECTION_OBJECTION_WITHDRAWN = 'FAMILY_CONNECTION_OBJECTION_WITHDRAWN';
export const CONNECTION_OPENED = 'FAMILY_CONNECTION_OPENED';
export const CONNECTION_ENDED = 'FAMILY_CONNECTION_ENDED';

const REFUSALS = {
  MINOR_NOT_ALLOWED: [403, 'This action is available from age 18.', 'यो काम १८ वर्ष पुगेपछि मात्र गर्न सकिन्छ।'],
  ADULT_AGE_NOT_KNOWN: [403, 'Your birth date is needed for this.', 'यसका लागि तपाईंको जन्म मिति चाहिन्छ।'],
  CONNECT_ACCOUNT_CLOSING: [409, 'This account is being deleted.', 'यो खाता हटाइँदै छ।'],
  CONNECT_CODE_UNAVAILABLE: [404, 'This code does not work. Ask for a new one.', 'यो कोड चल्दैन। नयाँ कोड माग्नुहोस्।'],
  CONNECT_NO_MARRIAGE: [409, 'Both of the couple must first be in this family, recorded as husband and wife.', 'पहिले श्रीमान् र श्रीमती दुवै यो परिवारमा जीवनसाथीका रूपमा लेखिनुपर्छ।'],
  CONNECT_ADMIN_REQUIRED: [403, 'Only a family admin can do this for somebody else.', 'अरूका लागि यो काम परिवारको व्यवस्थापकले मात्र गर्न सक्नुहुन्छ।'],
  CONNECT_THEY_MUST_ANSWER: [403, 'This person has their own account and must say yes themself.', 'यो व्यक्तिको आफ्नै खाता छ, उहाँले आफैँ सहमति दिनुपर्छ।'],
  CONNECT_CHOOSE_FAMILY: [400, 'Choose which of your families this is for.', 'यो तपाईंको कुन परिवारका लागि हो, छान्नुहोस्।'],
  CONNECT_SAME_FAMILY: [409, 'This is the same family.', 'यो त उही परिवार हो।'],
  CONNECT_ALREADY: [409, 'These families are already connected, or waiting to be.', 'यी परिवार पहिले नै जोडिएका छन् वा जोडिन पर्खिरहेका छन्।'],
  CONNECT_RECORDS_DO_NOT_MATCH: [409, 'The two records do not look like the same people.', 'दुई विवरण एउटै व्यक्तिका जस्ता देखिएनन्।'],
  CONNECT_TOO_MANY: [429, 'Too many asks today. Try again tomorrow.', 'आज धेरै पटक अनुरोध भयो। भोलि फेरि प्रयास गर्नुहोस्।'],
  CONNECTION_NOT_FOUND: [404, 'Connection not found', 'सम्बन्ध फेला परेन।'],
  CONNECT_ALREADY_OPEN: [409, 'It is already open. You can undo it.', 'यो खुलिसकेको छ। तपाईं यसलाई हटाउन सक्नुहुन्छ।'],
  CONNECT_WITHDRAW_FIRST: [409, 'Your family has objected. Take the objection back first.', 'तपाईंको परिवारले आपत्ति जनाएको छ। पहिले आपत्ति फिर्ता लिनुहोस्।'],
  CONNECT_NOT_WAITING: [409, 'This connection is not waiting any more.', 'यो सम्बन्ध अब पर्खाइमा छैन।'],
  CONNECT_NOT_CONFIRMED: [409, 'The one who asked has not confirmed the answer yet.', 'अनुरोध गर्नेले जवाफ अझै पुष्टि गर्नुभएको छैन।'],
  CONNECT_CHANGED: [409, 'Something has changed since the answer. Say no and ask again.', 'जवाफपछि केही बदलिएको छ। होइन भन्नुहोस् र फेरि अनुरोध गर्नुहोस्।'],
} as const;
type Refusal = keyof typeof REFUSALS;

const refusal = (code: Refusal) => {
  const [status, message, messageNepali] = REFUSALS[code];
  return new HttpException({ statusCode: status, code, errorCode: code, message, messageNepali }, status);
};
/** One answer for a code that is unknown, used, over, taken back, blocked or no longer allowed. */
const unavailable = () => refusal('CONNECT_CODE_UNAVAILABLE');

const CODE_PATTERN = /^[A-Za-z0-9_-]{43}$/;
const hash = (code: string) => createHash('sha256').update(code).digest('hex');
const codeOf = (value: unknown): string => {
  if (typeof value !== 'string' || !CODE_PATTERN.test(value)) throw unavailable();
  return value;
};

interface Row {
  id: string;
  family_a: string;
  a_person_id: string;
  a_spouse_id: string;
  family_b: string | null;
  b_person_id: string | null;
  b_spouse_id: string | null;
  status: 'ASKED' | 'ANSWERED' | 'DECLINED' | 'WITHDRAWN' | 'UNDONE';
  asked_by: string | null;
  asked_at: Date;
  expires_at: Date;
  answered_by: string | null;
  answered_at: Date | null;
  confirmed_at: Date | null;
  opens_at: Date | null;
  approved_a_by: string | null;
  approved_b_by: string | null;
  objected_a_at: Date | null;
  objected_b_at: Date | null;
  ended_at: Date | null;
  expired: boolean;
  open: boolean;
}
/** The database's clock alone says when a code is over and when the door opens. */
const SELECT = `SELECT c.*, c.expires_at <= CURRENT_TIMESTAMP AS expired, COALESCE(${openConnectionSql('c')}, FALSE) AS open FROM family_connections c`;

interface Membership { family_id: string; person_id: string | null; role: 'OWNER' | 'ADMIN' | 'MEMBER' }
const isAdmin = (m: Membership | undefined): boolean => m?.role === 'OWNER' || m?.role === 'ADMIN';

/** Answered and still going on: confirmed, or the time to confirm it is not over. */
const answered = (row: Row): boolean => row.status === 'ANSWERED' && (!!row.confirmed_at || !row.expired);

type Side = 'a' | 'b';
const persons = (row: Row) => [row.a_person_id, row.a_spouse_id, row.b_person_id, row.b_spouse_id].filter((id): id is string => !!id);

/**
 * Connecting two families (docs/20-Many-Families-Plan.md). Both spouses say yes (an admin, for a spouse without an
 * account), the asker confirms who answered (a code can be forwarded), then the admins of both families may object for {@link CONNECT_OBJECTION_DAYS} days. What is seen
 * through an open connection is decided in family-door.ts, not here.
 *
 * Every change takes the lock of the family graph first, so it cannot cross a change of a link or another answer,
 * and then the connection's row.
 */
@Injectable()
export class FamilyConnectionsService implements OnModuleInit, OnModuleDestroy {
  private readonly logger = new Logger(FamilyConnectionsService.name);
  private timer?: NodeJS.Timeout;

  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditOutboxRepository,
    private readonly graph: GenealogyLinkRepository,
  ) {}

  onModuleInit(): void {
    if (process.env.NODE_ENV === 'test' || !runsBackgroundJobs() || this.db.getIsMemoryDb()) return;
    this.timer = trackedInterval(() => {
      return this.tellOpened().catch(() => this.logger.warn('Opened connections could not be told'));
    }, OPENED_TICK_MS);
    this.timer.unref();
  }

  async onModuleDestroy(): Promise<void> {
    if (this.timer) await stopInterval(this.timer);
  }

  /**
   * A connection can open with nobody doing anything: the objection days run out, or an objection is taken back
   * after them. Each one is told once. That it was told is read from the notice itself, which {@link approve} also
   * writes, and both write it under the lock of the family graph, so two servers cannot both do it.
   */
  async tellOpened(): Promise<number> {
    if (!familiesConnectEnabled()) return 0;
    const untold = `${openConnectionSql('c')} AND NOT EXISTS (SELECT 1 FROM audit_outbox o
      WHERE o.action = '${CONNECTION_OPENED}' AND o.entity_id = c.id::text)`;
    // Looked for without the lock first: most of the time there is nothing to do.
    const due = (await this.db.query<{ id: string }>(
      `SELECT c.id FROM family_connections c WHERE ${untold} ORDER BY c.opens_at, c.id LIMIT 100`)).rows;
    let told = 0;
    for (const { id } of due) {
      told += await this.change(async (tx) => {
        const row = (await tx.query<Row>(`${SELECT} WHERE c.id = $1 AND ${untold} FOR UPDATE`, [id])).rows[0];
        if (!row) return 0;
        await this.tell(tx, CONNECTION_OPENED, row, null);
        return 1;
      });
    }
    return told;
  }

  async ask(accountId: string, body: unknown): Promise<FamilyConnectionCodeDto> {
    allowedFields(body, ['familyId', 'personId', 'spouseId']);
    const input = body as Record<string, unknown>;
    const chosen = this.optionalId(input.familyId, 'familyId');
    const chosenPerson = this.optionalId(input.personId, 'personId');
    const chosenSpouse = this.optionalId(input.spouseId, 'spouseId');
    const code = randomBytes(32).toString('base64url');
    return this.change(async (tx) => {
      await this.assertAdult(tx, accountId);
      const mine = await this.memberships(tx, accountId);
      const own = (await tx.query<{ family_id: string }>(
        'SELECT p.family_id FROM user_accounts u JOIN persons p ON p.id = u.person_id WHERE u.id = $1', [accountId])).rows[0]?.family_id;
      const familyId = chosen ?? own ?? (mine.length === 1 ? mine[0].family_id : null);
      if (!familyId) throw refusal('CONNECT_CHOOSE_FAMILY');
      const me = mine.find((m) => m.family_id === familyId);
      if (!me) throw new NotFoundException({ errorCode: 'FAMILY_NOT_FOUND', message: 'Family not found' });
      const personId = chosenPerson ?? me.person_id;
      if (!personId) throw refusal('CONNECT_NO_MARRIAGE');
      if (personId !== me.person_id && !isAdmin(me)) throw refusal('CONNECT_ADMIN_REQUIRED');
      const spouseId = chosenSpouse ?? (await this.onlySpouse(tx, familyId, personId));
      if (!spouseId || !(await this.couple(tx, familyId, personId, spouseId))) throw refusal('CONNECT_NO_MARRIAGE');
      // The yes of a person with an account is theirs alone.
      if (personId !== me.person_id && (await this.accountsOf(tx, [personId])).length) throw refusal('CONNECT_THEY_MUST_ANSWER');

      const today = (await tx.query<{ n: number }>(
        "SELECT count(*)::int AS n FROM family_connections WHERE asked_by = $1 AND asked_at > CURRENT_TIMESTAMP - INTERVAL '24 hours'", [accountId])).rows[0].n;
      if (today >= CONNECT_ASKS_PER_DAY) throw refusal('CONNECT_TOO_MANY');
      // A new code for the same couple ends the older one.
      await tx.query("UPDATE family_connections SET status = 'WITHDRAWN', ended_at = CURRENT_TIMESTAMP WHERE a_person_id = $1 AND a_spouse_id = $2 AND status = 'ASKED'",
        [personId, spouseId]);
      const made = (await tx.query<{ id: string; expires_at: Date }>(
        `INSERT INTO family_connections (family_a, a_person_id, a_spouse_id, token_hash, asked_by, expires_at)
         VALUES ($1, $2, $3, $4, $5, CURRENT_TIMESTAMP + make_interval(hours => $6)) RETURNING id, expires_at`,
        [familyId, personId, spouseId, hash(code), accountId, CONNECT_CODE_HOURS])).rows[0];
      await this.record(tx, 'FAMILY_CONNECTION_ASKED', made.id, accountId);
      return { connectionId: made.id, code, expiresAt: made.expires_at.toISOString() };
    });
  }

  /** Which couple and which family name, to somebody holding the code. Changes nothing. */
  async look(accountId: string, body: unknown): Promise<FamilyConnectionPreviewDto> {
    allowedFields(body, ['code']);
    return this.change(async (tx) => {
      // The caller's own state first, so that a refusal says nothing about the code.
      await this.assertAdult(tx, accountId);
      const row = await this.usable(tx, codeOf((body as { code?: unknown }).code), accountId);
      const family = await this.familyName(tx, row.family_a);
      const names = await this.names(tx, [row.a_person_id, row.a_spouse_id]);
      return {
        familyNameNepali: family.ne, familyNameEnglish: family.en,
        personNameNepali: names.get(row.a_person_id)!.ne, personNameEnglish: names.get(row.a_person_id)!.en,
        spouseNameNepali: names.get(row.a_spouse_id)!.ne, spouseNameEnglish: names.get(row.a_spouse_id)!.en,
        expiresAt: row.expires_at.toISOString(),
      };
    });
  }

  async answer(accountId: string, body: unknown): Promise<{ connection: FamilyConnectionDto | null }> {
    allowedFields(body, ['code', 'accept', 'familyId', 'personId', 'spouseId']);
    const input = body as Record<string, unknown>;
    if (typeof input.accept !== 'boolean') throw new BadRequestException('Say yes or no');
    const accept = input.accept;
    const chosen = this.optionalId(input.familyId, 'familyId');
    const chosenPerson = this.optionalId(input.personId, 'personId');
    const chosenSpouse = this.optionalId(input.spouseId, 'spouseId');
    const id = await this.change(async (tx) => {
      await this.assertAdult(tx, accountId);
      const code = codeOf(input.code);
      const found = (await tx.query<Row>(`${SELECT} WHERE c.token_hash = $1 FOR UPDATE`, [hash(code)])).rows[0];
      // Pressed twice: the same person and the same answer get the same result.
      if (found && found.answered_by === accountId && found.status === (accept ? 'ANSWERED' : 'DECLINED')) return found.id;
      const row = await this.usable(tx, code, accountId);
      const mine = await this.memberships(tx, accountId);
      const others = mine.filter((m) => m.family_id !== row.family_a);

      if (!accept) {
        if (!others.length) throw unavailable();
        await tx.query("UPDATE family_connections SET status = 'DECLINED', answered_by = $2, answered_at = CURRENT_TIMESTAMP, ended_at = CURRENT_TIMESTAMP WHERE id = $1",
          [row.id, accountId]);
        await this.record(tx, CONNECTION_DECLINED, row.id, accountId, row.asked_by ? [row.asked_by] : []);
        return row.id;
      }

      const familyId = chosen ?? (others.length === 1 ? others[0].family_id : null);
      if (!familyId) throw refusal(others.length ? 'CONNECT_CHOOSE_FAMILY' : mine.length ? 'CONNECT_SAME_FAMILY' : 'CONNECT_NO_MARRIAGE');
      if (familyId === row.family_a) throw refusal('CONNECT_SAME_FAMILY');
      const me = mine.find((m) => m.family_id === familyId);
      if (!me) throw new NotFoundException({ errorCode: 'FAMILY_NOT_FOUND', message: 'Family not found' });
      const personId = chosenPerson ?? me.person_id;
      if (!personId) throw refusal('CONNECT_NO_MARRIAGE');
      const answersForSelf = personId === me.person_id;
      if (!answersForSelf && !isAdmin(me)) throw refusal('CONNECT_ADMIN_REQUIRED');
      const spouseId = chosenSpouse ?? (await this.onlySpouse(tx, familyId, personId));
      if (!spouseId || !(await this.couple(tx, familyId, personId, spouseId))) throw refusal('CONNECT_NO_MARRIAGE');
      await tx.query('SELECT 1 FROM families WHERE id = $1 AND status = $2 FOR SHARE', [familyId, 'ACTIVE']);

      const allowed = await this.consent(tx, row, accountId, me, personId, spouseId);
      if (allowed === 'THEY_MUST_ANSWER') throw refusal('CONNECT_THEY_MUST_ANSWER');
      if (allowed !== 'YES') throw unavailable();

      const differ = (await tx.query(
        `SELECT 1 FROM (VALUES ($1::uuid, $2::uuid), ($3::uuid, $4::uuid)) AS same(one, two)
           JOIN persons x ON x.id = same.one JOIN persons y ON y.id = same.two
          WHERE x.gender <> 'UNKNOWN' AND y.gender <> 'UNKNOWN' AND x.gender <> y.gender`,
        [row.a_person_id, spouseId, row.a_spouse_id, personId])).rows.length;
      if (differ) throw refusal('CONNECT_RECORDS_DO_NOT_MATCH');
      const already = (await tx.query(
        `SELECT 1 FROM family_connections c WHERE c.status = 'ANSWERED' AND c.id <> $1
            AND (c.confirmed_at IS NOT NULL OR c.expires_at > CURRENT_TIMESTAMP)
            AND LEAST(c.family_a, c.family_b) = LEAST($2::uuid, $3::uuid) AND GREATEST(c.family_a, c.family_b) = GREATEST($2::uuid, $3::uuid)
            AND ARRAY[c.a_person_id, c.a_spouse_id, c.b_person_id, c.b_spouse_id] && ARRAY[$4, $5, $6, $7]::uuid[]`,
        [row.id, row.family_a, familyId, row.a_person_id, row.a_spouse_id, personId, spouseId])).rows.length;
      if (already) throw refusal('CONNECT_ALREADY');

      await tx.query(
        `UPDATE family_connections SET status = 'ANSWERED', family_b = $2, b_person_id = $3, b_spouse_id = $4, answered_by = $5,
                answered_at = CURRENT_TIMESTAMP, expires_at = CURRENT_TIMESTAMP + make_interval(hours => $6) WHERE id = $1`,
        [row.id, familyId, personId, spouseId, accountId, CONNECT_CODE_HOURS]);
      // The asker alone: nobody else is told of an answer that nobody has checked.
      await this.record(tx, CONNECTION_ANSWERED, row.id, accountId, [row.asked_by!]);
      return row.id;
    });
    // Somebody who said no keeps no page about the family that asked.
    return { connection: accept ? (await this.list(accountId)).connections.find((c) => c.connectionId === id) ?? null : null };
  }

  /** The asker says whether the right person answered. Only a yes starts the admins' days. */
  async confirm(accountId: string, connectionId: string, body: unknown): Promise<FamilyConnectionDto> {
    allowedFields(body, ['same']);
    const same = (body as { same?: unknown }).same;
    if (typeof same !== 'boolean') throw new BadRequestException('Say yes or no');
    const id = uuid(connectionId, 'connection');
    await this.change(async (tx) => {
      const row = (await tx.query<Row>(`${SELECT} WHERE c.id = $1 FOR UPDATE`, [id])).rows[0];
      if (!row || row.asked_by !== accountId) throw refusal('CONNECTION_NOT_FOUND');
      // Pressed twice. A no of the answering side left no family_b, so that one is not this.
      if (same ? row.status === 'ANSWERED' && row.confirmed_at : row.status === 'DECLINED' && row.family_b) return;
      if (!answered(row) || row.confirmed_at) throw refusal('CONNECT_NOT_WAITING');
      if (!same) {
        // Saying no needs no other check: ending is always possible.
        await tx.query("UPDATE family_connections SET status = 'DECLINED', ended_at = CURRENT_TIMESTAMP WHERE id = $1", [id]);
        await this.record(tx, CONNECTION_DECLINED, id, accountId, row.answered_by ? [row.answered_by] : []);
        return;
      }
      await this.assertAdult(tx, accountId);
      if (!(await this.stillStands(tx, row))) throw refusal('CONNECT_CHANGED');
      await tx.query(
        'UPDATE family_connections SET confirmed_at = CURRENT_TIMESTAMP, opens_at = CURRENT_TIMESTAMP + make_interval(days => $2) WHERE id = $1',
        [id, CONNECT_OBJECTION_DAYS]);
      await this.tell(tx, CONNECTION_TO_REVIEW, await this.row(tx, id), accountId);
    });
    return this.one(accountId, id);
  }

  async object(accountId: string, connectionId: string): Promise<FamilyConnectionDto> {
    return this.adminAct(accountId, connectionId, async (tx, row, sides) => {
      if (!answered(row)) throw refusal('CONNECT_NOT_WAITING');
      if (sides.every((side) => row[`objected_${side}_at`])) return;
      if (row.open) throw refusal('CONNECT_ALREADY_OPEN');
      for (const side of sides) {
        await tx.query(`UPDATE family_connections SET objected_${side}_at = COALESCE(objected_${side}_at, CURRENT_TIMESTAMP), approved_${side}_by = NULL WHERE id = $1`, [row.id]);
      }
      await this.tell(tx, CONNECTION_OBJECTED, row, accountId);
    });
  }

  async withdrawObjection(accountId: string, connectionId: string): Promise<FamilyConnectionDto> {
    return this.adminAct(accountId, connectionId, async (tx, row, sides) => {
      if (!answered(row)) throw refusal('CONNECT_NOT_WAITING');
      if (!sides.some((side) => row[`objected_${side}_at`])) return;
      for (const side of sides) await tx.query(`UPDATE family_connections SET objected_${side}_at = NULL WHERE id = $1`, [row.id]);
      await this.tell(tx, CONNECTION_OBJECTION_WITHDRAWN, row, accountId);
    });
  }

  /** An admin of each side, two different accounts, opens it before the days are over. */
  async approve(accountId: string, connectionId: string): Promise<FamilyConnectionDto> {
    return this.adminAct(accountId, connectionId, async (tx, row, sides) => {
      if (!answered(row)) throw refusal('CONNECT_NOT_WAITING');
      if (!row.confirmed_at) throw refusal('CONNECT_NOT_CONFIRMED');
      if (row.open) return;
      if (sides.some((side) => row[`objected_${side}_at`])) throw refusal('CONNECT_WITHDRAW_FIRST');
      // An admin of both families approves for one of them only.
      const side = sides.find((s) => !row[`approved_${s}_by`]);
      if (!side || row.approved_a_by === accountId || row.approved_b_by === accountId) return;
      await tx.query(`UPDATE family_connections SET approved_${side}_by = $2 WHERE id = $1`, [row.id, accountId]);
      const now = await this.row(tx, row.id);
      if (now.open) await this.tell(tx, CONNECTION_OPENED, now, accountId);
    });
  }

  /** Either side ends it: the couple, or an admin of either family. An ask not yet answered is taken back. */
  async undo(accountId: string, connectionId: string): Promise<FamilyConnectionDto> {
    const id = uuid(connectionId, 'connection');
    await this.change(async (tx) => {
      const row = (await tx.query<Row>(`${SELECT} WHERE c.id = $1 FOR UPDATE`, [id])).rows[0];
      const mine = await this.memberships(tx, accountId);
      const admin = row && mine.some((m) => isAdmin(m) && (m.family_id === row.family_a || m.family_id === row.family_b));
      const couple = row && (await this.accountsOf(tx, persons(row))).includes(accountId);
      const asker = !!row && !row.confirmed_at && row.asked_by === accountId;
      if (!row || (!admin && !couple && !asker)) throw refusal('CONNECTION_NOT_FOUND');
      if (row.status !== 'ASKED' && !answered(row)) return;
      await tx.query('UPDATE family_connections SET status = $2, ended_at = CURRENT_TIMESTAMP WHERE id = $1',
        [id, row.status === 'ASKED' ? 'WITHDRAWN' : 'UNDONE']);
      if (row.status === 'ANSWERED') await this.tell(tx, CONNECTION_ENDED, row, accountId);
      else await this.record(tx, 'FAMILY_CONNECTION_WITHDRAWN', id, accountId);
    });
    return this.one(accountId, id);
  }

  /** The connections the caller is part of, runs a family of, or sees somebody through. */
  async list(accountId: string): Promise<FamilyConnectionsDto> {
    return this.db.transaction(async (tx) => {
      const mine = await this.memberships(tx, accountId);
      const seen = await connectedPeople(tx, accountId);
      const adminOf = mine.filter(isAdmin).map((m) => m.family_id);
      const rows = (await tx.query<Row>(
        `${SELECT} WHERE c.asked_by = $1 OR c.family_a = ANY($2::uuid[]) OR c.id = ANY($3::uuid[])
            OR EXISTS (SELECT 1 FROM family_memberships m WHERE m.account_id = $1 AND m.status = 'ACTIVE'
                  AND m.person_id IN (c.a_person_id, c.a_spouse_id))
            -- The answering side: nothing of a connection that was turned down.
            OR (c.status <> 'DECLINED' AND (c.answered_by = $1 OR c.family_b = ANY($2::uuid[])
                  OR EXISTS (SELECT 1 FROM family_memberships m WHERE m.account_id = $1 AND m.status = 'ACTIVE'
                        AND m.person_id IN (c.b_person_id, c.b_spouse_id))))
          ORDER BY c.asked_at DESC, c.id LIMIT 50`,
        [accountId, adminOf, [...new Set([...seen.values()].map((p) => p.connectionId))]])).rows;
      const seenNames = await this.names(tx, [...seen.keys()]);
      const behind = rows.length ? await branchHidden(tx, accountId) : { persons: [], accounts: [] };
      const connections: FamilyConnectionDto[] = [];
      for (const row of rows) {
        const entry = await this.dto(tx, accountId, mine, row, [...seen.values()]
          .filter((p) => p.connectionId === row.id)
          .map((p): ConnectedPersonDto => ({ personId: p.id, nameNepali: seenNames.get(p.id)!.ne, nameEnglish: seenNames.get(p.id)!.en, relation: p.relation })), behind);
        if (entry) connections.push(entry);
      }
      return { connections };
    });
  }

  private async one(accountId: string, id: string): Promise<FamilyConnectionDto> {
    const found = (await this.list(accountId)).connections.find((c) => c.connectionId === id);
    if (!found) throw refusal('CONNECTION_NOT_FOUND');
    return found;
  }

  private async dto(tx: PoolClient, accountId: string, mine: Membership[], row: Row, people: ConnectedPersonDto[], behind: BranchHidden): Promise<FamilyConnectionDto | null> {
    const inA = mine.find((m) => m.family_id === row.family_a);
    const inB = mine.find((m) => m.family_id === row.family_b);
    const side: Side = inB && (!inA || row.answered_by === accountId) ? 'b' : 'a';
    const other: Side = side === 'a' ? 'b' : 'a';
    const me = side === 'a' ? inA : inB;
    const familyId = me ? me.family_id : null;
    const admin = isAdmin(me);
    const couple = (await this.accountsOf(tx, persons(row))).includes(accountId);
    const party = admin || couple || row.asked_by === accountId || row.answered_by === accountId;
    // The asking family's list carries no name the other side chose until the asker has confirmed it.
    const otherFamily = row.family_b && (row.confirmed_at || (side === 'b' && row.status !== 'DECLINED')) ? await this.familyName(tx, side === 'a' ? row.family_b : row.family_a) : { ne: null, en: null };
    const personId = side === 'a' ? row.a_person_id : row.b_person_id;
    const spouseId = side === 'a' ? row.a_spouse_id : row.b_spouse_id;
    // Entries naming somebody a private branch hides from the viewer stay hidden (branch-wall.ts).
    if ((personId && behind.persons.includes(personId)) || (spouseId && behind.persons.includes(spouseId))) return null;
    const names = party && personId && spouseId ? await this.names(tx, [personId, spouseId]) : null;
    const state: FamilyConnectionState = row.status === 'ASKED' ? (row.expired ? 'EXPIRED' : 'WAITING_ANSWER')
      : row.status !== 'ANSWERED' ? row.status
        : !row.confirmed_at ? (row.expired ? 'EXPIRED' : 'WAITING_CONFIRMATION')
        : row.objected_a_at || row.objected_b_at ? 'OBJECTED' : row.open ? 'OPEN' : 'WAITING_PERIOD';
    const waiting = answered(row) && !row.open;
    const unconfirmed = state === 'WAITING_CONFIRMATION';
    const canConfirm = unconfirmed && row.asked_by === accountId && await this.stillStands(tx, row);
    const says = canConfirm ? await this.whoAnswered(tx, row, behind) : null;
    const myObjection = !!row[`objected_${side}_at`];
    return {
      connectionId: row.id,
      state,
      familyId,
      otherFamilyNameNepali: otherFamily.ne,
      otherFamilyNameEnglish: otherFamily.en,
      ...(names ? {
        personId: personId!, personNameNepali: names.get(personId!)!.ne, personNameEnglish: names.get(personId!)!.en,
        spouseId: spouseId!, spouseNameNepali: names.get(spouseId!)!.ne, spouseNameEnglish: names.get(spouseId!)!.en,
      } : {}),
      askedAt: row.asked_at.toISOString(),
      expiresAt: row.expires_at.toISOString(),
      answeredAt: row.answered_at?.toISOString() ?? null,
      opensAt: row.opens_at?.toISOString() ?? null,
      endedAt: row.ended_at?.toISOString() ?? null,
      objectedByMySide: myObjection,
      objectedByOtherSide: !!row[`objected_${other}_at`],
      approvedByMySide: !!row[`approved_${side}_by`],
      approvedByOtherSide: !!row[`approved_${other}_by`],
      canConfirm,
      ...(says ? { otherSideSays: says } : {}),
      canObject: admin && waiting && !myObjection,
      canWithdrawObjection: admin && answered(row) && myObjection,
      canApprove: admin && waiting && !!row.confirmed_at && !myObjection && !row[`approved_${side}_by`] && row[`approved_${other}_by`] !== accountId,
      canUndo: (answered(row) && (admin || couple || (!row.confirmed_at && row.asked_by === accountId)))
        || (state === 'WAITING_ANSWER' && (admin || couple || row.asked_by === accountId)),
      people,
    };
  }

  /**
   * The rules of who may say yes, for an answer and again when it is confirmed. The one couple is a_person and
   * a_spouse in the asking family, and spouseId and personId in the answering one. Whoever of them has an account,
   * in either family, must be the one who said yes for them; else an admin of that side.
   */
  private async consent(
    tx: PoolClient, row: Row, answererId: string, me: Membership, personId: string, spouseId: string,
  ): Promise<'YES' | 'THEY_MUST_ANSWER' | 'NO'> {
    const self = me.person_id === personId;
    if (!self && !isAdmin(me)) return 'NO';
    const asked = await this.accountsOf(tx, [row.a_spouse_id, personId]);
    if (asked.length ? !self || asked.some((a) => a !== answererId) : !isAdmin(me)) return 'THEY_MUST_ANSWER';
    const askerIsCouple = (await this.memberships(tx, row.asked_by!)).some((m) => m.person_id === row.a_person_id);
    const asker = await this.accountsOf(tx, [row.a_person_id, spouseId]);
    if (askerIsCouple ? asker.some((a) => a !== row.asked_by) : asker.length > 0) return 'THEY_MUST_ANSWER';
    if (await this.beingDeleted(tx, [row.a_person_id, row.a_spouse_id, personId, spouseId])) return 'NO';
    return (await this.blocked(tx, [answererId, ...asked], [row.asked_by!, ...asker])) ? 'NO' : 'YES';
  }

  /** May an answer that is waiting for the asker still be confirmed? Everything an answer needed, asked again. */
  private async stillStands(tx: PoolClient, row: Row): Promise<boolean> {
    const families = (await tx.query("SELECT 1 FROM families WHERE id = ANY($1::uuid[]) AND status = 'ACTIVE' FOR SHARE",
      [[row.family_a, row.family_b]])).rows.length;
    if (families !== 2 || !row.asked_by || !row.answered_by || !(await this.mayStillAsk(tx, row)) || !(await this.adultNow(tx, row.answered_by))) return false;
    const me = (await this.memberships(tx, row.answered_by)).find((m) => m.family_id === row.family_b);
    return !!me && (await this.couple(tx, row.family_b!, row.b_person_id!, row.b_spouse_id!))
      && (await this.consent(tx, row, row.answered_by, me, row.b_person_id!, row.b_spouse_id!)) === 'YES';
  }

  /** The asker may still speak for their person, and the couple is as it was. */
  private async mayStillAsk(tx: PoolClient, row: Row): Promise<boolean> {
    const asker = (await this.memberships(tx, row.asked_by!)).find((m) => m.family_id === row.family_a);
    const self = asker?.person_id === row.a_person_id;
    if (!asker || (!self && (!isAdmin(asker) || (await this.accountsOf(tx, [row.a_person_id])).length))) return false;
    return (await this.adultNow(tx, row.asked_by!)) && (await this.couple(tx, row.family_a, row.a_person_id, row.a_spouse_id));
  }

  private async adultNow(tx: PoolClient, accountId: string): Promise<boolean> {
    try {
      await this.assertAdult(tx, accountId);
      return true;
    } catch (error) {
      if (error instanceof HttpException) return false;
      throw error;
    }
  }

  /** The words of the answering side about itself. */
  private async whoAnswered(tx: PoolClient, row: Row, behind: BranchHidden): Promise<FamilyConnectionOtherSideDto> {
    const personId = (await this.memberships(tx, row.answered_by!)).find((m) => m.family_id === row.family_b)?.person_id;
    const hidden = (!!personId && behind.persons.includes(personId)) || behind.accounts.includes(row.answered_by!);
    const name = personId && !hidden ? (await this.names(tx, [personId])).get(personId) : undefined;
    const family = await this.familyName(tx, row.family_b!);
    return { personNameNepali: name?.ne ?? null, personNameEnglish: name?.en ?? null, familyNameNepali: family.ne, familyNameEnglish: family.en };
  }

  private async beingDeleted(tx: PoolClient, personIds: string[]): Promise<boolean> {
    return (await tx.query<{ gone: boolean }>(`SELECT ${beingDeletedSql('SELECT unnest($1::uuid[])')} AS gone`, [personIds])).rows[0].gone;
  }

  /** An admin of either family acts on a connection; anybody else hears that there is none. */
  private async adminAct(
    accountId: string, connectionId: string, run: (tx: PoolClient, row: Row, sides: Side[]) => Promise<void>,
  ): Promise<FamilyConnectionDto> {
    const id = uuid(connectionId, 'connection');
    await this.change(async (tx) => {
      await this.assertAdult(tx, accountId);
      const row = (await tx.query<Row>(`${SELECT} WHERE c.id = $1 FOR UPDATE`, [id])).rows[0];
      const adminOf = (await this.memberships(tx, accountId)).filter(isAdmin).map((m) => m.family_id);
      const sides = (['a', 'b'] as const).filter((side) => row && adminOf.includes(row[`family_${side}`]!));
      if (!row || !sides.length) throw refusal('CONNECTION_NOT_FOUND');
      await run(tx, row, sides);
    });
    return this.one(accountId, id);
  }

  private change<T>(run: (tx: PoolClient) => Promise<T>): Promise<T> {
    return this.db.transaction(async (tx) => {
      await this.graph.acquireGraphMutationLock(tx);
      return run(tx);
    });
  }

  private async row(tx: PoolClient, id: string): Promise<Row> {
    return (await tx.query<Row>(`${SELECT} WHERE c.id = $1`, [id])).rows[0];
  }

  /** An open ask whose couple, asker and family still allow it, for a caller no block stands in the way of. */
  private async usable(tx: PoolClient, code: string, accountId: string): Promise<Row> {
    const row = (await tx.query<Row>(`${SELECT} WHERE c.token_hash = $1 FOR UPDATE`, [hash(code)])).rows[0];
    if (!row || row.status !== 'ASKED' || row.expired || !row.asked_by) throw unavailable();
    const family = (await tx.query("SELECT 1 FROM families WHERE id = $1 AND status = 'ACTIVE' FOR SHARE", [row.family_a])).rows.length;
    if (!family || !(await this.mayStillAsk(tx, row)) || (await this.beingDeleted(tx, [row.a_person_id, row.a_spouse_id]))) throw unavailable();
    if (await this.blocked(tx, [accountId], [row.asked_by, ...(await this.accountsOf(tx, [row.a_person_id, row.a_spouse_id]))])) throw unavailable();
    return row;
  }

  /** An account that works, is not being deleted and belongs to somebody known to be an adult. */
  private async assertAdult(tx: PoolClient, accountId: string): Promise<void> {
    const account = (await tx.query<{ closing: boolean }>(
      `SELECT deletion_effective_at IS NOT NULL AS closing FROM user_accounts
        WHERE id = $1 AND is_active AND NOT is_suspended AND deleted_at IS NULL FOR SHARE`, [accountId])).rows[0];
    if (!account || account.closing) throw refusal('CONNECT_ACCOUNT_CLOSING');
    const minor = isMinor((await loadAccountBirthDate(tx, accountId)).birthDate, todayInNepal());
    if (minor === true) throw refusal('MINOR_NOT_ALLOWED');
    if (minor === null) throw refusal('ADULT_AGE_NOT_KNOWN');
  }

  private async memberships(tx: PoolClient, accountId: string): Promise<Membership[]> {
    return (await tx.query<Membership>(
      `SELECT m.family_id, m.person_id, m.role FROM family_memberships m JOIN families f ON f.id = m.family_id AND f.status = 'ACTIVE'
        WHERE m.account_id = $1 AND m.status = 'ACTIVE' ORDER BY m.family_id`, [accountId])).rows;
  }

  /** Both records are of this family, shown, not living children, and verified as married with nobody disputing it. */
  private async couple(tx: PoolClient, familyId: string, personId: string, spouseId: string): Promise<boolean> {
    return (await tx.query(
      `SELECT 1 FROM persons x JOIN persons y ON y.id = $3 AND y.family_id = $1 AND y.is_archived = FALSE
         LEFT JOIN user_accounts xa ON xa.id = x.claimed_user_id LEFT JOIN user_accounts ya ON ya.id = y.claimed_user_id
        WHERE x.id = $2 AND x.family_id = $1 AND x.is_archived = FALSE
          AND NOT ${livingMinorSql('x')} AND NOT ${livingMinorSql('y')}
          AND NOT (x.living_status <> 'DECEASED' AND ${accountMinorSql('xa')})
          AND NOT (y.living_status <> 'DECEASED' AND ${accountMinorSql('ya')})
          AND ${standingMarriageSql('x.id', 'y.id')} AND NOT ${disputedMarriageSql('x.id', 'y.id')}
        FOR SHARE OF x, y`, [familyId, personId, spouseId])).rows.length > 0;
  }

  private async onlySpouse(tx: PoolClient, familyId: string, personId: string): Promise<string | null> {
    const found = (await tx.query<{ id: string }>(
      `SELECT p.id FROM persons p WHERE p.family_id = $1 AND p.is_archived = FALSE AND p.id <> $2 AND ${standingMarriageSql('p.id', '$2::uuid')}`,
      [familyId, personId])).rows;
    return found.length === 1 ? found[0].id : null;
  }

  private async accountsOf(tx: PoolClient, personIds: string[]): Promise<string[]> {
    return (await tx.query<{ id: string }>(`SELECT id FROM ${accountsOfPersonsSql('SELECT unnest($1::uuid[])')} who`, [personIds])).rows.map((r) => r.id);
  }

  private async blocked(tx: PoolClient, one: string[], two: string[]): Promise<boolean> {
    return (await tx.query<{ blocked: boolean }>(
      `SELECT ${blockedBetweenSql('(SELECT unnest($1::uuid[]))', '(SELECT unnest($2::uuid[]))')} AS blocked`, [one, two])).rows[0].blocked;
  }

  private async familyName(tx: PoolClient, familyId: string): Promise<{ ne: string | null; en: string | null }> {
    return (await tx.query<{ ne: string | null; en: string | null }>(
      'SELECT name_nepali AS ne, name_english AS en FROM families WHERE id = $1', [familyId])).rows[0];
  }

  private async names(tx: PoolClient, personIds: string[]): Promise<Map<string, { ne: string; en: string }>> {
    const rows = (await tx.query<{ id: string; ne: string | null; en: string | null }>(
      `SELECT p.id,
              (SELECT full_name FROM person_names n WHERE n.person_id = p.id AND n.language = 'ne' ORDER BY is_primary DESC, created_at LIMIT 1) AS ne,
              (SELECT full_name FROM person_names n WHERE n.person_id = p.id AND n.language = 'en' ORDER BY is_primary DESC, created_at LIMIT 1) AS en
         FROM persons p WHERE p.id = ANY($1::uuid[])`, [personIds])).rows;
    return new Map(rows.map((r) => [r.id, { ne: r.ne ?? r.en ?? 'अज्ञात', en: r.en ?? r.ne ?? 'Unknown' }]));
  }

  /**
   * The admins of both families and the couple, without the one who just acted. Nothing else goes with it. While an
   * answer is not confirmed, only the asker and the one who answered hear of it.
   */
  private async tell(tx: PoolClient, action: string, row: Row, actorId: string | null): Promise<void> {
    if (!row.confirmed_at) {
      await this.record(tx, action, row.id, actorId, [row.asked_by, row.answered_by].filter((id): id is string => !!id && id !== actorId));
      return;
    }
    const recipients = (await tx.query<{ id: string }>(
      `SELECT u.id FROM user_accounts u WHERE u.id IS DISTINCT FROM $1::uuid AND u.is_active AND NOT u.is_suspended AND u.deleted_at IS NULL
          AND (u.id IN (SELECT account_id FROM family_memberships WHERE family_id = ANY($2::uuid[]) AND status = 'ACTIVE' AND role IN ('OWNER', 'ADMIN'))
            OR u.id IN (SELECT id FROM ${accountsOfPersonsSql('SELECT unnest($3::uuid[])')} couple)
            OR u.id = ANY($4::uuid[]))
        ORDER BY u.id`,
      [actorId, [row.family_a, row.family_b].filter(Boolean), persons(row), [row.asked_by, row.answered_by].filter(Boolean)])).rows;
    await this.record(tx, action, row.id, actorId, recipients.map((r) => r.id));
  }

  /** No names and no family: the audit trail is read by the app's own admins, who do not look inside a family. */
  private async record(tx: PoolClient, action: string, connectionId: string, actorId: string | null, recipientIds?: string[]): Promise<void> {
    await this.audit.recordAuditIntent({
      action, entityType: 'FAMILY_CONNECTION', entityId: connectionId, actorId, actorRole: actorId ? 'MEMBER' : 'SYSTEM',
      oldValue: null, newValue: recipientIds ? { recipientIds } : {},
    }, tx);
  }

  private optionalId(value: unknown, field: string): string | null {
    return value === undefined || value === null ? null : uuid(value as string, field).toLowerCase();
  }
}
