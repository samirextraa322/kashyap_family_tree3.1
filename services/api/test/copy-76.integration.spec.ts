import { branchFamily, BranchFamily } from './helpers/branch-family';

describe('COPY-76 exact creation undo', () => {
  let t: BranchFamily;
  beforeAll(async () => { t = await branchFamily('copy_76'); }, 240000);
  afterAll(async () => { await t?.close(); });
  it('returns a change from the same family that undoes exactly the created branch', async () => {
    const kept = await t.must(t.who.Pokowner, 'post', `/families/${t.family}/branches`, {
      personId: t.p.Dambar, nameEnglish: 'Fictional kept branch',
    });
    const made = await t.must(t.who.Pokowner, 'post', `/families/${t.family}/branches`, {
      personId: t.p.Harka, nameEnglish: 'Fictional copy branch',
    });
    expect(made.changeId).toEqual(expect.any(String));
    const row = (await t.db.query('SELECT family_id,branch_id,kind FROM family_branch_changes WHERE id=$1',[made.changeId])).rows[0];
    expect(row).toMatchObject({family_id:t.family,branch_id:made.branchId,kind:'CREATE'});
    const history = await t.must(t.who.Pokowner,'get',`/families/${t.family}/branch-changes`);
    expect(history.changes).toEqual(expect.arrayContaining([expect.objectContaining({changeId:made.changeId,branchId:made.branchId,canUndo:true})]));
    expect((await t.call(t.who.Poksis,'post',`/family-branch-changes/${made.changeId}/undo`)).status).toBe(403);
    expect((await t.call(t.who.outsider,'post',`/family-branch-changes/${made.changeId}/undo`)).status).toBe(404);
    await t.must(t.who.Pokowner,'post',`/family-branch-changes/${made.changeId}/undo`);
    const list = await t.must(t.who.Pokowner,'get',`/families/${t.family}/branches`);
    expect(list.branches).toEqual(expect.arrayContaining([expect.objectContaining({branchId:kept.branchId})]));
    expect((await t.db.query('SELECT undone_at FROM family_branch_changes WHERE id=$1',[kept.changeId])).rows[0].undone_at).toBeNull();
    expect(list.branches).not.toEqual(expect.arrayContaining([expect.objectContaining({branchId:made.branchId})]));
    expect((await t.db.query('SELECT undone_at FROM family_branch_changes WHERE id=$1',[made.changeId])).rows[0].undone_at).not.toBeNull();
  });
});
