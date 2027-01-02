import * as request from 'supertest';
import { randomBytes } from 'crypto';
import { hashPassword } from '../src/modules/auth/email/password.crypto';
import { privacyApp } from './support/privacy-app';
import { APP_CONFIG, AppConfig } from '../src/platform/config/app-config';
import { Pool, type PoolClient } from 'pg';
import { DatabaseService } from '../src/database/database.service';
import type { Request, Response } from 'express';
import { placeVersionSql } from '../src/common/family/place-summary';
import { requestQueryBudget } from '../src/database/request-query-budget';
import { writeFileSync, readFileSync } from 'fs';

const paths = ['/calendar/events','/families/mine','/community/posts','/profile/me','/auth/mfa/status','/chat/conversations','/capabilities','/fictional-missing'];
// TRIPS-99 lowered four stored counts (bodies unchanged): /community/posts by one (family circles in one
// statement) and /families/mine by two (no BEGIN and COMMIT around two reads).
describe('SPEED-59 HTTP statements and parity', () => {
 let f: Awaited<ReturnType<typeof privacyApp>>;
 let account: string, token: string;
 const password=randomBytes(24).toString('base64url');
 beforeAll(async () => {
  process.env.FAMILIES_START_ENABLED='true'; f = await privacyApp('speed59', app=>app.use(requestQueryBudget));
  account='59000000-0000-4000-8000-000000000001';
  await f.db.query("INSERT INTO user_accounts(id,phone_number,is_phone_verified,unlinked_profile) VALUES($1,'+9779800059001',true,'{}')",[account]);
  await f.db.query("UPDATE branches SET id='59000000-0000-4000-8000-000000000002' WHERE id=$1",[f.branchId]);
  f.branchId='59000000-0000-4000-8000-000000000002';
  const person=(await f.db.query<{id:string}>("INSERT INTO persons(id,branch_id,gender,living_status,profile_visibility) VALUES('59000000-0000-4000-8000-000000000003',$1,'UNKNOWN','LIVING','PUBLIC') RETURNING id",[f.branchId])).rows[0].id;
  await f.db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'en','Fictional','Member','Fictional Member',true)",[person]);
  await f.db.query('UPDATE user_accounts SET person_id=$2 WHERE id=$1',[account,person]);
  await f.db.query('UPDATE persons SET claimed_user_id=$1,is_claimed=true WHERE id=$2',[account,person]);
  await f.db.query("INSERT INTO user_roles(user_id,role,branch_id) VALUES($1,'VERIFIED_MEMBER',$2)",[account,f.branchId]);
  await f.db.query('INSERT INTO family_memberships(account_id,family_id,person_id) SELECT $1,family_id,id FROM persons WHERE id=$2 ON CONFLICT DO NOTHING',[account,person]);
  await f.db.query("UPDATE user_accounts SET created_at='2000-01-01Z',updated_at='2000-01-01Z',family_photo_initialized=true WHERE id=$1",[account]);
  await f.db.query("UPDATE persons SET created_at='2000-01-01Z',updated_at='2000-01-01Z' WHERE id=$1",[person]);
  await f.db.query("UPDATE families SET created_at='2000-01-01Z',updated_at='2000-01-01Z'");
  await f.db.query("INSERT INTO calendar_events(id,host_user_id,title,event_type,audience_scope,is_public,starts_at,created_at,updated_at) VALUES('59000000-0000-4000-8000-000000000004',$1,'Fictional event','GENERAL_EVENT','PUBLIC',true,'2030-01-01Z','2000-01-01Z','2000-01-01Z')",[account]);
  await f.db.query("INSERT INTO community_posts(id,author_user_id,title,content,category,status,audience,created_at,updated_at) VALUES('59000000-0000-4000-8000-000000000005',$1,'Fictional post','Fictional content','DISCUSSION','PUBLISHED','EVERYONE','2000-01-01Z','2000-01-01Z')",[account]);
  process.env.EMAIL_OTP_HASH_KEY=randomBytes(32).toString('hex');
  await f.db.query("INSERT INTO account_email_identities(user_id,email,password_hash,password_set_at) VALUES($1,'fictional-speed59@example.invalid',$2,NOW())",[account,await hashPassword(password)]);
  token=await f.token(account);
 },60000);
 afterAll(async()=>{await f?.close();});
 it('SPEED-59 pins every HTTP statement including authentication, with switches off/on',async()=>{
  const report: Record<string,number>={}; const bodies:Record<string,string>={}; const versions:string[]=[];
  const originalVersion=()=>f.db.query<{version:string}>(`SELECT ${placeVersionSql()} AS version FROM families f JOIN family_memberships m ON m.family_id=f.id WHERE m.account_id=$1`,[account]);
  let count=0, active=0, maximum=0;
  const pool=Reflect.get(f.db,'pool') as Pool;
  // Warm the bounded connections; connection mode transitions are counted separately below.
  await new Promise<void>((resolve,reject)=>requestQueryBudget({path:'/profile/me',method:'GET'} as Request,{} as Response,()=>{
   (async()=>{
    const clients=await Promise.all([f.db.getClient(),f.db.getClient()]);
    clients.forEach(client=>client.release());
   })().then(resolve,reject);
  }));
  const originals=new Map<PoolClient,PoolClient['query']>();
  const acquire=(client:PoolClient)=>{
   active++;maximum=Math.max(maximum,active);
   const query=client.query; originals.set(client,query);
   client.query=((...args:unknown[])=>{count++;return Reflect.apply(query,client,args);}) as PoolClient['query'];
  };
  const release=(_error:Error|undefined,client:PoolClient)=>{
   active--;
   const query=originals.get(client);if(query)client.query=query;originals.delete(client);
  };
  pool.on('acquire',acquire);pool.on('release',release);
  try {
   for(const enabled of [false,true]) {
    f.app.get<AppConfig>(APP_CONFIG).severalFamilies.enabled=enabled;
    f.app.get<AppConfig>(APP_CONFIG).severalFamilies.backfillsReady=true;
    for(const path of paths) {
     count=0;const response=await request(f.app.getHttpServer()).get(path).set('Authorization',`Bearer ${token}`);
     expect({path,status:response.status}).toEqual({path,status:path==='/fictional-missing'?404:200});
     await new Promise(resolve=>setTimeout(resolve,20));
     const key=`${enabled?'on':'off'} ${path}`;report[key]=count;
     // Profile birthday prompt depends on wall clock only by day; all fixture timestamps are fixed below.
     const body=JSON.stringify(response.body);
     // placeVersion includes randomly seeded migration rows. Check its exact live SQL value,
     // then remove only this database-specific value for the cross-database wire snapshot.
     if(enabled && (path==='/families/mine' || path==='/capabilities')) {
      const version=body.match(/"placeVersion":"([a-f0-9]{32})"/)?.[1];
      expect(version).toBeDefined();versions.push(version!);
     }
     if(path==='/capabilities') {
      count=0;
      const warm=await request(f.app.getHttpServer()).get(path).set('Authorization',`Bearer ${token}`).expect(200);
      await new Promise(resolve=>setTimeout(resolve,20));
      expect(warm.text).toBe(response.text);expect(count).toBe(enabled?3:2);
     }
     bodies[key]=body.replace(/("placeVersion":")[a-f0-9]{32}("|-)/g,'$1<live-place-version>$2');
    }
    count=0;
    const login=await request(f.app.getHttpServer()).post('/auth/email/password/login').send({email:'fictional-speed59@example.invalid',password});
    expect(login.status).toBe(200);
    await new Promise(resolve=>setTimeout(resolve,20));
    const loginKey=`${enabled?'on':'off'} POST /auth/email/password/login`;
    report[loginKey]=count;
    expect(typeof login.body.accessToken).toBe('string');expect(typeof login.body.refreshToken).toBe('string');
    // Credentials are intentionally never snapshotted or logged.
    bodies[loginKey]=JSON.stringify({expiresIn:login.body.expiresIn,user:login.body.user});
   }
  } finally {pool.removeListener('acquire',acquire);pool.removeListener('release',release);}
  const liveVersion=(await originalVersion()).rows[0].version;
  expect(versions).toEqual([liveVersion,liveVersion]);
  if(process.env.SPEED59_RECORD) {
   writeFileSync(process.env.SPEED59_RECORD,JSON.stringify({report,bodies},null,2));
  }
  if(!process.env.SPEED59_RECORD || process.env.SPEED59_PIN) {
   const expected=JSON.parse(readFileSync(__dirname+'/fixtures/speed-59-counts.json','utf8')) as Record<string,number>;
   expect(report).toEqual(expected);
   const expectedBodies=JSON.parse(readFileSync(__dirname+'/fixtures/speed-59-bodies.json','utf8')) as Record<string,string>;
   expect(bodies).toEqual(expectedBodies);
  }
  if(process.env.SPEED59_PARITY) {
   const old=JSON.parse(readFileSync(process.env.SPEED59_PARITY,'utf8')) as {bodies:Record<string,string>};
   const normalized=Object.fromEntries(Object.entries(old.bodies).map(([key,value])=>[key,value.replace(/("placeVersion":")[a-f0-9]{32}(")/g,'$1<live-place-version>$2')]));
   expect(bodies).toEqual(normalized);
  }
  expect(maximum).toBeLessThanOrEqual(2);
  console.info('SPEED-59',JSON.stringify(report));
 });
 it('SPEED-59 a new physical connection costs exactly one deadline SET; later requests cost none',async()=>{
  const main=Reflect.get(f.db,'pool') as Pool;
  const pool=new Pool({...main.options,password:main.options.password,max:1});
  const db=new DatabaseService();Object.assign(db,{pool});
  let count=0;
  const originals=new Map<PoolClient,PoolClient['query']>();
  pool.on('acquire',client=>{
   const query=client.query;originals.set(client,query);
   client.query=((...args:unknown[])=>{count++;return Reflect.apply(query,client,args);}) as PoolClient['query'];
  });
  pool.on('release',(_error,client)=>{
   const query=originals.get(client);if(query)client.query=query;originals.delete(client);
  });
  try {
   for(const expected of [2,1,1]) {
    count=0;
    await new Promise<void>((resolve,reject)=>requestQueryBudget({path:'/profile/me',method:'GET'} as Request,{} as Response,()=>{
     db.query('SELECT 1').then(()=>resolve(),reject);
    }));
    expect(count).toBe(expected);
   }
  } finally {await pool.end();}
 });
 it('SPEED-60 empty notifications preserve exact bytes with at most seven warm statements and two connections',async()=>{
  for (const enabled of [false,true]) {
   f.app.get<AppConfig>(APP_CONFIG).severalFamilies.enabled=enabled;
   f.app.get<AppConfig>(APP_CONFIG).severalFamilies.backfillsReady=true;
   const get=()=>request(f.app.getHttpServer()).get('/notifications').set('Authorization',`Bearer ${token}`).expect(200);
   await get();
   const pool=Reflect.get(f.db,'pool') as Pool;
   let active=0,maximum=0,count=0;
   const originals=new Map<PoolClient,PoolClient['query']>();
   const acquire=(client:PoolClient)=>{
    active++;maximum=Math.max(maximum,active);
    const query=client.query;originals.set(client,query);
    client.query=((...args:unknown[])=>{count++;return Reflect.apply(query,client,args);}) as PoolClient['query'];
   };
   const release=(_error:Error|undefined,client:PoolClient)=>{
    active--;const query=originals.get(client);if(query)client.query=query;originals.delete(client);
   };
   pool.on('acquire',acquire);pool.on('release',release);
   try {
    const response=await get();
    expect(response.text).toBe('{"items":[],"unreadCount":0,"nextCursor":null}');
    // One sign-in, direct eligibility, post answers, optional private EXISTS,
    // catch-up, page, count. This is an upper budget, not a measured count.
    expect(count).toBeLessThanOrEqual(7);
    expect(maximum).toBeLessThanOrEqual(2);expect(active).toBe(0);
   } finally {pool.removeListener('acquire',acquire);pool.removeListener('release',release);}
  }
 });
 it('SPEED-59 profile preserves its original role order even for backdated assignments',async()=>{
  f.app.get<AppConfig>(APP_CONFIG).severalFamilies.enabled=false;
  await f.db.query("INSERT INTO user_roles(user_id,role,branch_id,created_at) VALUES($1,'COMMUNITY_MODERATOR',$2,'1990-01-01Z')",[account,f.branchId]);
  try {
   const expected=(await f.db.query<{role:string}>('SELECT role,branch_id FROM user_roles WHERE user_id=$1',[account])).rows.map(r=>r.role);
   const response=await request(f.app.getHttpServer()).get('/profile/me').set('Authorization',`Bearer ${token}`).expect(200);
   expect(response.body.roles).toEqual(expected);
  } finally {await f.db.query("DELETE FROM user_roles WHERE user_id=$1 AND role='COMMUNITY_MODERATOR'",[account]);}
 });
 it('SPEED-59 invalid person ownership and ended membership lose family access immediately',async()=>{
  f.app.get<AppConfig>(APP_CONFIG).severalFamilies.enabled=true;
  f.app.get<AppConfig>(APP_CONFIG).severalFamilies.backfillsReady=true;
  await request(f.app.getHttpServer()).get('/profile/me').set('Authorization',`Bearer ${token}`).expect(200);
  await f.db.query('UPDATE persons SET is_claimed=false,claimed_user_id=NULL WHERE claimed_user_id=$1',[account]);
  await request(f.app.getHttpServer()).get('/profile/me').set('Authorization',`Bearer ${token}`).expect(403);
  await f.db.query("UPDATE persons SET is_claimed=true,claimed_user_id=$1 WHERE id='59000000-0000-4000-8000-000000000003'",[account]);
  await f.db.query("UPDATE family_memberships SET status='ENDED',ended_at=NOW(),person_id=NULL WHERE account_id=$1",[account]);
  await request(f.app.getHttpServer()).get('/community/posts').set('Authorization',`Bearer ${token}`).expect(403);
  await f.db.query("UPDATE family_memberships SET status='ACTIVE',ended_at=NULL,person_id='59000000-0000-4000-8000-000000000003' WHERE account_id=$1",[account]);
  await request(f.app.getHttpServer()).get('/profile/me').set('Authorization',`Bearer ${token}`).expect(200);
 });
 it('SPEED-59 revocation and suspension take effect on the next request',async()=>{
  f.app.get<AppConfig>(APP_CONFIG).severalFamilies.enabled=false;
  await f.db.query('UPDATE user_accounts SET is_suspended=true WHERE id=$1',[account]);
  await request(f.app.getHttpServer()).get('/profile/me').set('Authorization',`Bearer ${token}`).expect(403);
  await f.db.query('UPDATE user_accounts SET is_suspended=false WHERE id=$1',[account]);
  await request(f.app.getHttpServer()).get('/profile/me').set('Authorization',`Bearer ${token}`).expect(200);
  await f.db.query('UPDATE user_sessions SET revoked_at=NOW() WHERE user_id=$1',[account]);
  await request(f.app.getHttpServer()).get('/profile/me').set('Authorization',`Bearer ${token}`).expect(401);
  const fresh=await f.token(account);
  await f.db.query('UPDATE user_accounts SET deleted_at=NOW() WHERE id=$1',[account]);
  await request(f.app.getHttpServer()).get('/profile/me').set('Authorization',`Bearer ${fresh}`).expect(401);
 });
});
