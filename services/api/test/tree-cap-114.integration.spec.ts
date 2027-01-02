import { randomUUID } from 'crypto';
import type { TreeNodeDto } from '@kashyap/contracts';
import { TreeReader, TREE_PEOPLE_BUDGET } from '../src/modules/genealogy/tree-reader';
import { PrivacyEngineService } from '../src/modules/genealogy/privacy/privacy-engine.service';
import { FamilyFixture, familyFixture } from './helpers/family-fixture';

const walk = (n: TreeNodeDto): TreeNodeDto[] =>
  [n, ...[...n.ancestors, ...n.spouses, ...n.children].flatMap(walk)];

/** A14 / J6. Real SQL, fictional public deceased people; no clocks or timing thresholds. */
describe('TREE-CAP-114 (PostgreSQL)', () => {
  let f: FamilyFixture;
  beforeAll(async () => {
    f = await familyFixture('tree_cap_114');
    // The worst case on purpose: PostgreSQL knows nothing about its tables, as on a new server or after a restored backup.
    for (const table of ['persons', 'parent_links', 'person_names', 'spouse_links']) {
      await f.db.query(`ALTER TABLE ${table} SET (autovacuum_enabled = false)`);
    }
  }, 120000);
  afterAll(async () => { jest.restoreAllMocks(); await f?.close(); });

  async function seed(size: number, shape: 'children' | 'spouses' | 'deep-wide' | 'chain') {
    const ids = Array.from({ length: size }, () => randomUUID());
    await f.db.query(`INSERT INTO persons
      (id, gender, living_status, branch_id, generation, profile_visibility, version)
      SELECT id, 'UNKNOWN', 'DECEASED', $2, 1, 'PUBLIC', 1 FROM unnest($1::uuid[]) t(id)`, [ids, f.branchId]);
    await f.db.query(`INSERT INTO person_names (person_id, language, first_name, last_name, full_name, is_primary)
      SELECT id, 'en', 'Fictional', 'Family', 'Fictional ' || ord, TRUE
      FROM unnest($1::uuid[]) WITH ORDINALITY t(id, ord)`, [ids]);
    const a = ids.slice(1).map((_, i) => shape === 'chain' ? ids[i]
      : shape === 'deep-wide' && i >= 100 ? ids[i + 1 - 100] : ids[0]);
    if (shape === 'spouses') {
      await f.db.query(`INSERT INTO spouse_links (person_id, spouse_id, status, confidence)
        SELECT a, b, 'CURRENT', 'UNVERIFIED' FROM unnest($1::uuid[], $2::uuid[]) t(a,b)`, [a, ids.slice(1)]);
    } else {
      await f.db.query(`INSERT INTO parent_links (parent_id, child_id, parent_type, confidence)
        SELECT a, b, 'BIOLOGICAL', 'UNVERIFIED' FROM unnest($1::uuid[], $2::uuid[]) t(a,b)`, [a, ids.slice(1)]);
    }
    return ids;
  }

  async function read(root: string, up = 1, down = 4) {
    const query = f.db.query.bind(f.db);
    let questions = 0;
    let loaded = 0;
    let maxRows = 0;
    const spy = jest.spyOn(f.db, 'query').mockImplementation((async (...args: Parameters<typeof query>) => {
      questions++;
      const result = await query(...args);
      maxRows = Math.max(maxRows, result.rows.length);
      if (String(args[0]).includes('candidates AS MATERIALIZED')) {
        const allowance = Number(args[1]?.[3]);
        const records = result.rows.filter((r: { part?: string }) => r.part === 'persons');
        expect(records.length).toBeLessThanOrEqual(allowance);
        loaded += records.length;
        for (const row of result.rows as Array<{ links?: unknown[] }>) {
          expect(row.links?.length ?? 0).toBeLessThanOrEqual(TREE_PEOPLE_BUDGET * 3);
        }
      // Other parts of the running server ask their own questions meanwhile.
      } else if (/FROM persons WHERE id = ANY\(\$1::uuid\[\]\) AND is_archived = FALSE/.test(String(args[0]))) loaded += result.rows.length;
      return result;
    }) as typeof f.db.query);
    try {
      const tree = (await new TreeReader(f.db, new PrivacyEngineService(), undefined).read(root, up, down))!;
      expect(walk(tree).length).toBeLessThanOrEqual(TREE_PEOPLE_BUDGET);
      expect(loaded).toBeLessThanOrEqual(TREE_PEOPLE_BUDGET);
      expect(maxRows).toBeLessThanOrEqual(TREE_PEOPLE_BUDGET * 3);
      return { tree, questions };
    } finally { spy.mockRestore(); }
  }

  it('FIX-118 finds relatives through the index, also when PostgreSQL has no statistics', async () => {
    const ids = await seed(10000, 'deep-wide');
    const query = f.db.query.bind(f.db);
    const plans: string[] = [];
    const spy = jest.spyOn(f.db, 'query').mockImplementation((async (...args: Parameters<typeof query>) => {
      if (String(args[0]).includes('candidates AS MATERIALIZED')) {
        const plan = await query(`EXPLAIN ${args[0]}`, args[1]);
        plans.push(plan.rows.map((r: Record<string, string>) => r['QUERY PLAN']).join('\n'));
      }
      return query(...args);
    }) as typeof f.db.query);
    try { await new TreeReader(f.db, new PrivacyEngineService(), undefined).read(ids[0], 1, 4); } finally { spy.mockRestore(); }
    expect(plans.length).toBeGreaterThan(2);
    // The old join read both tables whole for every person: 86 seconds for one generation.
    for (const plan of plans) expect(plan).not.toMatch(/Seq Scan on (parent_links|spouse_links)/);
  }, 60000);

  it('A14 caps 400 direct children, returns exact folded count and stable ordering', async () => {
    const ids = await seed(401, 'children');
    const first = await read(ids[0]);
    expect(first.tree.children).toHaveLength(299);
    expect(first.tree).toMatchObject({ hiddenChildren: 101, hasMoreDescendants: true });
    expect((await read(ids[0])).tree).toEqual(first.tree);
  });

  it('A14 caps a spouse-heavy family and signals omitted spouses to released clients', async () => {
    const ids = await seed(601, 'spouses');
    const { tree } = await read(ids[0]);
    expect(tree.spouses).toHaveLength(299);
    expect(tree).toMatchObject({ hiddenChildren: 301, hasMoreDescendants: true });
  });

  it('A14 bounds SQL records in a 10,000-person tree with depth and width, without per-person questions', async () => {
    const small = await seed(101, 'deep-wide');
    const large = await seed(10000, 'deep-wide');
    const little = await read(small[0], 1, 4);
    const big = await read(large[0], 1, 4);
    expect(walk(big.tree).length).toBeGreaterThan(200);
    // Beyond the first step nobody's children are shown only in part.
    for (const n of big.tree.children!.flatMap(walk)) expect(n.hiddenChildren === 0 || n.children.length === 0).toBe(true);
    expect(walk(big.tree).some((n) => n.hasMoreDescendants)).toBe(true);
    expect(big.questions).toBeLessThanOrEqual(8);
    expect(big.questions - little.questions).toBeLessThanOrEqual(4);
    expect((await read(large[0], 1, 4)).tree).toEqual(big.tree);
  }, 60000);

  it('A14 uses the same query count for 20- and 10,000-person chains at the same requested depth', async () => {
    const small = await seed(20, 'chain');
    const deep = await seed(10000, 'chain');
    const first = await read(small[0], 0, 10);
    const second = await read(deep[0], 0, 10);
    expect(second.questions).toBe(first.questions);
    expect(second.questions).toBeLessThanOrEqual(13);
    expect(walk(second.tree)).toHaveLength(11);
    expect(walk(second.tree).slice(-1)[0].hasMoreDescendants).toBe(true);
  }, 60000);

  it('A14 bounds a single 10,000-person-wide neighbourhood before returning records', async () => {
    const ids = await seed(10000, 'children');
    const { tree } = await read(ids[0]);
    expect(tree.children).toHaveLength(299);
    expect(tree.hiddenChildren).toBe(9700);
    expect(tree.hasMoreDescendants).toBe(true);
  }, 60000);

  it('A14 never counts private, protected or archived neighbours without permission', async () => {
    const ids = await seed(401, 'children');
    await f.db.query("UPDATE persons SET profile_visibility = 'PRIVATE' WHERE id = ANY($1::uuid[])", [ids.slice(1, 101)]);
    await f.db.query("UPDATE persons SET living_status = 'LIVING', is_minor_protected = TRUE WHERE id = ANY($1::uuid[])", [ids.slice(101, 201)]);
    await f.db.query('UPDATE persons SET is_archived = TRUE WHERE id = ANY($1::uuid[])', [ids.slice(201, 301)]);
    const { tree } = await read(ids[0]);
    expect(tree.children).toHaveLength(100);
    expect(tree.hiddenChildren).toBe(0);
    expect(walk(tree).map((p) => p.id).sort()).toEqual([ids[0], ...ids.slice(301)].sort());
  });
});
