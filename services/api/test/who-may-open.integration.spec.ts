import { randomUUID } from 'crypto';
import { Role } from '@kashyap/contracts';
import { NotificationFollowsService } from '../src/modules/notifications/notification-follows.service';
import { branchFamily, BranchFamily } from './helpers/branch-family';
import { startedFamilies, StartedFamilies } from './helpers/started-families';

/**
 * NEXT-87: a follow tells exactly those who may open the person's page. The measure is each follower's own request
 * for that page, with every rule that stands before it. Every name is made up.
 */
type Follower = { name: string; userId: string; token: string };
type Http = (who: { token: string }, method: 'get', url: string) => PromiseLike<{ status: number; body: any }>;

async function compare(db: BranchFamily['db'], follows: NotificationFollowsService, call: Http, followers: Follower[], targets: Record<string, string>) {
  const differences: string[] = [];
  const opened = new Set<string>(), refused = new Set<string>();
  for (const [target, personId] of Object.entries(targets)) {
    await db.query('DELETE FROM notification_follows');
    for (const who of followers) {
      await db.query(`INSERT INTO notification_follows(user_id,target_type,target_key,person_id) VALUES($1,'PERSON',$2::text,$2::uuid)`, [who.userId, personId]);
    }
    const told = new Set(await follows.recipientsForPerson(personId));
    for (const who of followers) {
      const page = await call(who, 'get', `/genealogy/people/${personId}`);
      const may = page.status === 200 && !page.body.nameOnly;
      (may ? opened : refused).add(who.name);
      // Their own list: the row is there to be ended, named only where the page answers, linked only where it opens.
      if (page.status !== 401 && page.status !== 403) {
        const list = await call(who, 'get', '/notifications/follows?limit=50');
        const rows = list.body.items ?? [];
        const shown = `${rows.length} row, ${rows[0]?.personName ? 'named' : 'no name'}, ${rows[0]?.personId ? 'linked' : 'no link'}`;
        const wanted = `1 row, ${page.status === 200 ? 'named' : 'no name'}, ${may ? 'linked' : 'no link'}`;
        if (shown !== wanted) differences.push(`${who.name} -> ${target}: list has ${shown}; wanted ${wanted}`);
      }
      if (may !== told.has(who.userId)) differences.push(`${who.name} -> ${target}: page ${may ? 'open' : 'closed'}, ${told.has(who.userId) ? 'told' : 'not told'}`);
    }
  }
  return { differences, opened, refused };
}

describe('NEXT-87: who a follow tells, inside a family with a private branch and next to another family', () => {
  let t: BranchFamily;
  let follows: NotificationFollowsService;
  const followers: Follower[] = [];

  beforeAll(async () => {
    t = await branchFamily('who_may_open');
    follows = t.f.moduleRef.get(NotificationFollowsService);
    const { dharan } = await t.branches();
    await t.db.query('UPDATE family_branches SET is_private=TRUE WHERE id=$1', [dharan]);
    // A child, and somebody far down a line of their own.
    await t.person('Pokminor', 'MALE', 'LIVING', '2018-01-01');
    await t.parent('Pokchild', 'Pokminor');
    for (const [name, above] of [['Far1', 'Narayan'], ['Far2', 'Far1'], ['Far3', 'Far2'], ['Far4', 'Far3']]) {
      await t.person(name);
      await t.parent(above, name);
    }
    for (const [name, who] of Object.entries(t.who)) followers.push({ name, userId: who.userId, token: who.token });
    followers.push({ name: 'Far4', ...await t.signIn('Far4') });
    /** An account of this family with one role, beside or instead of being a member. */
    const holding = async (name: string, role: Role, member = false) => {
      await t.person(name);
      const userId = await t.f.account(null, Role.REGISTERED_USER);
      await t.f.link(userId, t.p[name]);
      await t.db.query('INSERT INTO family_memberships(account_id,family_id,person_id) VALUES($1,$2,$3)', [userId, t.family, t.p[name]]);
      await t.db.query('INSERT INTO user_roles(user_id,role,branch_id) VALUES($1,$2,$3)', [userId, role, t.branch]);
      if (member) await t.db.query('INSERT INTO user_roles(user_id,role,branch_id) VALUES($1,$2,$3)', [userId, Role.VERIFIED_MEMBER, t.branch]);
      followers.push({ name, userId, token: await t.f.token(userId) });
    };
    await holding('Mainadmin', Role.SUPER_ADMIN);
    await holding('Centraladmin', Role.CENTRAL_ADMIN);
    await holding('Branchadmin', Role.BRANCH_ADMIN, true);
    await holding('Historian', Role.CULTURAL_HISTORIAN);
    // A cousin of Pokchild whose account is not a verified member's: close family only.
    await t.parent('Poksis', 'Historian');
    await holding('Suspended', Role.VERIFIED_MEMBER);
    await holding('Deleted', Role.VERIFIED_MEMBER);
    await t.db.query("UPDATE user_accounts SET is_suspended=TRUE WHERE id=$1", [followers.find((f) => f.name === 'Suspended')!.userId]);
    await t.db.query("UPDATE user_accounts SET deleted_at=NOW() WHERE id=$1", [followers.find((f) => f.name === 'Deleted')!.userId]);
  }, 240000);
  afterAll(async () => { await t?.close(); });

  it('answers as each follower’s own page does, whatever the person chose', async () => {
    const targets = Object.fromEntries(['Pokchild', 'Pokminor', 'Prvcousin', 'Prvadmin', 'Dambar', 'Harka', 'Narayan', 'Far4'].map((name) => [name, t.p[name]]));
    for (const visibility of ['PUBLIC', 'VERIFIED_COMMUNITY', 'IMMEDIATE_FAMILY', 'PRIVATE']) {
      await t.db.query('UPDATE persons SET profile_visibility=$2, show_in_family_line=TRUE WHERE id=ANY($1::uuid[])', [Object.values(targets), visibility]);
      const { differences, opened, refused } = await compare(t.db, follows, t.call, followers, targets);
      expect([visibility, differences]).toEqual([visibility, []]);
      // It means something only if pages were both opened and refused.
      expect(opened.size).toBeGreaterThan(0);
      expect([...refused]).toEqual(expect.arrayContaining(['Suspended', 'Deleted']));
    }
  }, 240000);
});

describe('NEXT-87: who a follow tells between two connected families', () => {
  const before = process.env.FAMILIES_CONNECT_ENABLED;
  let t: StartedFamilies;
  let follows: NotificationFollowsService;
  const followers: Follower[] = [];
  let targets: Record<string, string>;

  beforeAll(async () => {
    process.env.FAMILIES_CONNECT_ENABLED = 'true';
    t = await startedFamilies('who_may_open_joined');
    follows = t.f.moduleRef.get(NotificationFollowsService);
    const A = await t.start('Sita Zalkul'), B = await t.start('Bikram Bemrai'), C = await t.start('Carl Dorvan');
    await t.db.query("UPDATE persons SET gender='FEMALE' WHERE id=$1", [A.who.personId]);
    const married = (a: string, b: string) => t.db.query(
      "INSERT INTO spouse_links (person_id, spouse_id, status, confidence, family_id) SELECT $1, $2, 'CURRENT', 'VERIFIED', family_id FROM persons WHERE id = $1", [a, b]);
    await married(A.who.personId, await t.person(A.branch, 'Bikram Bemrai'));
    await married(B.who.personId, await t.person(B.branch, 'Sita Zalkul', '1980-01-01', 'FEMALE'));
    const asked = await t.must(A.who, 'post', '/family-connections', {});
    await t.must(B.who, 'post', '/family-connections/answer', { code: asked.code, accept: true });
    await t.must(A.who, 'post', `/family-connections/${asked.connectionId}/confirm`, { same: true });
    await t.db.query("UPDATE family_connections SET opens_at = CURRENT_TIMESTAMP - INTERVAL '1 second' WHERE status = 'ANSWERED'");
    const aunt = await t.member(A.branch, 'Gita Zalkul'), cousin = await t.member(B.branch, 'Sano Bemrai');
    for (const [name, who] of Object.entries({ sita: A.who, bikram: B.who, outsider: C.who, zalMember: aunt, bemMember: cousin })) {
      followers.push({ name, userId: who.userId, token: who.token });
    }
    const parent = await t.person(B.branch, 'Buwa Bemrai', '1950-01-01');
    await t.parent(parent, B.who.personId);
    targets = { sita: A.who.personId, bikram: B.who.personId, bikramsParent: parent, bemMember: cousin.personId, zalMember: aunt.personId };
  }, 240000);
  afterAll(async () => {
    await t?.close();
    if (before === undefined) delete process.env.FAMILIES_CONNECT_ENABLED; else process.env.FAMILIES_CONNECT_ENABLED = before;
  });

  it('opens to those the marriage reaches and to no one else of the other family', async () => {
    for (const visibility of ['PUBLIC', 'VERIFIED_COMMUNITY', 'PRIVATE']) {
      await t.db.query('UPDATE persons SET profile_visibility=$2 WHERE id=ANY($1::uuid[])', [Object.values(targets), visibility]);
      const { differences, opened } = await compare(t.db, follows, t.call, followers, targets);
      expect([visibility, differences]).toEqual([visibility, []]);
      expect([...opened]).toEqual(expect.arrayContaining(['sita', 'bikram']));
    }
    // The marriage did reach across, and did not reach this one.
    await t.db.query("UPDATE persons SET profile_visibility='VERIFIED_COMMUNITY' WHERE id=$1", [targets.bikram]);
    expect((await t.call(followers[0], 'get', `/genealogy/people/${targets.bikram}`)).status).toBe(200);
    expect((await t.call(followers[2], 'get', `/genealogy/people/${targets.bikram}`)).status).toBe(404);
  }, 240000);
});
