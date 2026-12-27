import { readFileSync } from 'fs';
import { resolve } from 'path';
import { hiddenEventHostsSql } from '../src/database/repositories/branch-wall';
import { eventListVisibility, eventVisibility, eventViewableOrSuperAdmin } from '../src/modules/calendar/calendar-eligibility';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

/** NEXT-51: permission graphs must not inflate plans for ordinary calendar work. */
describe('NEXT-51 calendar visibility planning boundary (real PostgreSQL)', () => {
  let iso: DisposableDatabase;
  beforeAll(async () => {
    iso = await createDisposableDatabase('calendar_visibility_plan');
    await assertDatabaseIsolation(iso.client, iso.dbName);
  });
  afterAll(async () => { await iso?.drop(); });

  it('NEXT-51 keeps recursive branch estimates out of plans, even for unbounded callers and both Super Admin paths', async () => {
    for (const predicate of [eventVisibility(), eventListVisibility(), eventViewableOrSuperAdmin()]) {
      const result = await iso.client.query(`EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON)
        SELECT e.id FROM calendar_events e CROSS JOIN user_accounts u WHERE ${predicate}`);
      const plan = result.rows[0]['QUERY PLAN'][0];
      expect(JSON.stringify(plan.Plan).includes('Recursive Union')).toBe(false);
      // The graph is present once as an opaque scan, never twice around an OR.
      const scans = JSON.stringify(plan.Plan).match(/"Function Name":"calendar_hidden_event_hosts"/g) ?? [];
      expect(scans).toHaveLength(1);
    }
  });

  it('NEXT-51 never plans the supplied graph without an active private branch', async () => {
    // Deliberately invalid SQL proves the gate returns before parsing/planning it.
    const result = await iso.client.query(
      "SELECT * FROM calendar_hidden_event_hosts('SELECT next51_graph_must_not_be_planned',NULL::uuid,NULL::uuid)",
    );
    expect(result.rows).toEqual([]);
  });

  it('NEXT-51 leaves the caller JIT setting alone and the migration rolls back cleanly', async () => {
    await iso.client.query('BEGIN');
    try {
      await iso.client.query('SET LOCAL jit=on');
      await iso.client.query(hiddenEventHostsSql());
      expect((await iso.client.query('SHOW jit')).rows[0].jit).toBe('on');
      const migration = resolve(__dirname, '../../../database/migrations/165_calendar_visibility_plan');
      await iso.client.query(readFileSync(migration + '.down.sql', 'utf8'));
      await iso.client.query(readFileSync(migration + '.sql', 'utf8'));
      expect((await iso.client.query(hiddenEventHostsSql())).rows).toEqual([]);
    } finally {
      await iso.client.query('ROLLBACK');
    }
  });
});
