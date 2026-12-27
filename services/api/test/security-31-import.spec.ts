import { GenealogyImportPromotionService } from '../src/modules/genealogy-import/import-promotion.service';

// SECURITY-31 M11: the records a batch maps onto are locked before the report reads whether they are claimed.
describe('SECURITY-31 import promotion lock order', () => {
  it('locks the family, then SAME and named targets, before building the report', async () => {
    const calls: string[] = [];
    const tx = { query: jest.fn(async (sql: string, params: unknown[]) => { if (sql.includes('FOR SHARE')) calls.push(sql.includes('FROM families') ? 'lock family' : `lock ${(params[0] as string[]).join(',')}`); return { rows: [] }; }) };
    const imports = {
      authorize: jest.fn(),
      batch: jest.fn(async () => ({ payload: { persons: [{ targetPersonId: 'B-TARGET' }] }, source_hash: 'h' })),
      loadDecisions: jest.fn(async () => [{ decision: 'SAME', target_person_id: 'A-TARGET' }, { decision: 'DIFFERENT', target_person_id: null }]),
      buildReportDetailed: jest.fn(async () => { calls.push('report'); throw new Error('stop here'); }),
    };
    const service = new GenealogyImportPromotionService({ transaction: (fn: (t: unknown) => unknown) => fn(tx) } as never, {} as never, imports as never, {} as never);
    Object.assign(service, {
      requireSwitch: () => undefined, checkHash: () => undefined, promotionRow: async () => ({ state: 'APPROVED' }),
      currentDecisionsSummary: async () => ({}), latestRun: async () => ({}), runIsCurrentAndPassed: () => true,
    });
    await expect(service.promote('user', 'batch', { sourceHash: 'h' })).rejects.toThrow('stop here');
    expect(calls).toEqual(['lock family', 'lock a-target,b-target', 'report']);
  });
});
