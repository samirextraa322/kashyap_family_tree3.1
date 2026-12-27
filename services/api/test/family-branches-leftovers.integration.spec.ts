import { branchFamily, BranchFamily } from './helpers/branch-family';

/**
 * What was said or counted while a branch was open, or across one connected household: a chat card of an event,
 * the name of an inviter, a download of one's own data and the numbers under a post. "Prv" words are the branch.
 */
describe('A private branch: cards, names and numbers', () => {
  let t: BranchFamily;
  let dharan: string;
  let group: string;
  let post: string;
  let closed = false;

  beforeAll(async () => {
    t = await branchFamily('family_branches_leftovers');
    ({ dharan } = await t.branches());
    for (const name of ['Prvadmin', 'Prvtwo']) await t.must(t.who.Pokowner, 'post', `/family-branches/${dharan}/admins`, { personId: t.p[name] });
    const event = (await t.must(t.who.Prvadmin, 'post', '/calendar/events', { title: 'PrvFeast', eventType: 'GENERAL_EVENT',
      audienceScope: 'INVITED_ONLY', startsAt: new Date(Date.now() + 5 * 86_400_000).toISOString(), reminderOffsets: [],
      invitedUserIds: [t.who.Poksis.userId] })).id as string;
    group = (await t.must(t.who.Pokowner, 'post', '/chat/conversations', { type: 'GROUP', title: 'PokGroup', memberPersonIds: [t.p.Poksis] })).id;
    await t.must(t.who.Poksis, 'post', `/chat/conversations/${group}/messages`, { content: 'PokWords', clientMessageId: t.randomUUID(), eventId: event });
  }, 240000);
  afterAll(async () => { await t?.close(); });

  const close = async () => {
    if (!closed) await t.must(t.who.Prvadmin, 'post', `/family-branches/${dharan}/privacy`, { private: true });
    closed = true;
  };

  it('a chat card of an event of somebody now hidden says only that it cannot be shown', async () => {
    const read = async () => JSON.stringify(await t.must(t.who.Poksis, 'get', `/chat/conversations/${group}/messages`));
    expect(await read()).toContain('PrvFeast');
    await close();
    expect(await read()).not.toContain('PrvFeast');
    expect(await read()).toContain('PokWords');
  });
});
