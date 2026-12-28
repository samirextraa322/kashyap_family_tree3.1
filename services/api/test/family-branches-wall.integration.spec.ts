import { Role } from '@kashyap/contracts';
import { ChatService } from '../src/modules/chat/chat.service';
import { branchHidden } from '../src/database/repositories/branch-wall';
import { readSurface } from './helpers/read-surface';
import { branchFamily, BranchFamily, Who } from './helpers/branch-family';

/**
 * A private branch, and every address of the running app asked about it. Words starting "Prv" are its people and
 * what they write. Who looks: somebody of the other branch, the family owner, connected relatives, a member of
 * another family, a visitor; and, the other way round, somebody of the private branch.
 */
const UNKNOWN = '00000000-0000-4000-8000-0000000000ff';
type Answer = { status: number; body: Record<string, unknown>; text?: string };

describe('A private branch: only its own people and connected households see inside', () => {
  let t: BranchFamily;
  let dharan: string;
  let surface: ReturnType<typeof readSurface>;
  const content: Record<string, string> = {};
  const visitor = { userId: '', personId: '', token: '' };

  beforeAll(async () => {
    t = await branchFamily('family_branches_wall');
    surface = readSurface(() => t as never, UNKNOWN);
    ({ dharan } = await t.branches());
    for (const name of ['Prvadmin', 'Prvtwo']) await t.must(t.who.Pokowner, 'post', `/family-branches/${dharan}/admins`, { personId: t.p[name] });

    const { Prvadmin, Prvtwo, Prvcousin, Poksis, Pokowner } = t.who;
    const publish = (post: string) => t.db.query("UPDATE community_posts SET status='PUBLISHED' WHERE id=$1", [post]);
    content.PrvPost = (await t.must(Prvadmin, 'post', '/community/posts', { title: 'PrvPost', content: 'PrvContent', category: 'DISCUSSION' })).id;
    content.OpenPost = (await t.must(Poksis, 'post', '/community/posts', { title: 'PokPost', content: 'PokContent', category: 'DISCUSSION' })).id;
    await publish(content.PrvPost);
    await publish(content.OpenPost);
    await t.must(Prvtwo, 'post', `/community/posts/${content.OpenPost}/comments`, { content: 'PrvComment' });
    await t.must(Prvtwo, 'put', `/community/posts/${content.OpenPost}/like`, { liked: true });
    content.PrvEvent = (await t.must(Prvadmin, 'post', '/calendar/events', { title: 'PrvEvent', description: 'PrvDetails', location: 'PrvPlace',
      eventType: 'GENERAL_EVENT', audienceScope: 'COMMUNITY', startsAt: new Date(Date.now() + 5 * 86_400_000).toISOString(), reminderOffsets: [] })).id;
    content.PrvDirect = (await t.must(Prvadmin, 'post', '/chat/conversations', { type: 'DIRECT', personId: t.p.Poksis })).id;
    await t.must(Prvadmin, 'post', `/chat/conversations/${content.PrvDirect}/messages`, { content: 'PrvDirectWords', clientMessageId: t.randomUUID() });
    content.Group = (await t.must(Pokowner, 'post', '/chat/conversations', { type: 'GROUP', title: 'PokGroup', memberPersonIds: [t.p.Poksis, t.p.Prvadmin] })).id;
    await t.must(Prvadmin, 'post', `/chat/conversations/${content.Group}/messages`, { content: 'PrvGroupWords', clientMessageId: t.randomUUID() });
    content.PrvText = (await t.must(Prvcousin, 'post', '/our-roots/texts', { topic: 'VILLAGE', text: 'PrvText', toldBy: 'PrvTeller', scope: 'BRANCH' })).id;
    content.PrvAsked = (await t.must(Prvcousin, 'post', '/change-requests', { type: 'ADD_CHILD', targetPersonId: t.p.Prvcousin, reason: 'PrvReason',
      proposedChanges: { primaryNameEnglish: 'PrvBaby Madeup' } })).id;
    await t.db.query("UPDATE persons SET current_address='PrvStreet', occupation='PrvWork' WHERE id = ANY($1)", [[t.p.Prvadmin, t.p.Prvcousin, t.p.Prvuncle]]);
    content.PrvClaim = await t.id(`INSERT INTO profile_claims(target_person_id,claimant_user_id,status,relationship_description,statement_of_truth)
      VALUES($1,$2,'PENDING_TIER1','PrvClaimWords',TRUE) RETURNING id`, [t.p.Prvuncle, await t.f.account(null)]);
    const pair = [t.p.Prvadmin, t.p.Prvuncle].sort();
    content.PrvDuplicate = await t.id("INSERT INTO duplicate_candidates(person_a_id,person_b_id,confidence_score,detection_signals) VALUES($1,$2,0.8,'{}') RETURNING id", pair);
    // Things that show people without anybody asking for them by id: a birthday this week, a home on the map, a memorial.
    await t.db.query("UPDATE persons SET birth_date_ad = (NOW() + INTERVAL '2 days' - INTERVAL '50 years')::date WHERE id = ANY($1)", [[t.p.Prvuncle, t.p.Prvtwo]]);
    await t.db.query(`INSERT INTO household_locations(owner_user_id,person_id,branch_id,title,district,municipality,approx_latitude,approx_longitude,visibility,map_consent,status)
      VALUES($1,$2,$3,'PrvHome','PrvDistrict','PrvTown',28.2,83.9,'PUBLIC_AGGREGATE',TRUE,'APPROVED')`, [Prvadmin.userId, t.p.Prvadmin, t.branch]);
    await t.must(t.who.Prvadmin, 'post', `/family-branches/${dharan}/privacy`, { private: true });
  }, 240000);
  afterAll(async () => { await t?.close(); });

  const prvPeople = () => Object.entries(t.p).filter(([name]) => name.startsWith('Prv'));

  /** Every read address, asked for each person and thing of the private branch. What of it came back, and where. */
  const sweep = async (who: Who) => {
    const found = new Map<string, Set<string>>();
    const secrets: Array<[string, string]> = [
      ...prvPeople().map(([name, id]) => [id, name] as [string, string]),
      ...Object.entries(t.who).filter(([name]) => name.startsWith('Prv')).map(([name, w]) => [w.userId, `account ${name}`] as [string, string]),
      ...Object.entries(content).filter(([name]) => name.startsWith('Prv')).map(([name, id]) => [id, name] as [string, string]),
    ];
    const things = [...Object.values(content), dharan, t.family, t.p.Prvadmin, t.p.Prvcousin, t.p.Dambar, t.p.Topgrand, t.who.Prvadmin.userId];
    for (const route of surface.readRoutes()) {
      const count = (route.match(/:\w+/g) ?? []).length;
      const targets = !count ? [[]] : things.map((thing) => Array(count).fill(thing));
      const query = surface.queries.call(null, route).replace(/Zal/g, 'Prv');
      for (const values of targets) {
        let n = 0;
        const url = route.replace(/:\w+/g, () => values[n++]) + (query && `?${query}`);
        const answer = await t.call(who, 'get', url) as unknown as Answer;
        const text = JSON.stringify({ ...answer.body, path: undefined }) + (answer.text ?? '').replace(/"path":"[^"]*"/, '');
        const hits = (text.match(/Prv[A-Za-z]*/g) ?? []).filter((w) => !url.includes(w));
        for (const [id, name] of secrets) if (text.includes(id) && !url.includes(id)) hits.push(name);
        for (const hit of hits) found.set(hit, (found.get(hit) ?? new Set()).add(route));
      }
    }
    return Object.fromEntries([...found].sort().map(([word, routes]) => [word, [...routes].sort()]));
  };

  // surface.queries reads ids of the walls' own two families; here they are replaced by this family's.
  beforeAll(() => {
    (t as unknown as { A: unknown }).A = { father: t.p.Prvadmin, grandfather: t.p.Prvuncle };
  });

  it('somebody of the other branch sees nothing of it anywhere', async () => {
    expect(await sweep(t.who.Poksis)).toEqual({});
  }, 600000);

  it('the family owner sees only who looks after it, by name', async () => {
    const names = ['/families/:familyId/branches', '/family-branches/:id'];
    // NEXT-53: the privacy history names the admin who changed visibility,
    // while the other admin is still named only on the two branch views.
    expect(await sweep(t.who.Pokowner)).toEqual({
      Prvadmin: ['/families/:familyId/branch-changes', ...names], Prvtwo: names,
    });
    const view = await t.must(t.who.Pokowner, 'get', `/family-branches/${dharan}`);
    expect(view).toMatchObject({ isPrivate: true, peopleCount: null, members: [], isMember: false });
    expect(view.admins.some((a: { personId?: string }) => a.personId)).toBe(false);
    expect(view.firstAncestor.personId).toBe(t.p.Dambar);
  }, 600000);

  it('a member of another family and a visitor see nothing of it', async () => {
    expect(await sweep(t.who.outsider)).toEqual({});
    expect(await sweep(visitor)).toEqual({});
  }, 600000);

  it('a connected household sees its own connections and nobody else of the branch', async () => {
    const seen = async (who: Who) => Object.keys(await sweep(who)).filter((word) => /^Prv(admin|two|asha|uncle|cousin)$/.test(word)).sort();
    // Kamal married into the branch, so is one of its people. Maina is Kamal's sister: Prvasha alone.
    expect(await seen(t.who.Maina)).toEqual(['Prvasha']);
    expect((await t.call(t.who.Kamal, 'get', `/genealogy/people/${t.p.Prvcousin}`)).status).toBe(200);
    expect((await t.call(t.who.Maina, 'get', `/genealogy/people/${t.p.Prvasha}`)).status).toBe(200);
    expect((await t.call(t.who.Maina, 'get', `/genealogy/people/${t.p.Prvadmin}`)).status).toBe(404);
    // Poksis, of the other branch, marries Prvuncle: that household opens, his child from before does not.
    await t.marry('Poksis', 'Prvuncle');
    try {
      expect(await seen(t.who.Poksis)).toEqual(['Prvadmin', 'Prvasha', 'Prvtwo', 'Prvuncle']);
      expect((await t.call(t.who.Poksis, 'get', `/genealogy/people/${t.p.Prvcousin}`)).status).toBe(404);
    } finally { await t.db.query('DELETE FROM spouse_links WHERE person_id = $1', [t.p.Poksis]); }
  }, 900000);

  it('numbers and audiences leave its people out', async () => {
    process.env.FAMILIES_START_ENABLED = 'true';
    const mine = await t.must(t.who.Pokowner, 'get', '/families/mine').finally(() => { delete process.env.FAMILIES_START_ENABLED; });
    // Topgrand, Topgran, Harka, Dambar, Narayan, Maina and the Pokhara household.
    expect(mine.families[0]).toMatchObject({ peopleCount: 10, memberCount: 3 });
    for (const name of ['Pokowner', 'Poksis']) {
      const preview = await t.must(t.who[name], 'post', '/calendar/events/preview', { audienceScope: 'FAMILY' });
      expect(JSON.stringify(preview)).not.toMatch(/Prv/);
      for (const [, id] of prvPeople()) expect(JSON.stringify(preview)).not.toContain(id);
    }
  });

  it('a records export and the chat socket leave them out too', async () => {
    // A family's owner already has the records role on its records branch.
    const file = await t.call(t.who.Pokowner, 'get', `/genealogy/export?branchId=${t.branch}`);
    expect(file.status).toBe(200);
    expect(file.text).toContain('Pokchild');
    expect(file.text).not.toMatch(/Prv/);
    // The socket sends what the chat service reads, outside any request.
    const chat = t.app.get(ChatService);
    const user = { id: t.who.Poksis.userId, personId: t.p.Poksis, roles: [Role.VERIFIED_MEMBER], roleAssignments: [{ role: Role.VERIFIED_MEMBER, branchId: t.branch }], branchIds: [t.branch] };
    const snapshot = await chat.shownTo(user.id, { messages: await chat.messages(content.Group, user as never) });
    expect(JSON.stringify(snapshot)).not.toMatch(/Prv/);
  });

  it('works both ways: the private branch does not see the living people of the other branch', async () => {
    for (const name of ['Pokowner', 'Poksis', 'Pokwife', 'Pokchild']) {
      expect((await t.call(t.who.Prvcousin, 'get', `/genealogy/people/${t.p[name]}`)).status).toBe(404);
    }
    const search = await t.must(t.who.Prvcousin, 'get', '/genealogy/search?query=Pok');
    expect(JSON.stringify(search)).not.toMatch(/Pokowner|Poksis|Pokwife|Pokchild/);
    // Shared ancestors and both first ancestors stay.
    const { persons } = await branchHidden(t.db, t.who.Prvcousin.userId);
    expect(t.names(persons)).toEqual(['Pokchild', 'Pokowner', 'Poksis', 'Pokwife']);
  });

  it('nobody outside can walk in by writing to its first ancestor or its people', async () => {
    const add = (targetPersonId: string) => t.call(t.who.Poksis, 'post', '/change-requests', { type: 'ADD_CHILD', targetPersonId, reason: 'A made-up reason', proposedChanges: { primaryNameEnglish: 'Newone Madeup' } });
    const unknown = await add(UNKNOWN);
    expect((await add(t.p.Dambar)).status).toBe(unknown.status);
    expect((await add(t.p.Prvuncle)).status).toBe(unknown.status);
    for (const [method, url, body] of [
      ['post', `/family-branches/${dharan}/admins`, { personId: t.p.Prvcousin }],
      ['delete', `/family-branches/${dharan}/admins/${t.p.Prvadmin}`, undefined],
      ['post', `/family-branches/${dharan}/privacy`, { private: false }],
    ] as const) expect((await t.call(t.who.Pokowner, method, url, body)).status).toBe(403);
    // Nor by making branches: a branch from the shared ancestor would take Kamal out of the private one.
    const made = await t.call(t.who.Pokowner, 'post', `/families/${t.family}/branches`, { personId: t.p.Topgrand, nameEnglish: 'Everyone' });
    expect(made.body.errorCode).toBe('BRANCH_PRIVATE');
    expect((await t.call(t.who.Pokowner, 'post', `/families/${t.family}/branches`, { personId: t.p.Prvuncle, nameEnglish: 'Inside' })).status).toBe(404);
  });

  it('a block between two accounts closes the connected door', async () => {
    await t.db.query('INSERT INTO chat_blocks(blocker_id,blocked_id) VALUES($1,$2)', [t.who.Prvasha.userId, t.who.Maina.userId]);
    try { expect((await t.call(t.who.Maina, 'get', `/genealogy/people/${t.p.Prvasha}`)).status).toBe(404); }
    finally { await t.db.query('DELETE FROM chat_blocks'); }
  });

  it('stays private with the switch off, and only an admin of it opens it, once a day', async () => {
    process.env.FAMILY_BRANCHES_ENABLED = 'false';
    try { expect((await t.call(t.who.Poksis, 'get', `/genealogy/people/${t.p.Prvadmin}`)).status).toBe(404); }
    finally { process.env.FAMILY_BRANCHES_ENABLED = 'true'; }
    const url = `/family-branches/${dharan}/privacy`;
    expect((await t.call(t.who.Prvcousin, 'post', url, { private: false })).status).toBe(403);
    expect((await t.call(t.who.Prvadmin, 'post', url, { private: false })).body.errorCode).toBe('BRANCH_PRIVACY_TOO_SOON');
    await t.db.query("UPDATE family_branches SET privacy_changed_at = NOW() - INTERVAL '25 hours'");
    await t.must(t.who.Prvadmin, 'post', url, { private: false });
    expect((await t.call(t.who.Poksis, 'get', `/genealogy/people/${t.p.Prvadmin}`)).status).toBe(200);
  });

  it('tells the other admin, the members and the owner, in the inbox', async () => {
    const { NotificationDispatcherService } = await import('../src/modules/notifications/notification-dispatcher.service');
    const dispatcher = t.f.moduleRef.get(NotificationDispatcherService, { strict: false });
    while ((await dispatcher.processOutboxBatch(50)).length);
    for (let i = 0; i < 5; i++) await dispatcher.processOutboxBatch(50);
    const told = (await t.db.query("SELECT DISTINCT recipient_user_id AS user_id FROM notification_inbox WHERE action = 'FAMILY_BRANCH_PRIVATE'")).rows.map((r) => r.user_id);
    for (const name of ['Prvtwo', 'Prvasha', 'Prvcousin', 'Kamal', 'Pokowner']) expect(told).toContain(t.who[name].userId);
    expect(told).not.toContain(t.who.Poksis.userId);
    expect(told).not.toContain(t.who.Prvadmin.userId);
  });
});
