import * as request from 'supertest';
import { randomUUID } from 'crypto';
import type { TreeNodeDto } from '@kashyap/contracts';
import { TREE_PEOPLE_BUDGET } from '../src/modules/genealogy/tree-reader';
import { FamilyFixture, familyFixture } from './helpers/family-fixture';

/** TREE-CIRCLES: a made-up family of 3,110 people. Six children to every couple, five generations. */
describe('Tree of a very big family (PostgreSQL/HTTP)', () => {
  let f: FamilyFixture;
  const blood: string[][] = [];
  const members: Record<string, string> = {};
  let queries = 0;
  const walk = (n: TreeNodeDto): TreeNodeDto[] => [n, ...[...(n.children ?? []), ...(n.ancestors ?? []), ...(n.spouses ?? [])].flatMap(walk)];

  const open = async (who: string, person: string, up = 2, down = 2) => {
    const ask = () => request(f.app.getHttpServer())
      .get(`/genealogy/people/${person}/tree?ancestorGenerations=${up}&descendantGenerations=${down}`)
      .set('Authorization', `Bearer ${members[who]}`).expect(200);
    queries = 0;
    const start = process.hrtime.bigint();
    const tree: TreeNodeDto = (await ask()).body;
    const ms = Number(process.hrtime.bigint() - start) / 1e6;
    return { tree, ms, queries, people: walk(tree) };
  };

  beforeAll(async () => {
    f = await familyFixture('kashyap_big');
    const people: Array<{ id: string; generation: number; name: string }> = [];
    const parents: Array<[string, string]> = [];
    const couples: Array<[string, string]> = [];
    const born = (generation: number) => {
      const id = randomUUID();
      const spouse = randomUUID();
      people.push({ id, generation, name: `Person${people.length} Madeup` }, { id: spouse, generation, name: `Spouse${people.length} Madeup` });
      couples.push([id, spouse]);
      return { id, spouse };
    };
    let level = [born(1)];
    blood.push(level.map((p) => p.id));
    for (let generation = 2; generation <= 5; generation++) {
      const next: typeof level = [];
      for (const p of level) {
        for (let i = 0; i < 6; i++) {
          const child = born(generation);
          parents.push([p.id, child.id], [p.spouse, child.id]);
          next.push(child);
        }
      }
      level = next;
      blood.push(level.map((p) => p.id));
    }
    expect(people.length).toBe(3110);
    await f.db.query(
      `INSERT INTO persons (id, gender, living_status, branch_id, generation, birth_date_ad, profile_visibility, version)
       SELECT id, 'MALE', 'LIVING', $3, generation, '1980-01-01', 'VERIFIED_COMMUNITY', 1 FROM unnest($1::uuid[], $2::int[]) AS t(id, generation)`,
      [people.map((p) => p.id), people.map((p) => p.generation), f.branchId]);
    await f.db.query(
      `INSERT INTO person_names (person_id, language, first_name, last_name, full_name, is_primary)
       SELECT id, 'en', split_part(name, ' ', 1), 'Madeup', name, TRUE FROM unnest($1::uuid[], $2::text[]) AS t(id, name)`,
      [people.map((p) => p.id), people.map((p) => p.name)]);
    await f.db.query(
      `INSERT INTO parent_links (parent_id, child_id, parent_type, confidence)
       SELECT a, b, 'BIOLOGICAL', 'VERIFIED' FROM unnest($1::uuid[], $2::uuid[]) AS t(a, b)`,
      [parents.map((p) => p[0]), parents.map((p) => p[1])]);
    await f.db.query(
      `INSERT INTO spouse_links (person_id, spouse_id, status, confidence)
       SELECT a, b, 'CURRENT', 'VERIFIED' FROM unnest($1::uuid[], $2::uuid[]) AS t(a, b)`,
      [couples.map((p) => p[0]), couples.map((p) => p[1])]);
    await f.db.query('ANALYZE');
    for (const [who, person] of [['top', blood[0][0]], ['middle', blood[2][0]], ['young', blood[4][0]]]) {
      const userId = await f.account();
      await f.link(userId, person);
      members[who] = await f.token(userId);
    }
    const query = f.db.query.bind(f.db);
    jest.spyOn(f.db, 'query').mockImplementation(((...args: Parameters<typeof query>) => { queries++; return query(...args); }) as typeof f.db.query);
  }, 240000);
  afterAll(async () => { jest.restoreAllMocks(); await f?.close(); });

  it('first view answers in under 300 ms with a small, fixed number of queries', async () => {
    await open('young', blood[4][0]); // warm the pool, as a running server is
    const seen: Array<Record<string, unknown>> = [];
    for (const [who, person] of [['top', blood[0][0]], ['middle', blood[2][0]], ['young', blood[4][0]]]) {
      const runs = [];
      for (let i = 0; i < 5; i++) runs.push(await open(who, person));
      const slowest = Math.max(...runs.map((r) => r.ms));
      seen.push({ who, people: runs[0].people.length, queries: runs[0].queries, slowestMs: Math.round(slowest) });
      expect(slowest).toBeLessThan(process.env.CI ? 900 : 300); // GitHub's machines are slower; the fixed number of queries is checked everywhere
      expect(new Set(runs.map((r) => r.queries)).size).toBe(1);
    }
    process.stdout.write(`BIG FAMILY ${JSON.stringify(seen)}\n`);
  }, 60000);

  it('the number of queries follows the generations asked for, not the number of people', async () => {
    const small = await open('young', blood[4][0], 1, 1);
    const wide = await open('top', blood[0][0], 1, 1);
    expect(wide.people.length).toBeGreaterThan(small.people.length);
    expect(Math.abs(wide.queries - small.queries)).toBeLessThanOrEqual(4);
  });

  it('folds instead of refusing, and every folded part opens from its own person', async () => {
    const { tree, people, ms, queries: asked } = await open('top', blood[0][0], 0, 10);
    process.stdout.write(`BIG FAMILY ten generations ${JSON.stringify({ people: people.length, queries: asked, ms: Math.round(ms) })}\n`);
    // Husbands and wives count toward the limit too.
    expect(people.length).toBeLessThanOrEqual(TREE_PEOPLE_BUDGET);
    const folded = people.filter((p) => (p.hiddenChildren ?? 0) > 0);
    expect(folded.length).toBeGreaterThan(0);
    // All six children or none of them; a wife or husband who did not fit in the 300 is counted with them.
    const born = new Set(blood.flat());
    const expected = (p: TreeNodeDto) => 6 + (born.has(p.id) && p.spouses.length === 0 ? 1 : 0);
    expect(folded.filter((p) => p.hiddenChildren !== expected(p) || !p.hasMoreDescendants)
      .map((p) => ({ hidden: p.hiddenChildren, expected: expected(p), children: p.children.length }))).toEqual([]);
    expect(folded.every((p) => p.children.length === 0)).toBe(true);
    expect(tree.children).toHaveLength(6);
    const part = await open('top', folded[0].id);
    expect(part.tree.children).toHaveLength(6);
  }, 60000);

  it('counts only people inside the circles', async () => {
    // Grandparents' other line: a cousin's children are shown, the cousin's grandchildren are neither shown nor counted.
    const middle = blood[2][0];
    const cousinsChild = blood[3][6 * 6]; // child of blood[2][6], a first cousin
    const { tree } = await open('middle', cousinsChild, 1, 1);
    expect(tree.hiddenChildren).toBe(0);
    expect(tree.children).toHaveLength(0);
    const own = await open('middle', middle, 0, 1);
    expect(own.tree.children).toHaveLength(6);
    expect(own.tree.children!.every((c) => c.hiddenChildren === 6)).toBe(true);
  });
});
