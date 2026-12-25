import * as fs from 'fs';
import * as os from 'os';
import * as path from 'path';
import { randomUUID } from 'crypto';
import * as request from 'supertest';
import { CalendarDeliveryService } from '../src/modules/calendar/calendar-delivery.service';
import { NotificationDispatcherService } from '../src/modules/notifications/notification-dispatcher.service';
import { pushText } from '../src/modules/notifications/push-text';
import { familyFixture, FamilyFixture, Member } from './helpers/family-fixture';

const PNG =
  'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAACXBIWXMAAAPoAAAD6AG1e1JrAAAAEUlEQVQImWMQCdYVCdZlgFAAD9oCUV/9UZEAAAAASUVORK5CYII=';

/** EASY-EVENTS F and G: the organizer's reminder, and the one notice a day for new photos. Made-up family only. */
describe('Event reply reminder and new-photo notice', () => {
  let f: FamilyFixture;
  let host: Member, waiting: Member, going: Member, muted: Member, blocker: Member, outsider: Member;
  let storage: string;
  const oldStorage = process.env.STORAGE_PATH;
  const as = new Map<string, { Authorization: string }>();
  const http = () => request(f.app.getHttpServer());
  /** The clock the reminder reads: 12:00 in Nepal tomorrow unless a test sets another. */
  const nepal = (days: number, hour: number) => {
    const d = new Date(Date.now() + days * 86400000 + 345 * 60000);
    return new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), d.getUTCDate(), hour) - 345 * 60000);
  };
  const clockAt = (at: Date) => Object.assign(f.moduleRef.get(CalendarDeliveryService), { clock: () => at });

  beforeAll(async () => {
    storage = fs.mkdtempSync(path.join(os.tmpdir(), 'kft-nudges-'));
    process.env.STORAGE_PATH = storage;
    f = await familyFixture('calendar_nudges');
    [host, waiting, going, muted, blocker, outsider] = await Promise.all(
      ['Hari Host', 'Wen Waiting', 'Gopal Going', 'Maya Muted', 'Bina Blocker', 'Om Outsider'].map((name) => f.member(name)));
    for (const child of [waiting, going, muted, blocker]) await f.parent(host.personId, child.personId);
    for (const m of [host, waiting, going, muted, blocker, outsider]) as.set(m.userId, { Authorization: `Bearer ${await f.token(m.userId)}` });
    await f.db.query('INSERT INTO notification_preferences(user_id,family_events_enabled) VALUES($1,FALSE)', [muted.userId]);
    await f.db.query('INSERT INTO chat_blocks(blocker_id,blocked_id) VALUES($1,$2)', [blocker.userId, host.userId]);
  }, 60000);
  afterAll(async () => {
    await f?.close();
    process.env.STORAGE_PATH = oldStorage;
    fs.rmSync(storage, { recursive: true, force: true });
  });

  const publish = async () => {
    const event = (await http().post('/calendar/events').set(as.get(host.userId)!).send({
      title: 'Made-up gathering', eventType: 'GENERAL_EVENT', audienceScope: 'INVITED_ONLY',
      startsAt: new Date(Date.now() + 8 * 86400000).toISOString(), reminderOffsets: [],
      invitedUserIds: [waiting.userId, going.userId, muted.userId],
    }).expect(201)).body as { id: string };
    await f.db.query('INSERT INTO event_invitations(event_id,invited_user_id,invited_person_id) VALUES($1,$2,$3)',
      [event.id, blocker.userId, blocker.personId]);
    await http().post(`/calendar/events/${event.id}/rsvp`).set(as.get(going.userId)!).send({ response: 'GOING' }).expect(201);
    return event.id;
  };
  const remind = (by: Member, eventId: string) => http().post(`/calendar/events/${eventId}/remind`).set(as.get(by.userId)!);
  const recipients = async (eventId: string, action: string) => (await f.db.query(
    `SELECT nr.user_id FROM calendar_notification_recipients nr JOIN audit_outbox o ON o.id=nr.outbox_id
     WHERE nr.event_id=$1 AND o.action=$2 ORDER BY nr.user_id`, [eventId, action])).rows.map((r: { user_id: string }) => r.user_id);

  it('reminds only those who have not replied, once a Nepal day, and never at night', async () => {
    const eventId = await publish();
    for (const hour of [21, 23, 0, 6]) {
      clockAt(nepal(1, hour));
      const night = await remind(host, eventId).expect(409);
      expect(night.body.errorCode).toBe('REMINDER_QUIET_HOURS');
    }
    clockAt(nepal(1, 7));
    expect((await remind(host, eventId).expect(201)).body).toEqual({ sent: 1 });
    expect(await recipients(eventId, 'CALENDAR_EVENT_RSVP_REMINDER')).toEqual([waiting.userId]);
    clockAt(nepal(1, 20));
    expect((await remind(host, eventId).expect(409)).body.errorCode).toBe('REMINDER_ALREADY_SENT');
    clockAt(nepal(2, 9));
    expect((await remind(host, eventId).expect(201)).body).toEqual({ sent: 1 });
  });

  it('is the organizer\'s alone, and tells a stranger nothing about the event', async () => {
    const eventId = await publish();
    clockAt(nepal(1, 12));
    await remind(waiting, eventId).expect(403);
    await remind(outsider, eventId).expect(404);
    await remind(outsider, randomUUID()).expect(404);
    expect(await recipients(eventId, 'CALENDAR_EVENT_RSVP_REMINDER')).toEqual([]);
  });

  it('says nothing personal on the lock screen', () => {
    for (const action of ['CALENDAR_EVENT_RSVP_REMINDER', 'CALENDAR_EVENT_PHOTOS_ADDED']) {
      expect(pushText(action).body).not.toMatch(/Hari|Made-up|gathering/);
      expect(pushText(action).body).not.toBe(pushText('SOMETHING_ELSE').body);
    }
  });

  it('sends one notice per person per day for new photos, never to the one who added them', async () => {
    const eventId = await publish();
    clockAt(nepal(1, 12));
    const upload = (by: Member) => http().post(`/calendar/events/${eventId}/photos`).set(as.get(by.userId)!)
      .send({ clientUploadId: randomUUID(), mimeType: 'image/png', dataBase64: PNG }).expect(201);
    await upload(going);
    const first = [host.userId, waiting.userId, muted.userId].sort();
    expect(await recipients(eventId, 'CALENDAR_EVENT_PHOTOS_ADDED')).toEqual([...first, blocker.userId].sort());
    await upload(going);
    await upload(waiting);
    // The second uploader's first upload tells only the one not yet told today: the first uploader.
    expect(await recipients(eventId, 'CALENDAR_EVENT_PHOTOS_ADDED'))
      .toEqual([host.userId, waiting.userId, muted.userId, blocker.userId, going.userId].sort());
    // The next day, someone who blocked the uploader is not told of that person's photos.
    await f.db.query('INSERT INTO chat_blocks(blocker_id,blocked_id) VALUES($1,$2)', [blocker.userId, waiting.userId]);
    clockAt(nepal(2, 12));
    await upload(waiting);
    expect((await recipients(eventId, 'CALENDAR_EVENT_PHOTOS_ADDED')).filter((id) => id === blocker.userId)).toHaveLength(1);
    expect((await recipients(eventId, 'CALENDAR_EVENT_PHOTOS_ADDED')).filter((id) => id === going.userId)).toHaveLength(2);
    // Delivery respects the alert switch: nothing in the inbox of the one who turned event alerts off.
    const dispatcher = f.moduleRef.get(NotificationDispatcherService);
    for (const record of (await f.db.query(
      "SELECT * FROM audit_outbox WHERE action='CALENDAR_EVENT_PHOTOS_ADDED' AND entity_id=$1", [eventId])).rows) {
      await dispatcher.processRecord(record);
    }
    const told = async (userId: string) => (await f.db.query(
      "SELECT message FROM notification_inbox WHERE recipient_user_id=$1 AND action='CALENDAR_EVENT_PHOTOS_ADDED'", [userId])).rows.length;
    expect(await told(waiting.userId)).toBeGreaterThan(0);
    expect(await told(muted.userId)).toBe(0);
  });
});
