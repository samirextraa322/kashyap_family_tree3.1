import type { Request, Response } from 'express';
import { DatabaseService } from '../src/database/database.service';
import { requestQueryBudget } from '../src/database/request-query-budget';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

describe('SETTINGS 1 server-side request query timeout (real PostgreSQL)',()=>{
 let iso:DisposableDatabase,db:DatabaseService;
 beforeAll(async()=>{
  iso=await createDisposableDatabase('settings_budget');db=new DatabaseService();await db.onModuleInit();
  await assertDatabaseIsolation(db,iso.dbName);
 },60000);
 afterAll(async()=>{if(db)await db.onModuleDestroy();if(iso)await iso.drop();});
 const run=(path:string,fn:()=>Promise<void>)=>new Promise<void>((resolve,reject)=>{
  requestQueryBudget({path} as Request,{} as Response,()=>{fn().then(resolve,reject);});
 });
 it('bounds requests and transactions on PostgreSQL, then restores the baseline for long jobs and journal writes',async()=>{
  const setting=async()=>String((await db.query<{statement_timeout:string}>('SHOW statement_timeout')).rows[0].statement_timeout);
  const baseline=await setting();
  await run('/health/ready',async()=>{
   expect(await setting()).toBe('15s');
   await db.transaction(async client=>{
    expect((await client.query('SHOW statement_timeout')).rows[0].statement_timeout).toBe('15s');
   });
  });
  await run('/health/ready',async()=>{
   const client=await db.getClient();await client.query("SET statement_timeout='1s'");client.release();
   expect(await setting()).toBe('15s');
  });
  const longClient=await db.getClient();await longClient.query('RESET statement_timeout');
  expect((await longClient.query('SHOW statement_timeout')).rows[0].statement_timeout).toBe(baseline);longClient.release();
  for(const path of ['/admin/genealogy-imports/a/promote','/admin/retention','/media-operations/inventories','/me/export']) {
   await run(path,async()=>{expect(await setting()).toBe(baseline);});
  }
  expect(await setting()).toBe(baseline);
  expect((await db.journalQuery('SHOW statement_timeout')).rows[0].statement_timeout).toBe(baseline);
 });
});
