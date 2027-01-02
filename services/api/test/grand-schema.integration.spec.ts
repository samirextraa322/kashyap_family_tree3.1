import { randomUUID } from 'crypto';
import { readFileSync } from 'fs';
import { join } from 'path';
import { createDisposableDatabase } from './helpers/disposable-db';

/** J1: migration 180 goes up and down, is not rolled back over data, and keeps a big family's picture its own. */
describe('Common ancestor: migration 180', () => {
  let db: Awaited<ReturnType<typeof createDisposableDatabase>>;
  const file = (name: string) => readFileSync(join(__dirname, '../../../database/migrations', name), 'utf8');
  const up = file('180_common_ancestor.sql');
  const down = file('180_common_ancestor.down.sql');
  const tables = async () => (await db.client.query(
    `SELECT count(*)::int AS n FROM information_schema.tables WHERE table_name IN
      ('family_groups','family_group_nodes','family_joins','family_ancestor_links','family_group_change_proposals','calendar_event_branch_invitations')`)).rows[0].n;

  beforeAll(async () => { db = await createDisposableDatabase('grand_schema'); }, 180000);
  afterAll(async () => { await db?.cleanup(); });

  it('goes down and up again', async () => {
    expect(await tables()).toBe(6);
    await db.client.query(down);
    expect(await tables()).toBe(0);
    await db.client.query(up);
    expect(await tables()).toBe(6);
  });

  it('refuses to go down over a big family', async () => {
    await db.client.query("INSERT INTO family_groups (name_english) VALUES ('Made-up big family')");
    await expect(db.client.query(down)).rejects.toThrow('holds joined-family data');
    expect(await tables()).toBe(6);
    await db.client.query('DELETE FROM family_groups');
  });

  it('a big family picture cannot become a profile or family picture', async () => {
    const group = (await db.client.query("INSERT INTO family_groups (name_english) VALUES ('Made-up big family') RETURNING id")).rows[0].id;
    const account = (await db.client.query('INSERT INTO user_accounts (phone_number) VALUES ($1) RETURNING id', [`+977980${Date.now() % 10_000_000}`])).rows[0].id;
    const asset = (await db.client.query(
      `INSERT INTO media_assets (uploader_user_id, storage_key, bucket, file_name, mime_type, byte_size, is_private, quarantine_status, retention_status, family_group_picture_group_id)
       VALUES ($1, $2, 'private-profiles', 'made-up.png', 'image/png', 1, TRUE, 'CLEAN', 'LEGAL_HOLD', $3) RETURNING id`,
      [account, randomUUID(), group])).rows[0].id;
    await expect(db.client.query('UPDATE user_accounts SET avatar_asset_id = $2 WHERE id = $1', [account, asset])).rejects.toThrow('big-family picture');
    await expect(db.client.query('UPDATE families SET picture_asset_id = $1', [asset])).rejects.toThrow('big-family picture');
  });
});
