import { hiddenEventHostsSql } from '../src/database/repositories/branch-wall';
import { eventVisibility, eventViewableOrSuperAdmin } from '../src/modules/calendar';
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
      const query = route === '/calendar/period'
        ? 'source=AD&view=MONTH&date=2027-01-02'
        : surface.queries(route).replace(/Zal/g, 'Madeup');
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
    const privateEvent = await t.must(late, 'post', '/calendar/events', { title: 'PrvLateEvent', eventType: 'GENERAL_EVENT', audienceScope: 'COMMUNITY',
      startsAt: new Date(Date.now() + 4 * 86_400_000).toISOString(), reminderOffsets: [] });
    // Always exercise the month boundary that exposed the count leak, regardless of today's date.
    await db.query("UPDATE calendar_events SET starts_at='2026-12-31T20:30:00Z' WHERE id=$1", [privateEvent.id]);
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

  it('private event counts and pages agree on a fixed Nepal year boundary', async () => {
    const routes = ['DAY', 'MONTH', 'AGENDA'].map(view =>
      `/calendar/period?source=AD&view=${view}&date=2027-01-01`);
    const readers = [t.who.Pokowner, t.who.Poksis, chief];
    const before = await Promise.all(readers.map(who => Promise.all(routes.map(url => t.must(who, 'get', url)))));
    const event = await t.must(t.who.Prvadmin, 'post', '/calendar/events', {
      title: 'PrvBoundaryEvent', eventType: 'GENERAL_EVENT', audienceScope: 'COMMUNITY',
      startsAt: new Date(Date.now() + 4 * 86_400_000).toISOString(), reminderOffsets: [],
    });
    await t.db.query("UPDATE calendar_events SET starts_at='2026-12-31T20:30:00Z' WHERE id=$1", [event.id]);
    for (const [i, who] of readers.entries()) {
      // Check eligibility before the HTTP wall can prune entries: the same predicate feeds
      // calendar pages, Home's event list and reminder/delivery rosters.
      const eligible = await t.db.query(`SELECT e.id FROM calendar_events e JOIN user_accounts u ON u.id=$2
        WHERE e.id=$1 AND ${eventViewableOrSuperAdmin()}`, [event.id, who.userId]);
      expect(eligible.rows).toEqual([]);
      for (const [j, url] of routes.entries()) {
        expect(await t.must(who, 'get', url)).toEqual(before[i][j]);
      }
      for (const url of ['/calendar/events', '/calendar/browse', `/calendar/events/${event.id}`]) {
        const answer = await t.call(who, 'get', url);
        expect(JSON.stringify(answer.body)).not.toContain('PrvBoundaryEvent');
      }
    }
    const inside = await t.must(t.who.Prvadmin, 'get', routes[0]);
    expect(inside.items.some((item: { id: string }) => item.id === event.id)).toBe(true);
    expect(inside.days.find((day: { date: string }) => day.date === '2027-01-01').count).toBeGreaterThan(0);
  });

  it('NEXT-51 walks the branch graph once per page or roster and zero times without private branches', async () => {
    interface Plan { 'Node Type': string; 'Actual Loops': number; 'Function Name'?: string; Plans?: Plan[] }
    const walks = (plan: Plan): number =>
      (plan['Function Name'] === 'calendar_hidden_event_hosts' ? plan['Actual Loops'] : 0) +
      (plan.Plans ?? []).reduce((sum, child) => sum + walks(child), 0);
    const explain = async (query: string, params: unknown[]) => {
      const answer = await t.db.query(`EXPLAIN (ANALYZE, FORMAT JSON) ${query}`, params);
      const plan = answer.rows[0]['QUERY PLAN'][0].Plan as Plan;
      // NEXT-51 performance regression: the graph must not inflate the caller's
      // plan (and trigger whole-query JIT), even while a branch is private.
      expect(JSON.stringify(plan).includes('Recursive Union')).toBe(false);
      return walks(plan);
    };
    const page = `WITH events AS MATERIALIZED (SELECT e.* FROM calendar_events e CROSS JOIN generate_series(1,8))
      SELECT e.id FROM events e JOIN user_accounts u ON u.id=$1 WHERE ${eventVisibility('e','u','$1::uuid')}`;
    const roster = `SELECT u.id FROM calendar_events e CROSS JOIN user_accounts u WHERE e.id=$1 AND ${eventVisibility()}`;
    expect(await explain(page, [t.who.Poksis.userId])).toBe(1);
    expect(await explain(roster, [gathering])).toBe(1);
    await t.db.transaction(async client => {
      await client.query('SAVEPOINT no_private');
      await client.query('UPDATE family_branches SET is_private=FALSE');
      try {
        for (const [query, params] of [[page, [t.who.Poksis.userId]], [roster, [gathering]]] as const) {
          const answer = await client.query(`EXPLAIN (ANALYZE, FORMAT JSON) ${query}`, [...params]);
          expect(walks(answer.rows[0]['QUERY PLAN'][0].Plan as Plan)).toBe(0);
        }
      } finally { await client.query('ROLLBACK TO SAVEPOINT no_private'); }
    });
  });


  it('NEXT-51 uses one snapshot for the private-branch gate and hidden organizers, with no stale cache', async () => {
    const event = (await t.db.query(`INSERT INTO calendar_events(title,event_type,host_user_id,audience_scope,starts_at)
      VALUES('Fictional snapshot gathering','GENERAL_EVENT',$1,'COMMUNITY',NOW()) RETURNING id`, [t.who.Prvadmin.userId])).rows[0].id as string;
    const reader = await t.db.getClient();
    const writer = await t.db.getClient();
    const hidden = async () => (await reader.query(
      `SELECT host_id FROM (${hiddenEventHostsSql('$1::uuid')}) hidden`, [t.who.Poksis.userId],
    )).rows.map((row: { host_id: string }) => row.host_id);
    try {
      await writer.query('UPDATE family_branches SET is_private=FALSE WHERE id=$1', [dharan]);
      await reader.query('BEGIN ISOLATION LEVEL REPEATABLE READ');
      expect(await hidden()).toEqual([]); // Establish the snapshot before the change.
      await writer.query('UPDATE family_branches SET is_private=TRUE WHERE id=$1', [dharan]);
      expect(await hidden()).toEqual([]); // Same visibility as an already-started statement today.
      await reader.query('COMMIT');
      expect(await hidden()).toContain(t.who.Prvadmin.userId); // Next snapshot must see it immediately.
      await writer.query('UPDATE family_branches SET is_private=FALSE WHERE id=$1', [dharan]);
      expect(await hidden()).toEqual([]);
    } finally {
      await reader.query('ROLLBACK');
      await writer.query('UPDATE family_branches SET is_private=TRUE WHERE id=$1', [dharan]);
      reader.release();
      writer.release();
      await t.db.query('DELETE FROM calendar_events WHERE id=$1', [event]);
    }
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
