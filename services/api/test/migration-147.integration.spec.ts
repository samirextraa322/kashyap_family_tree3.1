import * as fs from 'fs';
import * as path from 'path';
import { createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

/** Migration 147 goes up, down and up again, and does not go down over a QR code or an account it made. */
describe('Migration 147 (joining by QR code)', () => {
  let isolated: DisposableDatabase;
  const run = (file: string) => isolated.client.query(fs.readFileSync(path.resolve(__dirname, '../../../database/migrations', file), 'utf8'));
  beforeAll(async () => { isolated = await createDisposableDatabase('mig147'); });
  afterAll(async () => { if (isolated) await isolated.drop(); });

  it('up, down, up', async () => {
    await run('147_qr_join.down.sql');
    expect((await isolated.client.query("SELECT to_regclass('qr_join_codes') AS a, to_regclass('qr_first_emails') AS b")).rows[0]).toEqual({ a: null, b: null });
    await run('147_qr_join.sql');
  });

  it('refuses to go down over an account a code made, and over a code', async () => {
    await isolated.client.query("INSERT INTO user_accounts(phone_number,created_by_qr_at) VALUES(NULL,NOW())");
    await expect(run('147_qr_join.down.sql')).rejects.toThrow('accounts made by a QR code');
    await isolated.client.query('UPDATE user_accounts SET created_by_qr_at=NULL');
    await isolated.client.query(`WITH b AS (INSERT INTO branches(code,name_nepali,name_english) VALUES('M147','काल्पनिक','Fictional') RETURNING id),
      p AS (INSERT INTO persons(branch_id) SELECT id FROM b RETURNING id), u AS (INSERT INTO user_accounts(phone_number) VALUES('+9779800000147') RETURNING id)
      INSERT INTO qr_join_codes(target_person_id,inviter_user_id,inviter_person_id,inviter_session_id,token_hash,expires_at)
      SELECT p.id,u.id,p.id,gen_random_uuid(),repeat('a',64),NOW()+INTERVAL '5 minutes' FROM p,u`);
    await expect(run('147_qr_join.down.sql')).rejects.toThrow('QR join evidence');
    expect((await isolated.client.query('SELECT count(*)::int AS n FROM qr_join_codes')).rows[0].n).toBe(1);
  });
});
