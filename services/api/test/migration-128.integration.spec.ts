import * as fs from 'fs';
import * as path from 'path';
import { createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

/** Migration 128 goes up, down and up again, and does not go down over an invitation. */
describe('Migration 128 (relative invitations)', () => {
  let isolated: DisposableDatabase;
  const run = (file: string) => isolated.client.query(fs.readFileSync(path.resolve(__dirname, '../../../database/migrations', file), 'utf8'));
  beforeAll(async () => { isolated = await createDisposableDatabase('mig128'); });
  afterAll(async () => { if (isolated) await isolated.drop(); });

  it('up, down, up', async () => {
    await run('128_relative_invitations.down.sql');
    expect((await isolated.client.query("SELECT to_regclass('relative_invitations') AS t")).rows[0].t).toBeNull();
    await run('128_relative_invitations.sql');
  });

  it('refuses to go down when somebody was invited', async () => {
    await isolated.client.query(`WITH b AS (INSERT INTO branches(code,name_nepali,name_english) VALUES('M128','काल्पनिक','Fictional') RETURNING id),
      p AS (INSERT INTO persons(branch_id) SELECT id FROM b RETURNING id), u AS (INSERT INTO user_accounts(phone_number) VALUES('+9779800000128') RETURNING id)
      INSERT INTO relative_invitations(target_person_id,inviter_user_id,inviter_person_id,relation,token_hash,expires_at)
      SELECT p.id,u.id,p.id,'CHILD',repeat('a',64),NOW()+INTERVAL '7 days' FROM p,u`);
    await expect(run('128_relative_invitations.down.sql')).rejects.toThrow('relative invitation evidence');
  });
});
