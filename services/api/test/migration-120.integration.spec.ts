import * as fs from 'fs';
import * as path from 'path';
import { createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

/** Migration 120 goes up, down and up again, and does not go down over somebody's choice. */
describe('Migration 120 family circles', () => {
  let iso: DisposableDatabase;
  const run = (file: string) => iso.client.query(fs.readFileSync(path.resolve(__dirname, '../../../database/migrations', file), 'utf8'));
  const settings = async () => (await iso.client.query("SELECT setting_key, value FROM application_settings WHERE setting_key LIKE 'visibility.%generations' ORDER BY 1")).rows;
  const hasColumn = async () => (await iso.client.query("SELECT 1 FROM information_schema.columns WHERE table_name = 'persons' AND column_name = 'show_in_family_line'")).rowCount;
  const start = [{ setting_key: 'visibility.family_line_generations', value: 0 }, { setting_key: 'visibility.relatives_generations', value: 2 }];

  beforeAll(async () => { iso = await createDisposableDatabase('kashyap_m120'); }, 120000);
  afterAll(async () => { await iso?.cleanup(); });

  it('up, down, up', async () => {
    expect(await settings()).toEqual(start);
    await run('120_family_circles.down.sql');
    expect([await settings(), await hasColumn()]).toEqual([[], 0]);
    await run('120_family_circles.sql');
    expect([await settings(), await hasColumn()]).toEqual([start, 1]);
  });

  it('refuses to go down when somebody chose to be on the family line', async () => {
    await iso.client.query("INSERT INTO persons (gender, living_status, generation, show_in_family_line) VALUES ('MALE', 'LIVING', 1, TRUE)");
    await expect(run('120_family_circles.down.sql')).rejects.toThrow('family visibility choices');
    await iso.client.query('ROLLBACK').catch(() => undefined);
    expect(await hasColumn()).toBe(1);
  });
});
