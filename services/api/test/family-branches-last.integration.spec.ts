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

  it('2. old admin offers are cleared when a branch is opened again, joined, or archived', async () => {
    const offerRows = async (branchId: string) =>
      (await t.db.query<{ id: string }>('SELECT id FROM family_branch_admin_offers WHERE branch_id = $1', [branchId])).rows;
    const insertOffer = async (branchId: string, accountId: string) =>
      t.id('INSERT INTO family_branch_admin_offers (branch_id, account_id) VALUES ($1, $2) RETURNING id', [branchId, accountId]);

    // 2a. Opened again: Dharan is currently private with Prvadmin and Prvtwo.
    const [dharanBranch] = (await t.db.query<{ id: string }>(
      "SELECT id FROM family_branches WHERE family_id = $1 AND name_english = 'Dharan branch' AND status = 'ACTIVE'", [t.family])).rows;
    const reopenOffer = await insertOffer(dharanBranch.id, t.who.Prvcousin.userId);
    await t.db.query("UPDATE family_branches SET privacy_changed_at = NOW() - INTERVAL '2 days' WHERE id = $1", [dharanBranch.id]);
    await t.must(t.who.Prvadmin, 'post', `/family-branches/${dharanBranch.id}/privacy`, { private: false });
    expect(await offerRows(dharanBranch.id)).toHaveLength(0);

    // 2b. Joined: create a fresh Narayan branch, give it a stale offer, and join into Pokhara.
    const [pokharaBranch] = (await t.db.query<{ id: string }>(
      "SELECT id FROM family_branches WHERE family_id = $1 AND name_english = 'Pokhara branch' AND status = 'ACTIVE'", [t.family])).rows;
    const narayan = (await t.make('Narayan branch two', 'Narayan', ['Kamal'])).branchId as string;
    await insertOffer(narayan, t.who.Maina.userId);
    await t.must(t.who.Pokowner, 'post', `/family-branches/${narayan}/join`, { intoBranchId: pokharaBranch.id });
    expect(await offerRows(narayan)).toHaveLength(0);

    // 2c. Archived: give Pokhara a stale offer and archive it (Dharan is open so Kamal is not moved into a private branch).
    await insertOffer(pokharaBranch.id, t.who.Poksis.userId);
    await t.must(t.who.Pokowner, 'post', `/family-branches/${pokharaBranch.id}/archive`);
    expect(await offerRows(pokharaBranch.id)).toHaveLength(0);

    // Re-closing Dharan without admins must not resurrect the old offer from 2a for acceptance.
    await t.db.query("UPDATE family_branches SET privacy_changed_at = NOW() - INTERVAL '2 days' WHERE id = $1", [dharanBranch.id]);
    await t.must(t.who.Prvadmin, 'post', `/family-branches/${dharanBranch.id}/privacy`, { private: true });
    await t.must(t.who.Prvadmin, 'delete', `/family-branches/${dharanBranch.id}/admins/${t.p.Prvadmin}`);
    await t.must(t.who.Prvtwo, 'delete', `/family-branches/${dharanBranch.id}/admins/${t.p.Prvtwo}`);
    expect((await t.must(t.who.Pokowner, 'get', `/family-branches/${dharanBranch.id}/admin-offers`)).offers).toEqual([]);
    expect((await t.call(t.who.Pokowner, 'post', `/family-branches/${dharanBranch.id}/admin-offers/${reopenOffer}/accept`)).status).toBe(404);
  });
});
