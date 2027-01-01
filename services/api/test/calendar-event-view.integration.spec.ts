import { expectCalendarListParity } from './helpers/calendar-list-parity';
import { Test, TestingModule } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import * as request from 'supertest';
import { randomUUID } from 'crypto';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { UserRepository } from '../src/database/repositories/user.repository';
import { SessionRepository } from '../src/database/repositories/session.repository';
import { NotificationInboxService } from '../src/modules/notifications/notification-inbox.service';
import { CalendarService } from '../src/modules/calendar/calendar.service';
import { eventNoticeDetail, eventNoticeDetails } from '../src/modules/calendar';
import {
  CalendarEventDetailDto,
  CalendarEventRosterDto,
  EventAudienceScope,
  Role,
} from '@kashyap/contracts';
import { getJwtSecret, JWT_ALGORITHM, JWT_AUDIENCE, JWT_ISSUER } from '../src/modules/auth/auth.constants';
import { createDisposableDatabase, DisposableDatabase, assertDatabaseIsolation } from './helpers/disposable-db';

interface FixtureAccount {
  id: string;
  token: string;
  personId: string | null;
}

describe('Event page: names, changes, reasons and refused replies', () => {
  let iso: DisposableDatabase;
  let app: INestApplication;
  let db: DatabaseService;
  let calendar: CalendarService;
  let module: TestingModule;
  let branch: string;
  let host: FixtureAccount;
  let hari: FixtureAccount;
  let sita: FixtureAccount;

  const auth = (user: FixtureAccount) => ({ Authorization: `Bearer ${user.token}` });

  async function createAccount(
    phone: string,
    fullName: string | null,
    options: { withPerson?: boolean; role?: Role; branchId?: string; email?: string } = {},
  ): Promise<FixtureAccount> {
    const u = await module.get(UserRepository).findOrCreateByPhone(phone);
    if (options.email) {
      await db.query(
        'INSERT INTO account_email_identities(user_id, email, verified_at) VALUES($1, $2, NOW()) ON CONFLICT DO NOTHING',
        [u.id, options.email],
      );
    }
    let personId: string | null = null;
    if (options.withPerson !== false) {
      personId = (
        await db.query(
          "INSERT INTO persons(gender,living_status,generation,branch_id,birth_year_bs,is_claimed,claimed_user_id) VALUES('MALE','LIVING',3,$1,2040,true,$2) RETURNING id",
          [options.branchId ?? branch, u.id],
        )
      ).rows[0].id;
      if (fullName !== null) {
        await db.query(
          "INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'en','Fictional','Member',$2,true)",
          [personId, fullName],
        );
      }
      await db.query('UPDATE user_accounts SET person_id=$2 WHERE id=$1', [u.id, personId]);
      await module.get(UserRepository).assignRole(u.id, options.role ?? Role.VERIFIED_MEMBER, options.branchId ?? branch);
    }
    await db.query(
      'INSERT INTO notification_preferences(user_id,push_enabled,sms_enabled,email_enabled) VALUES($1,false,false,false) ON CONFLICT(user_id) DO NOTHING',
      [u.id],
    );
    const session = await module.get(SessionRepository).createSession({
      userId: u.id,
      refreshTokenHash: randomUUID(),
      devicePlatform: 'WEB',
      ipAddress: '127.0.0.1',
      userAgent: 'calendar-roster-fixture',
      expiresAt: new Date(Date.now() + 3600000),
    });
    const token = module.get(JwtService).sign(
      { sub: u.id, sid: session.id, phoneNumber: phone, tokenType: 'access' },
      { secret: getJwtSecret(), issuer: JWT_ISSUER, audience: JWT_AUDIENCE, algorithm: JWT_ALGORITHM },
    );
    return { id: u.id, token, personId };
  }

  const nepaliName = (user: FixtureAccount, name: string) => db.query(
    "INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'ne','काल्पनिक','सदस्य',$2,true)",
    [user.personId, name]);
  const inDays = (days: number, hourUtc = 4) => {
    const day = new Date(Date.now() + days * 86400000);
    day.setUTCHours(hourUtc, 15, 0, 0);
    return day.toISOString();
  };
  const create = (invited: string[], extra: Record<string, unknown> = {}) => calendar.createEvent(host.id, {
    title: 'Fictional puja', eventType: 'GENERAL_EVENT', audienceScope: EventAudienceScope.INVITED_ONLY,
    startsAt: inDays(5), location: 'Fictional hall', invitedUserIds: invited, ...extra,
  });
  const page = (user: FixtureAccount, id: string) =>
    request(app.getHttpServer()).get(`/calendar/events/${id}`).set(auth(user)).expect(200).then(r => r.body);
  const patch = (id: string, body: Record<string, unknown>) =>
    request(app.getHttpServer()).patch(`/calendar/events/${id}`).set(auth(host)).send(body).expect(200);
  const reply = (user: FixtureAccount, id: string, body: Record<string, unknown>) =>
    request(app.getHttpServer()).post(`/calendar/events/${id}/rsvp`).set(auth(user)).send(body);
  const notice = async (user: FixtureAccount, id: string, action: string) => {
    const outbox = (await db.query('SELECT * FROM audit_outbox WHERE entity_id=$1 AND action=$2 ORDER BY created_at DESC LIMIT 1', [id, action])).rows[0];
    await module.get(NotificationInboxService).record(outbox, user.id, {});
    const list: any = await module.get(NotificationInboxService).list(user.id);
    return list.items.find((item: any) => item.action === action && item.calendarEventId === id);
  };

  beforeAll(async () => {
    iso = await createDisposableDatabase('calendar_event_view');
    await assertDatabaseIsolation(iso.client, iso.dbName);
    module = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = module.createNestApplication();
    await app.init();
    db = module.get(DatabaseService);
    calendar = module.get(CalendarService);
    await assertDatabaseIsolation(db, iso.dbName);
    branch = (await db.query("INSERT INTO branches(code,name_nepali,name_english) VALUES('CAL_VIEW','दृश्य','Fictional View Branch') RETURNING id")).rows[0].id;
    host = await createAccount('+9779847556001', 'Fictional Host', { email: 'host.view@example.test' });
    hari = await createAccount('+9779847556002', 'Fictional Hari', { email: 'hari.view@example.test' });
    sita = await createAccount('+9779847556003', 'Fictional Sita', { email: 'sita.view@example.test' });
    for (const child of [hari, sita]) {
      await db.query("INSERT INTO parent_links(parent_id,child_id,confidence) VALUES($1,$2,'VERIFIED')", [host.personId, child.personId]);
    }
    await nepaliName(host, 'काल्पनिक आयोजक');
    await nepaliName(hari, 'काल्पनिक हरि');
  }, 60000);

  afterAll(async () => {
    if (app) await app.close();
    if (iso) await iso.drop();
  });

  it('E6/E8: both names in the invited list, the roster and "invited by"', async () => {
    const preview = (await request(app.getHttpServer()).post('/calendar/events/preview').set(auth(host))
      .send({ audienceScope: 'INVITED_ONLY', audienceSelection: { type: 'PEOPLE', personIds: [hari.personId] } }).expect(201)).body;
    expect(preview.recipients[0]).toMatchObject({ nameNepali: 'काल्पनिक हरि', nameEnglish: 'Fictional Hari' });
    const event = await create([hari.id]);
    const roster = (await request(app.getHttpServer()).get(`/calendar/events/${event.id}/roster`).set(auth(host)).expect(200)).body as CalendarEventRosterDto;
    expect(roster.people[0]).toMatchObject({ displayNameNepali: 'काल्पनिक हरि', displayNameEnglish: 'Fictional Hari' });
    const invitedBy = { nameNepali: 'काल्पनिक आयोजक', nameEnglish: 'Fictional Host' };
    expect((await page(hari, event.id)).invitedBy).toEqual(invitedBy);
    const listed = (await request(app.getHttpServer()).get('/calendar/events').set(auth(hari)).expect(200)).body;
    expect(listed.find((e: any) => e.id === event.id).invitedBy).toEqual(invitedBy);
    expect((await page(host, event.id)).invitedBy).toBeUndefined();
  });

  it('E3: time and place changes are said on the page and in the notice, only to who was invited then', async () => {
    const event = await create([hari.id], { startsAt: inDays(5, 4) });
    expect((await notice(hari, event.id, 'CALENDAR_EVENT_CREATED')).messageEn).toBe('Fictional Host added this event.');
    const moved = inDays(5, 16);
    await patch(event.id, { version: 1, startsAt: moved, location: 'Fictional garden' });
    const seen = await page(hari, event.id);
    expect(seen.changes).toEqual({ startsAt: { old: event.startsAt, new: moved }, location: { old: 'Fictional hall', new: 'Fictional garden' } });
    const told = await notice(hari, event.id, 'CALENDAR_EVENT_UPDATED');
    // SPEED-60: exercise PostgreSQL's JSON revision projection, not a mock.
    for (const viewer of [hari,sita,host]) {
      const batched=await eventNoticeDetails(db,[{id:'fictional-notice',eventId:event.id,action:'CALENDAR_EVENT_UPDATED'}],viewer.id);
      const legacy=await eventNoticeDetail(db,event.id,viewer.id,'CALENDAR_EVENT_UPDATED');
      expect(JSON.stringify(batched.get('fictional-notice') ?? null)).toBe(JSON.stringify(legacy));
    }
    expect(told.messageEn).toBe('Fictional Host changed this event. Time: 10:00 AM is now 10:00 PM. Place: Fictional hall is now Fictional garden');
    expect(told.messageNe).toMatch(/^काल्पनिक आयोजकले यो कार्यक्रम बदल्नुभयो। /);
    // A name kept to oneself is not said.
    await db.query("UPDATE persons SET profile_visibility='PRIVATE' WHERE id=$1", [host.personId]);
    const unnamed = await notice(hari, event.id, 'CALENDAR_EVENT_UPDATED');
    expect(unnamed.messageEn).toMatch(/^This event was changed\. Time:/);
    expect(JSON.stringify(unnamed)).not.toContain('Fictional Host');
    await db.query("UPDATE persons SET profile_visibility='VERIFIED_COMMUNITY' WHERE id=$1", [host.personId]);
    expect(told.messageNe).toContain('पहिले बिहान १०:००, अब राति १०:००');
    // A title edit keeps the latest time change on the page.
    await patch(event.id, { version: 2, title: 'Fictional puja again' });
    // Neither time nor place: still said who and what.
    expect((await notice(hari, event.id, 'CALENDAR_EVENT_UPDATED')).messageEn).toBe('Fictional Host changed this event.');
    expect((await page(hari, event.id)).changes.startsAt.new).toBe(moved);
    // Someone invited only now never learns the earlier time or venue.
    await patch(event.id, { version: 3, invitedUserIds: [hari.id, sita.id] });
    expect((await page(sita, event.id)).changes).toBeUndefined();
  });

  it('E4/E11: one letter or no reason is enough, guests read it, and the organizer knows how many are told', async () => {
    const event = await create([hari.id, sita.id]);
    expect((await page(host, event.id)).noticeCount).toBe(2);
    expect((await page(hari, event.id)).noticeCount).toBeUndefined();
    await request(app.getHttpServer()).post(`/calendar/events/${event.id}/cancel`).set(auth(host)).send({ version: 1, reason: 'x' }).expect(201);
    expect((await page(hari, event.id)).cancellationReason).toBe('x');
    expect((await notice(hari, event.id, 'CALENDAR_EVENT_CANCELLED')).messageEn).toBe('This event was cancelled. Reason: x');
    const second = await create([hari.id]);
    await request(app.getHttpServer()).post(`/calendar/events/${second.id}/cancel`).set(auth(host)).send({ version: 1 }).expect(201);
    expect((await page(hari, second.id)).cancellationReason).toBeUndefined();
  });

  it('E2: a reply to an edited, cancelled or finished event is refused with the reason', async () => {
    const event = await create([hari.id]);
    await patch(event.id, { version: 1, startsAt: inDays(6) });
    expect((await reply(hari, event.id, { response: 'GOING', seenVersion: 1 }).expect(409)).body.errorCode).toBe('EVENT_CHANGED');
    await reply(hari, event.id, { response: 'GOING', seenVersion: 2 }).expect(201);
    // The previous app sends no version and keeps working.
    await reply(hari, event.id, { response: 'MAYBE' }).expect(201);
    await db.query("UPDATE calendar_events SET starts_at=NOW()-INTERVAL '2 days' WHERE id=$1", [event.id]);
    expect((await reply(hari, event.id, { response: 'GOING' }).expect(409)).body.errorCode).toBe('EVENT_OVER');
  });
  it('DEPTH-62: selected audiences, names, changed and cancelled events match the single-event readers byte for byte',async()=>{
    for(const user of [host,hari,sita])await expectCalendarListParity(calendar,{
      id:user.id,personId:user.personId??undefined,roles:[Role.VERIFIED_MEMBER],phoneNumber:'',
      branchIds:[branch],roleAssignments:[],sessionId:'',
    },{tz:'Europe/London'});
  });

});
