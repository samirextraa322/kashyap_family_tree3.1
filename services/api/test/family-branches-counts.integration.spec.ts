import { Role } from '@kashyap/contracts';
import { branchFamily, BranchFamily, Who } from './helpers/branch-family';
import { readSurface } from './helpers/read-surface';

/**
 * No number, list or page shown to somebody outside may change because something was added inside a private
 * branch. Everything they can read is read, then things are added inside, then everything is read again.
 */
describe('A private branch: nothing outside changes when something is added inside', () => {
  const UNKNOWN = '00000000-0000-4000-8000-000000000999';
  let t: BranchFamily;
  let surface: ReturnType<typeof readSurface>;
  let dharan: string;
  let group: string;
  let chief: Who;
  let claimant: string;
  let gathering: string;
  const things: string[] = [];

  /** Everything this viewer can read, by address, with what changes from one minute to the next taken out. */
  const readAll = async (who: Who) => {
    const out: Record<string, string> = {};
    const urls: string[] = [];
    const steady = (text: string) => text
      .replace(/\d{4}-\d\d-\d\dT[\d:.]+Z?/g, 'TIME')
      .replace(/"(requestId|traceId|correlationId|path|serverTime|nextCursor|sig|expiresAt)":"[^"]*"/g, '"$1":""');
    for (const route of surface.readRoutes()) {
      // Platform totals for the platform's own admin, floored; and the machine's own health.
      // An account's own export is limited to a few a day, and the delivery backlog is the machine's own queue.
      if (/^\/(analytics|health|metrics|ready)|\/export$|^\/audit\/delivery$/.test(route) && route !== '/genealogy/export') continue;
      const count = (route.match(/:\w+/g) ?? []).length;
      const query = surface.queries(route).replace(/Zal/g, 'Madeup');
      for (const values of !count ? [[]] : things.map((thing) => Array(count).fill(thing))) {
        let n = 0;
        const url = route.replace(/:\w+/g, () => values[n++]) + (query && `?${query}`);
        urls.push(url);
      }
    }
    // Several at a time: one after another took this test to its limit of fifteen minutes.
    const read = async (url: string) => {
      const answer = await t.call(who, 'get', url);
      out[url] = `${answer.status} ${steady(JSON.stringify(answer.body) + (answer.body && Object.keys(answer.body).length ? '' : answer.text ?? ''))}`;
    };
    const waiting = [...urls];
    await Promise.all(Array.from({ length: 6 }, async () => {
      for (let url = waiting.shift(); url; url = waiting.shift()) await read(url);
    }));
    for (const [name, url, body] of [
      ['audience', '/calendar/events/preview', { audienceScope: 'FAMILY' }],
      ['notice', '/notifications/broadcasts/preview', { scope: 'ALL', familyId: t.family }],
      ['notice by branch', '/notifications/broadcasts/preview', { scope: 'BRANCH', branchId: t.branch }],
      ['notice by generation', '/notifications/broadcasts/preview', { scope: 'GENERATION', generation: 3, branchId: t.branch }],
    ] as const) {
      const answer = await t.call(who, 'post', url, body);
      out[name] = `${answer.status} ${steady(JSON.stringify(answer.body)).replace(/"previewId":"[^"]*"/, '')}`;
    }
    return out;
  };
  const changed = (before: Record<string, string>, after: Record<string, string>) => Object.keys(before)
    .filter((url) => before[url] !== after[url])
    .map((url) => {
      let at = 0;
      while (before[url][at] === after[url][at]) at++;
      return `${url}\n    was ${before[url].slice(Math.max(0, at - 60), at + 80)}\n    now ${after[url].slice(Math.max(0, at - 60), at + 80)}`;
    });

  const addInside = async () => {
    const { db, p, branch } = t;
    await t.person('Prvlate', 'FEMALE', 'LIVING', '1990-01-01');
    await db.query("UPDATE persons SET birth_date_ad = (NOW() + INTERVAL '2 days' - INTERVAL '40 years')::date, gotra = 'PrvGotra' WHERE id = $1", [p.Prvlate]);
    await t.parent('Prvuncle', 'Prvlate');
    const late = await t.signIn('Prvlate');
    await db.query('INSERT INTO chat_participants(conversation_id, user_id) VALUES($1, $2)', [group, late.userId]);
    await db.query(`INSERT INTO household_locations(owner_user_id,person_id,branch_id,title,district,municipality,approx_latitude,approx_longitude,visibility,map_consent,status)
      VALUES($1,$2,$3,'PrvLateHome','PrvDistrict','PrvTown',28.2,83.9,'PUBLIC_AGGREGATE',TRUE,'PENDING')`, [late.userId, p.Prvlate, branch]);
    const post = (await t.must(late, 'post', '/community/posts', { title: 'PrvLatePost', content: 'PrvLateContent', category: 'DISCUSSION' })).id;
    await db.query("UPDATE community_posts SET status='PUBLISHED' WHERE id=$1", [post]);
    await t.must(late, 'post', '/calendar/events', { title: 'PrvLateEvent', eventType: 'GENERAL_EVENT', audienceScope: 'COMMUNITY',
      startsAt: new Date(Date.now() + 4 * 86_400_000).toISOString(), reminderOffsets: [] });
    await t.must(late, 'post', '/change-requests', { type: 'ADD_CHILD', targetPersonId: p.Prvlate, reason: 'PrvReason', proposedChanges: { primaryNameEnglish: 'PrvLateBaby Madeup' } });
    await db.query(`INSERT INTO profile_claims(target_person_id,claimant_user_id,status,relationship_description,statement_of_truth)
      VALUES($1,$2,'PENDING_TIER1','PrvClaimWords',TRUE)`, [p.Prvlate, claimant]);
    await t.person('Prvgrown', 'MALE', 'LIVING', '1985-01-01');
    await t.parent('Prvuncle', 'Prvgrown');
    await t.person('Prvbaby', 'MALE', 'LIVING', '2015-01-01');
    await t.parent('Prvlate', 'Prvbaby');
    await db.query("INSERT INTO duplicate_candidates(person_a_id,person_b_id,confidence_score,detection_signals) VALUES($1,$2,0.8,'{}')", [p.Prvlate, p.Prvbaby].sort());
  };

  beforeAll(async () => {
    t = await branchFamily('family_branches_counts');
    await t.f.app.listen(0); // One open door for all: many requests at once need it.
    surface = readSurface(() => t as never, UNKNOWN);
    (t as unknown as { A: unknown }).A = { father: t.p.Pokowner, grandfather: t.p.Harka };
    ({ dharan } = await t.branches());
    for (const name of ['Prvadmin', 'Prvtwo']) await t.must(t.who.Pokowner, 'post', `/family-branches/${dharan}/admins`, { personId: t.p[name] });
    group = (await t.must(t.who.Pokowner, 'post', '/chat/conversations', { type: 'GROUP', title: 'PokGroup', memberPersonIds: [t.p.Poksis, t.p.Prvadmin] })).id;
    // The owner's own gathering, with somebody of the branch already invited before it was made private.
    gathering = (await t.must(t.who.Pokowner, 'post', '/calendar/events', { title: 'PokGathering', eventType: 'GENERAL_EVENT', audienceScope: 'INVITED_ONLY',
      startsAt: new Date(Date.now() + 6 * 86_400_000).toISOString(), reminderOffsets: [], invitedUserIds: [t.who.Poksis.userId, t.who.Prvtwo.userId] })).id;
    claimant = await t.f.account(null);
    await t.must(t.who.Prvadmin, 'post', `/family-branches/${dharan}/privacy`, { private: true });
    things.push(dharan, t.family, t.branch, group, gathering, t.p.Topgrand, t.p.Pokowner, t.p.Dambar, t.who.Poksis.userId);
    // The platform's own admin: an account of the first family with the highest role.
    const top = await t.f.member('Zalchief Fictional');
    await t.db.query('INSERT INTO user_roles(user_id,role) VALUES($1,$2)', [top.userId, Role.SUPER_ADMIN]);
    chief = { ...top, token: await t.f.token(top.userId) };
    process.env.FAMILIES_START_ENABLED = 'true';
  }, 240000);
  afterAll(async () => { delete process.env.FAMILIES_START_ENABLED; await t?.close(); });

  it('a host outside counts only those invited whom they may see', async () => {
    const event = await t.must(t.who.Pokowner, 'get', `/calendar/events/${gathering}`);
    expect(event.rsvpCounts).toEqual({ going: 0, maybe: 0, declined: 0, awaiting: 1 });
    const answers = JSON.stringify([event, await t.must(t.who.Pokowner, 'get', `/calendar/events/${gathering}/roster`)]);
    expect(answers).not.toMatch(/Prv/);
    expect(answers).not.toMatch(/"(total|recipientCount|awaiting)":[2-9]/);
  });

  it("a host's edit of the guest list never drops somebody they are not shown", async () => {
    const { version } = await t.must(t.who.Pokowner, 'get', `/calendar/events/${gathering}`);
    await t.must(t.who.Pokowner, 'patch', `/calendar/events/${gathering}`, { version, invitedUserIds: [t.who.Poksis.userId] });
    const kept = await t.db.query('SELECT 1 FROM event_invitations WHERE event_id = $1 AND invited_user_id = $2 AND revoked_at IS NULL', [gathering, t.who.Prvtwo.userId]);
    expect(kept.rows).toHaveLength(1);
  });

  it('for the owner, the other branch and the platform admin', async () => {
    const viewers = { owner: t.who.Pokowner, other: t.who.Poksis, chief };
    const before: Record<string, Record<string, string>> = {};
    for (const [name, who] of Object.entries(viewers)) before[name] = await readAll(who);
    await addInside();
    const found: Record<string, string[]> = {};
    for (const [name, who] of Object.entries(viewers)) {
      const diff = changed(before[name], await readAll(who));
      if (diff.length) found[name] = diff;
    }
    expect(found).toEqual({});
    // The platform's admin sees of another family's private branch what they see of any other family: nothing.
    expect(JSON.stringify(Object.values(before.chief))).not.toMatch(/Prv|Dharan/);
  }, 900000);
});
