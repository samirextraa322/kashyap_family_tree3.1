import { findCycleNodes, validateTargetGraph } from '../src/modules/genealogy-import/import-target-graph';

const a = '00000000-0000-4000-8000-000000000001';
const b = '00000000-0000-4000-8000-000000000002';
const c = '00000000-0000-4000-8000-000000000003';
const payload = (overrides: Record<string, unknown> = {}) =>
  ({
    datasetKey: 'SOURCE',
    persons: [
      { sourceId: 'a', targetPersonId: a },
      { sourceId: 'b', targetPersonId: b },
      { sourceId: 'new' },
    ],
    parentLinks: [{ sourceId: 'edge', parentSourceId: 'a', childSourceId: 'new' }],
    ...overrides,
  }) as unknown as Parameters<typeof validateTargetGraph>[1];

describe('Combined import target graph validation (O(V+E) Tarjan SCC)', () => {
  it('does not inspect live genealogy for an empty relationship overlay', async () => {
    const query = jest.fn();
    expect(await validateTargetGraph({ query } as unknown as Parameters<typeof validateTargetGraph>[0], payload({ parentLinks: [] }))).toEqual([]);
    expect(query).not.toHaveBeenCalled();
  });

  it('detects cycles across live and staged edges without exposing live UUIDs', async () => {
    const query = jest.fn().mockResolvedValue({ rows: [{ parent: b, child: a }] });
    const p = payload({ parentLinks: [{ sourceId: 'edge', parentSourceId: 'a', childSourceId: 'b' }] });
    const issues = await validateTargetGraph({ query } as unknown as Parameters<typeof validateTargetGraph>[0], p);
    expect(issues).toEqual([
      { entity: 'BATCH', sourceId: 'SOURCE', code: 'COMBINED_TARGET_PARENT_CYCLE' },
      { entity: 'PARENT_LINK', sourceId: 'edge', code: 'COMBINED_TARGET_PARENT_CYCLE' },
    ]);
    expect(JSON.stringify(issues)).not.toContain(a);
    expect(JSON.stringify(issues)).not.toContain(b);
  });

  it('blocks when live edge count exceeds the explicit work bound', async () => {
    const query = jest.fn().mockResolvedValue({ rows: Array(50001).fill({ parent: a, child: b }) });
    const issues = await validateTargetGraph({ query } as unknown as Parameters<typeof validateTargetGraph>[0], payload());
    expect(issues).toEqual([{ entity: 'BATCH', sourceId: 'SOURCE', code: 'TARGET_GRAPH_VALIDATION_LIMIT_REACHED' }]);
  });

  it('does not treat a same-direction path as a cycle', async () => {
    const query = jest.fn().mockResolvedValue({ rows: [{ parent: a, child: b }, { parent: b, child: c }] });
    const p = payload({ parentLinks: [{ sourceId: 'edge', parentSourceId: 'a', childSourceId: 'b' }] });
    expect(await validateTargetGraph({ query } as unknown as Parameters<typeof validateTargetGraph>[0], p)).toEqual([]);
  });

  it('connects SAME decisions into the combined cycle check', async () => {
    const query = jest.fn().mockResolvedValue({ rows: [{ parent: b, child: c }, { parent: c, child: a }] });
    const p = payload({
      persons: [{ sourceId: 'row1' }, { sourceId: 'row2' }],
      parentLinks: [{ sourceId: 'same-edge', parentSourceId: 'row1', childSourceId: 'row2' }],
    });
    const sameTargets = new Map([['row1', a], ['row2', b]]);
    const issues = await validateTargetGraph({ query } as unknown as Parameters<typeof validateTargetGraph>[0], p, [], sameTargets);
    expect(issues).toEqual([
      { entity: 'BATCH', sourceId: 'SOURCE', code: 'COMBINED_TARGET_PARENT_CYCLE' },
      { entity: 'PARENT_LINK', sourceId: 'same-edge', code: 'COMBINED_TARGET_PARENT_CYCLE' },
    ]);
  });

  it('connects peer target mappings but emits current source identifiers only', async () => {
    const peer = payload({
      persons: [{ sourceId: 'pa', targetPersonId: a }, { sourceId: 'pb', targetPersonId: b }],
      parentLinks: [{ sourceId: 'private-peer-edge', parentSourceId: 'pb', childSourceId: 'pa' }],
    });
    const current = payload({ parentLinks: [{ sourceId: 'current-edge', parentSourceId: 'a', childSourceId: 'b' }] });
    const query = jest.fn().mockResolvedValue({ rows: [] });
    const issues = await validateTargetGraph({ query } as unknown as Parameters<typeof validateTargetGraph>[0], current, [peer]);
    expect(issues.map((i) => i.sourceId)).toEqual(['SOURCE', 'current-edge']);
    expect(JSON.stringify(issues)).not.toContain('private-peer-edge');
  });

  it('handles a 2,000-node deep chain without recursion overflow', () => {
    const edges = [];
    for (let i = 1; i < 2000; i++) edges.push({ parent: `n${i}`, child: `n${i + 1}` });
    expect(findCycleNodes(edges).size).toBe(0);
    edges.push({ parent: 'n2000', child: 'n1' });
    expect(findCycleNodes(edges).size).toBe(2000);
  });
});
