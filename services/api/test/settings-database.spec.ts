import { EventEmitter } from 'events';
import { Pool } from 'pg';
import { DatabaseService } from '../src/database/database.service';
import { pureRequestRead, rememberRequestPrivateBranches, requestPrivateBranches, requestRead, requestQueryBudget } from '../src/database/request-query-budget';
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
   expect(Pool).toHaveBeenNthCalledWith(1,expect.not.objectContaining({statement_timeout:expect.anything()}));
   expect(clientQuery).toHaveBeenCalledWith('SELECT 1',undefined);
   expect(clientQuery).not.toHaveBeenCalledWith('RESET statement_timeout');
   clientQuery.mockClear();await db.query('SELECT warm');expect(clientQuery).not.toHaveBeenCalledWith('SET statement_timeout = 15000');
   await db.transaction(async client=>{await client.query('SELECT 2');});
   expect(clientQuery).toHaveBeenCalledWith('SELECT 2');
  });
  for(const path of ['/admin/genealogy-imports/a/promote','/admin/retention','/media-operations/inventories/a/advance','/me/export','/profile/retention/review']) await run(path,async()=>{
   await db.query('SELECT 3');expect(clientQuery).toHaveBeenCalledWith('RESET statement_timeout');expect(clientQuery).toHaveBeenLastCalledWith('SELECT 3',undefined);
   const client=await db.getClient();await client.query('LONG JOB');expect(clientQuery).toHaveBeenLastCalledWith('LONG JOB');client.release();
  });
  await db.query('STARTUP');expect(clientQuery).toHaveBeenLastCalledWith('STARTUP',undefined);
  await db.journalQuery('JOURNAL');expect(Pool).toHaveBeenLastCalledWith(expect.objectContaining({max:2,query_timeout:10000}));
  expect(Pool).toHaveBeenNthCalledWith(1,expect.not.objectContaining({query_timeout:expect.anything()}));
 });
 it('SPEED-59 untouched background connection needs no RESET; each new bounded connection costs exactly one SET',async()=>{
  const clients=Array.from({length:2},()=>({query:jest.fn().mockResolvedValue({rows:[]}),release:jest.fn()}));
  let selected=0;const db=new DatabaseService();Object.assign(db,{pool:{connect:async()=>clients[selected]}});
  await db.query('SELECT background');expect(clients[0].query.mock.calls).toEqual([['SELECT background',undefined]]);
  for(selected=0;selected<2;selected++) {
   const query=clients[selected].query;query.mockClear();
   for(let request=0;request<2;request++) await new Promise<void>((resolve,reject)=>requestQueryBudget({path:'/profile/me',method:'GET'} as Request,{} as Response,()=>{
    db.query('SELECT bounded').then(()=>resolve(),reject);
   }));
   expect(query.mock.calls).toEqual([['SET statement_timeout = 15000'],['SELECT bounded',undefined],['SELECT bounded',undefined]]);
  }
 });
 it('SPEED-59 transaction control and explicitly pure CTEs retain reads; unmarked CTE writes invalidate them',async()=>{
  const client={query:jest.fn().mockResolvedValue({rows:[]}),release:jest.fn()};
  const db=new DatabaseService();Object.assign(db,{pool:{connect:async()=>client}});
  await new Promise<void>((resolve,reject)=>requestQueryBudget({path:'/profile/me',method:'GET'} as Request,{} as Response,()=>{
   (async()=>{
    const read=jest.fn().mockResolvedValue(false);await requestRead('wall',read);rememberRequestPrivateBranches(false);
    await db.transaction(async tx=>{await pureRequestRead(()=>tx.query('WITH answer AS (SELECT 1) SELECT * FROM answer'));});
    await requestRead('wall',read);expect(read).toHaveBeenCalledTimes(1);expect(requestPrivateBranches()).toBe(false);
    await db.query('WITH changed AS (UPDATE fictional SET value=1 RETURNING *) SELECT * FROM changed');
    expect(requestPrivateBranches()).toBeUndefined();await requestRead('wall',read);expect(read).toHaveBeenCalledTimes(2);
   })().then(resolve,reject);
  }));
 });
 it('SPEED-59 a GET write invalidates both privacy reads and branch presence',async()=>{
  const client={query:jest.fn().mockResolvedValue({rows:[]}),release:jest.fn()};
  const db=new DatabaseService();Object.assign(db,{pool:{connect:async()=>client}});
  await new Promise<void>((resolve,reject)=>requestQueryBudget({path:'/profile/me',method:'GET'} as Request,{} as Response,()=>{
   (async()=>{
    const read=jest.fn().mockResolvedValueOnce(false).mockResolvedValue(true);
    rememberRequestPrivateBranches(false);expect(await requestRead('wall',read)).toBe(false);
    await db.query('UPDATE family_branches SET is_private=true WHERE false');
    expect(requestPrivateBranches()).toBeUndefined();expect(await requestRead('wall',read)).toBe(true);
   })().then(resolve,reject);
  }));
 });
 it('SPEED-59 nested transactions finish after bounded failure and release every connection',async()=>{
  jest.useFakeTimers();
  const clients=Array.from({length:2},()=>({query:jest.fn().mockResolvedValue({rows:[]}),release:jest.fn()}));
  let next=0;const connect=jest.fn(async()=>clients[next++ % clients.length]);
  const db=new DatabaseService();Object.assign(db,{pool:{connect}});
  try {
   const run=new Promise<void>((resolve,reject)=>requestQueryBudget({path:'/profile/me',method:'GET'} as Request,{} as Response,()=>{
    Promise.allSettled([db.transaction(async()=>db.query('SELECT nested')),db.transaction(async()=>db.query('SELECT nested'))]).then(results=>{
     expect(results.some(result=>result.status==='rejected')).toBe(true);
     expect(clients.reduce((sum,client)=>sum+client.release.mock.calls.length,0)).toBe(connect.mock.calls.length);
     expect(connect.mock.calls.length).toBeLessThanOrEqual(3);resolve();
    }).catch(reject);
   }));
   await jest.advanceTimersByTimeAsync(5000);await run;
  } finally {jest.useRealTimers();}
 });
 it.each(['finish','close'])('SPEED-59 unawaited work after %s completes with its request deadline',async event=>{
  const res=new EventEmitter(),client={query:jest.fn().mockResolvedValue({rows:[]}),release:jest.fn()};
  const db=new DatabaseService();Object.assign(db,{pool:{connect:async()=>client}});
  let resume!:()=>void;
  const gate=new Promise<void>(resolve=>{resume=resolve;});
  const done=new Promise<void>((resolve,reject)=>requestQueryBudget({path:'/profile/me',method:'GET'} as Request,res as unknown as Response,()=>{
   void (async()=>{await gate;await db.query('SELECT notice');})().then(resolve,reject);
  }));
  res.emit(event);resume();await done;
  expect(client.query).toHaveBeenCalledWith('SET statement_timeout = 15000');
  expect(client.query).toHaveBeenCalledWith('SELECT notice',undefined);
  expect(client.release).toHaveBeenCalledTimes(1);
 });
 it('SPEED-59 two-step write completes after disconnect and returns every place',async()=>{
  const res=new EventEmitter(),client={query:jest.fn().mockResolvedValue({rows:[]}),release:jest.fn()};
  const db=new DatabaseService();Object.assign(db,{pool:{connect:async()=>client}});
  await new Promise<void>((resolve,reject)=>requestQueryBudget({path:'/profile/me',method:'POST'} as Request,res as unknown as Response,()=>{
   (async()=>{
    await db.query('UPDATE fictional SET step=1');res.emit('close');
    await db.query('UPDATE fictional SET step=2');
    const one=await db.getClient(),two=await db.getClient();one.release();two.release();
    expect(client.query).toHaveBeenCalledWith('UPDATE fictional SET step=2',undefined);
    expect(client.release).toHaveBeenCalledTimes(4);
   })().then(resolve,reject);
  }));
 });
 it('SPEED-59 disconnect during pool acquisition still uses and releases the connection',async()=>{
  const res=new EventEmitter(),client={query:jest.fn().mockResolvedValue({rows:[]}),release:jest.fn()};
  let grant!: (value: typeof client)=>void;
  const db=new DatabaseService();Object.assign(db,{pool:{connect:()=>new Promise<typeof client>(resolve=>{grant=resolve;})}});
  await new Promise<void>((resolve,reject)=>requestQueryBudget({path:'/profile/me',method:'GET'} as Request,res as unknown as Response,()=>{
   (async()=>{
    const pending=db.getClient();await Promise.resolve();res.emit('close');grant(client);
    const acquired=await pending;await acquired.query('SELECT notice');acquired.release();acquired.release();
    expect(client.release).toHaveBeenCalledTimes(1);
    expect(client.query).toHaveBeenCalledWith('SET statement_timeout = 15000');
   })().then(resolve,reject);
  }));
 });
 it('SPEED-59 SELECT photo initialization discards remembered reads',async()=>{
  const client={query:jest.fn().mockResolvedValue({rows:[]}),release:jest.fn()};
  const db=new DatabaseService();Object.assign(db,{pool:{connect:async()=>client}});
  await new Promise<void>((resolve,reject)=>requestQueryBudget({path:'/profile/me',method:'GET'} as Request,{} as Response,()=>{
   (async()=>{
    const read=jest.fn().mockResolvedValue(false);await requestRead('wall',read);rememberRequestPrivateBranches(false);
    await db.query('SELECT initialize_family_photo($1)', ['fictional']);
    expect(requestPrivateBranches()).toBeUndefined();await requestRead('wall',read);expect(read).toHaveBeenCalledTimes(2);
   })().then(resolve,reject);
  }));
 });
 it('destroys a connection if changing to the long job deadline fails',async()=>{
  process.env.NODE_ENV='test';delete process.env.USE_PG_MEM;
  const release=jest.fn(),query=jest.fn(async(sql:string)=>{
   if(sql==='RESET statement_timeout')throw new Error('synthetic reset failure');
   return {rows:[]};
  });
  (Pool as unknown as jest.Mock).mockImplementation(()=>({on:jest.fn(),connect:async()=>({query,release})}));
  const client={query,release};
  (Pool as unknown as jest.Mock).mockImplementation(()=>({on:jest.fn(),connect:async()=>client}));
  const db=new DatabaseService();await db.onModuleInit();
  await new Promise<void>((resolve,reject)=>requestQueryBudget({path:'/profile/me',method:'GET'} as Request,{} as Response,()=>{
   db.query('SELECT bounded').then(()=>resolve(),reject);
  }));release.mockClear();
  await expect(db.getClient()).rejects.toThrow('synthetic reset failure');
  expect(release).toHaveBeenCalledWith(true);
 });

});
