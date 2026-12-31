import { readFileSync } from 'fs';
import { resolve } from 'path';
import { createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

describe('T08/T15 migration 170 chat sources',()=>{
 let iso:DisposableDatabase;
 const sql=(down=false)=>readFileSync(resolve(__dirname,`../../../database/migrations/170_family_jobs_chat${down?'.down':''}.sql`),'utf8');
 const backfillSql=(down=false)=>readFileSync(resolve(__dirname,`../../../database/migrations/174_background_backfill_files${down?'.down':''}.sql`),'utf8');
 const run=async(text:string)=>{await iso.client.query('BEGIN');try{await iso.client.query(text);await iso.client.query('COMMIT');}catch(e){await iso.client.query('ROLLBACK');throw e;}};
 beforeAll(async()=>{iso=await createDisposableDatabase('mig170');},180000);
 afterAll(async()=>{await iso?.drop();});
 it('upgrades and rolls back while retaining legacy chats',async()=>{
   const account=(await iso.client.query('INSERT INTO user_accounts DEFAULT VALUES RETURNING id')).rows[0].id as string;
   const chat=(await iso.client.query("INSERT INTO chat_conversations(conversation_type,is_group,created_by,title) VALUES('GROUP',true,$1,'Fictional legacy') RETURNING id",[account])).rows[0].id as string;
   // Newest first: 174 owns triggers on family_id columns removed by 170.
   await run(`${backfillSql(true)}\n${sql(true)}`);
   await run(`${sql()}\n${backfillSql()}`);
   expect((await iso.client.query('SELECT family_id FROM chat_conversations WHERE id=$1',[chat])).rows[0].family_id).toBeNull();
 });
 it('refuses to erase enabled provenance or to move a scoped group',async()=>{
   const account=(await iso.client.query('INSERT INTO user_accounts DEFAULT VALUES RETURNING id')).rows[0].id as string;
   const family=(await iso.client.query("INSERT INTO families(name_english) VALUES('Fictional scope') RETURNING id")).rows[0].id as string;
   const chat=(await iso.client.query("INSERT INTO chat_conversations(conversation_type,is_group,created_by,title,family_id,family_scope_version) VALUES('GROUP',true,$1,'Fictional scoped',$2,1) RETURNING id",[account,family])).rows[0].id as string;
   await expect(run(`${backfillSql(true)}\n${sql(true)}`)).rejects.toThrow('rollback refused');
   await expect(iso.client.query('UPDATE chat_conversations SET family_id=NULL WHERE id=$1',[chat])).rejects.toMatchObject({code:'23514'});
 });
});
