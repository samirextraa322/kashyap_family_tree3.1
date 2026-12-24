import * as fs from 'fs';
import * as path from 'path';
import { createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

/** Migration 124 goes up, down and up again. */
describe('Migration 124 shraddha remembrance', () => {
  let iso: DisposableDatabase;
  const run = (file: string) => iso.client.query(fs.readFileSync(path.resolve(__dirname, '../../../database/migrations', file), 'utf8'));
  const tables = async () => (await iso.client.query("SELECT 1 FROM information_schema.tables WHERE table_name LIKE 'shraddha\\_%'")).rowCount;
  const categories = async () => (await iso.client.query(
    "SELECT pg_get_constraintdef(oid) AS def FROM pg_constraint WHERE conname='notification_inbox_category_check'")).rows[0].def as string;

  beforeAll(async () => { iso = await createDisposableDatabase('kashyap_m124'); }, 120000);
  afterAll(async () => { await iso?.cleanup(); });

  it('up, down, up', async () => {
    expect(await tables()).toBe(6);
    expect(await categories()).toContain('REMEMBRANCE');
    await run('124_shraddha_remembrance.down.sql');
    expect(await tables()).toBe(0);
    expect(await categories()).not.toContain('REMEMBRANCE');
    await run('124_shraddha_remembrance.sql');
    expect(await tables()).toBe(6);
    expect(await categories()).toContain('REMEMBRANCE');
  });
});
