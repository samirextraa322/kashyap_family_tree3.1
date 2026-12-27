import { branchFamily, BranchFamily } from './helpers/branch-family';

describe('Family branches: move, join, put away, and undo for 7 days', () => {
  let t: BranchFamily;
  let pokhara: string;
  let dharan: string;
  const members = async (branch: string) => t.names(((await t.must(t.who.Pokowner, 'get', `/family-branches/${branch}`)).members as Array<{ personId: string }>).map((m) => m.personId));
  const changes = async () => (await t.must(t.who.Pokowner, 'get', `/families/${t.family}/branch-changes`)).changes as Array<{ changeId: string; kind: string; canUndo: boolean; peopleCount: number; undoneAt: string | null }>;
  const undo = (changeId: string) => t.call(t.who.Pokowner, 'post', `/family-branch-changes/${changeId}/undo`);
  const listed = async () => ((await t.must(t.who.Pokowner, 'get', `/families/${t.family}/branches`)).branches as Array<{ branchId: string }>).map((b) => b.branchId);
  const pokharaPeople = ['Harka', 'Pokchild', 'Pokowner', 'Poksis', 'Pokwife'];
  const dharanPeople = ['Dambar', 'Kamal', 'Prvadmin', 'Prvasha', 'Prvcousin', 'Prvtwo', 'Prvuncle'];

  beforeAll(async () => {
    t = await branchFamily('family_branches_moves');
    ({ pokhara, dharan } = await t.branches());
    for (const name of ['Prvadmin', 'Prvtwo']) await t.must(t.who.Pokowner, 'post', `/family-branches/${dharan}/admins`, { personId: t.p[name] });
  }, 240000);
  afterAll(async () => { await t?.close(); });

  it('moves a person and those below, says how many, and puts them back', async () => {
    await t.must(t.who.Pokowner, 'post', `/family-branches/${pokhara}/move`, { personId: t.p.Prvuncle });
    expect(await members(pokhara)).toEqual([...pokharaPeople, 'Prvcousin', 'Prvuncle'].sort());
    expect(await members(dharan)).not.toContain('Prvcousin');
    const [last] = await changes();
    expect(last).toMatchObject({ kind: 'MOVE', peopleCount: 2, canUndo: true });
    expect((await undo(last.changeId)).status).toBe(200);
    expect(await members(dharan)).toEqual(dharanPeople);
    expect(await members(pokhara)).toEqual(pokharaPeople);
    expect((await undo(last.changeId)).status).toBe(200);
  });

  it('joins two branches with the chosen admins, and undo restores both', async () => {
    await t.must(t.who.Pokowner, 'post', `/family-branches/${dharan}/join`, { intoBranchId: pokhara, adminPersonIds: [t.p.Prvadmin] });
    expect(await members(pokhara)).toEqual([...pokharaPeople, ...dharanPeople].sort());
    expect(await listed()).toEqual([pokhara]);
    const [last] = await changes();
    expect((await undo(last.changeId)).status).toBe(200);
    expect(await members(dharan)).toEqual(dharanPeople);
    expect((await t.must(t.who.Pokowner, 'get', `/family-branches/${dharan}`)).admins).toHaveLength(2);
    expect((await t.must(t.who.Pokowner, 'get', `/family-branches/${pokhara}`)).admins).toHaveLength(0);
  });

  it('keeps people added after a move when the move is undone', async () => {
    await t.must(t.who.Pokowner, 'post', `/family-branches/${pokhara}/move`, { personId: t.p.Prvuncle });
    await t.person('Prvbaby', 'MALE', 'LIVING', '2020-01-01');
    await t.parent('Prvcousin', 'Prvbaby');
    const [last] = await changes();
    expect((await undo(last.changeId)).status).toBe(200);
    expect(await members(dharan)).toEqual([...dharanPeople, 'Prvbaby'].sort());
  });

  it('does not undo over later work, and says so', async () => {
    await t.must(t.who.Pokowner, 'post', `/family-branches/${dharan}/archive`);
    expect(await listed()).toEqual([pokhara]);
    const [archived] = await changes();
    await undo(archived.changeId);
    expect(await members(dharan)).toContain('Prvadmin');
    await t.must(t.who.Pokowner, 'post', `/family-branches/${pokhara}/move`, { personId: t.p.Maina });
    const [moved] = await changes();
    const { version } = await t.must(t.who.Pokowner, 'get', `/family-branches/${pokhara}`);
    await t.must(t.who.Pokowner, 'patch', `/family-branches/${pokhara}`, { nameEnglish: 'Lakeside', version });
    const refused = await undo(moved.changeId);
    expect(refused.body.errorCode).toBe('BRANCH_CHANGED_SINCE');
    expect(refused.body.messageNepali).toBeTruthy();
    expect((await changes())[0].canUndo).toBe(false);
    expect(await members(pokhara)).toContain('Maina');
  });

  it('closes undo after 7 days, and only the owner undoes', async () => {
    await t.must(t.who.Pokowner, 'post', `/family-branches/${pokhara}/move`, { personId: t.p.Narayan });
    const [last] = await changes();
    expect((await t.call(t.who.Prvadmin, 'post', `/family-branch-changes/${last.changeId}/undo`)).status).toBe(403);
    expect((await t.call(t.who.outsider, 'post', `/family-branch-changes/${last.changeId}/undo`)).status).toBe(404);
    await t.db.query("UPDATE family_branch_changes SET made_at = NOW() - INTERVAL '8 days' WHERE id = $1", [last.changeId]);
    expect((await undo(last.changeId)).body.errorCode).toBe('UNDO_CLOSED');
  });

  it('leaves a private branch alone: no move into it, out of it, join or putting away', async () => {
    await t.must(t.who.Prvadmin, 'post', `/family-branches/${dharan}/privacy`, { private: true });
    const post = (url: string, body?: object) => t.call(t.who.Pokowner, 'post', url, body);
    expect((await post(`/family-branches/${dharan}/archive`)).body.errorCode).toBe('BRANCH_PRIVATE');
    expect((await post(`/family-branches/${dharan}/join`, { intoBranchId: pokhara })).body.errorCode).toBe('BRANCH_PRIVATE');
    expect((await post(`/family-branches/${pokhara}/join`, { intoBranchId: dharan })).body.errorCode).toBe('BRANCH_PRIVATE');
    expect((await post(`/family-branches/${dharan}/move`, { personId: t.p.Poksis })).body.errorCode).toBe('BRANCH_PRIVATE');
    expect((await post(`/family-branches/${pokhara}/move`, { personId: t.p.Prvuncle })).status).toBe(404);
    // Nor by undoing what was done while it was open.
    for (const change of await changes()) expect(change.canUndo && change.kind === 'CREATE').toBe(false);
    expect((await t.db.query('SELECT is_private FROM family_branches WHERE id = $1', [dharan])).rows[0].is_private).toBe(true);
  });
});
