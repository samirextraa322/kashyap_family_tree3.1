/**
 * TREE-CIRCLES (owner's decision, 24 Dec 2026): who a member may see, worked out from where they stand in the
 * family. This file is the only place that decides it. It is pure: the caller loads VERIFIED links between
 * unarchived Persons (family-circles.service.ts) and passes them in.
 *
 *   CLOSE      self, parents, children, current spouse, siblings (a shared parent), grandparents, grandchildren
 *   RELATIVES  sharing an ancestor up to N generations back, down to one generation below the viewer's own
 *              (N = 2: aunts and uncles, cousins, cousins' children, nieces and nephews); ancestors up to N + 1;
 *              all own descendants; the spouses of all these; the spouse's parents, siblings and siblings'
 *              children; the parents of the children's spouses
 *   LINE       any other blood relative sharing an ancestor up to M generations back, and their spouses
 *
 * A marriage opens one door: from a spouse nobody walks on to that spouse's family, except the viewer's own
 * spouse and the children's spouses, exactly as listed. When a person is reached in several ways the closest wins.
 */
export type FamilyCircle = 'CLOSE' | 'RELATIVES' | 'LINE';

export interface CircleReach {
  /** N: 1..5, default 2. */
  relativesGenerations: number;
  /** M: 2..15, or null for no limit (the default). */
  lineGenerations: number | null;
}
export const DEFAULT_CIRCLE_REACH: CircleReach = { relativesGenerations: 2, lineGenerations: null };

/** Steps down allowed from an ancestor `up` generations back. */
export const relativesDown = (up: number): number => up + 1;
/** How far straight up RELATIVES goes (great-grandparents when N = 2). */
export const relativesAncestors = (reach: CircleReach): number => reach.relativesGenerations + 1;

export interface FamilyLinks {
  /** [parent, child] */
  parents: ReadonlyArray<readonly [string, string]>;
  /** Marriages that stand (not divorced, separated or cancelled), in either order. */
  couples: ReadonlyArray<readonly [string, string]>;
}

const NOBODY: readonly string[] = [];

export class FamilyGraph {
  private readonly up = new Map<string, string[]>();
  private readonly down = new Map<string, string[]>();
  private readonly mates = new Map<string, string[]>();

  constructor(links: FamilyLinks) {
    const add = (map: Map<string, string[]>, from: string, to: string) => {
      const list = map.get(from);
      if (!list) map.set(from, [to]);
      else if (!list.includes(to)) list.push(to);
    };
    for (const [parent, child] of links.parents) {
      add(this.up, child, parent);
      add(this.down, parent, child);
    }
    for (const [a, b] of links.couples) {
      add(this.mates, a, b);
      add(this.mates, b, a);
    }
  }

  parentsOf(id: string): readonly string[] { return this.up.get(id) ?? NOBODY; }
  childrenOf(id: string): readonly string[] { return this.down.get(id) ?? NOBODY; }
  spousesOf(id: string): readonly string[] { return this.mates.get(id) ?? NOBODY; }
}

/** `start` and everyone below, at most `depth` steps down. */
function below(graph: FamilyGraph, start: Iterable<string>, depth = Infinity): Set<string> {
  const seen = new Set(start);
  let level = [...seen];
  for (let step = 0; step < depth && level.length; step++) {
    const next: string[] = [];
    for (const id of level) for (const child of graph.childrenOf(id)) if (!seen.has(child)) { seen.add(child); next.push(child); }
    level = next;
  }
  return seen;
}

/** Everyone in the viewer's circles, by kinship alone. Personal settings are applied by {@link circleSeen}. */
export function classifyCircles(
  viewer: string, graph: FamilyGraph, reach: CircleReach, options: { withLine?: boolean } = {},
): Map<string, FamilyCircle> {
  const { relativesGenerations } = reach;
  const lineLimit = reach.lineGenerations === null ? Infinity : Math.max(reach.lineGenerations, relativesGenerations);
  const circles = new Map<string, FamilyCircle>();
  // Closest first, so the first circle that names a person stays.
  const put = (ids: Iterable<string>, circle: FamilyCircle) => { for (const id of ids) if (!circles.has(id)) circles.set(id, circle); };

  const parents = graph.parentsOf(viewer);
  const children = graph.childrenOf(viewer);
  const spouses = graph.spousesOf(viewer);
  put([viewer, ...parents, ...children, ...spouses], 'CLOSE');
  put(parents.flatMap((id) => [...graph.parentsOf(id), ...graph.childrenOf(id)]), 'CLOSE');
  put(children.flatMap((id) => graph.childrenOf(id)), 'CLOSE');

  // Ancestors generation by generation. Someone may stand at two heights when cousins married; both count here.
  const near = new Set<string>(below(graph, [viewer]));
  let level = new Set(parents);
  for (let up = 1; up <= relativesAncestors(reach) && level.size; up++) {
    for (const id of level) near.add(id);
    if (up <= relativesGenerations) for (const id of below(graph, level, relativesDown(up))) near.add(id);
    level = new Set([...level].flatMap((id) => graph.parentsOf(id)));
  }
  put(near, 'RELATIVES');
  put([...near].filter((id) => id !== viewer).flatMap((id) => graph.spousesOf(id)), 'RELATIVES');
  // A step-parent and the children they married into see each other, and nothing further from there: no
  // stepchild's spouse or children. The child's side is above: a parent's spouse.
  put(spouses.flatMap((id) => graph.childrenOf(id)), 'RELATIVES');
  for (const spouse of spouses) {
    const parentsInLaw = graph.parentsOf(spouse);
    const siblings = parentsInLaw.flatMap((id) => graph.childrenOf(id)).filter((id) => id !== spouse);
    put([...parentsInLaw, ...siblings, ...siblings.flatMap((id) => graph.childrenOf(id))], 'RELATIVES');
  }
  put(children.flatMap((id) => graph.spousesOf(id)).flatMap((id) => graph.parentsOf(id)), 'RELATIVES');
  if (options.withLine === false) return circles;

  const ancestors = new Set<string>();
  level = new Set(parents);
  for (let up = 1; up <= lineLimit && level.size; up++) {
    const next = new Set<string>();
    for (const id of level) ancestors.add(id);
    for (const id of level) for (const parent of graph.parentsOf(id)) if (!ancestors.has(parent)) next.add(parent);
    level = next;
  }
  const line = below(graph, ancestors);
  put(line, 'LINE');
  put([...line].filter((id) => id !== viewer).flatMap((id) => graph.spousesOf(id)), 'LINE');
  return circles;
}

/** What a person has chosen, and what is recorded, that narrows who sees them. */
export interface CircleSubject {
  profileVisibility: string;
  deceased: boolean;
  /** Living and under 18 by the protection mark or any recorded date. */
  livingMinor: boolean;
  showInFamilyLine: boolean;
}

/**
 * The circle in which this viewer really sees the person, or null for not at all. A person's own stricter
 * choice always wins; nothing here can widen a circle. PUBLIC is handled apart (it is open to everyone).
 */
export function circleSeen(circle: FamilyCircle | undefined, person: CircleSubject): FamilyCircle | null {
  if (!circle) return null;
  if (person.livingMinor && circle !== 'CLOSE') return null;
  switch (person.profileVisibility) {
    case 'IMMEDIATE_FAMILY': return circle === 'CLOSE' ? circle : null;
    case 'RELATIVES': return circle === 'LINE' ? null : circle;
    case 'VERIFIED_COMMUNITY': return circle === 'LINE' && !person.deceased && !person.showInFamilyLine ? null : circle;
    // An open page is not cut down to a name, so LINE always means "name and generation only".
    case 'PUBLIC': return circle === 'LINE' ? null : circle;
    default: return null;
  }
}

/** The answer for one viewer and one request. Absent people are simply not there. */
export interface FamilyCircles {
  readonly seen: ReadonlyMap<string, FamilyCircle>;
  /** Parents, children and current spouse: whom an address or date kept to "immediate family" is shown to. */
  readonly immediate: ReadonlySet<string>;
}
export const NO_CIRCLES: FamilyCircles = { seen: new Map(), immediate: new Set() };
