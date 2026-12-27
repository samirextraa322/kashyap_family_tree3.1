import { branchHidden } from '../src/database/repositories/branch-wall';
import { branchFamily, BranchFamily } from './helpers/branch-family';

describe('Family branches: made from an ancestor, kept up to date by themselves', () => {
  let t: BranchFamily;
  let pokhara: string;
  let dharan: string;
  const members = async (branch: string) => t.names(((await t.must(t.who.Pokowner, 'get', `/family-branches/${branch}`)).members as Array<{ personId: string }>).map((m) => m.personId));

  beforeAll(async () => { t = await branchFamily('family_branches'); }, 240000);
  afterAll(async () => { await t?.close(); });

  it('a family starts without any', async () => {
    expect((await t.must(t.who.Pokowner, 'get', `/families/${t.family}/branches`))).toMatchObject({ branches: [], canCreate: true });
    expect((await t.must(t.who.Poksis, 'get', `/families/${t.family}/branches`)).canCreate).toBe(false);
  });

  it('says how many a branch would hold without making it', async () => {
    const preview = await t.must(t.who.Pokowner, 'post', `/families/${t.family}/branches/preview`, { personId: t.p.Dambar });
    expect(preview.peopleCount).toBe(7);
    expect(preview.byChild.find((c: { personId: string }) => c.personId === t.p.Prvuncle).peopleCount).toBe(2);
    expect((await t.db.query('SELECT count(*)::int AS n FROM family_branches')).rows[0].n).toBe(0);
  });

  it('holds everybody below the ancestor with their spouses', async () => {
    ({ pokhara, dharan } = await t.branches());
    expect(await members(pokhara)).toEqual(['Harka', 'Pokchild', 'Pokowner', 'Poksis', 'Pokwife']);
    expect(await members(dharan)).toEqual(['Dambar', 'Kamal', 'Prvadmin', 'Prvasha', 'Prvcousin', 'Prvtwo', 'Prvuncle']);
  });

  it('takes in somebody added later', async () => {
    await t.person('Pokgrandchild', 'MALE', 'LIVING', '2015-01-01');
    await t.parent('Pokchild', 'Pokgrandchild');
    expect(await members(pokhara)).toContain('Pokgrandchild');
  });

  it('a married-in spouse with a branch of their own by descent stays in that one', async () => {
    await t.marry('Poksis', 'Prvadmin');
    expect(await members(pokhara)).not.toContain('Prvadmin');
    expect(await members(dharan)).not.toContain('Poksis');
    await t.db.query('DELETE FROM spouse_links WHERE person_id = $1', [t.p.Poksis]);
  });

  it('only the owner makes and renames, from somebody with children, once', async () => {
    const url = `/families/${t.family}/branches`;
    expect((await t.call(t.who.Poksis, 'post', url, { personId: t.p.Narayan, nameEnglish: 'Mine' })).status).toBe(403);
    expect((await t.call(t.who.outsider, 'post', url, { personId: t.p.Narayan, nameEnglish: 'Mine' })).status).toBe(404);
    expect((await t.call(t.who.outsider, 'get', url)).status).toBe(404);
    expect((await t.call(t.who.outsider, 'get', `/family-branches/${dharan}`)).status).toBe(404);
    expect((await t.call(t.who.Pokowner, 'post', url, { personId: t.p.Maina, nameEnglish: 'Nobody' })).body.errorCode).toBe('BRANCH_NEEDS_DESCENDANTS');
    expect((await t.call(t.who.Pokowner, 'post', url, { personId: t.p.Harka, nameEnglish: 'Again' })).body.errorCode).toBe('BRANCH_STARTS_THERE');
    expect((await t.call(t.who.Poksis, 'patch', `/family-branches/${pokhara}`, { nameEnglish: 'Mine', version: 1 })).status).toBe(403);
    expect((await t.must(t.who.Pokowner, 'patch', `/family-branches/${pokhara}`, { nameEnglish: 'Lakeside', version: 1 })).nameEnglish).toBe('Lakeside');
    expect((await t.call(t.who.Pokowner, 'patch', `/family-branches/${pokhara}`, { nameEnglish: 'Old', version: 1 })).body.errorCode).toBe('BRANCH_CHANGED');
  });

  it('changes nothing for anybody while no branch is private', async () => {
    expect(await branchHidden(t.db, t.who.Poksis.userId)).toEqual({ persons: [], accounts: [] });
  });

  it('does not exist while switched off, and the capabilities say so', async () => {
    expect((await t.must(t.who.Poksis, 'get', '/capabilities')).familyBranches).toBe(true);
    process.env.FAMILY_BRANCHES_ENABLED = 'false';
    try {
      expect((await t.must(t.who.Poksis, 'get', '/capabilities')).familyBranches).toBe(false);
      expect((await t.call(t.who.Pokowner, 'get', `/families/${t.family}/branches`)).status).toBe(404);
      expect((await t.call(t.who.Pokowner, 'get', `/family-branches/${dharan}`)).status).toBe(404);
    } finally { process.env.FAMILY_BRANCHES_ENABLED = 'true'; }
  });

  const told = async (action: string) => t.names((await t.db.query(
    `SELECT m.person_id FROM audit_outbox o CROSS JOIN LATERAL jsonb_array_elements_text(o.new_value->'recipientIds') AS r(id)
       JOIN family_memberships m ON m.account_id = r.id::uuid WHERE o.action = $1`, [action])).rows.map((r) => r.person_id));

  it('the owner chooses admins among the branch’s own people, and two are wished for', async () => {
    const admins = `/family-branches/${dharan}/admins`;
    expect((await t.must(t.who.Pokowner, 'post', admins, { personId: t.p.Prvadmin })).needsSecondAdmin).toBe(true);
    expect((await t.call(t.who.Pokowner, 'post', admins, { personId: t.p.Poksis })).body.errorCode).toBe('NOT_A_BRANCH_MEMBER');
    expect((await t.call(t.who.Pokowner, 'post', admins, { personId: t.p.Prvuncle })).body.errorCode).toBe('NOT_A_BRANCH_MEMBER');
    expect((await t.call(t.who.Poksis, 'post', admins, { personId: t.p.Prvtwo })).status).toBe(403);
    expect((await t.call(t.who.Prvadmin, 'post', admins, { personId: t.p.Prvtwo })).status).toBe(403);
    const two = await t.must(t.who.Pokowner, 'post', admins, { personId: t.p.Prvtwo });
    expect(two).toMatchObject({ needsSecondAdmin: false, isAdmin: false });
    expect(two.admins).toHaveLength(2);
    expect((await t.must(t.who.Prvadmin, 'get', `/family-branches/${dharan}`)).isAdmin).toBe(true);
    expect(await told('FAMILY_BRANCH_ADMIN_ADDED')).toEqual(['Prvadmin', 'Prvtwo']);
  });

  it('an admin can step down; nobody else’s place is theirs to take', async () => {
    const url = `/family-branches/${dharan}/admins/`;
    expect((await t.call(t.who.Prvadmin, 'delete', url + t.p.Prvtwo)).status).toBe(403);
    expect((await t.must(t.who.Prvtwo, 'delete', url + t.p.Prvtwo)).needsSecondAdmin).toBe(true);
    await t.must(t.who.Pokowner, 'post', `/family-branches/${dharan}/admins`, { personId: t.p.Prvtwo });
  });
});
