import { readFileSync } from 'fs';
import { resolve } from 'path';
import { createDisposableDatabase, assertDatabaseIsolation, DisposableDatabase } from './helpers/disposable-db';

describe('SPEED-60 migration 176 (real PostgreSQL, manager only)', () => {
  let iso:DisposableDatabase;
  beforeAll(async()=>{
    iso=await createDisposableDatabase('speed60_index');
    await assertDatabaseIsolation(iso.client,iso.dbName);
  },60000);
  afterAll(async()=>{await iso?.cleanup();});
  it('installs a valid partial event lookup index, rolls down concurrently, and can rebuild',async()=>{
    const lookup = async()=> (await iso.client.query(`SELECT i.indisvalid,pg_get_indexdef(i.indexrelid) AS definition
      FROM pg_index i WHERE i.indexrelid=to_regclass('idx_audit_outbox_calendar_notice')`)).rows;
    expect(await lookup()).toEqual([expect.objectContaining({indisvalid:true,definition:expect.stringContaining('entity_id')})]);
    await iso.client.query(readFileSync(resolve(__dirname,'../../../database/migrations/176_calendar_notice_lookup.down.sql'),'utf8'));
    expect(await lookup()).toEqual([]);
    await iso.client.query(readFileSync(resolve(__dirname,'../../../database/migrations/176_calendar_notice_lookup.sql'),'utf8'));
    expect(await lookup()).toEqual([expect.objectContaining({indisvalid:true})]);
  });
});
