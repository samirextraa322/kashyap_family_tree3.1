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

  describe('the message button: what the server offers for a person', () => {
    let me: Member, parent: Member, teen: Member, noDate: Member, other: Member, blocker: Member;
    let unjoined: string, gone: string, hidden: string;
    const reach = async (by: Member, personId: string) =>
      (await http().get(`/chat/reach/${personId}`).set(as.get(by.userId)!).expect(200)).body;

    beforeAll(async () => {
      me = await f.member('Mina Me');
      parent = await f.member('Purna Parent', { birth: '1955-01-01' });
      teen = await f.member('Tara Teen', { birth: new Date(Date.now() - 15 * 365 * 86400000).toISOString().slice(0, 10) });
      noDate = await f.member('Nabin Nodate', { birth: null });
      other = await f.member('Om Other');
      blocker = await f.member('Bina Blocker');
      unjoined = await f.person('Uma Unjoined', { birth: null });
      gone = await f.person('Gauri Gone', { living: 'DECEASED' });
      hidden = await f.person('Hira Hidden', { visibility: 'PRIVATE' });
      // All one family, so that each "nothing" below has its own reason.
      for (const child of [teen.personId, noDate.personId, me.personId, other.personId, blocker.personId, unjoined, gone, hidden]) {
        await f.parent(parent.personId, child);
      }
      await f.db.query('INSERT INTO chat_blocks(blocker_id,blocked_id) VALUES($1,$2)', [blocker.userId, me.userId]);
      await signedIn(me, parent, teen, noDate, other, blocker);
    }, 60000);

    it('offers a message only when one would be accepted', async () => {
      expect(await reach(me, other.personId)).toEqual({ action: 'MESSAGE' });
      await http().post('/chat/conversations').set(as.get(me.userId)!).send({ type: 'DIRECT', personId: other.personId }).expect(201);
    });

    it('offers an invitation only for someone without the app, whatever their age', async () => {
      expect(await reach(me, unjoined)).toEqual({ action: 'INVITE' });
    });

    it('offers nothing for a teenager, a block, the dead, a hidden page or oneself, and never says why', async () => {
      for (const id of [teen.personId, blocker.personId, gone, hidden, me.personId, '00000000-0000-4000-8000-000000000000']) {
        expect(await reach(me, id)).toEqual({ action: 'NONE' });
      }
      await http().post('/chat/conversations').set(as.get(me.userId)!).send({ type: 'DIRECT', personId: teen.personId }).expect((r) => expect(r.status).toBeGreaterThanOrEqual(400));
    });

    it('asks someone with no birth date for their own, and offers a teenager nothing', async () => {
      expect(await reach(noDate, parent.personId)).toEqual({ action: 'BIRTH_DATE' });
      // Even a parent stays closed to under-18s: that rule is the owner's to change.
      expect(await reach(teen, parent.personId)).toEqual({ action: 'NONE' });
    });
  });
});
