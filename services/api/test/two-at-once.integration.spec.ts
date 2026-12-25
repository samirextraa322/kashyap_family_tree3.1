import * as request from 'supertest';
import { familyFixture, FamilyFixture, Member } from './helpers/family-fixture';

/** Two taps, or two people, at the same moment. Made-up people only. */
describe('Two at once', () => {
  let f: FamilyFixture;
  let host: Member, child: Member, other: Member;
  const http = () => request(f.app.getHttpServer());
  const as = async (m: Member) => ({ Authorization: `Bearer ${await f.token(m.userId)}` });
  beforeAll(async () => {
    f = await familyFixture('two_at_once');
    [host, child, other] = [await f.member('Hari Host'), await f.member('Chandra Child'), await f.member('Omkar Other')];
    for (const m of [child, other]) await f.parent(host.personId, m.personId);
  }, 60000);
  afterAll(async () => { await f?.close(); });
  const gathering = async () => (await http().post('/calendar/events').set(await as(host)).send({
    title: 'Made-up gathering', eventType: 'GENERAL_EVENT', audienceScope: 'INVITED_ONLY',
    startsAt: new Date(Date.now() + 6 * 86400000).toISOString(), reminderOffsets: [], invitedUserIds: [child.userId, other.userId],
  }).expect(201)).body.id as string;
  const together = async (requests: Array<() => Promise<{ status: number }>>) => (await Promise.all(requests.map((send) => send()))).map((r) => r.status).sort();

  it('a second tap on "report" while the first is still being saved says it is already reported', async () => {
    const event = await gathering(), auth = await as(child);
    // The first tap has written its report and not finished yet.
    const first = await f.db.getClient();
    try {
      await first.query('BEGIN');
      await first.query("INSERT INTO content_reports(target_type,target_id,event_id,reporter_user_id,reason) VALUES('EVENT',$1,$1,$2,'Fictional reason')", [event, child.userId]);
      const second = http().post(`/calendar/events/${event}/report`).set(auth).send({ reason: 'Fictional reason' }).then((r) => r.status);
      await new Promise((done) => setTimeout(done, 700));
      await first.query('COMMIT');
      expect(await second).toBe(409);
    } finally { first.release(); }
  });

  it('two taps on "write to" make one chat', async () => {
    const auth = await as(host);
    const send = () => http().post('/chat/conversations').set(auth).send({ type: 'DIRECT', personId: child.personId });
    const made = await Promise.all([send(), send(), http().post('/chat/conversations').set(await as(child)).send({ type: 'DIRECT', personId: host.personId })]);
    expect(made.map((r) => r.status).every((s) => s === 200 || s === 201)).toBe(true);
    expect(new Set(made.map((r) => r.body.id)).size).toBe(1);
  });

  it('two taps on an answer, and an answer while the event is being cancelled, never fail with a server error', async () => {
    const event = await gathering(), auth = await as(child);
    const answer = (response: string) => () => http().post(`/calendar/events/${event}/rsvp`).set(auth).send({ response });
    expect(await together([answer('GOING'), answer('GOING'), answer('MAYBE')])).toEqual([201, 201, 201]);
    expect((await f.db.query('SELECT count(*)::int AS n FROM event_invitations WHERE event_id=$1 AND invited_user_id=$2', [event, child.userId])).rows[0].n).toBe(1);
    const hostAuth = await as(host);
    const version = (await http().get(`/calendar/events/${event}`).set(hostAuth)).body.version;
    const both = await together([answer('GOING'), () => http().post(`/calendar/events/${event}/cancel`).set(hostAuth).send({ version, reason: 'Fictional reason' })]);
    expect(both.every((s) => s < 500)).toBe(true);
  });

  it('leaving a group while the owner removes the same person or makes them admin', async () => {
    const owner = await as(host), member = await as(child);
    const group = (await http().post('/chat/conversations').set(owner).send({ type: 'GROUP', title: 'Made-up group', memberPersonIds: [child.personId, other.personId] }).expect(201)).body.id as string;
    const both = await together([
      () => http().post(`/chat/conversations/${group}/leave`).set(member).send({}),
      () => http().delete(`/chat/conversations/${group}/members/${child.userId}`).set(owner),
      () => http().patch(`/chat/conversations/${group}/members/${child.userId}`).set(owner).send({ role: 'ADMIN' }),
    ]);
    expect(both.every((s) => s < 500)).toBe(true);
    const left = (await f.db.query("SELECT group_role, left_at IS NOT NULL OR removed_at IS NOT NULL AS gone FROM chat_participants WHERE conversation_id=$1 AND user_id=$2", [group, child.userId])).rows[0];
    expect(left.gone).toBe(true);
    expect((await http().get(`/chat/conversations/${group}/messages`).set(member)).status).toBeGreaterThanOrEqual(400);
  });
});
