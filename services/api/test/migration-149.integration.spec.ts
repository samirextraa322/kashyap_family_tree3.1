import * as fs from 'fs';
import * as path from 'path';
import { FIRST_FAMILY_ID } from '../src/database/repositories/families';
import { createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

/** Migration 149: what was written before is the first family's, and the previous server version keeps writing there. */
describe('Migration 149 (family walls)', () => {
  let iso: DisposableDatabase;
  const file = (name: string) => fs.readFileSync(path.resolve(__dirname, '../../../database/migrations', name), 'utf8');
  /** As the server applies it: one transaction. */
  const run = async (name: string) => {
    await iso.client.query('BEGIN');
    try { await iso.client.query(file(name)); await iso.client.query('COMMIT'); } catch (error) { await iso.client.query('ROLLBACK'); throw error; }
  };
  const rows = async (sql: string, params: unknown[] = []) => (await iso.client.query(sql, params)).rows;
  const id = async (sql: string, params: unknown[] = []) => (await rows(sql, params))[0].id as string;
  const shape = async () => rows(
    `SELECT conrelid::regclass::text AS t, conname AS name, pg_get_constraintdef(oid) AS def FROM pg_constraint
     UNION ALL SELECT tablename, indexname, indexdef FROM pg_indexes WHERE schemaname = 'public'
     UNION ALL SELECT table_name, column_name, data_type || is_nullable || COALESCE(column_default, '') FROM information_schema.columns WHERE table_schema = 'public'
     ORDER BY 1, 2, 3`);
  // Written the way the previous version writes: it never names a family.
  const postBefore = (author: string) => id("INSERT INTO community_posts(author_user_id,title,content,category) VALUES($1,'Fictional','Fictional','DISCUSSION') RETURNING id", [author]);
  const documentBefore = (slug: string) => id('INSERT INTO cultural_documents(slug) VALUES($1) RETURNING id', [slug]);
  let author: string;

  beforeAll(async () => {
    iso = await createDisposableDatabase('mig149', '147');
    author = await id("INSERT INTO user_accounts(phone_number) VALUES('+9779814900001') RETURNING id");
  }, 180000);
  afterAll(async () => { await iso?.drop(); });

  it('goes up, down to exactly the schema before, and up again', async () => {
    const post = await postBefore(author);
    const family = await documentBefore('mig149-family-text');
    const before = await shape();
    await run('149_family_walls.sql');
    expect(await rows('SELECT family_id FROM community_posts WHERE id=$1', [post])).toEqual([{ family_id: FIRST_FAMILY_ID }]);
    expect(await rows('SELECT family_id FROM cultural_documents WHERE id=$1', [family])).toEqual([{ family_id: FIRST_FAMILY_ID }]);
    // An article the app itself brought is nobody's, so it stays everybody's.
    expect(await rows("SELECT DISTINCT family_id FROM cultural_documents WHERE slug LIKE 'learn-%' AND family_topic IS NULL")
      .then((found) => found.filter((r) => r.family_id !== null))).toEqual([]);
    const written = await postBefore(author);
    expect(await rows('SELECT family_id FROM community_posts WHERE id=$1', [written])).toEqual([{ family_id: FIRST_FAMILY_ID }]);

    await run('149_family_walls.down.sql');
    expect(await shape()).toEqual(before);
    await run('149_family_walls.sql');
  }, 120000);

  it('does not go down while a second family exists', async () => {
    await iso.client.query("INSERT INTO families(name_english) VALUES('Madeup Rai family')");
    const before = await shape();
    await expect(run('149_family_walls.down.sql')).rejects.toThrow(/more than one family|second family/i);
    expect(await shape()).toEqual(before);
  });
});
