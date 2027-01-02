import { Gender, LivingStatus, PrivacyVisibility, TreeNodeDto } from '@kashyap/contracts';
import { DatabaseService } from '../src/database/database.service';
import { PrivacyEngineService, ViewerContext } from '../src/modules/genealogy/privacy/privacy-engine.service';
import { TreeReader } from '../src/modules/genealogy/tree-reader';
import { LegacyTreeReader } from './helpers/tree-reader-114-legacy';

type Person = Parameters<PrivacyEngineService['isRecordVisible']>[0] & {
  id: string; gender: Gender; generation: number; living_status: LivingStatus;
  is_claimed: boolean; is_archived: boolean; is_minor_protected: boolean;
};
type Link = { kind: 'P' | 'S'; a: string; b: string };
export const walk = (n: TreeNodeDto): TreeNodeDto[] =>
  [n, ...[...n.ancestors, ...n.spouses, ...n.children].flatMap(walk)];

/** Relational fake supports both protocols, including the SQL record allowance. PG tests check the SQL itself. */
function fixture(size: number, shape: 'children' | 'spouses' | 'chain' | 'mixed' = 'children') {
  const people: Person[] = Array.from({ length: size }, (_, i) => ({
    id: String(i), gender: Gender.UNKNOWN, generation: i, living_status: LivingStatus.DECEASED,
    is_claimed: false, is_archived: false, is_minor_protected: false, profile_visibility: PrivacyVisibility.PUBLIC,
  }));
  const links: Link[] = people.slice(1).map((p, i) => ({
    kind: shape === 'spouses' || (shape === 'mixed' && i % 4 === 0) ? 'S' : 'P',
    a: shape === 'chain' ? String(i) : shape === 'mixed' ? String(Math.floor(i / 4)) : '0', b: p.id,
  }));
  const privacy = new PrivacyEngineService();
  let viewer: ViewerContext | undefined;
  const query = jest.fn(async (sql: string, args: unknown[]) => {
    const [ids, known = [], named = [], allowance = size] = args as [string[], string[], string[], number];
    if (!sql.includes('WITH')) return { rows: people.filter((p) => ids.includes(p.id) && !p.is_archived) };
    const adjacent = links.filter((l) => ids.includes(l.a) || ids.includes(l.b));
    const visible = (id: string) => privacy.isRecordVisible(people[Number(id)], viewer) && !people[Number(id)].is_archived;
    const neighbours = [...new Set(adjacent.flatMap((l) => [l.a, l.b]))].filter((id) => !known.includes(id) && visible(id));
    const names = named.map((id) => ({ person_id: id, language: 'en', full_name: `Fictional ${id}` }));
    if (!sql.includes('candidates AS MATERIALIZED')) return { rows: [
      ...neighbours.map((id) => ({ ...people[Number(id)], part: 'persons' })),
      ...adjacent.map((l) => ({ ...l, part: 'links' })), ...names.map((n) => ({ ...n, part: 'names' })),
    ] };
    const rootParents = (args[8] ?? []) as string[];
    const root = args[9] as string;
    const ranks = new Map<string, number>();
    for (const l of adjacent) {
      for (const id of [l.a, l.b]) {
        if (known.includes(id)) continue;
        const priority = l.kind === 'P' && rootParents.includes(l.a) && l.b !== root
          ? -1 : l.kind === 'S' ? 1 : ids.includes(l.b) ? 0 : 2;
        ranks.set(id, Math.min(ranks.get(id) ?? Infinity, priority));
      }
    }
    const chosen = neighbours.sort((a, b) => ranks.get(a)! - ranks.get(b)!).slice(0, allowance);
    const kept = new Set([...known, ...chosen]);
    return { rows: [
      ...chosen.map((id) => ({ part: 'persons', id, person: people[Number(id)] })),
      ...ids.map((id) => {
        const edges = adjacent.filter((l) => (l.a === id || l.b === id) && visible(l.a === id ? l.b : l.a));
        return { part: 'around', id, links: edges.filter((l) => kept.has(l.a === id ? l.b : l.a)), totals: {
          parents: edges.filter((l) => l.kind === 'P' && l.b === id).length,
          children: edges.filter((l) => l.kind === 'P' && l.a === id).length,
          spouses: edges.filter((l) => l.kind === 'S').length,
        } };
      }), ...names.map((name) => ({ part: 'names', name })),
    ] };
  });
  const db = { query } as unknown as DatabaseService;
  return { people, links, query, db, privacy, setViewer: (v: ViewerContext) => { viewer = v; } };
}

describe('A14 / TREE-CAP-114', () => {
  it.each(['children', 'spouses'] as const)('caps the first step including %s and signals every omitted person', async (shape) => {
    const f = fixture(401, shape);
    const tree = (await new TreeReader(f.db, f.privacy, undefined).read('0', 1, 1))!;
    expect(walk(tree)).toHaveLength(300);
    const old = (await new LegacyTreeReader(f.db, f.privacy, undefined).read('0', 1, 1))!;
    expect(walk(old)).toHaveLength(401); // Executable proof of the pre-fix failure.
    expect(tree.hiddenChildren).toBe(101);
    expect(tree.hasMoreDescendants).toBe(true);
    expect(f.query.mock.calls.filter(([sql]) => sql.includes('candidates AS MATERIALIZED')).every(([, args]) =>
      (args[1] as string[]).length + (args[3] as number) <= 300)).toBe(true);
  });

  it('caps first-step ancestors and reports overflow', async () => {
    const f = fixture(401);
    for (const l of f.links) [l.a, l.b] = [l.b, l.a];
    const tree = (await new TreeReader(f.db, f.privacy, undefined).read('0', 1, 0))!;
    expect(walk(tree)).toHaveLength(300);
    expect(tree.hiddenAncestors).toBe(101);
  });

  it.each(['children', 'spouses', 'chain', 'mixed'] as const)(
    'matches the frozen old reader exactly for small %s families, including 300 people', async (shape) => {
      for (const size of [1, 12, 299, 300]) {
        for (const [up, down] of [[0, 0], [1, 1], [3, 4]]) {
          const f = fixture(size, shape);
          for (const root of new Set(['0', String(Math.floor(size / 2)), String(size - 1)])) {
            const old = await new LegacyTreeReader(f.db, f.privacy, undefined).read(root, up, down);
            const current = await new TreeReader(f.db, f.privacy, undefined).read(root, up, down);
            expect(current).toEqual(old);
          }
        }
      }
    });

  it('A14 gives siblings priority over remote ancestors on capped trees', async () => {
    const f = fixture(1000);
    f.links.length = 0;
    f.links.push({ kind: 'P', a: '1', b: '0' }, { kind: 'P', a: '2', b: '1' });
    for (let i = 3; i < 1000; i++) f.links.push({ kind: 'P', a: '1', b: String(i) });
    const tree = (await new TreeReader(f.db, f.privacy, undefined).read('0', 4, 1))!;
    expect(walk(tree)).toHaveLength(300);
    expect(tree.ancestors[0].children).toHaveLength(298);
    expect(tree.ancestors[0].hiddenChildren).toBe(699);
    expect(tree.ancestors[0].hiddenAncestors).toBe(1);
  });

  it('A14 retains the root parents, spouse and child before siblings and distant people', async () => {
    const f = fixture(1000);
    f.links.length = 0;
    f.links.push({ kind: 'P', a: '1', b: '0' }, { kind: 'S', a: '0', b: '2' }, { kind: 'P', a: '0', b: '3' });
    for (let i = 4; i < 1000; i++) f.links.push({ kind: 'P', a: '1', b: String(i) });
    const tree = (await new TreeReader(f.db, f.privacy, undefined).read('0', 4, 4))!;
    expect(tree.ancestors.map((p) => p.id)).toEqual(['1']);
    expect(tree.spouses.map((p) => p.id)).toEqual(['2']);
    expect(tree.children.map((p) => p.id)).toEqual(['3']);
    expect(walk(tree)).toHaveLength(300);
    expect(await new TreeReader(f.db, f.privacy, undefined).read('0', 4, 4)).toEqual(tree);
  });

  it('preserves privacy, one-language names and name-only projection', async () => {
    const f = fixture(12, 'mixed');
    f.people[2].profile_visibility = PrivacyVisibility.PRIVATE;
    f.people[3].is_archived = true;
    const viewer: ViewerContext = { personId: '0', roles: [], circles: {
      seen: new Map([['1', 'LINE']]), immediate: new Set(),
    } as ViewerContext['circles'] };
    f.setViewer(viewer);
    expect(await new TreeReader(f.db, f.privacy, viewer).read('0', 3, 3)).toEqual(
      await new LegacyTreeReader(f.db, f.privacy, viewer).read('0', 3, 3));
  });

  it('keeps query count independent of width and reserves root relatives before remote ancestors', async () => {
    for (const size of [10, 10000]) {
      const f = fixture(size);
      const parent = f.people.length;
      // Reuse two fictional people as a parent and grandparent, leaving the remaining root children.
      f.links.splice(-2);
      f.links.push({ kind: 'P', a: String(parent - 2), b: '0' }, { kind: 'P', a: String(parent - 1), b: String(parent - 2) });
      const tree = (await new TreeReader(f.db, f.privacy, undefined).read('0', 3, 3))!;
      expect(walk(tree).length).toBeLessThanOrEqual(300);
      expect(tree.children.length).toBeGreaterThan(0);
      expect(f.query.mock.calls.length).toBeLessThanOrEqual(9);
    }
  });
});
