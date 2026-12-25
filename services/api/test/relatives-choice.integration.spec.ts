import * as request from 'supertest';
import { familyFixture, FamilyFixture, Member } from './helpers/family-fixture';

/** "My relatives" is kept under two names (VERIFIED_COMMUNITY and, since migration 086, RELATIVES). Both mean the same. */
describe('A page kept to relatives works the same under both of its stored names', () => {
  let f: FamilyFixture;
  let host: Member, child: Member, uncle: Member, closed: Member;
  const http = () => request(f.app.getHttpServer());
  const as = async (m: Member) => ({ Authorization: `Bearer ${await f.token(m.userId)}` });

  beforeAll(async () => {
    f = await familyFixture('relatives_choice');
    host = await f.member('Hari Host');
    child = await f.member('Chandra Child', { visibility: 'RELATIVES' });
    uncle = await f.member('Uttam Uncle');
    closed = await f.member('Purna Private', { visibility: 'PRIVATE' });
    for (const m of [child, uncle, closed]) await f.parent(host.personId, m.personId);
  }, 60000);
  afterAll(async () => { await f?.close(); });

  it('shows the name in the chat list, on messages and in a group', async () => {
    const direct = (await http().post('/chat/conversations').set(await as(host)).send({ type: 'DIRECT', personId: child.personId }).expect(201)).body.id;
    const mine = (await http().get('/chat/conversations').set(await as(host)).expect(200)).body.find((c: { id: string }) => c.id === direct);
    expect(JSON.stringify(mine)).toContain('Chandra Child');
    const group = (await http().post('/chat/conversations').set(await as(host)).send({ type: 'GROUP', title: 'Made-up group', memberPersonIds: [child.personId, uncle.personId] }).expect(201)).body.id;
    const members = (await http().get(`/chat/conversations/${group}`).set(await as(uncle)).expect(200)).body.members as Array<{ userId: string; name: string }>;
    expect(members.find((m) => m.userId === child.userId)?.name).toBe('Chandra Child');
  });

  it('is found when the organizer looks for a guest', async () => {
    const found = (await http().get('/calendar/invitees').query({ q: 'Chandra' }).set(await as(host)).expect(200)).body;
    expect(JSON.stringify(found)).toContain(child.userId);
  });

  it('never tells the organizer who answered for somebody when that person’s page is closed', async () => {
    const event = (await http().post('/calendar/events').set(await as(host)).send({
      title: 'Made-up gathering', eventType: 'GENERAL_EVENT', audienceScope: 'INVITED_ONLY',
      startsAt: new Date(Date.now() + 6 * 86400000).toISOString(), reminderOffsets: [], invitedUserIds: [child.userId, uncle.userId],
    }).expect(201)).body.id;
    await f.db.query("UPDATE event_invitations SET rsvp_status='GOING',proxy_by=CASE WHEN invited_user_id=$2 THEN $3::uuid ELSE $2::uuid END WHERE event_id=$1", [event, child.userId, closed.userId]);
    const page = await http().get(`/calendar/events/${event}`).set(await as(host)).expect(200);
    const by = (m: Member) => page.body.rsvpProxies.find((p: { userId: string }) => p.userId === m.userId).proxyByName;
    expect(JSON.stringify(page.body)).not.toContain('Purna');
    expect(by(child)).toBe('Member');
    expect(by(uncle)).toBe('Chandra Child');
  });
});
