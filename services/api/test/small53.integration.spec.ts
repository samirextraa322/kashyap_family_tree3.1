import { branchFamily, BranchFamily } from './helpers/branch-family';

describe('NEXT-53 branch history and ancestor suggestions', () => {
  let t: BranchFamily;
  let branchId: string;
  beforeAll(async () => {
    t = await branchFamily('small53');
    branchId = (await t.make('Example branch', 'Dambar', ['Prvadmin'])).branchId as string;
  }, 240000);
  afterAll(async () => { await t?.close(); });

  it('NEXT-53 records private/open actor and exact time, including existing audit intents, without undo', async () => {
    await t.must(t.who.Prvadmin, 'post', `/family-branches/${branchId}/privacy`, { private: true });
    await t.must(t.who.Prvadmin, 'post', `/family-branches/${branchId}/privacy`, { private: true });
    const closed = await t.must(t.who.Pokowner, 'get', `/families/${t.family}/branch-changes`);
    const privateChange = closed.changes.find((c: { kind: string }) => c.kind === 'MADE_PRIVATE');
    expect(privateChange).toBeDefined();
    const recorded = (await t.db.query<{ id: string; created_at: Date }>(
      "SELECT id, created_at FROM audit_outbox WHERE entity_id=$1 AND action='FAMILY_BRANCH_MADE_PRIVATE'", [branchId])).rows;
    expect(recorded).toHaveLength(1);
    expect(privateChange).toMatchObject({ changeId: recorded[0].id, madeAt: recorded[0].created_at.toISOString(), peopleCount: null, canUndo: false });
    expect(privateChange.byNameEnglish).toBe('Prvadmin Madeup');
    expect(privateChange.byNameEnglish).not.toMatch(/@|\+977/);
    const ownHistory = await t.must(t.who.Prvadmin, 'get', `/families/${t.family}/branch-changes`);
    expect(ownHistory.changes).toContainEqual(expect.objectContaining({ changeId: privateChange.changeId }));
    expect((await t.call(t.who.Poksis, 'get', `/families/${t.family}/branch-changes`)).status).toBe(403);
    await t.make('Other example branch', 'Harka', ['Poksis']);
    const otherAdminHistory = await t.must(t.who.Poksis, 'get', `/families/${t.family}/branch-changes`);
    expect(otherAdminHistory.changes).not.toContainEqual(expect.objectContaining({ changeId: privateChange.changeId }));
    expect((await t.call(t.who.Pokowner, 'post', `/family-branch-changes/${privateChange.changeId}/undo`)).status).toBe(404);
    await t.db.query("UPDATE family_branches SET privacy_changed_at=NOW()-INTERVAL '2 days' WHERE id=$1", [branchId]);
    await t.must(t.who.Prvadmin, 'post', `/family-branches/${branchId}/privacy`, { private: false });
    const opened = await t.must(t.who.Pokowner, 'get', `/families/${t.family}/branch-changes`);
    expect(opened.changes.filter((c: { kind: string }) => c.kind === 'MADE_OPEN')).toHaveLength(1);
    expect(opened.changes[0]).toMatchObject({ kind: 'MADE_OPEN', byNameEnglish: privateChange.byNameEnglish, peopleCount: null, canUndo: false });
  });

  it('NEXT-53 suggests oldest recorded ancestor generations first, owner only and no hidden people', async () => {
    await t.db.query('UPDATE persons SET generation=2 WHERE family_id=$1', [t.family]);
    await t.db.query('UPDATE persons SET generation=1 WHERE id=$1', [t.p.Topgrand]);
    const result = await t.call(t.who.Pokowner, 'get', `/families/${t.family}/branch-ancestors`);
    expect(result.status).toBe(200);
    expect(result.body.ancestors[0].personId).toBe(t.p.Topgrand);
    expect(result.body.ancestors).toContainEqual(expect.objectContaining({ personId: t.p.Harka }));
    expect((await t.call(t.who.Poksis, 'get', `/families/${t.family}/branch-ancestors`)).status).toBe(403);
    await t.db.query("UPDATE family_branches SET privacy_changed_at=NOW()-INTERVAL '2 days' WHERE id=$1", [branchId]);
    await t.must(t.who.Prvadmin, 'post', `/family-branches/${branchId}/privacy`, { private: true });
    await t.db.query('UPDATE persons SET generation=1 WHERE id=$1', [t.p.Prvuncle]);
    const privateResult = await t.must(t.who.Pokowner, 'get', `/families/${t.family}/branch-ancestors`);
    expect(privateResult.ancestors.map((p: { personId: string }) => p.personId)).not.toContain(t.p.Prvuncle);
    expect((await t.call(t.who.Pokowner, 'get', `/families/${t.randomUUID()}/branch-ancestors`)).status).toBe(404);
  });
});
