import { readFileSync } from 'fs';
import { join } from 'path';
import { createDisposableDatabase } from './helpers/disposable-db';

describe('R14 migration 173',()=>{
 let db:Awaited<ReturnType<typeof createDisposableDatabase>>;
 beforeAll(async()=>{db=await createDisposableDatabase('migration_173');},180000);
 afterAll(async()=>{if(db)await db.cleanup();});
 it('R14-M01 down/up round trip works without retained family pictures and rolls back cleanly',async()=>{
  const up=readFileSync(join(__dirname,'../../../database/migrations/173_family_picture_place_version.sql'),'utf8');
  const down=readFileSync(join(__dirname,'../../../database/migrations/173_family_picture_place_version.down.sql'),'utf8');
  await db.client.query('BEGIN');
  try {
   await db.client.query(down);
   expect((await db.client.query("SELECT 1 FROM information_schema.columns WHERE table_name='families' AND column_name='picture_asset_id'")).rows).toHaveLength(0);
   await db.client.query(up);
   expect((await db.client.query("SELECT 1 FROM information_schema.columns WHERE table_name='families' AND column_name='picture_asset_id'")).rows).toHaveLength(1);
  }finally{await db.client.query('ROLLBACK');}
 });
 it('R14-M02 has no write invalidation or reaction storage',async()=>{
  expect((await db.client.query("SELECT 1 FROM information_schema.columns WHERE table_name='families' AND column_name='access_version'")).rows).toHaveLength(0);
  expect((await db.client.query("SELECT 1 FROM pg_trigger WHERE tgname LIKE 'family_cache_%'")).rows).toHaveLength(0);
  expect((await db.client.query("SELECT to_regclass('chat_message_reactions') AS name")).rows[0].name).toBeNull();
 });
});
