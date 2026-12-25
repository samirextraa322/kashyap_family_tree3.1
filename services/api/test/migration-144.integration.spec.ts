import * as fs from 'fs';
import * as path from 'path';
import { createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

/** Migration 144 leaves the schema as it was after going down, and refuses to drop words a family wrote. */
describe('Migration 144 (our roots)', () => {
  let iso: DisposableDatabase;
  const run = (file: string) => iso.client.query(fs.readFileSync(path.resolve(__dirname, '../../../database/migrations', file), 'utf8'));
  const shape = async () => (await iso.client.query(
    `SELECT conrelid::regclass::text AS t, conname, pg_get_constraintdef(oid) AS def FROM pg_constraint
      WHERE conrelid::regclass::text LIKE 'cultural_%' UNION ALL
     SELECT tablename, indexname, indexdef FROM pg_indexes WHERE tablename LIKE 'cultural_%' ORDER BY 1, 2, 3`)).rows;
  beforeAll(async () => { iso = await createDisposableDatabase('mig144', '141'); }, 90000);
  afterAll(async () => { if (iso) await iso.drop(); });

  it('goes up, down and up again', async () => {
    const before = await shape();
    await run('144_our_roots.sql');
    await run('144_our_roots.down.sql');
    expect(await shape()).toEqual(before);
    await run('144_our_roots.sql');
  });

  it('a family text always belongs to exactly one branch or one gotra', async () => {
    const branch = (await iso.client.query("INSERT INTO branches(code,name_nepali,name_english) VALUES('M144','बनावटी','Made-up') RETURNING id")).rows[0].id;
    const add = (topic: string | null, b: string | null, g: string | null) =>
      iso.client.query('INSERT INTO cultural_documents(slug,family_topic,family_branch_id,family_gotra) VALUES(gen_random_uuid()::text,$1,$2,$3)', [topic, b, g]);
    await expect(add('VILLAGE', null, null)).rejects.toThrow(/family_check/);
    await expect(add('VILLAGE', branch, 'क-गोत्र')).rejects.toThrow(/family_check/);
    await expect(add(null, branch, null)).rejects.toThrow(/family_check/);
    await expect(add('CASTE', branch, null)).rejects.toThrow(/family_check/);
    await add('VILLAGE', branch, null);
    await expect(run('144_our_roots.down.sql')).rejects.toThrow(/Family texts exist/);
  });
});
