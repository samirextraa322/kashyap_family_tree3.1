import { randomUUID } from 'crypto';
import { PoolClient } from 'pg';
import { GenealogyImportIssue, GenealogyImportPayload } from '@kashyap/contracts';

const EDGE_LIMIT = 50000;

export interface StagedGraphEdge {
  parent: string;
  child: string;
  sourceId: string;
  current: boolean;
}

/**
 * Iterative Tarjan strongly-connected-components: O(V + E), zero recursion risk.
 * Returns the set of node IDs that belong to any cycle (SCC size >= 2 or self-loop).
 */
export function findCycleNodes(edges: Array<{ parent: string; child: string }>): Set<string> {
  const adj = new Map<string, string[]>();
  const selfLoops = new Set<string>();
  const nodes = new Set<string>();

  for (const e of edges) {
    nodes.add(e.parent);
    nodes.add(e.child);
    if (e.parent === e.child) selfLoops.add(e.parent);
    const list = adj.get(e.parent);
    if (list) list.push(e.child);
    else adj.set(e.parent, [e.child]);
  }

  let nextIndex = 0;
  const index = new Map<string, number>();
  const lowlink = new Map<string, number>();
  const onStack = new Set<string>();
  const tarjanStack: string[] = [];
  const cycleNodes = new Set<string>(selfLoops);

  for (const start of nodes) {
    if (index.has(start)) continue;
    const callStack: Array<{ v: string; edgeIdx: number }> = [{ v: start, edgeIdx: 0 }];
    index.set(start, nextIndex);
    lowlink.set(start, nextIndex);
    nextIndex++;
    tarjanStack.push(start);
    onStack.add(start);

    while (callStack.length > 0) {
      const frame = callStack[callStack.length - 1];
      const neighbors = adj.get(frame.v);
      if (neighbors && frame.edgeIdx < neighbors.length) {
        const w = neighbors[frame.edgeIdx++];
        if (!index.has(w)) {
          index.set(w, nextIndex);
          lowlink.set(w, nextIndex);
          nextIndex++;
          tarjanStack.push(w);
          onStack.add(w);
          callStack.push({ v: w, edgeIdx: 0 });
        } else if (onStack.has(w)) {
          lowlink.set(frame.v, Math.min(lowlink.get(frame.v)!, index.get(w)!));
        }
      } else {
        callStack.pop();
        if (callStack.length > 0) {
          const parentFrame = callStack[callStack.length - 1];
          lowlink.set(parentFrame.v, Math.min(lowlink.get(parentFrame.v)!, lowlink.get(frame.v)!));
        }
        if (lowlink.get(frame.v) === index.get(frame.v)) {
          const scc: string[] = [];
          while (true) {
            const w = tarjanStack.pop()!;
            onStack.delete(w);
            scc.push(w);
            if (w === frame.v) break;
          }
          if (scc.length >= 2) {
            for (const member of scc) cycleNodes.add(member);
          }
        }
      }
    }
  }

  return cycleNodes;
}

/**
 * Checks combined live + staged + peer parent links for cycles in O(V + E).
 * `sameTargets` maps current batch sourceId -> existing person UUID (from SAME decisions).
 */
export async function validateTargetGraph(
  tx: PoolClient,
  payload: GenealogyImportPayload,
  peers: GenealogyImportPayload[] = [],
  sameTargets: ReadonlyMap<string, string> = new Map(),
): Promise<GenealogyImportIssue[]> {
  const staged: StagedGraphEdge[] = [payload, ...peers].flatMap((source, idx) => {
    const isCurrent = idx === 0;
    const ids = new Map<string, string>();
    for (const p of source.persons) {
      const mapped = (isCurrent ? sameTargets.get(p.sourceId) : undefined) ?? p.targetPersonId?.toLowerCase();
      ids.set(p.sourceId, mapped ?? randomUUID());
    }
    return source.parentLinks
      .filter((e) => ids.has(e.parentSourceId) && ids.has(e.childSourceId))
      .map((e) => ({
        parent: ids.get(e.parentSourceId)!,
        child: ids.get(e.childSourceId)!,
        sourceId: e.sourceId,
        current: isCurrent,
      }));
  });
  if (!staged.length) return [];

  // `same`: two records agreed to be one person in joined families (docs/22); they are one node below.
  const liveResult = await tx.query<{ parent: string; child: string; same?: boolean }>(
    `SELECT parent_id AS parent, child_id AS child, FALSE AS same FROM parent_links
     UNION ALL SELECT person_a_id, person_b_id, TRUE FROM family_ancestor_links WHERE status = 'ACTIVE' LIMIT $1`,
    [EDGE_LIMIT + 1],
  );
  if (liveResult.rows.length > EDGE_LIMIT) {
    return [{ entity: 'BATCH', sourceId: payload.datasetKey, code: 'TARGET_GRAPH_VALIDATION_LIMIT_REACHED' }];
  }

  const joined = new Map<string, string>();
  const one = (id: string): string => {
    while (joined.has(id)) id = joined.get(id)!;
    return id;
  };
  for (const link of liveResult.rows) {
    if (link.same && one(link.parent) !== one(link.child)) joined.set(one(link.parent), one(link.child));
  }
  for (const e of staged) { e.parent = one(e.parent); e.child = one(e.child); }
  const allEdges: Array<{ parent: string; child: string }> = [
    ...liveResult.rows.filter((e) => !e.same).map((e) => ({ parent: one(e.parent), child: one(e.child) })),
    ...staged.map((e) => ({ parent: e.parent, child: e.child })),
  ];
  const cycleNodes = findCycleNodes(allEdges);
  if (cycleNodes.size === 0) return [];

  const issues: GenealogyImportIssue[] = [];
  const hasStagedCycle = staged.some((e) => cycleNodes.has(e.parent) && cycleNodes.has(e.child));
  if (!hasStagedCycle) return [];
  issues.push({ entity: 'BATCH', sourceId: payload.datasetKey, code: 'COMBINED_TARGET_PARENT_CYCLE' });
  // Report only current batch source identifiers, never unrelated live graph identities.
  for (const e of staged) {
    if (e.current && cycleNodes.has(e.parent) && cycleNodes.has(e.child)) {
      issues.push({ entity: 'PARENT_LINK', sourceId: e.sourceId, code: 'COMBINED_TARGET_PARENT_CYCLE' });
    }
  }
  return issues;
}
