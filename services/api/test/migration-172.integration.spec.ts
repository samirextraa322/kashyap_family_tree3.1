import { Client } from 'pg';
import { readFileSync } from 'fs';
import { resolve } from 'path';
import { createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';
describe('R13-SPEED migration 172',()=>{
 let iso:DisposableDatabase;
 const sql=(down=false)=>readFileSync(resolve(__dirname,`../../../database/migrations/172_database_jit${down?'.down':''}.sql`),'utf8');
 const fresh=async()=>{const c=new Client({connectionString:iso.databaseUrl});try{await c.connect();return(await c.query<{jit:string}>('SHOW jit')).rows[0].jit;}finally{await c.end();}};
 beforeAll(async()=>{iso=await createDisposableDatabase('mig172');},180000);
 afterAll(async()=>{await iso?.drop();});
 it('R13-SPEED cloned databases and fresh connections default off',async()=>{
  expect((await iso.client.query('SHOW jit')).rows[0].jit).toBe('off');expect(await fresh()).toBe('off');
 });
 it('R13-SPEED repeatable up affects new sessions; down resets',async()=>{
  await iso.client.query('SET jit=on');await iso.client.query(sql());await iso.client.query(sql());
  expect((await iso.client.query('SHOW jit')).rows[0].jit).toBe('on');expect(await fresh()).toBe('off');
  await iso.client.query(sql(true));
  expect((await iso.client.query("SELECT 1 FROM pg_db_role_setting WHERE setdatabase=(SELECT oid FROM pg_database WHERE datname=current_database()) AND setrole=0 AND 'jit=off'=ANY(setconfig)")).rows).toHaveLength(0);
  await iso.client.query(sql());
 });
 it('R13-SPEED denied database ownership raises NOTICE',async()=>{
  const role=`${iso.dbName}_limited`,notices:string[]=[];
  const collect=(notice:{message?:string})=>{notices.push(notice.message??'');};
  await iso.client.query(`CREATE ROLE "${role}"`);iso.client.on('notice',collect);
  try{await iso.client.query(`SET ROLE "${role}"`);await iso.client.query(sql());await iso.client.query(sql(true));expect(notices.filter(n=>n.startsWith('Migration 172:'))).toHaveLength(2);}
  finally{await iso.client.query('RESET ROLE');iso.client.removeListener('notice',collect);await iso.client.query(`DROP ROLE "${role}"`);}
 });
});
