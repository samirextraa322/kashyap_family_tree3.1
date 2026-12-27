import { branchFamily, BranchFamily, Who } from './helpers/branch-family';
import { CalendarDeliveryService } from '../src/modules/calendar/calendar-delivery.service';
import { NotificationDispatcherService } from '../src/modules/notifications/notification-dispatcher.service';

/** Ways round the wall of a private branch: an id spelled differently, and what was made while it was open. */
describe('A private branch: ways round the wall', () => {
  let t: BranchFamily;
  let dharan: string;

  beforeAll(async () => {
    t = await branchFamily('family_branches_holes');
    ({ dharan } = await t.branches());
    for (const name of ['Prvadmin', 'Prvtwo']) await t.must(t.who.Pokowner, 'post', `/family-branches/${dharan}/admins`, { personId: t.p[name] });

    // While the branch was open: each side invited the other to something, and one replied.
    const event = async (who: Who, title: string, guest: Who) => (await t.must(who, 'post', '/calendar/events', {
      title, eventType: 'GENERAL_EVENT', audienceScope: 'INVITED_ONLY', startsAt: new Date(Date.now() + 5 * 86_400_000).toISOString(),
      reminderOffsets: [], invitedUserIds: [guest.userId],
    })).id as string;
    const mine = await event(t.who.Poksis, 'PokFeast', t.who.Prvcousin);
    await t.must(t.who.Prvcousin, 'post', `/calendar/events/${mine}/rsvp`, { response: 'GOING' });
    await event(t.who.Prvadmin, 'PrvFeast', t.who.Poksis);
    await t.f.app.get(CalendarDeliveryService).emitDueRsvpNotices(new Date(Date.now() + 5 * 60_000));
    const dispatcher = t.f.app.get(NotificationDispatcherService);
    for (const record of (await t.db.query("SELECT * FROM audit_outbox WHERE action IN ('CALENDAR_EVENT_CREATED','CALENDAR_EVENT_RSVP_CHANGED')")).rows) {
      await dispatcher.processRecord(record);
    }
  }, 240000);
  afterAll(async () => { await t?.close(); });

  let closed = false;
  const close = async () => {
    if (!closed) await t.must(t.who.Prvadmin, 'post', `/family-branches/${dharan}/privacy`, { private: true });
    closed = true;
  };
  const inbox = async (who: Who) => (await t.must(who, 'get', '/notifications?limit=50')) as { items: Array<{ id: string; action: string }>; unreadCount: number };

  it('a person asked for by an id spelled without its dashes is as hidden as with them', async () => {
    await close();
    const hidden = t.p.Prvuncle;
    const spellings = [hidden.replace(/-/g, ''), `%7B${hidden}%7D`, hidden.replace(/-/g, '').toUpperCase(), hidden.replace(/^(.{8})-(.{4})-/, '$1$2')];
    for (const spelling of spellings) {
      for (const url of [`/genealogy/people/${spelling}`, `/genealogy/people/${spelling}/tree`]) {
        const answer = await t.call(t.who.Poksis, 'get', url);
        expect({ url, status: answer.status }).toEqual({ url, status: 404 });
        expect(JSON.stringify(answer.body)).not.toContain('Prvuncle');
      }
    }
    // Its own people may still write it any way they like.
    expect((await t.call(t.who.Prvadmin, 'get', `/genealogy/people/${spellings[0]}`)).status).toBe(200);
  });

  it('old notices name nobody and nothing of it', async () => {
    await close();
    const after = await inbox(t.who.Poksis);
    expect(JSON.stringify(after)).not.toMatch(/Prv/);
    expect(after.unreadCount).toBe(after.items.length);
    // Its own people keep theirs.
    expect((await t.must(t.who.Prvcousin, 'get', '/notifications?limit=50')).items).toBeDefined();
  });
});
