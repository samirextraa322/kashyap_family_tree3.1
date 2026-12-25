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

  describe('ask an elder', () => {
    let me: Member, grand: Member, mum: Member, aunt: Member, elderSibling: Member, youngSibling: Member, child: Member, husband: Member;
    let deadGrand: string, noApp: string;
    const choices = async (by: Member) => (await http().get('/elder-answers/elders').set(as.get(by.userId)!).expect(200)).body as {
      eldest: boolean; elders: Array<{ personId: string }>; others: Array<{ personId: string }>;
    };

    beforeAll(async () => {
      grand = await f.member('Hira Grand', { birth: '1940-01-01' });
      mum = await f.member('Mamata Mum', { birth: '1965-01-01' });
      aunt = await f.member('Anita Aunt', { birth: '1962-01-01' });
      me = await f.member('Maya Middle', { birth: '1990-06-01' });
      elderSibling = await f.member('Elina Elder', { birth: '1986-01-01' });
      youngSibling = await f.member('Yogesh Young', { birth: '1995-01-01' });
      child = await f.member('Chari Child', { birth: '1970-01-01' });
      husband = await f.member('Hari Husband', { birth: '1980-01-01' });
      deadGrand = await f.person('Dil Dead', { birth: '1930-01-01', living: 'DECEASED' });
      noApp = await f.person('Nanda Noapp', { birth: '1941-01-01' });
      for (const [p, c] of [[grand.personId, mum.personId], [grand.personId, aunt.personId], [deadGrand, mum.personId], [noApp, mum.personId],
        [mum.personId, me.personId], [mum.personId, elderSibling.personId], [mum.personId, youngSibling.personId], [me.personId, child.personId]]) {
        await f.parent(p, c);
      }
      await f.spouses(me.personId, husband.personId);
      await signedIn(me, grand, mum, youngSibling);
    }, 60000);

    it('puts grandparents first, then parents, then other older relatives', async () => {
      const result = await choices(me);
      expect(result.eldest).toBe(false);
      expect(result.elders.map((e) => e.personId)).toEqual([grand.personId, mum.personId, aunt.personId, elderSibling.personId]);
      // A child or a spouse is never "the elder", whatever the dates say.
      expect(result.others.map((e) => e.personId).sort()).toEqual([child.personId, husband.personId, youngSibling.personId].sort());
    });

    it('leaves out whoever cannot be messaged', async () => {
      await f.db.query('INSERT INTO chat_blocks(blocker_id,blocked_id) VALUES($1,$2)', [grand.userId, me.userId]);
      expect((await choices(me)).elders.map((e) => e.personId)).toEqual([mum.personId, aunt.personId, elderSibling.personId]);
      await f.db.query('DELETE FROM chat_blocks WHERE blocker_id=$1', [grand.userId]);
    });

    it('knows the eldest', async () => {
      expect(await choices(grand)).toMatchObject({ eldest: true, elders: [] });
      expect((await choices(mum)).eldest).toBe(false);
      expect((await choices(youngSibling)).eldest).toBe(false);
    });

    it('keeps a story nobody asked for only by its teller\'s own choice', async () => {
      const question = (await f.db.query("INSERT INTO cultural_weekly_questions(text_nepali,text_english,sort_order) VALUES('प्रश्न','Question?',99) RETURNING id")).rows[0].id;
      const conversation = (await http().post('/chat/conversations').set(as.get(grand.userId)!).send({ type: 'DIRECT', personId: mum.personId }).expect(201)).body.id;
      const told = (await http().post(`/chat/conversations/${conversation}/messages`).set(as.get(grand.userId)!)
        .send({ content: 'We walked to school.', clientMessageId: '6f9e6b0e-1f0a-4c55-9d7e-1c2b3a4d5e6f' }).expect(201)).body.id;
      const decide = (by: Member, body: object) => http().post(`/elder-answers/${told}/decide`).set(as.get(by.userId)!).send(body);
      await decide(grand, { audience: 'RELATIVES' }).expect(400);
      await decide(mum, { audience: 'RELATIVES', questionId: question }).expect(403);
      await decide(grand, { audience: 'IMMEDIATE_FAMILY', questionId: question }).expect(201);
      await decide(grand, { audience: 'PRIVATE', questionId: question }).expect(409);
      const stories = (await http().get(`/elder-answers/person/${grand.personId}`).set(as.get(mum.userId)!).expect(200)).body;
      expect(stories.items).toMatchObject([{ questionEnglish: 'Question?', text: 'We walked to school.' }]);
    });
  });

  describe('the event chat follows the replies', () => {
    let host: Member, late: Member, removed: Member, leaver: Member, teen: Member, blocker: Member;
    let eventId: string, conversationId: string;
    const answer = (by: Member, response: string) => http().post(`/calendar/events/${eventId}/rsvp`).set(as.get(by.userId)!).send({ response }).expect(201);
    const inChat = async (who: Member) => (await f.db.query(
      'SELECT 1 FROM chat_participants WHERE conversation_id=$1 AND user_id=$2 AND left_at IS NULL', [conversationId, who.userId])).rows.length;
    const rows = async (who: Member) => (await f.db.query(
      'SELECT 1 FROM chat_participants WHERE conversation_id=$1 AND user_id=$2', [conversationId, who.userId])).rows.length;

    beforeAll(async () => {
      [host, late, removed, leaver, blocker] = await Promise.all(
        ['Hem Host', 'Lila Late', 'Ramesh Removed', 'Lok Leaver', 'Bala Blocker'].map((name) => f.member(name)));
      teen = await f.member('Tenzin Teen', { birth: new Date(Date.now() - 15 * 365 * 86400000).toISOString().slice(0, 10) });
      for (const m of [late, removed, leaver, teen, blocker]) await f.parent(host.personId, m.personId);
      await signedIn(host, late, removed, leaver, teen, blocker);
      await f.db.query('INSERT INTO chat_blocks(blocker_id,blocked_id) VALUES($1,$2)', [blocker.userId, host.userId]);
      eventId = (await http().post('/calendar/events').set(as.get(host.userId)!).send({
        title: 'Made-up picnic', eventType: 'GENERAL_EVENT', audienceScope: 'INVITED_ONLY', startsAt: days(20), reminderOffsets: [],
        invitedUserIds: [late.userId, removed.userId, leaver.userId, teen.userId],
      }).expect(201)).body.id;
      await f.db.query('INSERT INTO event_invitations(event_id,invited_user_id,invited_person_id) VALUES($1,$2,$3)', [eventId, blocker.userId, blocker.personId]);
      conversationId = (await http().post(`/chat/event-groups/${eventId}`).set(as.get(host.userId)!).send({}).expect(201)).body.id;
    }, 60000);

    it('adds a late Going or Maybe once, even when two replies arrive together, and Can\'t go leaves', async () => {
      expect(await inChat(late)).toBe(0);
      await Promise.all([answer(late, 'GOING'), answer(late, 'GOING')]);
      await answer(late, 'MAYBE');
      expect([await rows(late), await inChat(late)]).toEqual([1, 1]);
      const detail = (await http().get(`/calendar/events/${eventId}`).set(as.get(late.userId)!).expect(200)).body;
      expect(detail.eventChat).toBeTruthy();
      await answer(late, 'DECLINED');
      expect(await inChat(late)).toBe(0);
      await answer(late, 'GOING');
      expect(await inChat(late)).toBe(1);
    });

    it('keeps the age and block rules', async () => {
      await answer(teen, 'GOING');
      await answer(blocker, 'GOING');
      expect([await rows(teen), await rows(blocker)]).toEqual([0, 0]);
    });

    it('respects an organizer who removed someone by hand, and someone who left', async () => {
      await answer(removed, 'GOING');
      await answer(leaver, 'GOING');
      const version = (await f.db.query('SELECT version FROM chat_conversations WHERE id=$1', [conversationId])).rows[0].version;
      await http().delete(`/chat/conversations/${conversationId}/members/${removed.userId}`).set(as.get(host.userId)!).send({ version }).expect(200);
      await answer(removed, 'DECLINED');
      await answer(removed, 'GOING');
      expect(await inChat(removed)).toBe(0);
      await http().post(`/chat/conversations/${conversationId}/leave`).set(as.get(leaver.userId)!).expect(201);
      await answer(leaver, 'GOING');
      expect(await inChat(leaver)).toBe(0);
    });

    it('takes a removed guest out of the chat', async () => {
      expect(await inChat(late)).toBe(1);
      await http().post(`/calendar/events/${eventId}/guests`).set(as.get(host.userId)!).send({ removePersonIds: [late.personId] }).expect(201);
      expect(await inChat(late)).toBe(0);
      expect(await inChat(host)).toBe(1);
    });
  });
});
