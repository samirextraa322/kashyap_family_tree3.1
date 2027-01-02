import { GenealogyLinkRepository } from '../src/database/repositories/genealogy-link.repository';
import { addGroupChildren, familiesInGroups, familyRoots, groupKey, replayJoins } from '../src/database/repositories/family-groups';
import { validateTargetGraph } from '../src/modules/genealogy-import/import-target-graph';
import { grandFamilies, GrandFamilies, GrandFamily } from './helpers/grand-families';

/** J2 (A13): a big family is never inside itself, and nobody becomes their own ancestor across families. Names are made up. */
describe('Common ancestor: group rules and circles', () => {
  let t: GrandFamilies;
  let A: GrandFamily, B: GrandFamily, C: GrandFamily;
  let links: GenealogyLinkRepository;

  beforeAll(async () => {
    t = await grandFamilies('grand_cycles');
    A = await t.family('Anju Zalkul');
    B = await t.family('Bina Bemrai');
    C = await t.family('Chet Dorvan');
    links = t.f.app.get(GenealogyLinkRepository, { strict: false });
  }, 180000);
  afterAll(async () => { await t?.close(); });

  const join = async (a: GrandFamily, b: GrandFamily, personA: string, personB: string) => {
    const group = (await t.db.query("INSERT INTO family_groups (name_english) VALUES ('Made-up') RETURNING id")).rows[0].id as string;
    const id = (await t.db.query(
      `INSERT INTO family_joins (side_a_family_id, side_a_root_key, a_ancestor_person_id, side_b_family_id, side_b_root_key, b_ancestor_person_id,
         target_group_id, status, token_hash, expires_at)
       VALUES ($1::uuid,'F:'||$1::text,$2,$3::uuid,'F:'||$3::text,$4,$5,'WITHDRAWN',encode(sha256(gen_random_uuid()::text::bytea),'hex'),NOW()) RETURNING id`,
      [a.family, personA, b.family, personB, group])).rows[0].id as string;
    return { id, group };
  };
  const same = async (joinId: string, a: GrandFamily, personA: string, b: GrandFamily, personB: string, kind = 'COMMON_ANCESTOR') => t.db.query(
    'INSERT INTO family_ancestor_links (join_id, family_a, person_a_id, family_b, person_b_id, link_kind) VALUES ($1,$2,$3,$4,$5,$6)',
    [joinId, a.family, personA, b.family, personB, kind]);

  it('refuses to put a big family inside itself, however deep, and reads the outermost one', async () => {
    const one = await join(A, B, A.who.personId, B.who.personId);
    const two = await join(B, C, B.who.personId, C.who.personId);
    const tx = t.db;
    await addGroupChildren(tx, one.group, [{ familyId: A.family }, { familyId: B.family }], one.id);
    await addGroupChildren(tx, two.group, [{ groupId: one.group }, { familyId: C.family }], two.id);
    await expect(addGroupChildren(tx, one.group, [{ groupId: two.group }], one.id)).rejects.toMatchObject({ response: { errorCode: 'GROUP_CYCLE_DETECTED' } });
    await expect(addGroupChildren(tx, one.group, [{ groupId: one.group }], one.id)).rejects.toMatchObject({ response: { errorCode: 'GROUP_CYCLE_DETECTED' } });
    expect([...(await familyRoots(tx, [A.family, B.family, C.family])).values()]).toEqual([groupKey(two.group), groupKey(two.group), groupKey(two.group)]);
    expect((await familiesInGroups(tx, [two.group])).get(two.group)!.sort()).toEqual([A.family, B.family, C.family].sort());
    // The database too: a family is inside one big family at most.
    await expect(addGroupChildren(tx, two.group, [{ familyId: A.family }], two.id)).rejects.toThrow('fgn_active_family_uidx');
    await t.db.query('DELETE FROM family_group_nodes');
  });

  it('taking one join out leaves no big family with a single branch', () => {
    const j = (id: string, group: string, a: string, b: string) => ({ id, target_group_id: group, side_a_family_id: a, side_b_family_id: b });
    const all = replayJoins([j('1', 'g1', 'a', 'b'), j('2', 'g2', 'a', 'c'), j('3', 'g3', 'c', 'e')]);
    expect(all.groups.get('g3')!.children).toEqual(['G:g2', 'F:e']);
    const without = replayJoins([j('2', 'g2', 'a', 'c'), j('3', 'g3', 'c', 'e')]);
    expect(without.groups.get('g2')!.children).toEqual(['F:a', 'F:c']);
    expect([without.groups.has('g1'), without.roots.get('a'), without.roots.get('e')]).toEqual([false, 'G:g3', 'G:g3']);
  });

  it.each(['COMMON_ANCESTOR', 'MATCHED_RELATIVE'])('counts two records of one person (%s) as one in every circle check', async (kind) => {
    // A: top -> ancestor. B: the same ancestor -> child. Making that child the parent of A's top closes a circle.
    const top = await t.person(A.branch, 'Top Zalkul'), ancestorA = await t.person(A.branch, 'Dev Zalkul');
    const ancestorB = await t.person(B.branch, 'Dev Bemrai'), child = await t.person(B.branch, 'Child Bemrai');
    const childInA = await t.person(A.branch, 'Child Zalkul');
    await t.parent(top, ancestorA);
    await t.parent(ancestorB, child);
    const joined = await join(A, B, ancestorA, ancestorB);
    // Before the two are one person, nothing reaches from one family into the other.
    expect(await links.checkWouldCreateCycle(childInA, top)).toBe(false);
    await same(joined.id, A, ancestorA, B, ancestorB, kind);
    await same(joined.id, A, childInA, B, child, 'MATCHED_RELATIVE');
    // A parent edit made after the join.
    expect(await links.checkWouldCreateCycle(childInA, top)).toBe(true);
    await expect(links.addParentLink(childInA, top)).rejects.toThrow('CYCLE_DETECTED');
    // The two records of one person are not parent and child of each other.
    expect(await links.checkWouldCreateCycle(ancestorA, ancestorA)).toBe(true);
    // A merge moves children onto a record: it must see that it is now above itself.
    await t.db.query("INSERT INTO parent_links (parent_id, child_id, confidence, family_id) VALUES ($1,$2,'VERIFIED',$3)", [childInA, top, A.family]);
    expect(await links.isOwnAncestor(ancestorA)).toBe(true);
    await t.db.query('DELETE FROM parent_links WHERE parent_id = $1', [childInA]);
    expect(await links.isOwnAncestor(ancestorA)).toBe(false);
    // Saying two records are one person when one is above the other.
    expect(await links.wouldLinkCreateCycle(top, child)).toBe(true);
    expect(await links.wouldLinkCreateCycle(top, await t.person(B.branch, 'Other Bemrai'))).toBe(false);
    // An import that would close the circle is reported.
    const issues = await t.db.transaction((client) => validateTargetGraph(client, {
      datasetKey: 'made-up', persons: [{ sourceId: 'p', targetPersonId: childInA }, { sourceId: 'c', targetPersonId: top }],
      parentLinks: [{ sourceId: 'l', parentSourceId: 'p', childSourceId: 'c' }],
    } as never));
    expect(issues.map((i) => i.code)).toContain('COMBINED_TARGET_PARENT_CYCLE');
    await t.db.query('DELETE FROM family_ancestor_links');
  });
});
