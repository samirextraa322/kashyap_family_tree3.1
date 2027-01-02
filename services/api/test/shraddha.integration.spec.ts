import * as request from 'supertest';
import { randomUUID } from 'crypto';
import { JwtService } from '@nestjs/jwt';
import { adToBs, bsToAd } from '@kashyap/localization';
import { Role } from '@kashyap/contracts';
import { AuditOutboxRepository } from '../src/database/repositories/audit-outbox.repository';
import { SessionRepository } from '../src/database/repositories/session.repository';
import { getJwtSecret, JWT_ALGORITHM, JWT_AUDIENCE, JWT_ISSUER } from '../src/modules/auth/auth.constants';
import { BirthdayService } from '../src/modules/calendar/birthday.service';
import { nptDateString, nptInstant, shiftCalendarDate } from '../src/modules/calendar/calendar-notification-time';
import { ShraddhaService } from '../src/modules/calendar/shraddha.service';
import { FamilyCirclesService, KinshipReadPort } from '../src/modules/genealogy';
import { NotificationDispatcherService } from '../src/modules/notifications/notification-dispatcher.service';
import { NotificationInboxService } from '../src/modules/notifications/notification-inbox.service';
import { pushText } from '../src/modules/notifications/push-text';
import { loadAppConfig } from '../src/platform/config/app-config';
import { FamilyFixture, familyFixture } from './helpers/family-fixture';

/**
 * SHRADDHA on PostgreSQL. Made-up family around DEV (passed away):
 *   OLD -> GF, OLDB            GF -> DEV, SIB        DEV -spouse- WIFE
 *   DEV -> SON, DAU            SON -> KID (under 18) SIB -> NIECE
 *   OLDB -> FAR1 -> FAR2 (family line only)          OUTSIDER is in no tree with DEV
 */
describe('SHRADDHA remembrance (PostgreSQL)', () => {
  let f: FamilyFixture;
  let inbox: NotificationInboxService, audit: AuditOutboxRepository, circles: FamilyCirclesService;
  const id: Record<string, string> = {};
  const user: Record<string, string> = {};
  const saved = { switch: process.env.SHRADDHA_REMINDERS_ENABLED, sim: process.env.ALLOW_SIMULATED_NOTIFICATIONS };

  const today = nptDateString(new Date());
  const inDays = (n: number) => shiftCalendarDate(today, n);
  const at = (date: string, hour = 9) => nptInstant(date, hour, 0);
  let clock = at(today);

  const svc = () => new ShraddhaService(f.db, audit, circles, () => clock);
  const dispatcher = () => new NotificationDispatcherService(f.db, undefined, inbox, undefined, undefined, undefined, undefined, undefined,
    loadAppConfig(process.env), () => clock, circles);
  const as = (key: string) => ({ id: user[key], roles: [], roleAssignments: [], branchIds: [] }) as never;
  const ad = (date: string, extra: Record<string, unknown> = {}) => ({ calendar: 'AD', date, ...extra });

  const code = async (p: Promise<unknown>): Promise<string> => {
    try { await p; return 'OK'; } catch (e) { return (e as { response?: { errorCode?: string } }).response?.errorCode ?? (e as Error).message; }
  };
  const reset = async () => {
    for (const t of ['shraddha_notice_recipients', 'shraddha_asks', 'shraddha_days', 'shraddha_people']) await f.db.query(`DELETE FROM ${t}`);
    await f.db.query('DELETE FROM notification_inbox');
    clock = at(today);
  };
  const on = () => svc().setRemember(as('son'), id.dev, { remember: true });
  /** Sends every new remembrance notice and says who it went to. */
  const dispatched = new Set<string>();
  const deliver = async () => {
    const rows = (await f.db.query("SELECT * FROM audit_outbox WHERE action LIKE 'REMEMBRANCE_%' ORDER BY created_at,id")).rows
      .filter((r) => !dispatched.has(r.id));
    const out: Array<{ action: string; to: string[] }> = [];
    for (const r of rows) {
      dispatched.add(r.id);
      const results = await dispatcher().processRecord(r);
      out.push({ action: r.action, to: [...new Set(results.map((x) => Object.keys(user).find((k) => user[k] === x.recipientUserId)!))].sort() });
    }
    return out;
  };

  beforeAll(async () => {
    process.env.SHRADDHA_REMINDERS_ENABLED = 'true';
    process.env.ALLOW_SIMULATED_NOTIFICATIONS = 'true';
    f = await familyFixture('kashyap_shraddha');
    inbox = f.moduleRef.get(NotificationInboxService);
    audit = f.moduleRef.get(AuditOutboxRepository);
    circles = f.moduleRef.get(FamilyCirclesService);
    const add = async (key: string, opts: Parameters<FamilyFixture['person']>[1] = {}, withAccount = true, role: Role = Role.VERIFIED_MEMBER) => {
      id[key] = await f.person(`${key} Madeup`, opts);
      if (withAccount) { user[key] = await f.account(null, role); await f.link(user[key], id[key]); }
    };
    await add('old', { living: 'DECEASED' }, false);
    await add('gf', { living: 'DECEASED' }, false);
    await add('oldb', { living: 'DECEASED' }, false);
    await add('dev', { living: 'DECEASED' }, false);
    for (const k of ['wife', 'son', 'dau', 'sib', 'niece', 'far2', 'outsider']) await add(k);
    await add('kid', { birth: '2015-04-04' });
    await add('far1', {}, false);
    await add('other', { living: 'LIVING' }, false);
    for (const [p, c] of [['old', 'gf'], ['old', 'oldb'], ['gf', 'dev'], ['gf', 'sib'], ['dev', 'son'], ['dev', 'dau'], ['son', 'kid'],
      ['sib', 'niece'], ['oldb', 'far1'], ['far1', 'far2']]) await f.parent(id[p], id[c]);
    await f.spouses(id.dev, id.wife);
    await f.db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'ne','नमुना','देव','नमुना देव',false)", [id.dev]);
    user.editor = await f.account(null, Role.BRANCH_ADMIN);
  }, 180000);

  afterAll(async () => {
    await f?.close();
    for (const [key, value] of [['SHRADDHA_REMINDERS_ENABLED', saved.switch], ['ALLOW_SIMULATED_NOTIFICATIONS', saved.sim]] as const) {
      if (value === undefined) delete process.env[key]; else process.env[key] = value;
    }
  });

  beforeEach(reset);

  it('only a close, adult, verified relative or a record editor switches it on; outsiders learn nothing', async () => {
    const attempt = (key: string, person = id.dev) => code(svc().setRemember(as(key), person, { remember: true }));
    expect(await attempt('niece')).toBe('SHRADDHA_NOT_ALLOWED');
    expect(await attempt('far2')).toBe('SHRADDHA_NOT_ALLOWED');
    expect(await attempt('kid')).toBe('SHRADDHA_NOT_ALLOWED');
    // Not seen and not there look the same.
    expect(await attempt('outsider')).toBe('SHRADDHA_NOT_FOUND');
    expect(await attempt('outsider', randomUUID())).toBe('SHRADDHA_NOT_FOUND');
    // A living person has no remembrance, not even for a close relative.
    expect(await code(svc().setRemember(as('dau'), id.son, { remember: true }))).toBe('SHRADDHA_NOT_FOUND');
    expect((await svc().page(as('dau'), id.son)).available).toBe(false);
    expect(await attempt('wife')).toBe('OK');
    expect(await attempt('editor')).toBe('OK');
    const unverified = await f.account(null, Role.REGISTERED_USER);
    user.unverified = unverified;
    const sibling = await f.person('unverified Madeup');
    await f.parent(id.dev, sibling);
    await f.link(unverified, sibling);
    expect(await attempt('unverified')).toBe('SHRADDHA_NOT_ALLOWED');
  });

  it('is off until switched on, then says the date is not given', async () => {
    expect(await svc().page(as('son'), id.dev)).toMatchObject({ available: true, remember: false, canManage: true, day: null, waiting: false });
    expect(await code(svc().enterDay(as('son'), id.dev, ad(inDays(20))))).toBe('SHRADDHA_NOT_ON');
    await on();
    expect(await svc().page(as('niece'), id.dev)).toMatchObject({ remember: true, canManage: false, waiting: true, day: null });
    expect((await svc().page(as('far2'), id.dev)).waiting).toBe(false);
  });

  it('keeps the day exactly as typed, in one calendar, today or later', async () => {
    await on();
    const later = adToBs(at(inDays(40), 12))!;
    const typed = `${later.year}-${String(later.month).padStart(2, '0')}-${String(later.day).padStart(2, '0')}`;
    const page = await svc().enterDay(as('son'), id.dev, { calendar: 'BS', date: typed, time: '11:30', place: 'Made-up ghar', note: 'Please come' });
    expect(page.day).toMatchObject({ calendar: 'BS', dateBs: typed, dateAd: inDays(40), time: '11:30', audience: 'RELATIVES' });
    expect(nptDateString(bsToAd(later.year, later.month, later.day)!)).toBe(inDays(40));
    expect(await code(svc().enterDay(as('son'), id.dev, ad(inDays(-1))))).toBe('SHRADDHA_DATE_OUT_OF_RANGE');
    expect(await code(svc().enterDay(as('son'), id.dev, ad(inDays(401))))).toBe('SHRADDHA_DATE_OUT_OF_RANGE');
    expect(await code(svc().enterDay(as('son'), id.dev, ad('2027-02-30')))).toBe('SHRADDHA_INVALID_DATE');
    expect(await code(svc().enterDay(as('son'), id.dev, { calendar: 'BS', date: '2083-01-40' }))).toBe('SHRADDHA_INVALID_DATE');
    const written = (await f.db.query("SELECT new_value FROM audit_outbox WHERE action='SHRADDHA_DAY_ENTERED'")).rows;
    expect(JSON.stringify(written)).not.toContain('Please come');
  });

  it('two relatives at once make one entry', async () => {
    await on();
    const both = await Promise.all(['son', 'dau'].map((k) => code(svc().enterDay(as(k), id.dev, ad(inDays(20))))));
    expect(both.sort()).toEqual(['OK', 'SHRADDHA_ALREADY_ENTERED']);
    expect((await f.db.query('SELECT count(*)::int AS n FROM shraddha_days')).rows[0].n).toBe(1);
    const day = (await svc().page(as('son'), id.dev)).day!;
    const fix = (k: string, date: string) => code(svc().correctDay(as(k), day.id, ad(date, { version: day.version })));
    const fixes = await Promise.all([fix('son', inDays(21)), fix('dau', inDays(22))]);
    expect(fixes.sort()).toEqual(['OK', 'SHRADDHA_CHANGED_MEANWHILE']);
    expect(await code(svc().correctDay(as('niece'), day.id, ad(inDays(21), { version: 2 })))).toBe('SHRADDHA_NOT_ALLOWED');
    expect(await code(svc().correctDay(as('outsider'), day.id, ad(inDays(21), { version: 2 })))).toBe('SHRADDHA_NOT_FOUND');
  });

  it('shows the day to the chosen circle only, on the page, on Home and for replies', async () => {
    await on();
    const enter = async (audience: string) => {
      await f.db.query('DELETE FROM shraddha_days');
      return (await svc().enterDay(as('son'), id.dev, ad(inDays(5), { audience }))).day!;
    };
    const sees = async () => {
      const out: string[] = [];
      for (const k of ['wife', 'sib', 'kid', 'niece', 'far2', 'outsider', 'editor']) {
        const items = (await svc().upcoming(as(k))).items;
        if (items.length) out.push(k);
      }
      return out;
    };
    let day = await enter('CLOSE');
    expect(await sees()).toEqual(['wife', 'sib', 'kid']);
    expect(await svc().page(as('niece'), id.dev)).toMatchObject({ day: null, waiting: false });
    expect(await code(svc().reply(as('niece'), day.id, { response: 'GOING' }))).toBe('SHRADDHA_NOT_FOUND');
    day = await enter('RELATIVES');
    expect(await sees()).toEqual(['wife', 'sib', 'kid', 'niece']);
    expect(await code(svc().reply(as('far2'), day.id, { response: 'GOING' }))).toBe('SHRADDHA_NOT_FOUND');
    day = await enter('LINE');
    expect(await sees()).toEqual(['wife', 'sib', 'kid', 'niece', 'far2']);
    expect(await code(svc().reply(as('outsider'), day.id, { response: 'GOING' }))).toBe('SHRADDHA_NOT_FOUND');
    await svc().reply(as('niece'), day.id, { response: 'GOING' });
    await svc().reply(as('niece'), day.id, { response: 'MAYBE' });
    const page = await svc().reply(as('wife'), day.id, { response: 'DECLINED' });
    expect(page.day).toMatchObject({ myReply: 'DECLINED', replies: { going: 0, maybe: 1, declined: 1 } });
    const card = (await svc().upcoming(as('niece'))).items[0];
    expect(card).toMatchObject({ personId: id.dev, daysAway: 5, displayNameEnglish: 'dev Madeup', displayNameNepali: 'नमुना देव', myReply: 'MAYBE' });
    // More than a week away is not on Home yet; the day after it is over, it is gone.
    clock = at(inDays(-3));
    expect((await svc().upcoming(as('niece'))).items).toEqual([]);
    clock = at(inDays(6));
    expect((await svc().upcoming(as('niece'))).items).toEqual([]);
  });

  it('reminds a week before and the day before, at 08:00, never at night, each once, naming nobody', async () => {
    await on();
    await svc().enterDay(as('son'), id.dev, ad(inDays(30), { audience: 'CLOSE' }));
    const run = async (date: string, hour: number) => { clock = at(date, hour); await svc().sendReminders(clock); return deliver(); };
    expect(await run(inDays(22), 9)).toEqual([]);
    expect(await run(inDays(23), 7)).toEqual([]);
    expect(await run(inDays(23), 21)).toEqual([]);
    expect(await run(inDays(23), 8)).toEqual([{ action: 'REMEMBRANCE_WEEK', to: ['dau', 'kid', 'sib', 'son', 'wife'] }]);
    expect(await run(inDays(23), 12)).toEqual([]);
    expect(await run(inDays(25), 9)).toEqual([]);
    expect(await run(inDays(29), 8)).toEqual([{ action: 'REMEMBRANCE_DAY', to: ['dau', 'kid', 'sib', 'son', 'wife'] }]);
    expect(await run(inDays(29), 15)).toEqual([]);
    expect(await run(inDays(30), 9)).toEqual([]);

    const sent = (await f.db.query("SELECT payload::text AS p FROM notification_dispatches WHERE event_type LIKE 'REMEMBRANCE_%'")).rows;
    expect(sent.length).toBeGreaterThan(0);
    for (const r of sent) {
      expect(r.p).not.toMatch(/Madeup|नमुना/);
      expect(r.p).not.toContain(id.dev);
    }
    expect(pushText('REMEMBRANCE_WEEK').body).toBe('परिवारमा सम्झनाको दिन आउँदै छ / A family remembrance is coming up');
    expect(pushText('REMEMBRANCE_ASK').body).toBe(pushText('REMEMBRANCE_DAY').body);
  });

  it('entered the day before, only the day-before reminder goes out', async () => {
    await on();
    await svc().enterDay(as('son'), id.dev, ad(inDays(1), { audience: 'CLOSE' }));
    await svc().sendReminders(clock);
    expect((await deliver()).map((d) => d.action)).toEqual(['REMEMBRANCE_DAY']);
  });

  it('the inbox names the person only to those who still see them, and opens their page', async () => {
    await on();
    await svc().enterDay(as('son'), id.dev, ad(inDays(5)));
    await svc().sendReminders(clock);
    await deliver();
    const items = async (k: string) => (await inbox.list(user[k])).items.filter((i: any) => i.category === 'REMEMBRANCE') as any[];
    const [mine] = await items('niece');
    expect(mine).toMatchObject({ personId: id.dev, subjectEn: 'dev Madeup', subjectNe: 'नमुना देव', destination: '/calendar' });
    expect(mine.message).not.toMatch(/Madeup/);
    const dispatch = (await f.db.query("SELECT id FROM notification_dispatches WHERE recipient_user_id=$1 AND channel='PUSH'", [user.niece])).rows[0];
    expect(await inbox.resolveDeliveryTarget(user.niece, dispatch.id)).toEqual({ kind: 'remembrance', id: id.dev });
    // Set back to living: the notice, the card and the page are gone, and no more reminders.
    await f.db.query("UPDATE persons SET living_status='LIVING' WHERE id=$1", [id.dev]);
    expect(await items('niece')).toEqual([]);
    expect((await svc().upcoming(as('niece'))).items).toEqual([]);
    expect((await svc().page(as('son'), id.dev)).available).toBe(false);
    clock = at(inDays(4));
    expect(await svc().sendReminders(clock)).toBe(0);
    await f.db.query("UPDATE persons SET living_status='DECEASED' WHERE id=$1", [id.dev]);
  });

  it('a correction is audited and told once again to those already told', async () => {
    await on();
    const day = (await svc().enterDay(as('son'), id.dev, ad(inDays(6), { audience: 'CLOSE' }))).day!;
    await svc().reply(as('wife'), day.id, { response: 'GOING' });
    await svc().sendReminders(clock);
    await deliver();
    // A note alone tells nobody.
    await svc().correctDay(as('dau'), day.id, ad(inDays(6), { audience: 'CLOSE', note: 'Bring nothing', version: 1 }));
    expect(await deliver()).toEqual([]);
    const moved = await svc().correctDay(as('dau'), day.id, ad(inDays(4), { audience: 'CLOSE', version: 2 }));
    expect(moved.day!.replies.going).toBe(0);
    expect(await deliver()).toEqual([{ action: 'REMEMBRANCE_CHANGED', to: ['kid', 'sib', 'son', 'wife'] }]);
    // Not reminded on top of it the same day; only the one who made the change still gets the reminder.
    await svc().sendReminders(clock);
    expect(await deliver()).toEqual([{ action: 'REMEMBRANCE_WEEK', to: ['dau'] }]);
    clock = at(inDays(3));
    await svc().sendReminders(clock);
    expect(await deliver()).toEqual([{ action: 'REMEMBRANCE_DAY', to: ['dau', 'kid', 'sib', 'son', 'wife'] }]);
    expect((await f.db.query("SELECT count(*)::int AS n FROM audit_outbox WHERE action='SHRADDHA_DAY_CORRECTED' AND entity_id=$1", [day.id])).rows[0].n).toBe(2);
  });

  it('asks one close relative a month before, then the next after a week, three at most', async () => {
    await on();
    // Last year's day, typed then by the daughter; it comes round again in about 25 days.
    const last = shiftCalendarDate(inDays(25), -365);
    const bsYear = adToBs(at(last, 12))!.year;
    await f.db.query(`INSERT INTO shraddha_days(person_id,year_bs,calendar,date_ad,entered_by) VALUES($1,$2,'AD',$3,$4)`,
      [id.dev, bsYear, last, user.dau]);
    const run = async (date: string, hour = 9) => { clock = at(date, hour); await svc().askForNextDay(clock); return deliver(); };
    expect(await run(inDays(-10))).toEqual([]);
    expect(await run(today, 22)).toEqual([]);
    expect(await run(today)).toEqual([{ action: 'REMEMBRANCE_ASK', to: ['dau'] }]);
    const item = (await inbox.list(user.dau)).items.find((i: any) => i.category === 'REMEMBRANCE') as any;
    expect(item.subjectEn).toBe('dev Madeup');
    expect(item.messageEn).toBe('When is the shraddha this year? Ask your pandit, then enter the day.');
    expect(await run(inDays(6))).toEqual([]);
    const second = await run(inDays(7));
    const third = await run(inDays(14));
    expect([second, third].map((x) => x.length)).toEqual([1, 1]);
    const asked = [...second[0].to, ...third[0].to];
    expect(new Set([...asked, 'dau']).size).toBe(3);
    // The minor and the relatives further out are never asked.
    for (const who of asked) expect(['son', 'wife', 'sib']).toContain(who);
    expect(await run(inDays(21))).toEqual([]);
    expect((await f.db.query('SELECT count(*)::int AS n FROM shraddha_asks')).rows[0].n).toBe(3);
  });

  it('asks nobody once the day is entered, or with "remember" off', async () => {
    await on();
    const last = shiftCalendarDate(inDays(25), -365);
    await f.db.query(`INSERT INTO shraddha_days(person_id,year_bs,calendar,date_ad,entered_by) VALUES($1,$2,'AD',$3,$4)`,
      [id.dev, adToBs(at(last, 12))!.year, last, user.dau]);
    await svc().setRemember(as('son'), id.dev, { remember: false });
    expect(await svc().askForNextDay(clock)).toBe(0);
    await on();
    await svc().enterDay(as('son'), id.dev, ad(inDays(24)));
    expect(await svc().askForNextDay(clock)).toBe(0);
  });

  it('with the server switch off nothing answers, nothing is sent and capabilities say so', async () => {
    await on();
    await svc().enterDay(as('son'), id.dev, ad(inDays(5)));
    await svc().sendReminders(clock);
    await deliver();
    const server = f.app.getHttpServer();
    const session = await f.moduleRef.get(SessionRepository).createSession({ userId: user.son, refreshTokenHash: randomUUID(), devicePlatform: 'WEB', ipAddress: '127.0.0.1', userAgent: 'shraddha', expiresAt: new Date(Date.now() + 3600000) });
    const token = f.moduleRef.get(JwtService).sign({ sub: user.son, sid: session.id, tokenType: 'access' }, { secret: getJwtSecret(), issuer: JWT_ISSUER, audience: JWT_AUDIENCE, algorithm: JWT_ALGORITHM });
    const get = (path: string) => request(server).get(path).set({ Authorization: `Bearer ${token}` });
    expect((await get(`/life/shraddha/people/${id.dev}`)).body.day.dateAd).toBe(inDays(5));
    expect((await get('/capabilities')).body.shraddhaReminders).toBe(true);
    expect((await request(server).get('/life/shraddha/upcoming')).status).toBe(401);

    process.env.SHRADDHA_REMINDERS_ENABLED = 'false';
    try {
      expect((await get('/capabilities')).body.shraddhaReminders).toBe(false);
      expect((await get(`/life/shraddha/people/${id.dev}`)).status).toBe(404);
      expect((await get('/life/shraddha/upcoming')).body).toEqual({ enabled: false, items: [] });
      expect(await code(svc().setRemember(as('son'), id.dev, { remember: true }))).toBe('SHRADDHA_NOT_FOUND');
      clock = at(inDays(4));
      expect(await svc().sendReminders(clock)).toBe(0);
      expect((await inbox.list(user.son)).items.filter((i: any) => i.category === 'REMEMBRANCE')).toEqual([]);
    } finally { process.env.SHRADDHA_REMINDERS_ENABLED = 'true'; }
  });

  it('a person marked as passed away gets no birthday notice, even one already prepared', async () => {
    // Fixed non-fixture birthday: unrelated January 1 birthdays must not affect this assertion.
    const birthdayDay = '2027-05-10';
    const born = '1970-05-10';
    await f.db.query('UPDATE persons SET birth_date_ad=$2 WHERE id=$1', [id.sib, born]);
    const birthdays = new BirthdayService(f.db, audit, f.moduleRef.get(KinshipReadPort), circles,
      loadAppConfig({ ...process.env, BIRTHDAY_NOTIFICATIONS_ENABLED: 'true' }), () => at(birthdayDay, 9));
    expect(await birthdays.materializeToday(at(birthdayDay, 7))).toBe(1);
    await f.db.query("UPDATE persons SET living_status='DECEASED' WHERE id=$1", [id.sib]);
    expect(await birthdays.emitDue(at(birthdayDay, 9))).toBe(0);
    expect((await f.db.query('SELECT status FROM birthday_occurrences WHERE person_id=$1', [id.sib])).rows).toEqual([{ status: 'SKIPPED' }]);
    expect((await birthdays.upcoming({ id: user.son, roles: [Role.VERIFIED_MEMBER] } as never, '30')).items.map((i) => i.personId)).not.toContain(id.sib);
    await f.db.query("UPDATE persons SET living_status='LIVING' WHERE id=$1", [id.sib]);
  });
});
