import { branchFamily, BranchFamily } from './helpers/branch-family';

describe('A private branch with no admin left', () => {
  let t: BranchFamily;
  let dharan: string;
  const url = (tail = '') => `/family-branches/${dharan}/admin-offers${tail}`;

  beforeAll(async () => {
    t = await branchFamily('family_branches_rescue');
    ({ dharan } = await t.branches());
    await t.must(t.who.Pokowner, 'post', `/family-branches/${dharan}/admins`, { personId: t.p.Prvadmin });
    await t.must(t.who.Prvadmin, 'post', `/family-branches/${dharan}/privacy`, { private: true });
  }, 240000);
  afterAll(async () => { await t?.close(); });

  it('while it has one, the owner can neither see offers nor make an admin', async () => {
    expect((await t.call(t.who.Pokowner, 'get', url())).body.errorCode).toBe('BRANCH_HAS_ADMIN');
    expect((await t.call(t.who.Prvcousin, 'post', url())).body.errorCode).toBe('BRANCH_HAS_ADMIN');
    expect((await t.call(t.who.Pokowner, 'post', `/family-branches/${dharan}/admins`, { personId: t.p.Prvcousin })).status).toBe(403);
  });

  it('a member offers, the owner appoints by name without seeing inside, and everybody is told', async () => {
    await t.must(t.who.Prvadmin, 'delete', `/family-branches/${dharan}/admins/${t.p.Prvadmin}`);
    expect((await t.must(t.who.Prvcousin, 'get', `/family-branches/${dharan}`)).canOfferToLookAfter).toBe(true);
    expect((await t.call(t.who.Pokowner, 'post', `/family-branches/${dharan}/admins`, { personId: t.p.Prvcousin })).status).toBe(403);
    expect((await t.call(t.who.Poksis, 'post', url())).status).toBe(403);
    expect((await t.call(t.who.outsider, 'post', url())).status).toBe(404);
    await t.must(t.who.Prvcousin, 'post', url());
    expect((await t.call(t.who.Poksis, 'get', url())).status).toBe(403);
    const { offers } = await t.must(t.who.Pokowner, 'get', url());
    expect(offers).toEqual([{ offerId: expect.any(String), nameNepali: 'Prvcousin Madeup', nameEnglish: 'Prvcousin Madeup', offeredAt: expect.any(String) }]);
    const view = await t.must(t.who.Pokowner, 'post', url(`/${offers[0].offerId}/accept`));
    expect(view).toMatchObject({ members: [], peopleCount: null, isMember: false, isAdmin: false });
    expect((await t.must(t.who.Prvcousin, 'get', `/family-branches/${dharan}`)).isAdmin).toBe(true);
    expect((await t.call(t.who.Pokowner, 'get', `/genealogy/people/${t.p.Prvcousin}`)).status).toBe(404);
    const told = (await t.db.query("SELECT new_value->'recipientIds' AS ids FROM audit_outbox WHERE action = 'FAMILY_BRANCH_NEW_ADMIN'")).rows[0].ids;
    for (const name of ['Prvadmin', 'Prvtwo', 'Prvasha', 'Prvcousin', 'Kamal']) expect(told).toContain(t.who[name].userId);
  });
});
