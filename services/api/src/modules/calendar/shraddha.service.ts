import { trackedInterval, stopInterval } from '../../platform/runtime/drain';
import { eachFamilyJob } from '../../common/family/family-job';
import { accountPersonSql, selectedContentFamilySql, selectedAccountRolesSql } from '../../common/family/request-place';
import { ConflictException, ForbiddenException, Inject, Injectable, Logger, NotFoundException, OnModuleDestroy, OnModuleInit, Optional } from '@nestjs/common';
import type { PoolClient } from 'pg';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { accountMinorSql, livingMinorSql } from '../../common/privacy/known-minor';
import { allowedFields, uuid } from '../../common/validation/request-fields';
import { runsBackgroundJobs } from '../../platform/runtime/process-role';
import { FamilyCirclesService, type FamilyCircle } from '../genealogy';
import type { AuthenticatedUser } from '../auth';
import { accountsWalledFrom } from '../auth';
import { verifiedCalendarIdentity } from './calendar-eligibility';
import { CALENDAR_CLOCK, nptDateString, shiftCalendarDate } from './calendar-notification-time';
import { remembrancePerson, shraddhaRemindersEnabled } from './shraddha-eligibility';
import {
  ASK_DAYS_BEFORE, ASK_GAP_DAYS, ASK_LIMIT, ShraddhaAudience, ShraddhaCalendar, ShraddhaDayInput,
  daysBetween, nextRound, parseShraddhaDay, roundYearBs, withinAudience,
} from './shraddha-policy';

const TICK_MS = 60_000;
const CANDIDATE_CAP = 5000;
/** The Home card starts this many days before. */
const CARD_DAYS = 7;

export type ShraddhaReply = 'GOING' | 'MAYBE' | 'DECLINED';

export interface ShraddhaDayDto {
  id: string;
  version: number;
  calendar: ShraddhaCalendar;
  /** The day in the calendar the relative used; a BS entry also carries the civil day for ordering. */
  dateBs: string | null;
  dateAd: string;
  time: string | null;
  place: string | null;
  note: string | null;
  audience: ShraddhaAudience;
  daysAway: number;
  myReply: ShraddhaReply | null;
  canReply: boolean;
  replies: { going: number; maybe: number; declined: number };
}

export interface ShraddhaPageDto {
  /** False for a person who is not recorded as passed away. */
  available: boolean;
  remember: boolean;
  canManage: boolean;
  /** Say "Date not given yet". */
  waiting: boolean;
  day: ShraddhaDayDto | null;
}

export interface ShraddhaUpcomingDto {
  enabled: boolean;
  items: Array<ShraddhaDayDto & { personId: string; displayName: string | null; displayNameNepali: string | null; displayNameEnglish: string | null }>;
}

interface Actor { userId: string; personId: string | null; roles: string[]; member: boolean; adult: boolean }
interface PersonRow { id: string; branch_id: string; profile_visibility: string; remembered: boolean }
interface DayRow {
  id: string; person_id: string; year_bs: number; calendar: ShraddhaCalendar; date_ad: string; date_bs: string | null;
  at_time: string | null; place: string | null; note: string | null; audience: ShraddhaAudience; entered_by: string | null; version: number;
}
interface Standing { actor: Actor; person: PersonRow; circle: FamilyCircle | null; canManage: boolean }

const DAY_COLUMNS = 'd.id,d.person_id,d.year_bs,d.calendar,d.date_ad::text AS date_ad,d.date_bs,d.at_time,d.place,d.note,d.audience,d.entered_by,d.version';

const notFound = () => new NotFoundException({ errorCode: 'SHRADDHA_NOT_FOUND', message: 'Not found' });
const notAllowed = () => new ForbiddenException({ errorCode: 'SHRADDHA_NOT_ALLOWED', message: 'A close relative can do this' });
const alreadyEntered = () => new ConflictException({ errorCode: 'SHRADDHA_ALREADY_ENTERED', message: 'A day is already entered for that year. Open it to correct it' });
const changedMeanwhile = () => new ConflictException({ errorCode: 'SHRADDHA_CHANGED_MEANWHILE', message: 'Someone else changed this just now. Please look again' });

/**
 * SHRADDHA: the family's remembrance day for a relative who has passed away, typed in by a relative each
 * year. Every rule is checked here, inside the transaction, with the person row locked where two relatives
 * may act at once. Reminders and the yearly question go out as name-free notices on the usual path.
 */
@Injectable()
export class ShraddhaService implements OnModuleInit, OnModuleDestroy {
  private timer?: NodeJS.Timeout;
  private busy = false;
  private readonly logger = new Logger(ShraddhaService.name);

  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditOutboxRepository,
    private readonly circles: FamilyCirclesService,
    @Optional() @Inject(CALENDAR_CLOCK) private readonly clock?: () => Date,
  ) {}

  private now(explicit?: Date): Date { return explicit ?? (this.clock ? this.clock() : new Date()); }
  private today(explicit?: Date): string { return nptDateString(this.now(explicit)); }
  private assertEnabled(): void { if (!shraddhaRemindersEnabled()) throw notFound(); }

  onModuleInit(): void {
    if (process.env.NODE_ENV === 'test' || !runsBackgroundJobs() || !shraddhaRemindersEnabled()) return;
    this.timer = trackedInterval(() => { return this.tick(); }, TICK_MS);
    this.timer.unref();
  }
  async onModuleDestroy(): Promise<void> { if (this.timer) await stopInterval(this.timer); }

  private async tick(): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    try {
      await this.sendReminders();
      await this.askForNextDay();
    } catch {
      this.logger.error('SHRADDHA_CYCLE_UNAVAILABLE; it will retry');
    } finally { this.busy = false; }
  }

  // ---- who may do what -------------------------------------------------------------------------

  private async actor(userId: string, client: PoolClient): Promise<Actor> {
    const row = (await client.query<{ person_id: string | null; roles: string[]; verified: boolean; minor: boolean }>(
      `SELECT ${accountPersonSql('u')} AS person_id, ${verifiedCalendarIdentity('u')} AS verified,
         ${selectedAccountRolesSql('u.id') ?? 'ARRAY(SELECT r.role::text FROM user_roles r WHERE r.user_id=u.id)'} AS roles,
         (${accountMinorSql('u')} OR COALESCE(${livingMinorSql('p')}, FALSE)) AS minor
       FROM user_accounts u LEFT JOIN persons p ON p.id=${accountPersonSql('u')}
       WHERE u.id=$1 AND u.is_active=TRUE AND u.is_suspended=FALSE AND u.deleted_at IS NULL`, [userId])).rows[0];
    if (!row) throw notFound();
    return {
      userId, personId: row.person_id, roles: row.roles, adult: !row.minor,
      member: row.verified && row.roles.some((r) => r !== 'GUEST' && r !== 'REGISTERED_USER'),
    };
  }

  /**
   * Where this member stands towards this person. A person the member may not see, one who does not exist and
   * one who is not recorded as passed away answer alike to anyone who has no right to know the difference.
   */
  private async standing(userId: string, personId: string, client: PoolClient, lock: boolean): Promise<Standing & { departed: boolean }> {
    const actor = await this.actor(userId, client);
    const person = (await client.query<PersonRow & { departed: boolean; hidden: boolean }>(
      `SELECT p.id,p.branch_id,p.profile_visibility, (${remembrancePerson('p')}) AS departed,
         (p.is_archived OR p.privacy_redacted_at IS NOT NULL) AS hidden,
         COALESCE((SELECT s.remember FROM shraddha_people s WHERE s.person_id=p.id), FALSE) AS remembered
       FROM persons p WHERE p.id=$1${selectedContentFamilySql('p.family_id')}${lock ? ' FOR NO KEY UPDATE OF p' : ''}`, [uuid(personId, 'person')])).rows[0];
    if (!person || person.hidden) throw notFound();
    const circle = actor.personId
      ? (await this.circles.forPerson(actor.personId, actor.member, client)).seen.get(person.id) ?? null
      : null;
    const editor = actor.roles.includes('SUPER_ADMIN') || actor.roles.includes('CENTRAL_ADMIN')
      || Boolean((await client.query(`SELECT 1 FROM user_roles WHERE user_id=$1 AND role='BRANCH_ADMIN' AND branch_id=$2`,
        [userId, person.branch_id])).rows.length);
    if (!circle && !editor && person.profile_visibility !== 'PUBLIC') throw notFound();
    return { actor, person, circle, departed: person.departed, canManage: editor || (circle === 'CLOSE' && actor.member && actor.adult) };
  }

  private async manager(userId: string, personId: string, client: PoolClient): Promise<Standing> {
    const standing = await this.standing(userId, personId, client, true);
    if (!standing.canManage) throw notAllowed();
    if (!standing.departed) throw notFound();
    return standing;
  }

  /** Whether this member is one of the relatives the day is for. */
  private invited(s: Standing, day: DayRow): boolean {
    return s.actor.member && withinAudience(s.circle, day.audience);
  }

  // ---- the person's page -----------------------------------------------------------------------

  async page(user: AuthenticatedUser, personId: string): Promise<ShraddhaPageDto> {
    this.assertEnabled();
    return this.db.transaction((client) => this.readPage(user.id, personId, client));
  }

  private async readPage(userId: string, personId: string, client: PoolClient): Promise<ShraddhaPageDto> {
    const s = await this.standing(userId, personId, client, false);
    const nothing: ShraddhaPageDto = { available: false, remember: false, canManage: false, waiting: false, day: null };
    if (!s.departed) return nothing;
    const off = { ...nothing, available: true, canManage: s.canManage };
    if (!s.person.remembered) return off;
    const day = await this.comingDay(personId, this.today(), client);
    const shown = day && (s.canManage || this.invited(s, day)) ? day : null;
    return {
      ...off, remember: true,
      // A day the member is not invited to is not "not given": they are simply not told either way.
      waiting: !day && (s.canManage || (s.actor.member && withinAudience(s.circle, 'RELATIVES'))),
      day: shown ? await this.dayDto(shown, s, client) : null,
    };
  }

  private async comingDay(personId: string, today: string, client: PoolClient): Promise<DayRow | undefined> {
    return (await client.query<DayRow>(
      `SELECT ${DAY_COLUMNS} FROM shraddha_days d WHERE d.person_id=$1 AND d.date_ad>=$2::date ORDER BY d.date_ad LIMIT 1`,
      [personId, today])).rows[0];
  }

  private async dayDto(day: DayRow, s: Standing, client: PoolClient): Promise<ShraddhaDayDto> {
    const rows = (await client.query<{ user_id: string; response: ShraddhaReply }>(
      'SELECT user_id,response FROM shraddha_replies WHERE day_id=$1', [day.id])).rows;
    const count = (r: ShraddhaReply) => rows.filter((x) => x.response === r).length;
    return {
      id: day.id, version: day.version, calendar: day.calendar, dateBs: day.date_bs, dateAd: day.date_ad, time: day.at_time,
      place: day.place, note: day.note, audience: day.audience, daysAway: daysBetween(this.today(), day.date_ad),
      myReply: rows.find((r) => r.user_id === s.actor.userId)?.response ?? null, canReply: this.invited(s, day),
      replies: { going: count('GOING'), maybe: count('MAYBE'), declined: count('DECLINED') },
    };
  }

  async setRemember(user: AuthenticatedUser, personId: string, body: unknown): Promise<ShraddhaPageDto> {
    this.assertEnabled();
    allowedFields(body, ['remember']);
    const remember = (body as { remember?: unknown }).remember === true;
    return this.db.transaction(async (client) => {
      const s = await this.manager(user.id, personId, client);
      if (s.person.remembered !== remember) {
        await client.query(`INSERT INTO shraddha_people(person_id,remember,updated_by) VALUES($1,$2,$3)
          ON CONFLICT(person_id) DO UPDATE SET remember=EXCLUDED.remember,updated_by=EXCLUDED.updated_by,updated_at=NOW()`,
          [personId, remember, user.id]);
        await this.audit.recordAuditIntent({ action: 'SHRADDHA_REMEMBER_SET', entityType: 'PERSON', entityId: personId,
          actorId: user.id, newValue: { remember } }, client);
      }
      return this.readPage(user.id, personId, client);
    });
  }

  async enterDay(user: AuthenticatedUser, personId: string, body: unknown): Promise<ShraddhaPageDto> {
    this.assertEnabled();
    return this.db.transaction(async (client) => {
      const s = await this.manager(user.id, personId, client);
      const input = parseShraddhaDay(body, this.today());
      if (!s.person.remembered) throw new ConflictException({ errorCode: 'SHRADDHA_NOT_ON', message: 'Switch on "Remember every year" first' });
      const taken = await client.query('SELECT 1 FROM shraddha_days WHERE person_id=$1 AND year_bs=$2', [personId, input.yearBs]);
      if (taken.rows.length) throw alreadyEntered();
      const id = (await client.query<{ id: string }>(
        `INSERT INTO shraddha_days(person_id,year_bs,calendar,date_ad,date_bs,at_time,place,note,audience,entered_by,updated_by)
         VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$10) ON CONFLICT(person_id,year_bs) DO NOTHING RETURNING id`,
        [personId, input.yearBs, input.calendar, input.dateAd, input.dateBs, input.time, input.place, input.note, input.audience, user.id])).rows[0]?.id;
      if (!id) throw alreadyEntered();
      await this.audit.recordAuditIntent({ action: 'SHRADDHA_DAY_ENTERED', entityType: 'SHRADDHA_DAY', entityId: id,
        actorId: user.id, newValue: { personId, ...this.auditValues(input) } }, client);
      return this.readPage(user.id, personId, client);
    });
  }

  async correctDay(user: AuthenticatedUser, dayId: string, body: unknown): Promise<ShraddhaPageDto> {
    this.assertEnabled();
    uuid(dayId, 'day');
    return this.db.transaction(async (client) => {
      const owner = (await client.query<{ person_id: string }>('SELECT person_id FROM shraddha_days WHERE id=$1', [dayId])).rows[0];
      if (!owner) throw notFound();
      // Person first, then the day: the same order as entering one.
      const s = await this.manager(user.id, owner.person_id, client);
      const old = (await client.query<DayRow>(`SELECT ${DAY_COLUMNS} FROM shraddha_days d WHERE d.id=$1 FOR UPDATE`, [dayId])).rows[0];
      if (!old || !s.person.remembered) throw notFound();
      const input = parseShraddhaDay(body, this.today(), ['version']);
      if ((body as { version?: unknown }).version !== old.version) throw changedMeanwhile();
      const other = await client.query('SELECT 1 FROM shraddha_days WHERE person_id=$1 AND year_bs=$2 AND id<>$3', [old.person_id, input.yearBs, dayId]);
      if (other.rows.length) throw alreadyEntered();
      const moved = old.date_ad !== input.dateAd;
      const tell = moved || old.at_time !== input.time || old.place !== input.place;
      await client.query(
        `UPDATE shraddha_days SET year_bs=$2,calendar=$3,date_ad=$4,date_bs=$5,at_time=$6,place=$7,note=$8,audience=$9,
           updated_by=$10,version=version+1,updated_at=NOW() WHERE id=$1`,
        [dayId, input.yearBs, input.calendar, input.dateAd, input.dateBs, input.time, input.place, input.note, input.audience, user.id]);
      await this.audit.recordAuditIntent({ action: 'SHRADDHA_DAY_CORRECTED', entityType: 'SHRADDHA_DAY', entityId: dayId, actorId: user.id,
        oldValue: this.auditValues({ calendar: old.calendar, dateAd: old.date_ad, time: old.at_time, audience: old.audience }),
        newValue: { personId: old.person_id, ...this.auditValues(input) } }, client);
      if (tell) await this.tellAgain(client, dayId, user.id, old.version + 1, input);
      // An answer was for the old day.
      if (moved) await client.query('DELETE FROM shraddha_replies WHERE day_id=$1', [dayId]);
      return this.readPage(user.id, old.person_id, client);
    });
  }

  /** The note and the place stay out of the audit record. */
  private auditValues(v: { calendar: string; dateAd: string; time: string | null; audience: string }) {
    return { calendar: v.calendar, date: v.dateAd, time: v.time, audience: v.audience };
  }

  /** People already reminded, or who answered, are told once per correction. */
  private async tellAgain(client: PoolClient, dayId: string, by: string, version: number, input: ShraddhaDayInput): Promise<void> {
    const day = (await client.query<DayRow>(`SELECT ${DAY_COLUMNS} FROM shraddha_days d WHERE d.id=$1`, [dayId])).rows[0];
    const told = new Set((await client.query<{ user_id: string }>(
      `SELECT user_id FROM shraddha_notice_recipients WHERE day_id=$1
       UNION SELECT user_id FROM shraddha_replies WHERE day_id=$1`, [dayId])).rows.map((r) => r.user_id));
    told.delete(by);
    if (!told.size) return;
    const users = (await this.relatives(client, day.person_id, input.audience)).filter((c) => told.has(c.userId)).map((c) => c.userId);
    await client.query(`INSERT INTO shraddha_reminders(day_id,kind,marker,created_at) VALUES($1,'CHANGED',$2,$3) ON CONFLICT DO NOTHING`,
      [dayId, String(version), this.now().toISOString()]);
    await this.notify(client, 'CHANGED', String(version), day.person_id, dayId, users);
  }

  async reply(user: AuthenticatedUser, dayId: string, body: unknown): Promise<ShraddhaPageDto> {
    this.assertEnabled();
    uuid(dayId, 'day');
    allowedFields(body, ['response']);
    const response = (body as { response?: unknown }).response;
    if (response !== 'GOING' && response !== 'MAYBE' && response !== 'DECLINED') throw new ConflictException('Choose Going, Maybe or Can’t go');
    return this.db.transaction(async (client) => {
      const day = (await client.query<DayRow>(`SELECT ${DAY_COLUMNS} FROM shraddha_days d WHERE d.id=$1 FOR SHARE`, [dayId])).rows[0];
      if (!day || day.date_ad < this.today()) throw notFound();
      const s = await this.standing(user.id, day.person_id, client, false);
      if (!s.departed || !s.person.remembered || !this.invited(s, day)) throw notFound();
      await client.query(`INSERT INTO shraddha_replies(day_id,user_id,response) VALUES($1,$2,$3)
        ON CONFLICT(day_id,user_id) DO UPDATE SET response=EXCLUDED.response,updated_at=NOW()`, [dayId, user.id, response]);
      return this.readPage(user.id, day.person_id, client);
    });
  }

  // ---- Home ------------------------------------------------------------------------------------

  /** The days of the coming week that are for this member. */
  async upcoming(user: AuthenticatedUser): Promise<ShraddhaUpcomingDto> {
    if (!shraddhaRemindersEnabled()) return { enabled: false, items: [] };
    return this.db.transaction(async (client) => {
      const actor = await this.actor(user.id, client);
      if (!actor.member || !actor.personId) return { enabled: true, items: [] };
      const today = this.today();
      const rows = (await client.query<DayRow>(
        `SELECT ${DAY_COLUMNS} FROM shraddha_days d JOIN persons p ON p.id=d.person_id
         JOIN shraddha_people s ON s.person_id=p.id AND s.remember
         WHERE ${remembrancePerson('p')}${selectedContentFamilySql('p.family_id')} AND d.date_ad BETWEEN $1::date AND $2::date ORDER BY d.date_ad,d.id LIMIT 200`,
        [today, shiftCalendarDate(today, CARD_DAYS)])).rows;
      if (!rows.length) return { enabled: true, items: [] };
      const circles = await this.circles.forPerson(actor.personId, true, client);
      const mine = rows.filter((d) => withinAudience(circles.seen.get(d.person_id), d.audience));
      const names = (await client.query<{ person_id: string; language: string; full_name: string }>(
        `SELECT person_id,language,full_name FROM person_names WHERE person_id=ANY($1::uuid[]) ORDER BY person_id,is_primary DESC,id`,
        [mine.map((d) => d.person_id)])).rows;
      const nameOf = (id: string, language?: string) =>
        names.find((n) => n.person_id === id && (!language || n.language === language))?.full_name ?? null;
      const items: ShraddhaUpcomingDto['items'] = [];
      for (const day of mine) {
        const standing: Standing = { actor, circle: circles.seen.get(day.person_id)!, canManage: false, person: null as never };
        items.push({
          ...await this.dayDto(day, standing, client), personId: day.person_id, displayName: nameOf(day.person_id),
          displayNameNepali: nameOf(day.person_id, 'ne'), displayNameEnglish: nameOf(day.person_id, 'en'),
        });
      }
      return { enabled: true, items };
    });
  }

  // ---- notices ---------------------------------------------------------------------------------

  /** Verified members who see this person inside the audience. The person's own account is never one. */
  private async relatives(client: PoolClient, personId: string, audience: ShraddhaAudience) {
    const rows = (await client.query<{ id: string; person_id: string; minor: boolean }>(
      `SELECT u.id,${accountPersonSql('u')} AS person_id,(${accountMinorSql('u')} OR ${livingMinorSql('p')}) AS minor
       FROM user_accounts u JOIN persons p ON p.id=${accountPersonSql('u')}
       WHERE u.is_active=TRUE AND u.is_suspended=FALSE AND u.deleted_at IS NULL AND ${verifiedCalendarIdentity('u')}
         AND EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=u.id AND r.role NOT IN ('GUEST','REGISTERED_USER'))
         AND ${accountPersonSql('u')}<>$1
       ORDER BY u.id LIMIT ${CANDIDATE_CAP}`, [personId])).rows;
    const seen = await this.circles.viewersOf(personId, rows.map((r) => r.person_id), client, { withLine: audience === 'LINE' });
    const walled = await accountsWalledFrom(client as never, rows.map((r) => r.id), personId);
    return rows.flatMap((r) => {
      const s = seen.get(r.person_id);
      return !walled.has(r.id) && s && withinAudience(s.circle, audience) ? [{ userId: r.id, circle: s.circle, immediate: s.immediate, adult: !r.minor }] : [];
    });
  }

  private async notify(client: PoolClient, kind: 'WEEK' | 'DAY' | 'CHANGED' | 'ASK', marker: string, personId: string, dayId: string | null, users: string[]) {
    if (!users.length) return;
    // No names or dates: the outbox record and dispatch payload stay name-free.
    const record = await this.audit.recordAuditIntent({ action: `REMEMBRANCE_${kind}`, entityType: 'SHRADDHA',
      entityId: dayId ?? personId, actorRole: 'SYSTEM' }, client);
    await client.query(`INSERT INTO shraddha_notice_recipients(outbox_id,user_id,person_id,day_id,kind,marker)
      SELECT $1,u,$2,$3,$4,$5 FROM UNNEST($6::uuid[]) u ON CONFLICT DO NOTHING`, [record.id, personId, dayId, kind, marker, users]);
  }

  /** From 08:00 Nepal time until quiet hours begin at 21:00. */
  private sendingHours(now: Date): boolean {
    const hour = new Date(now.getTime() + 345 * 60_000).getUTCHours();
    return hour >= 8 && hour < 21;
  }

  /**
   * A week before and the day before, each once. A day entered late gets the reminder whose time is still
   * open: inside the week the first one, on the day before only the second.
   */
  async sendReminders(at?: Date): Promise<number> {
    const scoped = await eachFamilyJob(this.db, () => this.sendReminders(at)); if (scoped !== undefined) return scoped;
    const now = this.now(at);
    if (!shraddhaRemindersEnabled() || !this.sendingHours(now)) return 0;
    const today = this.today(now);
    const kindOf = `CASE WHEN d.date_ad=$1::date+1 THEN 'DAY' ELSE 'WEEK' END`;
    const due = (await this.db.query<{ id: string }>(
      `SELECT d.id FROM shraddha_days d JOIN persons p ON p.id=d.person_id JOIN shraddha_people s ON s.person_id=p.id AND s.remember
       WHERE ${remembrancePerson('p')}${selectedContentFamilySql('p.family_id')} AND d.date_ad>$1::date AND d.date_ad<=$1::date+7
         AND NOT EXISTS(SELECT 1 FROM shraddha_reminders m WHERE m.day_id=d.id AND m.kind=${kindOf} AND m.marker=to_char(d.date_ad,'YYYY-MM-DD'))
       ORDER BY d.date_ad,d.id`, [today])).rows;
    let sent = 0;
    for (const { id } of due) {
      sent += await this.db.transaction(async (client) => {
        const day = (await client.query<DayRow>(`SELECT ${DAY_COLUMNS} FROM shraddha_days d WHERE d.id=$1 FOR UPDATE SKIP LOCKED`, [id])).rows[0];
        if (!day || day.date_ad <= today || day.date_ad > shiftCalendarDate(today, 7)) return 0;
        const kind = day.date_ad === shiftCalendarDate(today, 1) ? 'DAY' : 'WEEK';
        const first = await client.query(`INSERT INTO shraddha_reminders(day_id,kind,marker,created_at) VALUES($1,$2,$3,$4)
          ON CONFLICT DO NOTHING RETURNING day_id`, [id, kind, day.date_ad, now.toISOString()]);
        if (!first.rows.length) return 0;
        // Someone told today that the day changed is not reminded on top of it.
        const justTold = new Set((await client.query<{ user_id: string }>(
          `SELECT r.user_id FROM shraddha_notice_recipients r JOIN shraddha_reminders m ON m.day_id=r.day_id AND m.kind=r.kind AND m.marker=r.marker
           WHERE r.day_id=$1 AND r.kind='CHANGED' AND (m.created_at AT TIME ZONE 'Asia/Kathmandu')::date=$2::date`, [id, today])).rows.map((r) => r.user_id));
        const users = (await this.relatives(client, day.person_id, day.audience)).map((r) => r.userId).filter((u) => !justTold.has(u));
        await this.notify(client, kind, day.date_ad, day.person_id, id, users);
        return users.length ? 1 : 0;
      });
    }
    return sent;
  }

  /**
   * About a month before last year's day comes round, one close relative is asked for this year's day; a week
   * without it, the next one; three at most.
   */
  async askForNextDay(at?: Date): Promise<number> {
    const scoped = await eachFamilyJob(this.db, () => this.askForNextDay(at)); if (scoped !== undefined) return scoped;
    const now = this.now(at);
    if (!shraddhaRemindersEnabled() || !this.sendingHours(now)) return 0;
    const today = this.today(now);
    const quiet = (await this.db.query<{ person_id: string }>(
      `SELECT s.person_id FROM shraddha_people s JOIN persons p ON p.id=s.person_id
       WHERE s.remember AND ${remembrancePerson('p')}${selectedContentFamilySql('p.family_id')}
         AND EXISTS(SELECT 1 FROM shraddha_days d WHERE d.person_id=p.id)
         AND NOT EXISTS(SELECT 1 FROM shraddha_days d WHERE d.person_id=p.id AND d.date_ad>=$1::date)
       ORDER BY s.person_id`, [today])).rows;
    let asked = 0;
    for (const { person_id } of quiet) {
      asked += await this.db.transaction((client) => this.askOne(client, person_id, now, today));
    }
    return asked;
  }

  private async askOne(client: PoolClient, personId: string, now: Date, today: string): Promise<number> {
    const locked = await client.query('SELECT 1 FROM persons WHERE id=$1 FOR NO KEY UPDATE SKIP LOCKED', [personId]);
    if (!locked.rows.length) return 0;
    const last = (await client.query<DayRow>(`SELECT ${DAY_COLUMNS} FROM shraddha_days d WHERE d.person_id=$1 ORDER BY d.date_ad DESC LIMIT 1`, [personId])).rows[0];
    if (!last || last.date_ad >= today) return 0;
    const round = nextRound({ calendar: last.calendar, dateAd: last.date_ad, dateBs: last.date_bs }, today);
    if (!round || today < shiftCalendarDate(round, -ASK_DAYS_BEFORE)) return 0;
    const year = roundYearBs(round);
    if (year === null) return 0;
    if ((await client.query('SELECT 1 FROM shraddha_days WHERE person_id=$1 AND year_bs=$2', [personId, year])).rows.length) return 0;
    const before = (await client.query<{ user_id: string; asked_at: Date }>(
      'SELECT user_id,asked_at FROM shraddha_asks WHERE person_id=$1 AND year_bs=$2 ORDER BY step', [personId, year])).rows;
    if (before.length >= ASK_LIMIT) return 0;
    const previous = before[before.length - 1];
    if (previous && daysBetween(nptDateString(previous.asked_at), today) < ASK_GAP_DAYS) return 0;
    const done = new Set(before.map((a) => a.user_id));
    // Whoever entered it last year first, then parents, children and spouse, then the other close relatives.
    const rank = (r: { userId: string; immediate: boolean }) => (r.userId === last.entered_by ? 0 : r.immediate ? 1 : 2);
    const next = (await this.relatives(client, personId, 'CLOSE'))
      .filter((r) => r.adult && !done.has(r.userId))
      .sort((a, b) => rank(a) - rank(b) || a.userId.localeCompare(b.userId))[0];
    if (!next) return 0;
    const row = await client.query(`INSERT INTO shraddha_asks(person_id,year_bs,step,user_id,asked_at) VALUES($1,$2,$3,$4,$5)
      ON CONFLICT DO NOTHING RETURNING step`, [personId, year, before.length + 1, next.userId, now.toISOString()]);
    if (!row.rows.length) return 0;
    await this.notify(client, 'ASK', String(year), personId, null, [next.userId]);
    return 1;
  }
}
