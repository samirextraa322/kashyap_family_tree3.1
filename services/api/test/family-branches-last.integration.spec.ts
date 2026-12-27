import { branchFamily, BranchFamily } from './helpers/branch-family';

/**
 * Closing the remaining items from BRANCH-HOLES-40:
 * 1. Undoing a branch created together with admins.
 */
describe('Family branches: final review items', () => {
  let t: BranchFamily;
  const changes = async () =>
    (await t.must(t.who.Pokowner, 'get', `/families/${t.family}/branch-changes`)).changes as Array<{
      changeId: string; kind: string; canUndo: boolean; undoneAt: string | null;
    }>;
  const undo = (changeId: string) => t.call(t.who.Pokowner, 'post', `/family-branch-changes/${changeId}/undo`);
  const listed = async () =>
    ((await t.must(t.who.Pokowner, 'get', `/families/${t.family}/branches`)).branches as Array<{ branchId: string }>).map((b) => b.branchId);
  const adminRows = async (branchId: string) =>
    (await t.db.query<{ account_id: string }>('SELECT account_id FROM family_branch_admins WHERE branch_id = $1', [branchId])).rows;

  beforeAll(async () => {
    t = await branchFamily('family_branches_last');
  }, 240000);
  afterAll(async () => { await t?.close(); });

  it('1a. a branch created together with admins can be undone within 7 days and clears those admins', async () => {
    const created = await t.make('Dharan branch', 'Dambar', ['Prvadmin', 'Prvtwo']);
    const branchId = created.branchId as string;
    expect(await adminRows(branchId)).toHaveLength(2);
    const [last] = await changes();
    expect(last).toMatchObject({ kind: 'CREATE', canUndo: true });
    expect((await undo(last.changeId)).status).toBe(200);
    expect(await listed()).not.toContain(branchId);
    expect(await adminRows(branchId)).toHaveLength(0);
    expect((await t.db.query('SELECT status FROM family_branches WHERE id = $1', [branchId])).rows[0].status).toBe('ARCHIVED');
  });

  it('1b. a branch created with admins refuses undo after any later change and never exposes a private branch', async () => {
    // Wait: Dambar was archived with its roots cleared, so we can create Dharan again cleanly.
    const dharan = (await t.make('Dharan branch', 'Dambar', ['Prvadmin'])).branchId as string;
    const [afterAdminAdd] = await changes();
    await t.must(t.who.Pokowner, 'post', `/family-branches/${dharan}/admins`, { personId: t.p.Prvtwo });
    expect((await changes())[0].canUndo).toBe(false);
    expect((await undo(afterAdminAdd.changeId)).body.errorCode).toBe('BRANCH_CHANGED_SINCE');

    // Removing the initial admin also blocks undo.
    const pokhara = (await t.make('Pokhara branch', 'Harka', ['Pokowner', 'Poksis'])).branchId as string;
    const pokCreate = (await changes())[0];
    expect(pokCreate.canUndo).toBe(true);
    await t.must(t.who.Pokowner, 'delete', `/family-branches/${pokhara}/admins/${t.p.Poksis}`);
    expect((await changes()).find((c) => c.changeId === pokCreate.changeId)?.canUndo).toBe(false);
    expect((await undo(pokCreate.changeId)).body.errorCode).toBe('BRANCH_CHANGED_SINCE');

    // Moving a person into the branch also blocks undo.
    await t.must(t.who.Pokowner, 'post', `/family-branches/${pokhara}/admins`, { personId: t.p.Poksis });
    const narayan = (await t.make('Narayan branch', 'Narayan', ['Kamal'])).branchId as string;
    const narCreate = (await changes())[0];
    expect(narCreate.canUndo).toBe(true);
    await t.must(t.who.Pokowner, 'post', `/family-branches/${narayan}/move`, { personId: t.p.Pokchild });
    expect((await changes()).find((c) => c.changeId === narCreate.changeId)?.canUndo).toBe(false);
    expect((await undo(narCreate.changeId)).body.errorCode).toBe('BRANCH_CHANGED_SINCE');
    // Undo the move, then join Narayan into Pokhara -> narCreate still cannot be undone.
    const [moveChange] = await changes();
    expect((await undo(moveChange.changeId)).status).toBe(200);
    await t.must(t.who.Pokowner, 'post', `/family-branches/${narayan}/join`, { intoBranchId: pokhara });
    expect((await changes()).find((c) => c.changeId === narCreate.changeId)?.canUndo).toBe(false);
    expect((await undo(narCreate.changeId)).body.errorCode).toBe('BRANCH_CHANGED_SINCE');

    // Closing Dharan blocks undo and keeps its people hidden from outsiders.
    await t.must(t.who.Prvadmin, 'post', `/family-branches/${dharan}/privacy`, { private: true });
    expect((await changes()).find((c) => c.changeId === afterAdminAdd.changeId)?.canUndo).toBe(false);
    expect((await undo(afterAdminAdd.changeId)).body.errorCode).toBe('BRANCH_CHANGED_SINCE');
    expect((await t.call(t.who.Poksis, 'get', `/genealogy/people/${t.p.Prvuncle}`)).status).toBe(404);
    expect((await t.db.query('SELECT is_private FROM family_branches WHERE id = $1', [dharan])).rows[0].is_private).toBe(true);
  });
});
