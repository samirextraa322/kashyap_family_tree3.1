import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import * as request from 'supertest';
import { randomUUID } from 'crypto';
import { EventAudienceScope, Role } from '@kashyap/contracts';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { UserRepository } from '../src/database/repositories/user.repository';
import { SessionRepository } from '../src/database/repositories/session.repository';
import { CalendarService } from '../src/modules/calendar/calendar.service';
import { CalendarDeliveryService } from '../src/modules/calendar/calendar-delivery.service';
import { NotificationDispatcherService } from '../src/modules/notifications/notification-dispatcher.service';
import { pushText } from '../src/modules/notifications/push-text';
import { getJwtSecret, JWT_ALGORITHM, JWT_AUDIENCE, JWT_ISSUER } from '../src/modules/auth/auth.constants';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

describe('Organizer RSVP inbox notice shows who replied without storing it in DB or push (real PostgreSQL)', () => {
  let iso: DisposableDatabase;
  let app: INestApplication;
  let db: DatabaseService;
  let users: UserRepository;
  let sessions: SessionRepository;
  let jwt: JwtService;
  let calendar: CalendarService;
  let delivery: CalendarDeliveryService;
  let dispatcher: NotificationDispatcherService;
  let branchId: string;
  let organizer: { id: string; token: string; personId: string };
  let sita: { id: string; token: string; personId: string };
  let otherGuest: { id: string; token: string; personId: string };
  const auth = (u: { token: string }) => `Bearer ${u.token}`;

  async function makeMember(phone: string, englishName: string, nepaliName: string) {
    const u = await users.findOrCreateByPhone(phone);
    await users.setPhoneVerified(u.id, true);
    const person = (
      await db.query<{ id: string }>(
        `INSERT INTO persons(gender, living_status, generation, branch_id, birth_year_bs, is_claimed, claimed_user_id, profile_visibility)
         VALUES('FEMALE', 'LIVING', 3, $1, 2040, TRUE, $2, 'VERIFIED_COMMUNITY') RETURNING id`,
        [branchId, u.id],
      )
    ).rows[0];
    await db.query(
      `INSERT INTO person_names(person_id, language, first_name, last_name, full_name, is_primary)
       VALUES($1, 'en', $2, 'Adhikari', $3, TRUE), ($1, 'ne', $4, 'अधिकारी', $5, FALSE)`,
      [person.id, englishName.split(' ')[0], englishName, nepaliName.split(' ')[0], nepaliName],
    );
    await db.query('UPDATE user_accounts SET person_id = $2 WHERE id = $1', [u.id, person.id]);
    await users.assignRole(u.id, Role.VERIFIED_MEMBER, branchId);
    await db.query(
      'INSERT INTO notification_preferences(user_id, push_enabled, sms_enabled, email_enabled) VALUES($1, false, false, false)',
      [u.id],
    );
    const session = await sessions.createSession({
      userId: u.id,
      refreshTokenHash: randomUUID(),
      devicePlatform: 'WEB',
      ipAddress: '127.0.0.1',
      userAgent: 'rsvp-replier-fixture',
      expiresAt: new Date(Date.now() + 3600_000),
    });
    const token = jwt.sign(
      { sub: u.id, sid: session.id, phoneNumber: phone, tokenType: 'access' },
      { secret: getJwtSecret(), issuer: JWT_ISSUER, audience: JWT_AUDIENCE, algorithm: JWT_ALGORITHM },
    );
    return { id: u.id, token, personId: person.id };
  }

  beforeAll(async () => {
    iso = await createDisposableDatabase('rsvp_replier');
    await assertDatabaseIsolation(iso.client, iso.dbName);
    const module = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = module.createNestApplication();
    await app.init();
    db = module.get(DatabaseService);
    users = module.get(UserRepository);
    sessions = module.get(SessionRepository);
    jwt = module.get(JwtService);
    calendar = module.get(CalendarService);
    delivery = module.get(CalendarDeliveryService);
    dispatcher = module.get(NotificationDispatcherService);
    await assertDatabaseIsolation(db, iso.dbName);

    branchId = (
      await db.query<{ id: string }>(
        `INSERT INTO branches(code, name_nepali, name_english)
         VALUES('RSVP_WHO', 'परीक्षण', 'Fictional RSVP Branch') RETURNING id`,
      )
    ).rows[0].id;
    organizer = await makeMember('+9779847393001', 'Hari Adhikari', 'हरि अधिकारी');
    sita = await makeMember('+9779847393002', 'Sita Adhikari', 'सीता अधिकारी');
    otherGuest = await makeMember('+9779847393003', 'Gita Adhikari', 'गीता अधिकारी');
    // An organizer can only invite people in their own family circles: these three share a parent.
    const parent = (await db.query<{ id: string }>(
      "INSERT INTO persons(gender, living_status, generation, branch_id) VALUES('FEMALE', 'DECEASED', 2, $1) RETURNING id", [branchId],
    )).rows[0].id;
    await db.query(
      "INSERT INTO parent_links(parent_id, child_id, parent_type, confidence) SELECT $1, child, 'BIOLOGICAL', 'VERIFIED' FROM UNNEST($2::uuid[]) child",
      [parent, [organizer.personId, sita.personId, otherGuest.personId]],
    );
  }, 60_000);

  afterAll(async () => {
    if (app) await app.close();
    if (iso) await iso.drop();
  });

  it('shows replier name and answer in the organizer inbox only, keeps push text generic, and falls back when hidden', async () => {
    const event = await calendar.createEvent(organizer.id, {
      title: 'Fictional family puja',
      eventType: 'KUL_PUJA',
      audienceScope: EventAudienceScope.INVITED_ONLY,
      startsAt: new Date(Date.now() + 86400_000 * 3).toISOString(),
      reminderOffsets: [],
      invitedUserIds: [sita.id, otherGuest.id],
    });

    await calendar.rsvpEvent(event.id, sita.id, { response: 'GOING' });
    await delivery.emitDueRsvpNotices(new Date(Date.now() + 3 * 60_000));

    const rsvpOutbox = (
      await db.query<{ id: string; new_value: Record<string, unknown> }>(
        `SELECT * FROM audit_outbox WHERE entity_id = $1 AND action = 'CALENDAR_EVENT_RSVP_CHANGED'`,
        [event.id],
      )
    ).rows[0];
    expect(JSON.stringify(rsvpOutbox.new_value)).not.toContain('Sita');
    expect(JSON.stringify(rsvpOutbox.new_value)).not.toContain('सीता');

    await dispatcher.processRecord(rsvpOutbox);

    // Stored notification_inbox row and phone push text never hold the replier's name.
    const stored = (
      await db.query<{ message: string }>(
        'SELECT message FROM notification_inbox WHERE outbox_id = $1 AND recipient_user_id = $2',
        [rsvpOutbox.id, organizer.id],
      )
    ).rows[0];
    expect(stored.message).not.toContain('Sita');
    expect(stored.message).not.toContain('सीता');
    expect(pushText('CALENDAR_EVENT_RSVP_CHANGED').body).toBe('कार्यक्रममा नयाँ जवाफ / New reply to an event');

    // Organizer sees Sita's name and answer in one language per field.
    const orgInbox = (
      await request(app.getHttpServer()).get('/notifications').set('Authorization', auth(organizer)).expect(200)
    ).body;
    const orgNotice = orgInbox.items.find((item: { action: string }) => item.action === 'CALENDAR_EVENT_RSVP_CHANGED');
    expect(orgNotice).toBeDefined();
    expect(orgNotice.messageEn).toBe('Sita Adhikari: Going');
    expect(orgNotice.messageNe).toBe('सीता अधिकारी: जानेछु');

    // Another guest does not see the organizer's reply notice or Sita's name.
    const guestInbox = (
      await request(app.getHttpServer()).get('/notifications').set('Authorization', auth(otherGuest)).expect(200)
    ).body;
    expect(guestInbox.items.some((item: { action: string }) => item.action === 'CALENDAR_EVENT_RSVP_CHANGED')).toBe(false);
    expect(JSON.stringify(guestInbox)).not.toContain('Sita');

    // If the replier becomes hidden (PRIVATE), the organizer sees the generic text instead of "Unknown".
    await db.query("UPDATE persons SET profile_visibility = 'PRIVATE' WHERE id = $1", [sita.personId]);
    try {
      const hiddenInbox = (
        await request(app.getHttpServer()).get('/notifications').set('Authorization', auth(organizer)).expect(200)
      ).body;
      const hiddenNotice = hiddenInbox.items.find((item: { action: string }) => item.action === 'CALENDAR_EVENT_RSVP_CHANGED');
      expect(hiddenNotice).toBeDefined();
      expect(hiddenNotice.messageEn).toBe('An event attendance response was updated');
      expect(hiddenNotice.messageNe).toBe('कार्यक्रमको उपस्थितिसम्बन्धी जवाफ अपडेट भएको छ।');
      expect(JSON.stringify(hiddenNotice)).not.toContain('Unknown');
      expect(JSON.stringify(hiddenNotice)).not.toContain('Sita');
    } finally {
      await db.query("UPDATE persons SET profile_visibility = 'VERIFIED_COMMUNITY' WHERE id = $1", [sita.personId]);
    }
  });
});
