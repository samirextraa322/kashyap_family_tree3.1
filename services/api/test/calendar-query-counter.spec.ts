import { DatabaseService } from '../src/database/database.service';
import { countQueries } from './helpers/count-database-queries';

describe('SPEED-59 calendar checkout isolation', () => {
  function fixture() {
    const query = jest.fn().mockResolvedValue({ rows: [] }), release = jest.fn();
    const physical = { query, release }, db = new DatabaseService();
    Object.assign(db, { pool: { connect: async () => physical } });
    return { db, physical, query, release };
  }
  it('5000 ordinary and 5000 counted checkouts never mutate or stack physical wrappers', async () => {
    const { db, physical, query, release } = fixture();
    for (let i = 0; i < 5000; i++) await db.query('SELECT ordinary');
    expect(physical.query).toBe(query); expect(physical.release).toBe(release);
    expect(query).toHaveBeenCalledTimes(5000); expect(release).toHaveBeenCalledTimes(5000);
    query.mockClear(); release.mockClear();
    const counted = await countQueries(db, async () => {
      for (let i = 0; i < 5000; i++) {
        if (i % 2 === 0) await db.query('SELECT counted');
        else await db.transaction(async client => { await db.query('SELECT counted', [], client); });
      }
    });
    expect(counted.report.total).toBe(10000);
    expect(query).toHaveBeenCalledTimes(10000); expect(release).toHaveBeenCalledTimes(5000);
    expect(physical.query).toBe(query); expect(physical.release).toBe(release);
    await db.query('SELECT after');
    expect(query).toHaveBeenCalledTimes(10001); expect(release).toHaveBeenCalledTimes(5001);
  });
  it('failed queries and abandoned transactions return every checkout and restore instrumentation', async () => {
    const { db, query, release } = fixture(), getClient = db.getClient;
    const failure = new Error('fictional failure');
    query.mockRejectedValueOnce(failure);
    await expect(countQueries(db, () => db.query('SELECT fails'))).rejects.toBe(failure);
    expect(release).toHaveBeenCalledTimes(1);
    await expect(countQueries(db, async () => {
      const client = await db.getClient(); await client.query('BEGIN'); throw failure;
    })).rejects.toBe(failure);
    expect(release).toHaveBeenCalledTimes(2); expect(release).toHaveBeenLastCalledWith(true);
    expect(db.getClient).toBe(getClient);
    await db.query('SELECT recovers'); expect(release).toHaveBeenCalledTimes(3);
  });
});
