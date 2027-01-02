import { ErrorCode } from '@kashyap/contracts';
import { syncFamilyAdminRoles } from '../src/database/repositories/families';
import { branchFamily, BranchFamily, Who } from './helpers/branch-family';

/** FIX-102 F3: one parent replaced by one server operation (PostgreSQL). Made-up people only. */
describe('Replacing a parent', () => {
  let t: BranchFamily;
  let second: Who;
  let n = 0;

  beforeAll(async () => {
    t = await branchFamily('parent_replace_102');
    second = t.who.Poksis;
    await t.db.query("UPDATE family_memberships SET role='ADMIN' WHERE account_id=$1", [second.userId]);
    await syncFamilyAdminRoles(t.db, second.userId, t.family);
  }, 240000);
  afterAll(async () => { await t?.close(); });

  /** A child with one wrong parent, and two people who might be the right one. */
  const household = async () => {
    const tag = `${++n}`;
    const child = await t.person(`Lila${tag}`);
    const wrong = await t.person(`Om${tag}`);
    const sita = await t.person(`Sita${tag}`, 'FEMALE');
    const gopal = await t.person(`Gopal${tag}`);
    await t.parent(`Om${tag}`, `Lila${tag}`);
    return { tag, child, wrong, sita, gopal };
  };
  const replace = (who: Who, child: string, oldParentId: string, newParentId: string, extra: object = {}) =>
    t.call(who, 'post', `/genealogy/people/${child}/parents/replace`,
      { oldParentId, newParentId, parentType: 'BIOLOGICAL', oldParentType: 'BIOLOGICAL', ...extra });
  const parents = async (child: string) => (await t.db.query(
    'SELECT parent_id FROM parent_links WHERE child_id = $1 ORDER BY parent_id', [child])).rows.map((row) => row.parent_id as string);
  const history = async (child: string) => (await t.db.query(
    "SELECT action FROM audit_outbox WHERE entity_type = 'parent_link' AND entity_id LIKE '%' || $1 ORDER BY action", [child]))
    .rows.map((row) => row.action as string);
  const ONCE = ['GENEALOGY_ADD_PARENT_LINK', 'GENEALOGY_REMOVE_PARENT_LINK'];

  it('two admins replace the same parent at once: one wins and the child has one new parent', async () => {
    const h = await household();
    const answers = await Promise.all([
      replace(t.who.Pokowner, h.child, h.wrong, h.sita),
      replace(second, h.child, h.wrong, h.gopal),
    ]);
    expect(answers.map((a) => a.status).sort()).toEqual([200, 409]);
    expect(answers.find((a) => a.status === 409)!.body.errorCode).toBe('PARENT_LINK_CHANGED');
    expect(await parents(h.child)).toEqual([answers[0].status === 200 ? h.sita : h.gopal]);
    expect(await history(h.child)).toEqual(ONCE);
  });

  it('the same request sent again, also at the same moment, answers well and writes nothing twice', async () => {
    const h = await household();
    const both = await Promise.all([1, 2].map(() => replace(t.who.Pokowner, h.child, h.wrong, h.sita)));
    expect(both.map((a) => [a.status, a.body])).toEqual([[200, { success: true }], [200, { success: true }]]);
    expect((await replace(t.who.Pokowner, h.child, h.wrong, h.sita)).status).toBe(200);
    expect(await parents(h.child)).toEqual([h.sita]);
    expect(await history(h.child)).toEqual(ONCE);
    // The same two people with another kind of link is not the same request.
    const other = await replace(t.who.Pokowner, h.child, h.wrong, h.sita, { parentType: 'ADOPTIVE' });
    expect([other.status, other.body.errorCode]).toEqual([409, 'PARENT_LINK_CHANGED']);
  });

  it('adds nobody when the wrong link is already gone, or is no longer the one that was seen', async () => {
    const h = await household();
    const stale = await replace(t.who.Pokowner, h.child, h.wrong, h.sita, { oldParentType: 'ADOPTIVE' });
    expect([stale.status, stale.body.errorCode]).toEqual([409, 'PARENT_LINK_CHANGED']);
    expect(await parents(h.child)).toEqual([h.wrong]);
    await t.must(second, 'delete', `/genealogy/people/${h.child}/parents/${h.wrong}`);
    const gone = await replace(t.who.Pokowner, h.child, h.wrong, h.sita);
    expect([gone.status, gone.body.errorCode]).toEqual([409, 'PARENT_LINK_CHANGED']);
    expect(await parents(h.child)).toEqual([]);
  });

  it('changes nothing when the new parent would make a circle', async () => {
    const h = await household();
    const grandchild = await t.person(`Nani${h.tag}`);
    await t.parent(`Lila${h.tag}`, `Nani${h.tag}`);
    const circle = await replace(t.who.Pokowner, h.child, h.wrong, grandchild);
    expect([circle.status, circle.body.errorCode]).toEqual([400, ErrorCode.CYCLE_DETECTED]);
    expect(await parents(h.child)).toEqual([h.wrong]);
    expect(await history(h.child)).toEqual([]);
  });

  it('refuses a member, and an admin of one branch for a record outside it', async () => {
    const h = await household();
    expect((await replace(t.who.Maina, h.child, h.wrong, h.sita)).status).toBe(403);
    await t.branches();
    await t.must(t.who.Pokowner, 'post', `/family-branches/${(await t.db.query(
      "SELECT id FROM family_branches WHERE name_english = 'Dharan branch'")).rows[0].id}/admins`, { personId: t.p.Prvadmin });
    expect((await replace(t.who.Prvadmin, h.child, h.wrong, h.sita)).status).toBe(403);
    expect(await parents(h.child)).toEqual([h.wrong]);
  });

  it('a hidden branch and another family answer as somebody who is not there', async () => {
    const h = await household();
    const dharan = (await t.db.query("SELECT id FROM family_branches WHERE name_english = 'Dharan branch'")).rows[0].id;
    await t.must(t.who.Prvadmin, 'post', `/family-branches/${dharan}/privacy`, { private: true });
    const foreign = t.who.outsider.personId;
    for (const [child, old, next] of [
      [h.child, h.wrong, t.p.Prvuncle], [h.child, t.p.Prvuncle, h.sita], [t.p.Prvcousin, t.p.Prvuncle, h.sita],
      [h.child, h.wrong, foreign], [h.child, foreign, h.sita], [foreign, h.wrong, h.sita],
    ]) {
      expect((await replace(t.who.Pokowner, child, old, next)).status).toBe(404);
    }
    expect(await parents(h.child)).toEqual([h.wrong]);
    expect(await parents(t.p.Prvcousin)).toEqual([t.p.Prvuncle]);
    expect(await parents(foreign)).toEqual([]);
    expect(await history(h.child)).toEqual([]);
  });
});
