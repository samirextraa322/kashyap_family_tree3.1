import { trackedInterval, stopInterval } from '../../platform/runtime/drain';
import { eachFamilyJob } from '../../common/family/family-job';
import { accountPersonSql, selectedContentFamilySql, requestPlace } from '../../common/family/request-place';
import { inFamilySql } from '../../database/repositories/families';
import { BadRequestException, Inject, Injectable, Logger, OnModuleDestroy, OnModuleInit, Optional } from '@nestjs/common';
import { PoolClient } from 'pg';
import { Role, UpcomingBirthdaysDto } from '@kashyap/contracts';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { APP_CONFIG, AppConfig } from '../../platform/config/app-config';
import { runsBackgroundJobs } from '../../platform/runtime/process-role';
import { FamilyCirclesService, KinshipReadPort, NO_CIRCLES, PersonPhotoService, PrivacyEngineService } from '../genealogy';
import { accountsWalledFrom, member, AuthenticatedUser } from '../auth';
import { resolveDefaultFamilySubgraph } from './calendar-audience-presets';
import { CALENDAR_CLOCK, nptDateString, shiftCalendarDate } from './calendar-notification-time';
import { verifiedCalendarIdentity } from './calendar-eligibility';
import {
  BIRTHDAY_ACTION, BirthdaySubject, adBirthdayCelebrationDate, birthMonthDaysCelebratedOn, birthdayDueAt,
  birthdayEligibleSubject, birthdaySendWindow, recipientMaySeeBirthday,
} from './birthday-policy';

/** Bounded work per timer tick and per occurrence (no unbounded fan-out). */
const MATERIALIZE_BATCH = 500;
const MATERIALIZE_MAX_BATCHES = 20;
const EMIT_BATCH = 20;
const AUDIENCE_CAP = 5000;
const RECIPIENT_CAP = 5000;
const UPCOMING_CAP = 200;
const TICK_MS = 60_000;
const MATERIALIZE_EVERY_MS = 10 * 60_000;

export const ELIGIBLE_PERSON_SQL = `p.living_status='LIVING' AND p.is_archived=FALSE AND p.privacy_redacted_at IS NULL
  AND p.birth_date_ad IS NOT NULL AND p.death_date_ad IS NULL AND p.death_date_bs IS NULL AND p.death_year_bs IS NULL`;

export interface PersonRow {
  id: string;
  living_status: string;
  is_archived: boolean;
  privacy_redacted_at: Date | null;
  birth_date_ad: string | null;
  birth_date_bs: string | null;
  birth_year_bs: number | null;
  death_date_ad: string | null;
  death_date_bs: string | null;
  death_year_bs: number | null;
  dob_visibility: string;
  profile_visibility: string;
  is_minor_protected: boolean;
}
export const PERSON_COLUMNS = `p.id,p.living_status,p.is_archived,p.privacy_redacted_at,p.birth_date_ad::text AS birth_date_ad,
  p.birth_date_bs,p.birth_year_bs,p.death_date_ad::text AS death_date_ad,p.death_date_bs,p.death_year_bs,
  p.dob_visibility,p.profile_visibility,p.is_minor_protected`;

const subject = (p: PersonRow): BirthdaySubject => ({
  livingStatus: p.living_status, isArchived: p.is_archived, privacyRedactedAt: p.privacy_redacted_at,
  birthDateAd: p.birth_date_ad, deathDateAd: p.death_date_ad, deathDateBs: p.death_date_bs, deathYearBs: p.death_year_bs,
});

/**
 * R1-8 / LIFE-01, AD half of LIFE-02. Materializes one occurrence per eligible Person per year, then emits it
 * at 08:00 Asia/Kathmandu as one audit_outbox notice with a recipient roster. The notification dispatcher
 * (unchanged delivery path) turns that into inbox items and pushes. The timer is worker-only and unref'd.
 */
@Injectable()
export class BirthdayService implements OnModuleInit, OnModuleDestroy {
  private timer?: NodeJS.Timeout;
  private busy = false;
  private lastMaterializedAt = 0;
  private readonly logger = new Logger(BirthdayService.name);
  private readonly privacy = new PrivacyEngineService();

  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditOutboxRepository,
    private readonly kinship: KinshipReadPort,
    private readonly circles: FamilyCirclesService,
    @Optional() @Inject(APP_CONFIG) private readonly config?: AppConfig,
    @Optional() @Inject(CALENDAR_CLOCK) private readonly clock?: () => Date,
    @Optional() private readonly photos?: PersonPhotoService,
  ) {}

  get enabled(): boolean { return this.config?.birthdays?.enabled ?? false; }
  private now(explicit?: Date): Date { return explicit ?? (this.clock ? this.clock() : new Date()); }

  onModuleInit(): void {
    if (process.env.NODE_ENV === 'test' || !runsBackgroundJobs() || !this.enabled) return;
    this.timer = trackedInterval(() => { return this.tick(); }, TICK_MS);
    this.timer.unref();
  }
  async onModuleDestroy(): Promise<void> { if (this.timer) await stopInterval(this.timer); }

  private async tick(): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    try {
      const now = this.now();
      if (now.getTime() - this.lastMaterializedAt >= MATERIALIZE_EVERY_MS) {
        await this.materializeToday(now);
        this.lastMaterializedAt = now.getTime();
      }
      await this.emitDue(now);
    } catch {
      this.logger.error('BIRTHDAY_CYCLE_UNAVAILABLE; pending birthdays will retry');
    } finally { this.busy = false; }
  }

  /** Creates today's (Nepal date) occurrences, in bounded batches. Idempotent: one row per Person per year. */
  async materializeToday(at?: Date): Promise<number> {
    const scoped = await eachFamilyJob(this.db, () => this.materializeToday(at)); if (scoped !== undefined) return scoped;
    if (!this.enabled) return 0;
    const today = nptDateString(this.now(at));
    const year = Number(today.slice(0, 4));
    const monthDays = birthMonthDaysCelebratedOn(today);
    let total = 0;
    for (let i = 0; i < MATERIALIZE_MAX_BATCHES; i++) {
      const res = await this.db.query(`INSERT INTO birthday_occurrences(person_id,occurrence_year,celebrate_on,due_at)
        SELECT p.id,$1::int,$2::date,$3::timestamptz FROM persons p
        WHERE ${ELIGIBLE_PERSON_SQL}${selectedContentFamilySql('p.family_id')} AND to_char(p.birth_date_ad,'MM-DD')=ANY($4::text[])
          AND EXTRACT(YEAR FROM p.birth_date_ad)<$1::int
          AND NOT EXISTS(SELECT 1 FROM birthday_occurrences o WHERE o.person_id=p.id AND o.occurrence_year=$1::int)
        ORDER BY p.id LIMIT ${MATERIALIZE_BATCH}
        ON CONFLICT(person_id,occurrence_year) DO NOTHING RETURNING id`, [year, today, birthdayDueAt(today).toISOString(), monthDays]);
      total += res.rows.length;
      if (res.rows.length < MATERIALIZE_BATCH) break;
    }
    return total;
  }

  /** Emits due occurrences (08:00 NPT onward, same day, outside quiet hours). Each occurrence is emitted once. */
  async emitDue(at?: Date): Promise<number> {
    const scoped = await eachFamilyJob(this.db, () => this.emitDue(at)); if (scoped !== undefined) return scoped;
    if (!this.enabled) return 0;
    const now = this.now(at);
    return this.db.transaction(async (client) => {
      const due = (await client.query(`SELECT id,person_id,occurrence_year,celebrate_on::text AS celebrate_on
        FROM birthday_occurrences WHERE TRUE${requestPlace() ? selectedContentFamilySql('(SELECT family_id FROM persons WHERE id=person_id)') : ''} AND status='PENDING' AND due_at<=$1::timestamptz
        ORDER BY due_at,id LIMIT ${EMIT_BATCH} FOR UPDATE SKIP LOCKED`, [now.toISOString()])).rows;
      let emitted = 0;
      const finish = (id: string, status: string, reason: string | null, count = 0, outboxId: string | null = null) =>
        client.query('UPDATE birthday_occurrences SET status=$2,skip_reason=$3,recipient_count=$4,outbox_id=$5 WHERE id=$1',
          [id, status, reason, count, outboxId]);
      for (const occ of due) {
        if (birthdaySendWindow(occ.celebrate_on, now) === 'EXPIRED') { await finish(occ.id, 'EXPIRED', 'WINDOW_PASSED'); continue; }
        const person = await this.loadPerson(client, occ.person_id);
        if (!person || !birthdayEligibleSubject(subject(person))
          || adBirthdayCelebrationDate(person.birth_date_ad, occ.occurrence_year) !== occ.celebrate_on) {
          await finish(occ.id, 'SKIPPED', 'NOT_ELIGIBLE'); continue;
        }
        let recipients: string[];
        try { recipients = await this.resolveRecipients(client, person, now); }
        catch (e) {
          if (e instanceof BadRequestException) { await finish(occ.id, 'SKIPPED', 'AUDIENCE_TOO_LARGE'); continue; }
          throw e;
        }
        if (!recipients.length) { await finish(occ.id, 'SKIPPED', 'NO_RECIPIENTS'); continue; }
        // No names or dates: the outbox record, inbox item and dispatch payload stay name-free.
        const record = await this.audit.recordAuditIntent({ action: BIRTHDAY_ACTION, entityType: 'BIRTHDAY_OCCURRENCE',
          entityId: occ.id, actorRole: 'SYSTEM', newValue: { year: occ.occurrence_year } }, client);
        await client.query(`INSERT INTO birthday_notification_recipients(occurrence_id,outbox_id,user_id)
          SELECT $1,$2,u FROM UNNEST($3::uuid[]) u ON CONFLICT DO NOTHING`, [occ.id, record.id, recipients]);
        await finish(occ.id, 'EMITTED', null, recipients.length, record.id);
        emitted++;
      }
      return emitted;
    });
  }

  private async loadPerson(client: PoolClient, personId: string): Promise<PersonRow | undefined> {
    return (await client.query<PersonRow>(`SELECT ${PERSON_COLUMNS} FROM persons p WHERE p.id=$1`, [personId])).rows[0];
  }

  private isMinor(p: PersonRow, now: Date): boolean {
    return this.privacy.isMinorOrUncertainAge({
      is_minor_protected: p.is_minor_protected, birth_date_ad: p.birth_date_ad, birth_date_bs: p.birth_date_bs ?? undefined,
      birth_year_bs: p.birth_year_bs ?? undefined, living_status: p.living_status as never,
    }, now);
  }

  /**
   * Recipients of one birthday: verified members in the D-03 default audience of the Person (verified edges
   * only) plus members who follow the Person (PERSON, or IMMEDIATE_FAMILY of someone the Person belongs to),
   * minus the Person, blocked pairs (either direction), recipients with birthdays off, and anyone who may not
   * see the DOB under the privacy rules. Minors go only to verified immediate family.
   */
  async resolveRecipients(client: PoolClient, person: PersonRow, now: Date): Promise<string[]> {
    const immediate = [...(await this.kinship.distancesFrom(person.id, 1, client)).keys()];
    // The audience is the Person's own family circle. The synthetic viewer only lets the walk see every
    // record; each recipient is then judged individually by recipientMaySeeBirthday.
    const sub = await resolveDefaultFamilySubgraph({
      tx: client, anchorPersonId: person.id, actorPersonId: person.id, visibleSql: 'p.is_archived = FALSE',
      maxPersons: AUDIENCE_CAP, privacy: this.privacy,
      viewer: { personId: person.id, roles: [Role.SUPER_ADMIN], isVerifiedMember: true },
      sourceFamilyId: requestPlace()?.familyId,
    });
    const audience = [...sub.memberPersonIds].filter((id) => id !== person.id);
    const candidates = (await client.query<{ id: string; person_id: string | null }>(
      `SELECT u.id,${accountPersonSql('u')} AS person_id FROM user_accounts u
       WHERE u.is_active=TRUE AND u.is_suspended=FALSE AND u.deleted_at IS NULL AND ${verifiedCalendarIdentity('u')}
         AND EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=u.id AND r.role NOT IN ('GUEST','REGISTERED_USER'))
         ${requestPlace() ? `AND EXISTS(SELECT 1 FROM family_memberships recipient_place WHERE recipient_place.account_id=u.id AND recipient_place.family_id='${requestPlace()!.familyId}'::uuid AND recipient_place.status='ACTIVE')` : ''}
         AND (${accountPersonSql('u')}=ANY($1::uuid[]) OR EXISTS(SELECT 1 FROM notification_follows f WHERE f.user_id=u.id${requestPlace() ? ` AND f.family_id='${requestPlace()!.familyId}'::uuid` : ''} AND (
           (f.target_type='PERSON' AND f.person_id=$2)
           OR (f.target_type='IMMEDIATE_FAMILY' AND f.person_id=ANY($3::uuid[])))))
         AND (${accountPersonSql('u')} IS NULL OR ${accountPersonSql('u')}<>$2)
         AND NOT EXISTS(SELECT 1 FROM persons bp WHERE bp.id=$2 AND bp.claimed_user_id=u.id)
         AND NOT EXISTS(SELECT 1 FROM chat_blocks bb JOIN user_accounts ba ON ${accountPersonSql('ba')}=$2
           WHERE (bb.blocker_id=u.id AND bb.blocked_id=ba.id) OR (bb.blocker_id=ba.id AND bb.blocked_id=u.id))
         AND COALESCE((SELECT np.birthdays_enabled FROM notification_preferences np WHERE np.user_id=u.id),TRUE)
       ORDER BY u.id LIMIT ${RECIPIENT_CAP}`, [audience, person.id, immediate])).rows;
    const minor = this.isMinor(person, now);
    const seenBy = await this.circles.viewersOf(person.id, candidates.flatMap((c) => c.person_id ?? []), client);
    const walled = await accountsWalledFrom(client as never, candidates.map((c) => c.id), person.id);
    return candidates.filter((c) => {
      if (walled.has(c.id)) return false;
      const seen = c.person_id ? seenBy.get(c.person_id) : undefined;
      return recipientMaySeeBirthday({ dobVisibility: person.dob_visibility, profileVisibility: person.profile_visibility, minor,
        circle: seen?.circle ?? null, immediate: seen?.immediate ?? false });
    }).map((c) => c.id);
  }

  /** GET /life/birthdays/upcoming: only Persons the member may see, AD dates only, same policy as delivery. */
  async upcoming(user: AuthenticatedUser, daysRaw?: string): Promise<UpcomingBirthdaysDto> {
    member(user);
    const days = daysRaw === undefined ? 30 : Number(daysRaw);
    if (!Number.isInteger(days) || days < 1 || days > 90) throw new BadRequestException('days must be 1..90');
    if (!this.enabled) return { enabled: false, items: [] };
    const now = this.now();
    const today = nptDateString(now);
    const monthDays = new Set<string>();
    for (let d = 0; d <= days; d++) for (const md of birthMonthDaysCelebratedOn(shiftCalendarDate(today, d))) monthDays.add(md);
    const viewers = await this.db.query<{ person_id: string | null }>(
      `SELECT ${accountPersonSql('u')} AS person_id FROM user_accounts u WHERE u.id=$1 AND u.is_active=TRUE AND u.is_suspended=FALSE AND u.deleted_at IS NULL
         AND ${verifiedCalendarIdentity('u')}`, [user.id]);
    const viewer = viewers.rows[0];
    if (!viewer) return { enabled: true, items: [] };
    const [circles, candidates] = await Promise.all([
      viewer.person_id ? this.circles.forPerson(viewer.person_id, true) : NO_CIRCLES,
      this.db.query<PersonRow>(`SELECT ${PERSON_COLUMNS} FROM persons p
      WHERE ${ELIGIBLE_PERSON_SQL}${selectedContentFamilySql('p.family_id')} AND to_char(p.birth_date_ad,'MM-DD')=ANY($1::text[]) AND p.id IS DISTINCT FROM $2::uuid
        AND ${inFamilySql('$3::uuid','p.family_id')}
        AND NOT EXISTS(SELECT 1 FROM chat_blocks bb JOIN user_accounts ba ON ${accountPersonSql('ba')}=p.id
          WHERE (bb.blocker_id=$3 AND bb.blocked_id=ba.id) OR (bb.blocker_id=ba.id AND bb.blocked_id=$3))
      ORDER BY p.id LIMIT 5000`, [[...monthDays], viewer.person_id, user.id]),
    ]);
    const rows = candidates.rows;
    const year = Number(today.slice(0, 4));
    const last = shiftCalendarDate(today, days);
    const found: { id: string; date: string }[] = [];
    for (const p of rows) {
      const date = [year, year + 1].map((y) => adBirthdayCelebrationDate(p.birth_date_ad, y))
        .find((d): d is string => d !== null && d >= today && d <= last);
      if (!date) continue;
      if (!recipientMaySeeBirthday({ dobVisibility: p.dob_visibility, profileVisibility: p.profile_visibility, minor: this.isMinor(p, now),
        circle: circles.seen.get(p.id) ?? null, immediate: circles.immediate.has(p.id) })) continue;
      found.push({ id: p.id, date });
    }
    found.sort((a, b) => a.date.localeCompare(b.date) || a.id.localeCompare(b.id));
    const page = found.slice(0, UPCOMING_CAP);
    const names = page.length ? (await this.db.query<{ person_id: string; language: string; full_name: string | null }>(
      `SELECT person_id,language,full_name FROM person_names WHERE person_id=ANY($1::uuid[])
       ORDER BY person_id,is_primary DESC,id`, [page.map((f) => f.id)])).rows : [];
    const photos = await this.photos?.personPhotos(page.map((f) => f.id), user);
    // Wishes go by chat: offered only to someone a message can reach.
    const reachable = new Set(page.length ? (await this.db.query<{ person_id: string }>(
      `SELECT ${accountPersonSql('u')} AS person_id FROM user_accounts u WHERE ${accountPersonSql('u')}=ANY($1::uuid[]) AND u.is_active=TRUE AND u.is_suspended=FALSE
         AND u.deleted_at IS NULL AND EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=u.id AND r.role NOT IN ('GUEST','REGISTERED_USER'))`,
      [page.map((f) => f.id)])).rows.map((r) => r.person_id) : []);
    const minors = new Set(rows.filter((p) => this.isMinor(p, now)).map((p) => p.id));
    // The first row of a person is the primary name.
    const nameOf = (id: string, language?: string) =>
      names.find((n) => n.person_id === id && (!language || n.language === language))?.full_name ?? null;
    const dayNumber = (ymd: string) => Date.parse(`${ymd}T00:00:00Z`) / 86_400_000;
    return { enabled: true, items: page.map((f) => ({ personId: f.id, date: f.date, daysAway: dayNumber(f.date) - dayNumber(today),
      displayName: nameOf(f.id), displayNameNepali: nameOf(f.id, 'ne'), displayNameEnglish: nameOf(f.id, 'en'),
      ...(photos?.has(f.id) ? { photoVersion: photos.get(f.id) } : {}),
      canMessage: reachable.has(f.id) && !minors.has(f.id) })) };
  }
}
