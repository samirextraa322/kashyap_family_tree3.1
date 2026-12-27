import { branchFamily, BranchFamily, Who } from './helpers/branch-family';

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
  const uncle = {} as Who;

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

  it('a "joined the family" line does not name an inviter the reader may not see', async () => {
    await close();
    // Poksis marries Prvuncle: his household opens to her, his child from before does not.
    await t.marry('Poksis', 'Prvuncle');
    Object.assign(uncle, await t.signIn('Prvuncle'));
    const claim = await t.id(`INSERT INTO profile_claims(target_person_id,claimant_user_id,status,relationship_description,statement_of_truth)
      VALUES($1,$2,'APPROVED','x',TRUE) RETURNING id`, [t.p.Prvuncle, uncle.userId]);
    const invitation = await t.id(`INSERT INTO relative_invitations(target_person_id,inviter_user_id,inviter_person_id,relation,token_hash,status,
        expires_at,opened_by,opened_at,decided_by,decided_at,claim_id)
      VALUES($1,$2,$3,'PARENT',repeat('a',64),'JOINED',NOW()+INTERVAL '1 day',$4,NOW(),$2,NOW(),$5) RETURNING id`,
      [t.p.Prvuncle, t.who.Prvcousin.userId, t.p.Prvcousin, uncle.userId, claim]);
    const outbox = await t.id(`INSERT INTO audit_outbox(action,entity_type,entity_id,actor_id,new_value)
      VALUES('RELATIVE_JOINED','RELATIVE_INVITATION',$1,$2,'{}') RETURNING id`, [invitation, uncle.userId]);
    await t.db.query(`INSERT INTO notification_inbox(outbox_id,recipient_user_id,category,action,message,destination)
      VALUES($1,$2,'WORKFLOW','RELATIVE_JOINED','Someone in your family joined the app.','/link-requests')`, [outbox, t.who.Poksis.userId]);

    const inbox = JSON.stringify(await t.must(t.who.Poksis, 'get', '/notifications?limit=50'));
    expect(inbox).toContain('Prvuncle Madeup joined the family.');
    expect(inbox).not.toContain('Prvcousin');
    await t.db.query('DELETE FROM spouse_links WHERE person_id = $1', [t.p.Poksis]);
  });

  it('a download of one\'s own data keeps the answer but not the title of an event of somebody now hidden', async () => {
    await close();
    const mine = await t.must(t.who.Poksis, 'get', '/profile/export');
    expect(mine.rsvps).toHaveLength(1);
    expect(JSON.stringify(mine)).not.toContain('PrvFeast');
  });
});
