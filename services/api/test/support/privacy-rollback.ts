import {readdirSync,readFileSync,writeFileSync,mkdirSync} from 'fs';
import {join,dirname} from 'path';
import type { PoolClient } from 'pg';
import type { TwoFamilyFixture } from './two-family-fixture';
/** Real SQL/locks and production transactions; discard each route's probes after assertions. */
export async function privacyRollback(f:TwoFamilyFixture,work:()=>Promise<void>):Promise<void> {
 const files=new Map<string,Buffer>();
 const save=(dir:string)=>{for(const entry of readdirSync(dir,{withFileTypes:true})){const path=join(dir,entry.name);if(entry.isDirectory())save(path);else files.set(path,readFileSync(path));}};
 save(f.storageRoot);
 const connection=await f.db.getClient();
 const original=f.db.query.bind(f.db) as typeof f.db.query;
 let depth=0;
 const client=new Proxy(connection,{
  get(target,key){
   if(key==='release')return ()=>undefined;
   if(key==='query')return async(sql:string,values?:unknown[])=>{
    // Isolation/race semantics are covered by dedicated concurrency suites; this wrapper only rolls back HTTP matrix probes.
    if(/^SET TRANSACTION ISOLATION LEVEL /i.test(sql))return target.query('SELECT 1');
    if(/^BEGIN(?: |$)/i.test(sql))return target.query(`SAVEPOINT privacy_${++depth}`);
    if(sql==='COMMIT')return target.query(`RELEASE SAVEPOINT privacy_${depth--}`);
    if(sql==='ROLLBACK'){
     await target.query(`ROLLBACK TO SAVEPOINT privacy_${depth}`);
     return target.query(`RELEASE SAVEPOINT privacy_${depth--}`);
    }
    return target.query(sql,values);
   };
   const value:unknown=Reflect.get(target,key);
   return typeof value==='function'?value.bind(target):value;
  },
 }) as PoolClient;
 await connection.query('BEGIN');
 const query=jest.spyOn(f.db,'query').mockImplementation((sql,values,explicit)=>original(sql,values,explicit??client));
 const acquire=jest.spyOn(f.db,'getClient').mockResolvedValue(client);
 try{await work();}finally{acquire.mockRestore();query.mockRestore();await connection.query('ROLLBACK');connection.release();for(const [path,bytes] of files){mkdirSync(dirname(path),{recursive:true});writeFileSync(path,bytes);}}
}
