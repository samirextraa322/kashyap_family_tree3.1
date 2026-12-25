import * as fs from 'fs';
import * as path from 'path';
import { createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

/** Migration 139 goes up, down and up again, and never turns a post for relatives into a post for everyone. */
describe('Migration 139 (who a post is for)', () => {
  let isolated: DisposableDatabase;
  const run = (file: string) => isolated.client.query(fs.readFileSync(path.resolve(__dirname, '../../../database/migrations', file), 'utf8'));
  beforeAll(async () => { isolated = await createDisposableDatabase('mig139'); });
  afterAll(async () => { if (isolated) await isolated.drop(); });

  it('keeps existing posts for everyone, and refuses to go down while a post is for relatives', async () => {
    const user = (await isolated.client.query("INSERT INTO user_accounts(phone_number) VALUES('+9779800000139') RETURNING id")).rows[0].id;
    await run('139_family_feed.down.sql');
    // Written the way the previous version writes: without an audience.
    const id = (await isolated.client.query(
      "INSERT INTO community_posts(author_user_id,title,content) VALUES($1,'Fictional','Fictional') RETURNING id", [user])).rows[0].id;
    await run('139_family_feed.sql');
    const audience = async () => (await isolated.client.query('SELECT audience FROM community_posts WHERE id=$1', [id])).rows[0].audience;
    expect(await audience()).toBe('EVERYONE');

    await isolated.client.query("UPDATE community_posts SET audience='RELATIVES' WHERE id=$1", [id]);
    await expect(run('139_family_feed.down.sql')).rejects.toThrow('posts for relatives exist');
    expect(await audience()).toBe('RELATIVES');
    await expect(isolated.client.query("UPDATE community_posts SET audience='SOMEBODY' WHERE id=$1", [id])).rejects.toThrow(/check/);
  });
});
