import { Pool } from 'pg';
import { DatabaseService } from '../src/database/database.service';
import { requestQueryBudget } from '../src/database/request-query-budget';
import type { Request, Response } from 'express';
jest.mock('pg',()=>({Pool:jest.fn()}));
describe('SETTINGS 1 request query deadline',()=>{
 const saved={...process.env};
 afterEach(()=>{process.env={...saved};jest.clearAllMocks();});
 it('bounds main request reads and transaction queries without changing migrations, imports, retention or journal defaults',async()=>{
  process.env.NODE_ENV='test';delete process.env.USE_PG_MEM;
  const query=jest.fn().mockResolvedValue({rows:[]}),clientQuery=jest.fn().mockResolvedValue({rows:[]});
  const pool={options:{password:'fictional'},on:jest.fn(),query,connect:jest.fn().mockResolvedValue({query:clientQuery,release:jest.fn()}),end:jest.fn()};
  (Pool as unknown as jest.Mock).mockImplementation(()=>pool);
  const db=new DatabaseService();await db.onModuleInit();query.mockClear();clientQuery.mockClear();
  const run=(path:string,fn:()=>Promise<void>)=>new Promise<void>((resolve,reject)=>requestQueryBudget({path} as Request,{} as Response,()=>{fn().then(resolve,reject);}));
  await run('/health/ready',async()=>{
   await db.query('SELECT 1');expect(clientQuery).toHaveBeenCalledWith('SET statement_timeout = 15000');
   expect(clientQuery).toHaveBeenCalledWith('SELECT 1',undefined);
   expect(clientQuery).toHaveBeenCalledWith('RESET statement_timeout');
   await db.transaction(async client=>{await client.query('SELECT 2');});
   expect(clientQuery).toHaveBeenCalledWith('SELECT 2');
  });
  for(const path of ['/admin/genealogy-imports/a/promote','/admin/retention','/media-operations/inventories/a/advance','/me/export','/profile/retention/review']) await run(path,async()=>{
   await db.query('SELECT 3');expect(query.mock.calls[query.mock.calls.length-1]).toEqual(['SELECT 3',undefined]);
   const client=await db.getClient();await client.query('LONG JOB');expect(clientQuery.mock.calls[clientQuery.mock.calls.length-1]).toEqual(['LONG JOB']);
  });
  await db.query('STARTUP');expect(query.mock.calls[query.mock.calls.length-1]).toEqual(['STARTUP',undefined]);
  await db.journalQuery('JOURNAL');expect(Pool).toHaveBeenLastCalledWith(expect.objectContaining({max:2,query_timeout:10000}));
  expect(Pool).toHaveBeenNthCalledWith(1,expect.not.objectContaining({query_timeout:expect.anything()}));
 });
 it('destroys a request connection if resetting its deadline fails',async()=>{
  process.env.NODE_ENV='test';delete process.env.USE_PG_MEM;
  const release=jest.fn(),query=jest.fn(async(sql:string)=>{
   if(sql==='RESET statement_timeout')throw new Error('synthetic reset failure');
   return {rows:[]};
  });
  (Pool as unknown as jest.Mock).mockImplementation(()=>({on:jest.fn(),connect:async()=>({query,release})}));
  const db=new DatabaseService();await db.onModuleInit();release.mockClear();
  await new Promise<void>((resolve,reject)=>requestQueryBudget({path:'/health/ready'} as Request,{} as Response,()=>{
   db.getClient().then(client=>{client.release();resolve();},reject);
  }));
  await Promise.resolve();expect(release).toHaveBeenCalledWith(true);
 });

});
