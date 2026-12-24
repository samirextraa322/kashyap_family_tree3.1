import * as request from 'supertest';
import { familyFixture, FamilyFixture, Member } from './helpers/family-fixture';

/** EASY-EVENTS E: guests can be added and removed after an event is published. Made-up family only. */
describe('Changing the guests of a published event', () => {
  let f: FamilyFixture;
  let host: Member, stays: Member, leaves: Member, joins: Member, stranger: Member;
  let waiting: string, hidden: string;
  const as = new Map<string, { Authorization: string }>();
  const http = () => request(f.app.getHttpServer());

  beforeAll(async () => {
    f = await familyFixture('calendar_guests');
    [host, stays, leaves, joins, stranger] = await Promise.all(
      ['Hari Host', 'Sita Stays', 'Lal Leaves', 'Jun Joins', 'Sam Stranger'].map((name) => f.member(name)));
    waiting = await f.person('Wen Waiting');
    hidden = await f.person('Hem Hidden', { visibility: 'PRIVATE' });
    for (const child of [stays, leaves, joins]) await f.parent(host.personId, child.personId);
    await f.parent(host.personId, waiting);
    for (const m of [host, stays, leaves, joins, stranger]) as.set(m.userId, { Authorization: `Bearer ${await f.token(m.userId)}` });
  }, 60000);
  afterAll(async () => { await f?.close(); });

  const preview = async (by: Member, personIds: string[]) =>
    http().post('/calendar/events/preview').set(as.get(by.userId)!)
      .send({ audienceScope: 'INVITED_ONLY', audienceSelection: { type: 'PEOPLE', personIds } });

  const publish = async (personIds: string[]) => {
    const p = (await preview(host, personIds)).body;
    return (await http().post('/calendar/events').set(as.get(host.userId)!).send({
      title: 'Made-up gathering', eventType: 'GENERAL_EVENT', audienceScope: 'INVITED_ONLY',
      startsAt: new Date(Date.now() + 5 * 86400000).toISOString(), reminderOffsets: [60],
      audienceSelection: p.selection, audiencePreviewId: p.previewId,
    }).expect(201)).body as { id: string; version: number };
  };

  const change = (by: Member, eventId: string, body: object) =>
    http().post(`/calendar/events/${eventId}/guests`).set(as.get(by.userId)!).send(body);
  const add = async (eventId: string, personIds: string[], removePersonIds?: string[]) => {
    const p = (await preview(host, personIds)).body;
    return change(host, eventId, { audienceSelection: p.selection, audiencePreviewId: p.previewId, removePersonIds });
  };
  const told = async (eventId: string, userId: string) => (await f.db.query(
    `SELECT o.action FROM calendar_notification_recipients nr JOIN audit_outbox o ON o.id=nr.outbox_id
     WHERE nr.event_id=$1 AND nr.user_id=$2 ORDER BY o.created_at`, [eventId, userId])).rows.map((r: { action: string }) => r.action);
  const pending = async (eventId: string, userId: string) => Number((await f.db.query(
    `SELECT (SELECT count(*) FROM calendar_event_reminders WHERE event_id=$1 AND recipient_user_id=$2 AND status='PENDING')
          + (SELECT count(*) FROM calendar_event_day_reminders WHERE event_id=$1 AND recipient_user_id=$2 AND status='PENDING') AS n`,
    [eventId, userId])).rows[0].n);

  it('keeps the replies of those who stay, tells only those added, and takes access from those removed', async () => {
    const event = await publish([stays.personId, leaves.personId]);
    await http().post(`/calendar/events/${event.id}/rsvp`).set(as.get(stays.userId)!).send({ response: 'GOING' }).expect(201);
    const before = await told(event.id, stays.userId);

    const result = await add(event.id, [joins.personId, stays.personId, waiting], [leaves.personId]);
    expect(result.status).toBe(201);
    expect(result.body).toEqual({ added: 2, removed: 1 });

    const mine = async (m: Member) => http().get(`/calendar/events/${event.id}`).set(as.get(m.userId)!);
    expect((await mine(stays)).body).toMatchObject({ myRsvp: 'GOING', version: event.version });
    expect((await mine(joins)).body).toMatchObject({ myRsvp: 'INVITED' });
    expect([403, 404]).toContain((await mine(leaves)).status);

    expect(await told(event.id, joins.userId)).toEqual(['CALENDAR_EVENT_CREATED']);
    expect(await told(event.id, stays.userId)).toEqual(before);
    expect(await told(event.id, leaves.userId)).toEqual(['CALENDAR_EVENT_CREATED']);
    expect(await pending(event.id, leaves.userId)).toBe(0);
    expect(await pending(event.id, joins.userId)).toBeGreaterThan(0);

    const roster = (await http().get(`/calendar/events/${event.id}/roster`).set(as.get(host.userId)!).expect(200)).body;
    expect(roster.people.map((p: { personId: string }) => p.personId).sort())
      .toEqual([stays.personId, joins.personId, waiting].sort());

    // The stored list a later family change is checked against is the new one.
    const basis = (await f.db.query(
      'SELECT p.selection FROM calendar_events e JOIN calendar_audience_previews p ON p.id=e.audience_preview_id WHERE e.id=$1',
      [event.id])).rows[0].selection;
    expect([...basis.personIds].sort()).toEqual([stays.personId, joins.personId, waiting].sort());
  });

  it('removing alone tells nobody, and the organizer cannot be removed', async () => {
    const event = await publish([stays.personId, leaves.personId]);
    const count = async () => Number((await f.db.query('SELECT count(*) AS n FROM calendar_notification_recipients WHERE event_id=$1', [event.id])).rows[0].n);
    const before = await count();
    const result = await change(host, event.id, { removePersonIds: [leaves.personId, host.personId] }).expect(201);
    expect(result.body).toEqual({ added: 0, removed: 1 });
    expect(await count()).toBe(before);
    await http().get(`/calendar/events/${event.id}`).set(as.get(host.userId)!).expect(200);
  });

  it('refuses everyone but the organizer, and people the organizer may not invite', async () => {
    const event = await publish([stays.personId]);
    for (const other of [stays, stranger]) {
      const refused = await change(other, event.id, { removePersonIds: [stays.personId] });
      expect([403, 404]).toContain(refused.status);
    }
    // A hidden person cannot even be previewed, and a made-up preview is refused.
    expect((await preview(host, [hidden])).status).toBe(403);
    await change(host, event.id, {
      audienceSelection: { type: 'PEOPLE', personIds: [hidden] }, audiencePreviewId: '00000000-0000-4000-8000-000000000000',
    }).expect(409);
    await change(host, event.id, { audienceSelection: { type: 'BRANCH', branchId: f.branchId } }).expect(400);
    await change(host, event.id, {}).expect(400);
    const roster = (await http().get(`/calendar/events/${event.id}/roster`).set(as.get(host.userId)!).expect(200)).body;
    expect(roster.people.map((p: { personId: string }) => p.personId)).toEqual([stays.personId]);
  });
});
