import { readFileSync } from 'fs';
import { resolve } from 'path';
import { createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

describe('T05 migration 168 private waiting choices and safe rollback', () => {
  let db: DisposableDatabase;
  const sql = (suffix: string) => readFileSync(resolve(__dirname, `../../../database/migrations/168_join_profile_choices${suffix}.sql`), 'utf8');
  beforeAll(async () => { db = await createDisposableDatabase('migration168'); }, 120000);
  afterAll(async () => { await db?.cleanup(); });
  it('drops terminal wishes, refuses pending data loss, and upgrades after rollback', async () => {
    // Newest first: 173 owns triggers on the join_profile columns removed by 168.
    await db.client.query(readFileSync(resolve(__dirname, '../../../database/migrations/173_family_picture_place_version.down.sql'), 'utf8'));
    const account=(await db.client.query('INSERT INTO user_accounts DEFAULT VALUES RETURNING id')).rows[0].id as string;
    const person=(await db.client.query("INSERT INTO persons(gender,living_status) VALUES('UNKNOWN','LIVING') RETURNING id")).rows[0].id as string;
    const claim=(await db.client.query("INSERT INTO profile_claims(target_person_id,claimant_user_id,status,relationship_description,statement_of_truth,join_profile) VALUES($1,$2,'PENDING_TIER1','Fictional',true,$3) RETURNING id",[person,account,{names:[]}])).rows[0].id as string;
    await expect(db.client.query(sql('.down'))).rejects.toThrow('Pending join profile choices');
    await db.client.query('ROLLBACK');
    expect((await db.client.query('SELECT join_profile FROM profile_claims WHERE id=$1',[claim])).rows[0].join_profile).toEqual({names:[]});
    await db.client.query("UPDATE profile_claims SET status='WITHDRAWN' WHERE id=$1",[claim]);
    expect((await db.client.query('SELECT join_profile FROM profile_claims WHERE id=$1',[claim])).rows[0].join_profile).toBeNull();
    await db.client.query(sql('.down'));
    expect((await db.client.query("SELECT column_name FROM information_schema.columns WHERE table_name='profile_claims' AND column_name='join_profile'")).rows).toHaveLength(0);
    await db.client.query(sql(''));
    expect((await db.client.query('SELECT join_profile FROM profile_claims WHERE id=$1',[claim])).rows[0].join_profile).toBeNull();
  });
});
