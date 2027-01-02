import * as request from 'supertest';
import { randomUUID } from 'crypto';
import { readFileSync } from 'fs';
import { join } from 'path';
import { Role } from '@kashyap/contracts';
import { familyFixture, FamilyFixture, Member } from './helpers/family-fixture';
import { calendarNoticeEligibility } from '../src/modules/calendar';
import { APP_CONFIG, AppConfig } from '../src/platform/config/app-config';
import { ProfileExportService } from '../src/modules/profile/profile-export.service';
import { CalendarDeliveryService } from '../src/modules/calendar/calendar-delivery.service';
import { NotificationDispatcherService } from '../src/modules/notifications/notification-dispatcher.service';

/** DAYS-116: events of several days. Made-up family and words only. */
describe('Events of several days', () => {
  let f: FamilyFixture;
  let delivery: CalendarDeliveryService, dispatcher: NotificationDispatcherService;
  let host: Member, sita: Member, lal: Member, outsider: Member, late: Member;
  let nani: string, admin: string;
  const as = new Map<string, { Authorization: string }>();
  const before = process.env.EVENT_DAYS_ENABLED;
  const http = () => request(f.app.getHttpServer());
  const auth = (m: Member | string) => as.get(typeof m === 'string' ? m : m.userId)!;
  const on = () => { process.env.EVENT_DAYS_ENABLED = 'true'; };
  const off = () => { delete process.env.EVENT_DAYS_ENABLED; };

  /** The Nepal day `n` days from now. */
  const day = (n: number) => new Date(Date.now() + (5 * 60 + 45) * 60_000 + n * 86400000).toISOString().slice(0, 10);
  /** A moment of that Nepal day. */
  const at = (n: number, time: string) => new Date(`${day(n)}T${time}:00+05:45`);

  // Only the day that sita must never hear of carries these words and this date.
  const SECRET = /Zzsecretrite|Zzhiddenhall|Zzprivatenote/;
  const SECRET_DAY = 9;

  beforeAll(async () => {
    on();
    f = await familyFixture('event_days_116');
    delivery = f.moduleRef.get(CalendarDeliveryService, { strict: false });
    dispatcher = f.moduleRef.get(NotificationDispatcherService, { strict: false });
    [host, sita, lal, outsider, late] = await Promise.all(
      ['Hari Host', 'Sita Shared', 'Lal Chosen', 'Om Outside', 'Lila Later'].map((name) => f.member(name)));
    nani = await f.person('Nani Noapp');
    for (const child of [sita, lal, late]) await f.parent(host.personId, child.personId);
    await f.parent(sita.personId, nani);
    await f.parent(host.personId, nani);
    admin = await f.account(null, Role.SUPER_ADMIN);
    for (const id of [host.userId, sita.userId, lal.userId, outsider.userId, late.userId, admin]) {
      as.set(id, { Authorization: `Bearer ${await f.token(id)}` });
    }
  }, 90000);
  afterAll(async () => {
    await f?.close();
    if (before === undefined) off(); else process.env.EVENT_DAYS_ENABLED = before;
  });
  beforeEach(() => { on(); const config = f.app.get<AppConfig>(APP_CONFIG); config.severalFamilies.enabled = false; });

  const guests = () => [sita.personId, lal.personId, nani];
  const preview = async (personIds: string[]) => (await http().post('/calendar/events/preview').set(auth(host))
    .send({ audienceScope: 'INVITED_ONLY', audienceSelection: { type: 'PEOPLE', personIds } }).expect(201)).body;

  /** Two shared programs on one date, and one more that only lal is a guest of. */
  const wedding = () => [
    { nameEnglish: 'Gathering', date: day(3), time: '10:00', place: 'Open courtyard' },
    { nameNepali: 'भोज', date: day(3), time: '18:00' },
    { nameEnglish: 'Zzsecretrite', date: day(SECRET_DAY), time: '07:30', place: 'Zzhiddenhall', note: 'Zzprivatenote', guestPersonIds: [lal.personId] },
  ];

  const publish = async (days: object[] = wedding(), personIds = guests(), extra: object = {}) => {
    const p = await preview(personIds);
    const response = await http().post('/calendar/events').set(auth(host)).send({
      title: 'Made-up wedding', eventType: 'GENERAL_EVENT', audienceScope: 'INVITED_ONLY',
      audienceSelection: p.selection, audiencePreviewId: p.previewId, days, ...extra,
    });
    expect({ status: response.status, body: response.status === 201 ? null : response.body }).toEqual({ status: 201, body: null });
    return response.body as any;
  };
  const page = (m: Member | string, id: string) => http().get(`/calendar/events/${id}`).set(auth(m));
  const daysOf = async (m: Member | string, id: string) => (await http().get(`/calendar/events/${id}/days`).set(auth(m)).expect(200)).body;
  const save = (m: Member | string, id: string, scheduleVersion: number, days: object[]) =>
    http().put(`/calendar/events/${id}/days`).set(auth(m)).send({ scheduleVersion, days });
  /** The list as the organizer would send it back. */
  const asInput = (list: any) => list.days.map((d: any) => ({
    id: d.id, nameNepali: d.nameNepali, nameEnglish: d.nameEnglish, date: d.date, time: d.time, place: d.place, note: d.note,
    guestPersonIds: d.guestPersonIds,
  }));
  const told = async (eventId: string, userId: string) => (await f.db.query(
    `SELECT o.action FROM calendar_notification_recipients nr JOIN audit_outbox o ON o.id=nr.outbox_id
     WHERE nr.event_id=$1 AND nr.user_id=$2 ORDER BY o.created_at,o.id`, [eventId, userId])).rows.map((r: any) => r.action as string);
  const noticeRows = async (eventId: string, action: string) => (await f.db.query(
    'SELECT * FROM audit_outbox WHERE entity_id=$1 AND action=$2 ORDER BY created_at,id', [eventId, action])).rows as any[];
  const send = async (eventId: string, action: string) => { for (const r of await noticeRows(eventId, action)) await dispatcher.processRecord(r); };
  const inbox = async (m: Member) => (await http().get('/notifications?limit=50').set(auth(m)).expect(200)).body;
  const answer = (m: Member | string, id: string, dayId: string | null, body: object) =>
    http().post(dayId ? `/calendar/events/${id}/days/${dayId}/rsvp` : `/calendar/events/${id}/days/rsvp`).set(auth(m)).send(body);

  it('with the switch off nothing of it exists and an ordinary event answers as before', async () => {
    off();
    const p = await preview(guests());
    const body = {
      title: 'Ordinary gathering', eventType: 'GENERAL_EVENT', audienceScope: 'INVITED_ONLY', audienceSelection: p.selection,
      audiencePreviewId: p.previewId,
    };
    const refused = await http().post('/calendar/events').set(auth(host)).send({ ...body, days: wedding() });
    const unknown = await http().post('/calendar/events').set(auth(host)).send({ ...body, somethingElse: 1 });
    expect([refused.status, refused.body.message]).toEqual([unknown.status, unknown.body.message]);
    const made = await http().post('/calendar/events').set(auth(host)).send({ ...body, startsAt: at(5, '11:00').toISOString() }).expect(201);
    const id = made.body.id;
    for (const [method, path] of [
      ['get', `/calendar/events/${id}/days`], ['put', `/calendar/events/${id}/days`], ['get', `/calendar/events/${id}/days/roster`],
      ['post', `/calendar/events/${id}/days/rsvp`], ['post', `/calendar/events/${id}/days/${randomUUID()}/rsvp`],
      ['get', '/calendar/event-templates'], ['post', '/calendar/event-templates'], ['delete', `/calendar/event-templates/${randomUUID()}`],
    ] as const) {
      const response = await http()[method](path).set(auth(host)).send({});
      expect([path, response.status]).toEqual([path, 404]);
    }
    const detail = (await page(sita, id).expect(200)).body;
    expect(Object.keys(detail)).not.toEqual(expect.arrayContaining(['schedule']));
    expect(detail.days).toBeUndefined();
    expect((await http().get('/capabilities').set(auth(sita)).expect(200)).body.eventDays).toBe(false);
    const history = (await http().get(`/calendar/events/${id}/history`).set(auth(host)).expect(200)).body;
    expect(JSON.stringify(history)).not.toMatch(/has_days|days_version|manner/);
    on();
    expect((await http().get('/capabilities').set(auth(sita)).expect(200)).body.eventDays).toBe(true);
    // Switching it on changes nothing of an event without days.
    expect((await page(sita, id).expect(200)).body).toEqual(detail);
  });

  it('refuses a list that is not acceptable, and the quiet kind', async () => {
    const p = await preview(guests());
    const tryWith = (extra: object) => http().post('/calendar/events').set(auth(host)).send({
      title: 'Made-up wedding', eventType: 'GENERAL_EVENT', audienceScope: 'INVITED_ONLY', audienceSelection: p.selection,
      audiencePreviewId: p.previewId, ...extra,
    });
    const one = { nameEnglish: 'Day', date: day(4) };
    for (const [days, code] of [
      [[], 'EVENT_DAYS_INVALID'], [Array.from({ length: 21 }, () => one), 'EVENT_DAYS_INVALID'], [[{ date: day(4) }], 'EVENT_DAYS_INVALID'],
      [[{ nameEnglish: 'x' }], 'EVENT_DAYS_INVALID'], [[{ ...one, solarDate: '2085-01-01' }], 'EVENT_DAYS_INVALID'],
      [[{ ...one, date: '2030-02-30' }], 'EVENT_DAYS_INVALID'], [[{ ...one, time: '25:00' }], 'EVENT_DAYS_INVALID'],
      [[{ ...one, guestPersonIds: [outsider.personId] }], 'EVENT_DAY_GUEST_NOT_INVITED'],
    ] as const) {
      const response = await tryWith({ days });
      expect([response.status, response.body.errorCode]).toEqual([400, code]);
    }
    expect((await tryWith({ days: [one], manner: 'QUIET' })).body.errorCode).toBe('EVENT_MANNER_NOT_AVAILABLE');
    expect((await tryWith({ days: [one], startsAt: at(4, '10:00').toISOString() })).body.errorCode).toBe('EVENT_HAS_DAYS');
    expect((await tryWith({ days: [one], location: 'Hall' })).body.errorCode).toBe('EVENT_HAS_DAYS');
  });

  it('shows every reader their own days only, as one entry, in every answer and notice', async () => {
    const event = await publish();
    const secretDate = day(SECRET_DAY);
    const all = await daysOf(host, event.id);
    expect(all.days.map((d: any) => d.position)).toEqual([1, 2, 3]);
    expect(all.scheduleVersion).toBeGreaterThan(0);
    expect(all.days[2].guestPersonIds).toEqual([lal.personId]);
    const secretId = all.days[2].id;

    const row = (await f.db.query('SELECT starts_at,date_bs,location,has_days,manner FROM calendar_events WHERE id=$1', [event.id])).rows[0];
    expect(row).toEqual({ starts_at: null, date_bs: null, location: null, has_days: true, manner: 'CELEBRATION' });

    await send(event.id, 'CALENDAR_EVENT_CREATED');
    const ad = day(3).slice(0, 7);
    const paths = [
      `/calendar/events/${event.id}`, `/calendar/events/${event.id}/days`, '/calendar/events', '/calendar/events?when=past', '/calendar/browse',
      '/calendar/browse?q=Made-up', '/calendar/browse?q=Zzsecretrite', `/calendar/period?source=AD&view=MONTH&date=${ad}-01`,
      `/calendar/period?source=AD&view=DAY&date=${secretDate}`, '/notifications?limit=50', '/profile/export',
    ];
    for (const path of paths) {
      const response = await http().get(path).set(auth(sita));
      expect([path, response.status < 300]).toEqual([path, true]);
      const text = response.text;
      // A month page names every date of the month; there the hidden date must count nothing of this event.
      const dated = path.includes('view=MONTH') ? JSON.stringify(response.body.items) : path.includes(secretDate) ? '' : text;
      expect([path, SECRET.test(text), text.includes(secretId), dated.includes(secretDate)])
        .toEqual([path, false, false, false]);
    }
    const mine = (await page(sita, event.id).expect(200)).body;
    expect(mine.schedule).toMatchObject({ dayCount: 2, first: { date: day(3) }, last: { date: day(3) }, next: { position: 1 } });
    expect(mine).toMatchObject({ startsAt: at(3, '10:00').toISOString(), location: 'Open courtyard', isAllDay: false, myRsvp: 'INVITED' });
    expect(mine.days).toHaveLength(2);
    expect(mine.days[0]).not.toHaveProperty('guestPersonIds');
    const listed = (await http().get('/calendar/events').set(auth(sita)).expect(200)).body.filter((e: any) => e.id === event.id);
    expect(listed).toHaveLength(1);
    expect(listed[0].days).toBeUndefined();

    // The day view of the hidden date lists nothing for sita, and the event once for lal.
    const dayView = async (m: Member) => (await http().get(`/calendar/period?source=AD&view=DAY&date=${secretDate}`).set(auth(m)).expect(200)).body;
    expect((await dayView(sita)).items.map((e: any) => e.id)).not.toContain(event.id);
    expect((await dayView(lal)).items.filter((e: any) => e.id === event.id)).toHaveLength(1);
    const month = (await http().get(`/calendar/period?source=AD&view=MONTH&date=${ad}-01`).set(auth(sita)).expect(200)).body;
    expect(month.items.filter((e: any) => e.id === event.id)).toHaveLength(1);
    expect(month.days.find((d: any) => d.date === day(3)).count).toBeGreaterThan(0);
    if (secretDate.startsWith(ad)) expect(month.days.find((d: any) => d.date === secretDate).count).toBe(0);
    expect((await page(lal, event.id).expect(200)).body.schedule).toMatchObject({ dayCount: 3, last: { date: secretDate } });
    // A co-organizer who is invited to nothing sees all.
    expect((await daysOf(admin, event.id)).days).toHaveLength(3);
    await page(outsider, event.id).expect(404);
    await http().get(`/calendar/events/${event.id}/days`).set(auth(outsider)).expect(404);

    // A hidden day and a day that does not exist answer alike.
    const hidden = await answer(sita, event.id, secretId, { response: 'GOING' });
    const missing = await answer(sita, event.id, randomUUID(), { response: 'GOING' });
    expect([hidden.status, hidden.body.errorCode]).toEqual([missing.status, missing.body.errorCode]);
    expect(hidden.status).toBe(404);
    expect((await f.db.query('SELECT 1 FROM event_day_answers WHERE day_id=$1', [secretId])).rows).toHaveLength(0);
    // Only organizers see totals and guests.
    expect([403, 404]).toContain((await http().get(`/calendar/events/${event.id}/days/roster`).set(auth(sita))).status);
    expect([403, 404]).toContain((await save(sita, event.id, all.scheduleVersion, asInput(all))).status);
  });

  it('invites nobody to a thing they are on no day of', async () => {
    const event = await publish([{ nameEnglish: 'Zzsecretrite', date: day(4), guestPersonIds: [lal.personId] }]);
    await page(sita, event.id).expect(404);
    expect(await told(event.id, sita.userId)).toEqual([]);
    expect(await told(event.id, lal.userId)).toEqual(['CALENDAR_EVENT_CREATED']);
    for (const path of ['/calendar/events', '/calendar/browse', '/notifications?limit=50']) {
      expect([path, (await http().get(path).set(auth(sita)).expect(200)).text.includes(event.id)]).toEqual([path, false]);
    }
    // The export route is limited per hour, so the service is asked directly.
    const kina = await f.member('Kina Nothing');
    await f.parent(host.personId, kina.personId);
    const alone = await publish([{ nameEnglish: 'Zzsecretrite', date: day(4), guestPersonIds: [lal.personId] }], [kina.personId, lal.personId]);
    const exported = await f.moduleRef.get(ProfileExportService, { strict: false }).exportAccount(kina.userId);
    expect(JSON.stringify(exported)).not.toContain(alone.id);
  });

  it('takes answers per day and for all, and an old app answers for all it sees', async () => {
    const event = await publish(undefined, guests(), { askPartySize: true });
    const all = await daysOf(host, event.id);
    const [first, second, secret] = all.days;

    const one = await answer(sita, event.id, first.id, { response: 'GOING', partySize: 3, seenVersion: first.version }).expect(201);
    expect(one.body).toEqual({ success: true, myRsvp: 'GOING', days: [{ dayId: first.id, response: 'GOING' }] });
    expect((await daysOf(sita, event.id)).days.map((d: any) => [d.myResponse, d.myPartySize])).toEqual([['GOING', 3], ['INVITED', null]]);
    expect((await answer(sita, event.id, first.id, { response: 'MAYBE', seenVersion: first.version + 1 })).body.errorCode).toBe('EVENT_CHANGED');

    const every = await answer(sita, event.id, null, { response: 'MAYBE' }).expect(201);
    expect(every.body.days.map((d: any) => d.dayId).sort()).toEqual([first.id, second.id].sort());
    expect(every.body.myRsvp).toBe('MAYBE');

    // Exactly the answer of today, and every day of lal's, the third among them.
    const old = await http().post(`/calendar/events/${event.id}/rsvp`).set(auth(lal)).send({ response: 'GOING', partySize: 2 }).expect(201);
    expect(old.body).toEqual({ success: true, myRsvp: 'GOING' });
    expect((await daysOf(lal, event.id)).days.map((d: any) => d.myResponse)).toEqual(['GOING', 'GOING', 'GOING']);
    expect((await page(lal, event.id)).body).toMatchObject({ myRsvp: 'GOING', myPartySize: 2 });

    const roster = (await http().get(`/calendar/events/${event.id}/days/roster`).set(auth(host)).expect(200)).body;
    expect(roster.days.map((d: any) => [d.dayId, d.counts.going, d.counts.maybe, d.counts.awaiting, d.counts.peopleComing])).toEqual([
      [first.id, 1, 1, 1, 2], [second.id, 1, 1, 1, 2], [secret.id, 1, 0, 0, 2],
    ]);

    // One day passed: it takes no answer, the others still do.
    await f.db.query('UPDATE event_days SET day=$2,date_ad=$2 WHERE id=$1', [first.id, day(-1)]);
    expect((await answer(sita, event.id, first.id, { response: 'GOING' })).body.errorCode).toBe('EVENT_OVER');
    expect((await answer(sita, event.id, null, { response: 'DECLINED' }).expect(201)).body.days).toEqual([{ dayId: second.id, response: 'DECLINED' }]);
    expect((await daysOf(sita, event.id)).days[0]).toMatchObject({ isPast: true, myResponse: 'MAYBE' });
    // Past only when every day of the reader is.
    const past = async (m: Member) => (await http().get('/calendar/events?when=past').set(auth(m)).expect(200)).body.map((e: any) => e.id);
    expect(await past(sita)).not.toContain(event.id);
    await f.db.query('UPDATE event_days SET day=$2,date_ad=$2 WHERE id=$1', [second.id, day(-1)]);
    expect(await past(sita)).toContain(event.id);
    expect(await past(lal)).not.toContain(event.id);
    expect((await http().post(`/calendar/events/${event.id}/rsvp`).set(auth(sita)).send({ response: 'GOING' })).body.errorCode).toBe('EVENT_OVER');
  });

  it('answers for a relative only on days both of them see', async () => {
    const days = wedding();
    days[2].guestPersonIds = [lal.personId, nani];
    const event = await publish(days);
    const all = await daysOf(host, event.id);
    const secret = all.days[2];
    // The organizer answered the hidden day for nani; sita must not learn of it, nor is it summed into what sita reads.
    await answer(host, event.id, secret.id, { response: 'GOING', onBehalfOfPersonId: nani }).expect(201);
    const detail = (await page(sita, event.id).expect(200)).body;
    expect(detail.answerFor).toMatchObject([{ personId: nani, response: 'INVITED' }]);
    expect(detail.days[0].answerFor).toEqual([{ personId: nani, response: 'INVITED', partySize: null }]);
    expect(JSON.stringify(detail)).not.toMatch(SECRET);
    const result = await answer(sita, event.id, null, { response: 'DECLINED', onBehalfOfPersonId: nani }).expect(201);
    expect(result.body.myRsvp).toBe('DECLINED');
    expect(result.body.days.map((d: any) => d.dayId).sort()).toEqual([all.days[0].id, all.days[1].id].sort());
    expect((await daysOf(host, event.id)).days.length).toBe(3);
    expect((await f.db.query('SELECT a.response FROM event_day_answers a WHERE a.day_id=$1', [secret.id])).rows).toEqual([{ response: 'GOING' }]);
    expect((await answer(sita, event.id, secret.id, { response: 'DECLINED', onBehalfOfPersonId: nani })).status).toBe(404);
  });

  it('a save tells only the guests of what changed, once, and moves no version of the event', async () => {
    const event = await publish();
    const news = async (m: Member) => (await told(event.id, m.userId)).filter((a) => a === 'CALENDAR_EVENT_UPDATED').length;
    let all = await daysOf(host, event.id);

    await save(host, event.id, all.scheduleVersion, asInput(all)).expect(200);
    expect([await news(sita), await news(lal)]).toEqual([0, 0]);
    expect((await daysOf(host, event.id)).scheduleVersion).toBe(all.scheduleVersion);

    const secretOnly = asInput(all);
    secretOnly[2].place = 'Zzhiddenhall, second floor';
    const sitaBefore = (await page(sita, event.id)).body;
    await save(host, event.id, all.scheduleVersion, secretOnly).expect(200);
    expect([await news(sita), await news(lal)]).toEqual([0, 1]);
    // Nothing sita reads has moved at all.
    expect((await page(sita, event.id)).body).toEqual(sitaBefore);

    all = await daysOf(host, event.id);
    const two = asInput(all);
    two[0].time = '11:00';
    two[1].note = 'Bring a scarf';
    two[2].time = '08:00';
    await save(host, event.id, all.scheduleVersion, two).expect(200);
    expect([await news(sita), await news(lal)]).toEqual([1, 2]);
    const detail = (await page(sita, event.id)).body;
    expect(detail.version).toBe(event.version);
    expect(detail.changes).toBeUndefined();
    await send(event.id, 'CALENDAR_EVENT_UPDATED');
    expect(JSON.stringify(await inbox(sita))).not.toMatch(SECRET);

    // A cancelled day: its guests are told, including one who was on no other day.
    const only = await publish([
      { nameEnglish: 'Gathering', date: day(5), guestPersonIds: [sita.personId] },
      { nameEnglish: 'Zzsecretrite', date: day(6), guestPersonIds: [lal.personId] },
    ]);
    const list = await daysOf(host, only.id);
    await save(host, only.id, list.scheduleVersion, asInput(list).slice(0, 1)).expect(200);
    expect(await told(only.id, lal.userId)).toEqual(['CALENDAR_EVENT_CREATED', 'CALENDAR_EVENT_UPDATED']);
    expect(await told(only.id, sita.userId)).toEqual(['CALENDAR_EVENT_CREATED']);
    const cancelled = (await page(lal, only.id).expect(200)).body;
    expect(cancelled.days).toEqual([]);
    expect(cancelled.schedule).toMatchObject({ dayCount: 0, next: null });
    expect((await daysOf(host, only.id)).days).toHaveLength(1);
  });

  it('two saves of one list at the same moment: one wins, the other is told to load again', async () => {
    const event = await publish();
    const all = await daysOf(host, event.id);
    const change = (time: string) => { const list = asInput(all); list[0].time = time; return save(host, event.id, all.scheduleVersion, list); };
    const results = await Promise.all([change('12:00'), change('13:00')]);
    expect(results.map((r) => r.status).sort()).toEqual([200, 409]);
    expect(results.find((r) => r.status === 409)!.body.errorCode).toBe('EVENT_DAYS_CHANGED');
    expect(await noticeRows(event.id, 'CALENDAR_EVENT_UPDATED')).toHaveLength(1);

    // Two answers to two days at the same moment both stay, and the sum of them is right.
    const replies = await Promise.all([
      answer(sita, event.id, all.days[0].id, { response: 'DECLINED' }), answer(sita, event.id, all.days[1].id, { response: 'GOING' }),
    ]);
    expect(replies.map((r) => r.status)).toEqual([201, 201]);
    expect((await page(sita, event.id)).body.myRsvp).toBe('GOING');
    expect((await daysOf(sita, event.id)).days.map((d: any) => d.myResponse)).toEqual(['DECLINED', 'GOING']);
  });

  it('gives one reminder on the morning of each date, to those coming or not yet answered, checked again at sending', async () => {
    await f.db.query('DELETE FROM event_day_program_reminders');
    await f.db.query("UPDATE calendar_events SET lifecycle_state='CANCELLED' WHERE has_days");
    const event = await publish();
    const all = await daysOf(host, event.id);
    const reminded = async () => (await f.db.query(
      'SELECT recipient_user_id AS id FROM event_day_program_reminders WHERE event_id=$1 ORDER BY recipient_user_id', [event.id])).rows.map((r: any) => r.id);

    expect(await delivery.emitDueProgramReminders(at(3, '07:59'))).toBe(0);
    await answer(lal, event.id, null, { response: 'DECLINED' }).expect(201);
    expect(await delivery.emitDueProgramReminders(at(3, '08:05'))).toBe(2);
    expect(await reminded()).toEqual([host.userId, sita.userId].sort());
    // Two programs on the date, one reminder; a second turn adds none.
    expect(await delivery.emitDueProgramReminders(at(3, '08:20'))).toBe(0);
    expect(await noticeRows(event.id, 'CALENDAR_EVENT_DAY_REMINDER')).toHaveLength(1);

    // The hidden date reminds its guest (lal said no) nobody but the host, never sita.
    await f.db.query("DELETE FROM event_day_answers WHERE day_id=$1", [all.days[2].id]);
    await f.db.query("UPDATE event_invitations SET rsvp_status='INVITED' WHERE event_id=$1", [event.id]);
    await f.db.query('UPDATE event_days SET start_time=$2 WHERE id=$1', [all.days[2].id, '15:00']);
    expect(await delivery.emitDueProgramReminders(at(SECRET_DAY, '08:05'))).toBe(2);
    expect(await reminded()).toEqual([host.userId, host.userId, sita.userId, lal.userId].sort());

    // Sent on the day; an answer of no, or the next day, stops it at the send boundary.
    const [shared] = await noticeRows(event.id, 'CALENDAR_EVENT_DAY_REMINDER');
    const eligibility = async (userId: string) => (await f.db.query(
      `SELECT 1 FROM calendar_notification_recipients nr JOIN audit_outbox o ON o.id=nr.outbox_id JOIN calendar_events e ON e.id=nr.event_id
       JOIN user_accounts u ON u.id=nr.user_id WHERE nr.outbox_id=$1 AND nr.user_id=$2 AND ${calendarNoticeEligibility()}`, [shared.id, userId])).rows.length;
    expect(await eligibility(sita.userId)).toBe(1);
    await answer(sita, event.id, null, { response: 'DECLINED' }).expect(201);
    expect(await eligibility(sita.userId)).toBe(0);
    expect(shared.new_value.programDate).toBe(day(3));
  });

  it('keeps answers on the same date when an event gets days, and leaves an ordinary one alone', async () => {
    const p = await preview(guests());
    const made = (await http().post('/calendar/events').set(auth(host)).send({
      title: 'Made-up feast', eventType: 'GENERAL_EVENT', audienceScope: 'INVITED_ONLY', audienceSelection: p.selection,
      audiencePreviewId: p.previewId, startsAt: at(4, '11:00').toISOString(), location: 'Zzhiddenhall', reminderOffsets: [60],
    }).expect(201)).body;
    await http().post(`/calendar/events/${made.id}/rsvp`).set(auth(sita)).send({ response: 'GOING' }).expect(201);
    expect(await daysOf(host, made.id)).toMatchObject({ scheduleVersion: 0, days: [] });
    await save(host, made.id, 0, [
      { nameEnglish: 'Feast', date: day(4), time: '11:00' }, { nameEnglish: 'Second day', date: day(5) },
    ]).expect(200);
    expect((await daysOf(sita, made.id)).days.map((d: any) => d.myResponse)).toEqual(['GOING', 'INVITED']);
    const detail = (await page(sita, made.id).expect(200)).body;
    expect(JSON.stringify(detail)).not.toMatch(SECRET);
    expect(detail.changes).toBeUndefined();
    await send(made.id, 'CALENDAR_EVENT_UPDATED');
    expect(JSON.stringify(await inbox(sita))).not.toMatch(SECRET);
    expect((await f.db.query("SELECT count(*)::int AS n FROM calendar_event_reminders WHERE event_id=$1 AND status='PENDING'", [made.id])).rows[0].n).toBe(0);

    // An app that knows one date saves the title with the first day as the date: accepted. Another date is not.
    const edit = (body: object) => http().patch(`/calendar/events/${made.id}`).set(auth(host)).send(body);
    const seen = (await page(host, made.id)).body;
    const edited = await edit({ title: 'Made-up feast again', version: seen.version, startsAt: seen.startsAt }).expect(200);
    expect(edited.body.schedule.dayCount).toBe(2);
    expect((await edit({ version: edited.body.version, startsAt: at(8, '11:00').toISOString() })).body.errorCode).toBe('EVENT_HAS_DAYS');
    expect((await edit({ version: edited.body.version, location: 'Elsewhere' })).body.errorCode).toBe('EVENT_HAS_DAYS');
  });

  it('a guest added later gets the days for everybody, and one removed loses them', async () => {
    const event = await publish();
    const change = (body: object) => http().post(`/calendar/events/${event.id}/guests`).set(auth(host)).send(body).expect(201);
    const p = await preview([late.personId]);
    await change({ audienceSelection: p.selection, audiencePreviewId: p.previewId });
    expect((await daysOf(late, event.id)).days).toHaveLength(2);
    await change({ removePersonIds: [lal.personId] });
    await page(lal, event.id).expect(404);
    const again = await preview([lal.personId]);
    await change({ audienceSelection: again.selection, audiencePreviewId: again.previewId });
    expect((await daysOf(lal, event.id)).days).toHaveLength(2);
  });

  it('keeps the chat as it was and shows its event card with the reader\'s own first day', async () => {
    const event = await publish();
    const chat = await http().post(`/chat/event-groups/${event.id}`).set(auth(host)).send({});
    expect(chat.status).toBeLessThan(300);
    const conversationId = (chat.body.conversationId ?? chat.body.id) as string;
    await answer(sita, event.id, null, { response: 'GOING' }).expect(201);
    const member = async (m: Member) => (await f.db.query(
      'SELECT 1 FROM chat_participants WHERE conversation_id=$1 AND user_id=$2 AND left_at IS NULL', [conversationId, m.userId])).rows.length;
    expect(await member(sita)).toBe(1);
    // No to one day with another open is not "not coming".
    const list = (await daysOf(sita, event.id)).days;
    await answer(sita, event.id, list[0].id, { response: 'DECLINED' }).expect(201);
    expect(await member(sita)).toBe(1);
    await answer(sita, event.id, null, { response: 'DECLINED' }).expect(201);
    expect(await member(sita)).toBe(0);

    await answer(sita, event.id, null, { response: 'GOING' }).expect(201);
    await http().post(`/chat/conversations/${conversationId}/messages`).set(auth(host))
      .send({ eventId: event.id, clientMessageId: randomUUID() }).expect(201);
    const messages = await http().get(`/chat/conversations/${conversationId}/messages`).set(auth(sita)).expect(200);
    expect(messages.text).toContain(at(3, '10:00').toISOString().slice(0, 16));
    expect(messages.text).not.toMatch(SECRET);
    const card = messages.body.items?.find((m: any) => m.eventCard)?.eventCard ?? messages.body.find?.((m: any) => m.eventCard)?.eventCard;
    expect(card.schedule).toMatchObject({ dayCount: 2, first: { date: day(3) }, last: { date: day(3) }, dates: [{ date: day(3) }] });
    const hosts = await http().get(`/chat/conversations/${conversationId}/messages`).set(auth(host)).expect(200);
    expect(hosts.text).toContain(day(SECRET_DAY));
  });

  it('keeps a family\'s own way as names and offsets, deleted by its saver or an admin', async () => {
    const list = (await http().get('/calendar/event-templates').set(auth(sita)).expect(200)).body;
    expect(list.builtIn.map((t: any) => t.key)).toEqual(['WEDDING_1_DAY', 'WEDDING_2_DAYS', 'WEDDING_4_DAYS', 'BRATABANDHA', 'EMPTY']);
    const body = { name: 'Our made-up way', days: [{ nameEnglish: 'Gathering', offsetDays: 0 }, { nameNepali: 'भोज', offsetDays: 2 }] };
    expect((await http().post('/calendar/event-templates').set(auth(sita)).send({ ...body, days: [{ ...body.days[0], place: 'x' }] })).status).toBe(400);
    const mine = (await http().post('/calendar/event-templates').set(auth(sita)).send(body).expect(201)).body;
    expect(mine).toMatchObject({ canDelete: true, days: [{ nameEnglish: 'Gathering', nameNepali: null, offsetDays: 0 }, { offsetDays: 2 }] });
    const seenBy = async (m: Member | string) => (await http().get('/calendar/event-templates').set(auth(m)).expect(200)).body.family;
    expect(await seenBy(lal)).toMatchObject([{ id: mine.id, canDelete: false }]);
    await http().delete(`/calendar/event-templates/${mine.id}`).set(auth(lal)).expect(403);
    await http().delete(`/calendar/event-templates/${mine.id}`).set(auth(admin)).expect(200);
    await http().delete(`/calendar/event-templates/${mine.id}`).set(auth(sita)).expect(404);

    // Somebody who may not make family events (no link to the tree) neither saves nor reads the family's lists.
    const unlinked = await f.account();
    as.set(unlinked, { Authorization: `Bearer ${await f.token(unlinked)}` });
    await http().post('/calendar/event-templates').set(auth(sita)).send(body).expect(201);
    expect(await seenBy(unlinked)).toEqual([]);
    expect([403, 422]).toContain((await http().post('/calendar/event-templates').set(auth(unlinked)).send(body)).status);
  });

  it('is in a copy of my information, in an event report, and leaves with the account', async () => {
    const event = await publish();
    const all = await daysOf(host, event.id);
    await answer(lal, event.id, all.days[2].id, { response: 'GOING' }).expect(201);
    const mine = (await http().get('/profile/export').set(auth(lal)).expect(200)).body;
    expect(mine.eventDayAnswers.filter((d: any) => d.eventId === event.id).map((d: any) => [d.nameEnglish, d.response]))
      .toContainEqual(['Zzsecretrite', 'GOING']);

    await http().post(`/calendar/events/${event.id}/report`).set(auth(sita)).send({ reason: 'Made-up reason' }).expect(201);
    const reports = (await http().get('/calendar/content-reports').set(auth(admin)).expect(200)).body.items;
    const reported = reports.find((r: any) => r.eventId === event.id);
    expect(reported.eventDays.map((d: any) => d.nameEnglish)).toEqual(['Gathering', null]);
  });

  const monthOf = (date: string) => date.slice(0, 7);
  const period = async (m: Member | string, view: 'MONTH' | 'DAY', date: string) =>
    (await http().get(`/calendar/period?source=AD&view=${view}&date=${date}`).set(auth(m)).expect(200)).body;
  const several = (on: boolean) => {
    const config = f.app.get<AppConfig>(APP_CONFIG);
    config.severalFamilies.enabled = on; config.severalFamilies.backfillsReady = on;
  };
  const severalItems = async (m: Member, from: string, to: string) => {
    const body = (await http().get(`/me/events?fromMonth=${monthOf(from)}&toMonth=${monthOf(to)}&limit=50`).set(auth(m)).expect(200)).body;
    expect([body.unavailable, body.events.status]).toEqual([[], 'available']);
    return body.events.items as any[];
  };

  it('marks exactly the reader\'s own dates, not the days between, in every list', async () => {
    const event = await publish([
      { nameEnglish: 'First', date: day(3), time: '10:00' },
      { nameEnglish: 'Zzsecretrite', date: day(6), place: 'Zzhiddenhall', guestPersonIds: [lal.personId] },
      { nameEnglish: 'Last', date: day(45) },
      { nameEnglish: 'Last too', date: day(45), time: '19:00' },
    ]);
    const dates = (schedule: any) => schedule.dates.map((d: any) => d.date);
    const mine = (await page(sita, event.id).expect(200)).body;
    expect(dates(mine.schedule)).toEqual([day(3), day(45)]);
    expect(dates((await page(lal, event.id)).body.schedule)).toEqual([day(3), day(6), day(45)]);
    const listed = (await http().get('/calendar/events').set(auth(sita)).expect(200)).body.find((e: any) => e.id === event.id);
    expect(dates(listed.schedule)).toEqual([day(3), day(45)]);

    // A month that the event did not start in still lists it, once, with its schedule.
    const later = await period(sita, 'MONTH', day(45));
    const item = later.items.filter((e: any) => e.id === event.id);
    expect(item).toHaveLength(1);
    expect(dates(item[0].schedule)).toEqual([day(3), day(45)]);
    // The middle day is nothing to sita.
    expect((await period(sita, 'DAY', day(6))).items.map((e: any) => e.id)).not.toContain(event.id);
    expect((await period(lal, 'DAY', day(6))).items.map((e: any) => e.id)).toContain(event.id);
    expect((await period(sita, 'DAY', day(45))).items.filter((e: any) => e.id === event.id)).toHaveLength(1);

    // The feed reads family places; this single-family fixture has none until given.
    await f.db.query(`INSERT INTO family_memberships (account_id, family_id, person_id) SELECT $1, family_id, id FROM persons WHERE id = $2
      ON CONFLICT DO NOTHING`, [sita.userId, sita.personId]);
    several(true);
    const rowsOf = (await severalItems(sita, day(3), day(45))).filter((e) => e.id === event.id);
    expect(rowsOf).toHaveLength(1);
    expect(dates(rowsOf[0].schedule)).toEqual([day(3), day(45)]);
    expect(new Date(rowsOf[0].date).toISOString()).toBe(at(3, '10:00').toISOString());
    expect(rowsOf[0]).toMatchObject({ lastDate: day(45), schedule: { dayCount: 3, next: { nameEnglish: 'First' } } });
    // From a later month alone: found by a day there, dated by it.
    if (monthOf(day(45)) !== monthOf(day(3))) {
      const only = (await severalItems(sita, day(45), day(45))).find((e) => e.id === event.id);
      expect(only).toMatchObject({ date: day(45), schedule: { first: { date: day(3) } } });
    }
    const home = (await http().get('/me/home?limit=50').set(auth(sita)).expect(200)).body;
    const onHome = home.comingDates.items.find((e: any) => e.id === event.id);
    expect(dates(onHome.schedule)).toEqual([day(3), day(45)]);
    several(false);
    for (const seen of [mine, listed, later, rowsOf, onHome]) expect(JSON.stringify(seen)).not.toMatch(SECRET);
    expect(JSON.stringify([listed.schedule, onHome.schedule])).not.toContain(day(6));

    // Once every day of theirs has passed there is no next one.
    await f.db.query('UPDATE event_days SET day=$2,date_ad=$2 WHERE event_id=$1', [event.id, day(-2)]);
    expect((await page(sita, event.id)).body.schedule).toMatchObject({ next: null, dates: [{ date: day(-2) }] });
  });

  it('keeps the guest list\'s old roster, title-only edits, and a reminder for those with a day still unanswered', async () => {
    const event = await publish();
    const all = await daysOf(host, event.id);
    await answer(sita, event.id, all.days[0].id, { response: 'GOING' }).expect(201);
    await answer(lal, event.id, null, { response: 'DECLINED' }).expect(201);
    const roster = (await http().get(`/calendar/events/${event.id}/roster`).set(auth(host)).expect(200)).body;
    const responses = JSON.stringify(roster);
    for (const personId of [sita.personId, lal.personId, nani]) expect(responses).toContain(personId);
    const rows: any[] = roster.people;
    expect(rows.find((r) => r.personId === sita.personId)?.response).toBe('GOING');
    expect(rows.find((r) => r.personId === lal.personId)?.response).toBe('DECLINED');

    const version = (await page(host, event.id)).body.version;
    const edited = await http().patch(`/calendar/events/${event.id}`).set(auth(host))
      .send({ title: 'Made-up wedding, new words', description: 'Come early', version }).expect(200);
    expect(edited.body.schedule.dayCount).toBe(3);
    expect(edited.body.title).toBe('Made-up wedding, new words');

    // sita is coming to day 1 and has said nothing about day 2; lal has answered all.
    Reflect.set(delivery, 'clock', () => at(0, '12:00'));
    const remind = () => http().post(`/calendar/events/${event.id}/remind`).set(auth(host)).send({});
    const sent = await remind().expect(201);
    expect(sent.body).toEqual({ sent: 1 });
    expect((await remind()).body.errorCode).toBe('REMINDER_ALREADY_SENT');
    const [notice] = await noticeRows(event.id, 'CALENDAR_EVENT_RSVP_REMINDER');
    await dispatcher.processRecord(notice);
    const got = await f.db.query('SELECT recipient_user_id FROM notification_inbox WHERE outbox_id=$1', [notice.id]);
    expect(got.rows.map((r: any) => r.recipient_user_id)).toEqual([sita.userId]);
    Reflect.deleteProperty(delivery, 'clock');
  });

  it('says nothing of a schedule while the switch is off', async () => {
    const event = await publish();
    off();
    await f.db.query(`INSERT INTO family_memberships (account_id, family_id, person_id) SELECT $1, family_id, id FROM persons WHERE id = $2
      ON CONFLICT DO NOTHING`, [sita.userId, sita.personId]);
    const me = async (path: string) => {
      several(true);
      try { return (await http().get(path).set(auth(sita)).expect(200)).text; } finally { several(false); }
    };
    const texts = [
      (await page(sita, event.id).expect(200)).text,
      (await http().get('/calendar/events').set(auth(sita)).expect(200)).text,
      (await http().get(`/calendar/period?source=AD&view=MONTH&date=${day(3)}`).set(auth(sita)).expect(200)).text,
      await me(`/me/events?fromMonth=${monthOf(day(3))}&limit=50`),
      await me('/me/home?limit=50'),
    ];
    for (const text of texts) expect(text).not.toMatch(/"schedule"|"severalDays"|"lastDate"/);
  });

  it('asks the database the same number of questions for one day and for twenty', async () => {
    const many = Array.from({ length: 20 }, (_, i) => ({ nameEnglish: `Program ${i + 1}`, date: day(3 + (i % 4)), time: '10:00' }));
    const small = await publish(many.slice(0, 1));
    const big = await publish(many);
    const pool = Reflect.get(f.db, 'pool') as { query: Function; connect: Function };
    const count = async (work: () => Promise<unknown>) => {
      let n = 0;
      const query = pool.query, connect = pool.connect;
      const wrapped = new WeakSet<object>();
      pool.query = function (this: unknown, ...args: unknown[]) { n++; return query.apply(this, args); };
      pool.connect = async function (this: unknown, ...args: unknown[]) {
        const client = await connect.apply(this, args);
        if (client && !wrapped.has(client)) {
          wrapped.add(client);
          const inner = client.query;
          client.query = function (this: unknown, ...a: unknown[]) { n++; return inner.apply(this, a); };
        }
        return client;
      };
      try { await work(); } finally { pool.query = query; pool.connect = connect; }
      return n;
    };
    for (const path of ['', '/days', '/days/roster']) {
      await page(host, small.id).expect(200);
      const one = await count(() => http().get(`/calendar/events/${small.id}${path}`).set(auth(host)).expect(200));
      const twenty = await count(() => http().get(`/calendar/events/${big.id}${path}`).set(auth(host)).expect(200));
      expect([path, twenty]).toEqual([path, one]);
    }
    const answerOne = await count(() => answer(sita, small.id, null, { response: 'GOING' }).expect(201));
    const answerTwenty = await count(() => answer(sita, big.id, null, { response: 'GOING' }).expect(201));
    expect(answerTwenty).toBe(answerOne);
  });

  it('is not undone by the down migration while events with days exist', async () => {
    const down = readFileSync(join(__dirname, '../../../database/migrations/185_event_days.down.sql'), 'utf8');
    await expect(f.db.query(down)).rejects.toThrow('Events with a list of days exist');
  });
});
