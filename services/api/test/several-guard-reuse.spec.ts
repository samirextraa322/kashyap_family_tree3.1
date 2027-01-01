import { allowSeveralFamiliesInTx, SEVERAL_FAMILIES_GUARD_GUC } from '../src/database/repositories/families';
import { registerFamilySqlPolicy } from '../src/common/family/request-place';
import { severalFamiliesEnabled } from '../src/platform/config/app-config';

describe('migration 175 transaction reuse', () => {
  it.each(['switch', 'backfills'] as const)('closes an already opened transaction when %s goes off', async (closed) => {
    const severalFamilies = { enabled: true, backfillsReady: true };
    const unregister = registerFamilySqlPolicy(() => severalFamiliesEnabled({ severalFamilies }));
    const tx = { query: jest.fn().mockResolvedValue({ rows: [] }) };
    try {
      await allowSeveralFamiliesInTx(tx);
      expect(tx.query).toHaveBeenLastCalledWith('SELECT set_config($1, $2, true)', [SEVERAL_FAMILIES_GUARD_GUC, 'on']);
      if (closed === 'switch') severalFamilies.enabled = false;
      else severalFamilies.backfillsReady = false;
      await allowSeveralFamiliesInTx(tx);
      expect(tx.query).toHaveBeenLastCalledWith('SELECT set_config($1, $2, true)', [SEVERAL_FAMILIES_GUARD_GUC, 'off']);
    } finally { unregister(); }
  });
});
