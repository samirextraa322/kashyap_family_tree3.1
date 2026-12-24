import * as fs from 'fs';
import * as path from 'path';
import { createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

describe('Migration 126 gotra may be unknown', () => {
  let iso: DisposableDatabase;
  const run = (file: string) => iso.client.query(fs.readFileSync(path.resolve(__dirname, '../../../database/migrations', file), 'utf8'));
  const add = async (gotra?: string) => (await iso.client.query(
    gotra ? "INSERT INTO persons (gender, living_status, generation, gotra) VALUES ('FEMALE', 'LIVING', 1, $1) RETURNING id, gotra"
      : "INSERT INTO persons (gender, living_status, generation) VALUES ('FEMALE', 'LIVING', 1) RETURNING id, gotra", gotra ? [gotra] : [])).rows[0];
  const gotraOf = async (id: string) => (await iso.client.query('SELECT gotra FROM persons WHERE id = $1', [id])).rows[0].gotra;

  beforeAll(async () => { iso = await createDisposableDatabase('kashyap_m126'); }, 120000);
  afterAll(async () => { await iso?.cleanup(); });

  it('keeps recorded values, fills in nothing, and goes down and up again', async () => {
    const [unknown, recorded] = [await add(), await add('वशिष्ठ')];
    expect([unknown.gotra, recorded.gotra]).toEqual([null, 'वशिष्ठ']);
    await run('126_gotra_may_be_unknown.down.sql');
    expect([await gotraOf(unknown.id), await gotraOf(recorded.id)]).toEqual(['कश्यप', 'वशिष्ठ']);
    expect((await add()).gotra).toBe('कश्यप');
    await run('126_gotra_may_be_unknown.sql');
    expect((await add()).gotra).toBeNull();
    expect(await gotraOf(recorded.id)).toBe('वशिष्ठ');
  });
});
