import { readFileSync } from 'fs';
import { resolve } from 'path';
import { createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';
describe('T09/T15 migration 171 notification source',()=>{
 let iso:DisposableDatabase;
 const sql=(down=false)=>readFileSync(resolve(__dirname,`../../../database/migrations/171_family_notices${down?'.down':''}.sql`),'utf8');
 const run=async(text:string)=>{await iso.client.query('BEGIN');try{await iso.client.query(text);await iso.client.query('COMMIT');}catch(e){await iso.client.query('ROLLBACK');throw e;}};
 beforeAll(async()=>{iso=await createDisposableDatabase('mig171');},180000);
 afterAll(async()=>{await iso?.drop();});
 it('upgrade backfills local follow sources, rollback retains subscriptions and source metadata',async()=>{
  const account=(await iso.client.query('INSERT INTO user_accounts DEFAULT VALUES RETURNING id')).rows[0].id as string;
  const person=(await iso.client.query("INSERT INTO persons(gender,living_status) VALUES('UNKNOWN','LIVING') RETURNING id,family_id")).rows[0];
  await run(sql(true));
  const follow=(await iso.client.query("INSERT INTO notification_follows(user_id,target_type,target_key,person_id) VALUES($1,'PERSON',$2::text,$2::uuid) RETURNING id",[account,person.id])).rows[0].id as string;
  await run(sql());
  await iso.client.query(readFileSync(resolve(__dirname,'../../../database/backfills/171_family_notices.sql'),'utf8'));
  expect((await iso.client.query('SELECT family_id FROM notification_follows WHERE id=$1',[follow])).rows[0].family_id).toBe(person.family_id);
  await run(sql(true));expect((await iso.client.query('SELECT id FROM notification_follows WHERE id=$1',[follow])).rows).toHaveLength(1);
  await run(sql());
 });
 it('T09/T15 version 57 and disabled inserts always save family, including conflict retries',async()=>{
  const account=(await iso.client.query('INSERT INTO user_accounts DEFAULT VALUES RETURNING id')).rows[0].id;
  const p=(await iso.client.query("INSERT INTO persons(gender,living_status) VALUES('UNKNOWN','LIVING') RETURNING id,family_id")).rows[0];
  const insert="INSERT INTO notification_follows(user_id,target_type,target_key,person_id) VALUES($1,'PERSON',$2::text,$2::uuid) ON CONFLICT(user_id,target_type,target_key) DO UPDATE SET target_key=EXCLUDED.target_key RETURNING id,family_id";
  const first=(await iso.client.query(insert,[account,p.id])).rows[0];
  expect(first.family_id).toBe(p.family_id);
  // Simulate a row predating inference, then exercise an unchanged released-server retry.
  await iso.client.query('ALTER TABLE notification_follows DISABLE TRIGGER notification_follows_source');
  try {await iso.client.query('UPDATE notification_follows SET family_id=NULL WHERE id=$1',[first.id]);}
  finally {await iso.client.query('ALTER TABLE notification_follows ENABLE TRIGGER notification_follows_source');}
  expect((await iso.client.query(insert,[account,p.id])).rows[0].family_id).toBe(p.family_id);
  const batch=readFileSync(resolve(__dirname,'../../../database/backfills/171_family_notices.sql'),'utf8');
  await iso.client.query(batch);await iso.client.query(batch);
 });

});
