import * as request from 'supertest';
import { familyFixture, FamilyFixture, Member } from './helpers/family-fixture';

/** HONEST-DOORS: every button leads where it says. Made-up family only. */
describe('HONEST-DOORS', () => {
  let f: FamilyFixture;
  const as = new Map<string, { Authorization: string }>();
  const http = () => request(f.app.getHttpServer());
  const signedIn = async (...members: Member[]) => {
    for (const m of members) as.set(m.userId, { Authorization: `Bearer ${await f.token(m.userId)}` });
  };
  const days = (n: number) => new Date(Date.now() + n * 86400000).toISOString();

  beforeAll(async () => {
    f = await familyFixture('honest_doors');
  }, 60000);
  afterAll(async () => {
    await f?.close();
  });

  describe('events however far away, and past events', () => {
    let host: Member, guest: Member;
    let coming: string;
    const publish = async (title: string, startsAt: string) => (await http().post('/calendar/events').set(as.get(host.userId)!)
      .send({ title, eventType: 'GENERAL_EVENT', audienceScope: 'INVITED_ONLY', startsAt, reminderOffsets: [], invitedUserIds: [guest.userId] })
      .expect(201)).body.id as string;
    const list = async (query = '') => (await http().get(`/calendar/events${query}`).set(as.get(guest.userId)!).expect(200))
      .body as Array<{ id: string; title: string }>;

    beforeAll(async () => {
      host = await f.member('Hari Host');
      guest = await f.member('Gita Guest');
      await f.parent(host.personId, guest.personId);
      await signedIn(host, guest);
      coming = await publish('Far gathering', days(75));
      const older = await publish('Older gathering', days(3));
      const old = await publish('Old gathering', days(4));
      await f.db.query('UPDATE calendar_events SET starts_at=$2 WHERE id=$1', [older, days(-40)]);
      await f.db.query('UPDATE calendar_events SET starts_at=$2 WHERE id=$1', [old, days(-5)]);
    }, 60000);

    it('lists only what is over, newest first', async () => {
      expect((await list('?when=past')).map((e) => e.title)).toEqual(['Old gathering', 'Older gathering']);
    });

    it('never lets a hundred old events push a coming one out', async () => {
      for (let i = 0; i < 100; i++) {
        const id = await publish(`Long ago ${i}`, days(5));
        await f.db.query('UPDATE calendar_events SET starts_at=$2 WHERE id=$1', [id, days(-400 - i)]);
      }
      const all = await list();
      expect(all).toHaveLength(100);
      expect(all.map((e) => e.id)).toContain(coming);
      // Still in date order, as the older app expects.
      expect(all[all.length - 1].id).toBe(coming);
      expect((await list('?when=past'))[0].title).toBe('Old gathering');
    }, 120000);
  });
});
