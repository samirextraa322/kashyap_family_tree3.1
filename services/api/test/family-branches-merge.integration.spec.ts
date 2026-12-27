import { Role } from '@kashyap/contracts';
import { branchFamily, BranchFamily, Who } from './helpers/branch-family';

/** Two records of one person, where family branches start from them. Private never opens by a merge. Names are made up. */
describe('Family branches: a merge of two records that branches start from', () => {
  let t: BranchFamily;
  let pokhara: string;
  let dharan: string;
  let owner: Who;
  /** Looks after records and is inside the private branch; only such a person reaches its people at all. */
  let inside: Who;
  let made = 0;

  const q = async (sql: string, params: unknown[] = []) => (await t.db.query(sql, params)).rows;
  /** A person with one child, in no branch. */
  const line = async () => {
    const name = `Line${++made}`;
    await t.person(name);
    await t.person(`${name}kid`);
    await t.parent(name, `${name}kid`);
    return name;
  };
  const started = async (name: string) => (await t.make(`${name} branch`, name)).branchId as string;
  const listed = (a: string, b: string) => q(
    `INSERT INTO duplicate_candidates (person_a_id, person_b_id, confidence_score, detection_signals)
     SELECT LEAST($1::uuid, $2::uuid), GREATEST($1::uuid, $2::uuid), 0.9, '{}'
      WHERE NOT EXISTS (SELECT 1 FROM duplicate_candidates WHERE person_a_id IN ($1, $2) AND person_b_id IN ($1, $2))`, [a, b]);
  const version = async (name: string) => (await q('SELECT version FROM persons WHERE id=$1', [t.p[name]]))[0].version;
  const merge = async (stays: string, goes: string, who: Who = inside) => {
    await listed(t.p[stays], t.p[goes]);
    return t.call(who, 'post', '/genealogy/duplicates/merge', {
      survivingPersonId: t.p[stays], mergedPersonId: t.p[goes], justificationReason: 'Fictional: one person twice',
      survivingPersonVersion: await version(stays), mergedPersonVersion: await version(goes),
    });
  };
  const state = () => Promise.all([
    q('SELECT person_id, branch_id, is_first FROM family_branch_roots ORDER BY person_id'),
    q('SELECT id, status, joined_into, is_private FROM family_branches ORDER BY id'),
    q('SELECT branch_id, account_id FROM family_branch_admins ORDER BY 1, 2'),
    q('SELECT id, is_archived, version FROM persons ORDER BY id'),
    q('SELECT parent_id, child_id FROM parent_links ORDER BY 1, 2'),
    q('SELECT branch_id, account_id FROM family_branch_admin_offers ORDER BY 1, 2'),
  ]);
  const refused = async (stays: string, goes: string, code = 'MERGE_NEEDS_BRANCH_ADMIN', who: Who = inside) => {
    const before = await state();
    const res = await merge(stays, goes, who);
    expect([res.status, res.body.errorCode]).toEqual([409, code]);
    expect(await state()).toEqual(before);
    return res.body;
  };
  const changes = async () => (await t.must(t.who.Pokowner, 'get', `/families/${t.family}/branch-changes`)).changes as Array<{ changeId: string; kind: string; canUndo: boolean }>;
  const privacy = (branch: string, on: boolean) => t.must(t.who.Prvadmin, 'post', `/family-branches/${branch}/privacy`, { private: on });
  const compare = async (a: string, b: string, who: Who = inside) => (await t.must(who, 'get',
    `/genealogy/duplicates/compare?personAId=${t.p[a]}&personBId=${t.p[b]}`)).branchRefusals;

  beforeAll(async () => {
    t = await branchFamily('family_branches_merge');
    ({ pokhara, dharan } = await t.branches());
    await t.must(t.who.Pokowner, 'post', `/family-branches/${dharan}/admins`, { personId: t.p.Prvadmin });
    await t.must(t.who.Pokowner, 'post', `/family-branches/${pokhara}/admins`, { personId: t.p.Poksis });
    await privacy(dharan, true);
    owner = t.who.Pokowner;
    await q('INSERT INTO user_roles(user_id,role,branch_id) VALUES($1,$2,$3)', [t.who.Prvadmin.userId, Role.BRANCH_ADMIN, t.branch]);
    inside = { ...t.who.Prvadmin, token: await t.f.token(t.who.Prvadmin.userId) };
  }, 240000);
  afterAll(async () => { await t?.close(); });

  it('refuses a private and an open first ancestor, either way round, before anything changes', async () => {
    for (const [stays, goes] of [['Harka', 'Dambar'], ['Dambar', 'Harka']]) {
      const body = await refused(stays, goes, 'MERGE_BOTH_START_BRANCH');
      expect(body.message).toBe('Both start a family branch. Join the two branches first.');
      expect(body.messageNepali).toBeTruthy();
    }
    expect(await compare('Harka', 'Dambar')).toEqual({
      keepA: 'Both start a family branch. Join the two branches first.', keepB: 'Both start a family branch. Join the two branches first.',
    });
  });

  it('tells somebody outside the private branch only that a branch admin must help', async () => {
    const before = await state();
    expect((await merge('Harka', 'Dambar', owner)).status).toBe(404);
    expect(await compare('Harka', 'Dambar', owner)).toEqual({
      keepA: 'This merge needs the help of a branch admin.', keepB: 'This merge needs the help of a branch admin.',
    });
    expect(await state()).toEqual(before);
  });

  it('refuses a private branch inside an open one', async () => {
    const outer = await line();
    await t.person(`${outer}grand`);
    await t.parent(`${outer}kid`, `${outer}grand`);
    await started(outer);
    const inner = await started(`${outer}kid`);
    await q('UPDATE family_branches SET is_private=TRUE WHERE id=$1', [inner]);
    // By somebody inside both private branches, so that both records are within their reach.
    await t.parent(`${outer}kid`, 'Prvadmin');
    await refused(outer, `${outer}kid`, 'MERGE_BOTH_START_BRANCH');
    // And from the other side: an open branch elsewhere kept, the inner private one merged into it.
    const other = await line();
    await started(other);
    await refused(other, `${outer}kid`, 'MERGE_BOTH_START_BRANCH');
    await q('DELETE FROM parent_links WHERE parent_id=$1 AND child_id=$2', [t.p[`${outer}kid`], t.p.Prvadmin]);
    await q('UPDATE family_branches SET is_private=FALSE WHERE id=$1', [inner]);
  });

  it('refuses when somebody a private branch hides would step out of it', async () => {
    const open = await line();
    await started(open);
    // The hidden record is kept and becomes the start of an open branch, or the other way round.
    await refused('Prvuncle', open);
    await refused(open, 'Prvuncle');
    expect((await compare(open, 'Prvuncle')).keepA).toBe('This merge needs the help of a branch admin.');
    // A record in no branch is still merged into somebody hidden.
    await t.person('Prvcopy', 'FEMALE');
    expect(await compare('Prvtwo', 'Prvcopy')).toBeUndefined();
    expect((await merge('Prvtwo', 'Prvcopy')).status).toBe(201);
  });

  it('refuses while an offer to look after a private branch waits, and keeps the offer', async () => {
    await q('DELETE FROM family_branch_admins WHERE branch_id=$1', [dharan]);
    await t.must(t.who.Prvtwo, 'post', `/family-branches/${dharan}/admin-offers`);
    await refused('Harka', 'Dambar', 'MERGE_BOTH_START_BRANCH');
    await q('INSERT INTO family_branch_admins (branch_id, account_id) VALUES ($1, $2)', [dharan, t.who.Prvadmin.userId]);
  });

  it('joins two open branches: the kept record’s branch stays, with history, and nothing starts again from the closed record', async () => {
    const [stays, goes] = [await line(), await line()];
    const kept = await started(stays);
    const gone = await started(goes);
    await q('INSERT INTO family_branch_admins (branch_id, account_id) VALUES ($1, $2), ($3, $4)',
      [kept, t.who.Maina.userId, gone, t.who.Kamal.userId]);
    expect(await compare(stays, goes, owner)).toBeUndefined();
    expect((await merge(stays, goes, owner)).status).toBe(201);
    expect((await q('SELECT status, joined_into FROM family_branches WHERE id=$1', [gone]))[0]).toEqual({ status: 'JOINED', joined_into: kept });
    expect(await q('SELECT person_id, is_first FROM family_branch_roots WHERE branch_id = ANY($1::uuid[])', [[kept, gone]]))
      .toEqual([{ person_id: t.p[stays], is_first: true }]);
    expect(await q('SELECT account_id FROM family_branch_admins WHERE branch_id = ANY($1::uuid[])', [[kept, gone]]))
      .toEqual([{ account_id: t.who.Maina.userId }]);
    const [last] = await changes();
    expect(last).toMatchObject({ kind: 'JOIN', canUndo: false });
    expect((await t.call(t.who.Pokowner, 'post', `/family-branch-changes/${last.changeId}/undo`)).body.errorCode).toBe('BRANCH_CHANGED_SINCE');
  });

  it('does not undo an earlier change onto a record a merge has closed', async () => {
    const [stays, goes] = [await line(), await line()];
    const put = await started(goes);
    await t.must(t.who.Pokowner, 'post', `/family-branches/${put}/archive`);
    const [archived] = await changes();
    expect(archived).toMatchObject({ kind: 'ARCHIVE', canUndo: true });
    expect((await merge(stays, goes, owner)).status).toBe(201);
    expect((await changes()).find((c) => c.changeId === archived.changeId)!.canUndo).toBe(false);
    expect((await t.call(t.who.Pokowner, 'post', `/family-branch-changes/${archived.changeId}/undo`)).body.errorCode).toBe('BRANCH_CHANGED_SINCE');
    expect(await q('SELECT 1 FROM family_branch_roots WHERE person_id=$1', [t.p[goes]])).toEqual([]);
  });

  it('keeps the first ancestor when both records start lines of one branch', async () => {
    const [first, moved] = [await line(), await line()];
    const branch = await started(first);
    await t.must(t.who.Pokowner, 'post', `/family-branches/${branch}/move`, { personId: t.p[moved] });
    expect((await merge(moved, first, owner)).status).toBe(201);
    expect(await q('SELECT person_id, is_first FROM family_branch_roots WHERE branch_id=$1', [branch]))
      .toEqual([{ person_id: t.p[moved], is_first: true }]);
  });
});
