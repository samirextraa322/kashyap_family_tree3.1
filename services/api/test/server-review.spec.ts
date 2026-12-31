import { ProfileService } from '../src/modules/profile/profile.service';
import { ScanResultStatus } from '../src/modules/profile';
import { readFileSync } from 'fs';
import { resolve } from 'path';
import { Role } from '@kashyap/contracts';
import type { PoolClient } from 'pg';
import { confirmationOlderSql } from '../src/modules/change-requests/confirmation-older-sql';
import { FamilyAddService } from '../src/modules/change-requests/family-add.service';
import { NotificationFollowsService } from '../src/modules/notifications/notification-follows.service';
import { DatabaseService } from '../src/database/database.service';
import { GenealogyService } from '../src/modules/genealogy/genealogy.service';
import { inAudienceSql } from '../src/modules/community/community-audience';
import { eventVisibility } from '../src/modules/calendar/calendar-eligibility';
import { runFamilyRequest, setRequestPlace } from '../src/common/family/request-place';
import { AuthenticatedUser } from '../src/modules/auth';
import { FamiliesService } from '../src/modules/families/families.service';
import { registerFamilySqlPolicy } from '../src/common/family/request-place';

const family='10000000-0000-4000-8000-000000000001';
const account='20000000-0000-4000-8000-000000000001';
const person='30000000-0000-4000-8000-000000000001';
const scoped=<T>(work:()=>T)=>runFamilyRequest(()=>{
 setRequestPlace({familyId:family,accountId:account,personId:person});return work();
});
const migration=(name:string)=>readFileSync(resolve(__dirname,'../../../database/migrations',name),'utf8');
describe('SEVERAL independent server review regressions',()=>{
 it('D30 snapshots released-writer content in this family before ending its source membership',async()=>{
  const unregister=registerFamilySqlPolicy(()=>true);
  const query=jest.fn(async(sql:string)=>({rows:sql.startsWith('SELECT person_id,role')?[{person_id:person,role:'MEMBER'}]:[]}));
  const service=Object.assign(Object.create(FamiliesService.prototype),{
   db:{transaction:(work:(tx:unknown)=>Promise<unknown>)=>work({query})},
  }) as FamiliesService;
  try {
   await scoped(()=>service.leave(account,family));
   const calls=query.mock.calls.map(([sql])=>sql);
   const ending=calls.findIndex(sql=>sql.includes("UPDATE family_memberships SET status = 'ENDED'"));
   for(const [table,owner] of [['community_posts','author_user_id'],['calendar_events','host_user_id']]) {
    const snapshot=calls.findIndex(sql=>sql.startsWith(`UPDATE ${table} SET source_actor=`));
    expect(snapshot).toBeGreaterThanOrEqual(0);
    expect(snapshot).toBeLessThan(ending);
    expect(calls[snapshot]).toContain(`${owner}=$1 AND family_id=$2 AND source_actor IS NULL`);
    expect(query.mock.calls[snapshot]).toEqual([expect.any(String),[account,family,person]]);
   }
  } finally {unregister();}
 });
 it('T03 confirmations: Home rejected-history predicate matches the current target family',()=>{
  expect(scoped(()=>confirmationOlderSql())).toContain('current_target.family_id=earlier_target.family_id');
  expect(scoped(()=>confirmationOlderSql())).toContain('current_target.id=r.target_person_id');
 });
 it('T03 confirmations: the tree uses the same target family for refused history',async()=>{
  const query=jest.fn().mockResolvedValueOnce({rows:[{gender:'MALE'}]})
    .mockResolvedValueOnce({rows:[]}).mockResolvedValueOnce({rows:[]});
  const service=Object.create(FamilyAddService.prototype) as FamilyAddService;
  await expect(scoped(()=>service.allowedInTree({query} as unknown as PoolClient,
   {id:account,type:'ADD_CHILD',requesterUserId:account,targetPersonId:person,changes:{primaryNameEnglish:'Fictional New',gender:'UNKNOWN'}}))).resolves.toBe(true);
  expect(query.mock.calls[2][0]).toContain('current_target.family_id=earlier_target.family_id');
  expect(query.mock.calls[2][0]).toContain('current_target.id=$3');
 });
 it('T15 disabled Home confirmation history retains the released predicate',()=>{
  expect(runFamilyRequest(()=>confirmationOlderSql())).not.toContain('current_target.family_id=earlier_target.family_id');
 });
 it('T15 disabled tree confirmation history retains the released predicate',async()=>{
  const query=jest.fn().mockResolvedValueOnce({rows:[{gender:'MALE'}]})
    .mockResolvedValueOnce({rows:[]}).mockResolvedValueOnce({rows:[]});
  const service=Object.create(FamilyAddService.prototype) as FamilyAddService;
  await runFamilyRequest(()=>service.allowedInTree({query} as unknown as PoolClient,
   {id:account,type:'ADD_CHILD',requesterUserId:account,targetPersonId:person,changes:{primaryNameEnglish:'Fictional New',gender:'UNKNOWN'}}));
  expect(query.mock.calls[2][0]).not.toContain('current_target.family_id=earlier_target.family_id');
 });
 it('R14/T15 family uploads, database records and failed-upload cleanup use the isolated prefix',async()=>{
  const query=jest.fn(async(sql:string)=>({rows:sql.includes('SELECT m.role')?[{role:'ADMIN'}]
    :sql.includes('SELECT is_active')?[{is_active:true,is_suspended:false,deleted_at:null}]
    :sql.includes('SELECT picture_asset_id')?[{picture_asset_id:null}]:[{id:family}]}));
  const put=jest.fn().mockResolvedValue('fictional/family-pictures/avatar.png'),remove=jest.fn();
  const transaction=jest.fn(async(work:(c:unknown)=>Promise<unknown>)=>work({query}));
  const service=Object.create(ProfileService.prototype) as ProfileService;
  Object.assign(service,{db:{transaction,query:jest.fn().mockResolvedValue({rows:[]})},storage:{put,remove},
   malwareScanner:{scanFile:jest.fn().mockResolvedValue({status:ScanResultStatus.CLEAN,evidence:{}})},
   processor:{inspect:jest.fn()},images:{enqueue:jest.fn()},auditOutboxRepo:{recordAuditIntent:jest.fn()}});
  const input={mimeType:'image/png',dataBase64:Buffer.from([0x89,0x50,0x4e,0x47,0,0,0,0]).toString('base64')};
  await service.uploadFamilyPicture(account,family,input);
  expect(put.mock.calls[0][0]).toBe('private-family-pictures');
  const insert=query.mock.calls.find(([sql])=>sql.startsWith('INSERT INTO media_assets'));
  expect(insert?.[0]).toContain('$10');
  // Revoke during scanning: no committed record, and cleanup must remove from the same isolated prefix.
  transaction.mockImplementationOnce(async(work:(c:unknown)=>Promise<unknown>)=>work({query})).mockRejectedValueOnce(new Error('fictional revoked'));
  await expect(service.uploadFamilyPicture(account,family,input)).rejects.toThrow('fictional revoked');
  expect(remove).toHaveBeenCalledWith(expect.objectContaining({bucket:'private-family-pictures'}));
 });
 it('T09 disabled follows still derive a family and repair conflicts',async()=>{
  const query=jest.fn().mockResolvedValue({rows:[{person_id:person}]});
  const service=new NotificationFollowsService({query} as unknown as DatabaseService,{} as GenealogyService);
  const user={id:account,roles:[Role.VERIFIED_MEMBER],roleAssignments:[],branchIds:[]} as unknown as AuthenticatedUser;
  await runFamilyRequest(()=>service.create(user,{targetType:'IMMEDIATE_FAMILY'}));
  const insert=query.mock.calls.find(([sql]:[string])=>sql.startsWith('INSERT'))?.[0] as string;
  expect(insert).toContain('relationship_group,family_id)');
  expect(insert).toContain('SELECT family_id FROM persons WHERE id=$4');
  expect(insert).toContain('SELECT family_id FROM branches WHERE id=$5');
  expect(insert).toContain('family_id=EXCLUDED.family_id');
 });
 it('T09/T15 version 57 inserts and retries infer follow family in the database',()=>{
  const sql=migration('171_family_notices.sql');
  expect(sql).toContain('BEFORE INSERT OR UPDATE ON notification_follows');
  expect(sql).toContain('NEW.family_id := COALESCE(source,NEW.family_id)');
 });
 it.each(['171_family_notices.sql','172_database_jit.sql','173_family_picture_place_version.sql'])('T15 %s bounds metadata locks and leaves filling/index builds outside',name=>{
  const sql=migration(name);
  expect(sql).toContain("SET LOCAL lock_timeout = '2s'");
  expect(sql).toContain("SET LOCAL statement_timeout = '5s'");
  expect(sql).not.toMatch(/^UPDATE |^CREATE INDEX /m);
 });
 it('D30 retained post and event audiences use the immutable local person; legacy SQL stays current',()=>{
  const post=()=>inAudienceSql('p',{me:'$1',near:'$2',moderatesAll:'$3',moderatedBranches:'$4'});
  expect(runFamilyRequest(post)).not.toContain('source_actor');
  expect(runFamilyRequest(()=>eventVisibility())).not.toContain('source_actor');
  scoped(()=>{
   expect(post()).toContain("p.source_actor->>'personId'");
   expect(post()).toContain('ap.family_id=p.family_id');
   expect(eventVisibility()).toContain("e.source_actor->>'personId'");
   expect(eventVisibility()).toContain('hp.family_id=e.family_id');
  });
 });
 it('T03/T09 neighbour checks: family-add waiting/recent counts and birthday follow recipients stay in the selected family',async()=>{
  const familyAddSrc=readFileSync(resolve(__dirname,'../src/modules/change-requests/family-add.service.ts'),'utf8');
  expect(familyAddSrc).toMatch(/SELECT \* FROM genealogy_change_requests r\s+WHERE requester_user_id = \$1\$\{selectedContentFamilySql\(requestFamilySql\('r'\)\)\} AND status = 'PENDING' AND relative_state IS NULL/);
  expect(familyAddSrc).toMatch(/SELECT count\(\*\)::int AS n FROM genealogy_change_requests r\s+WHERE requester_user_id = \$1\$\{selectedContentFamilySql\(requestFamilySql\('r'\)\)\} AND relative_state = 'CONFIRMED'/);
  const birthdaySrc=readFileSync(resolve(__dirname,'../src/modules/calendar/birthday.service.ts'),'utf8');
  expect(birthdaySrc).toContain("FROM notification_follows f WHERE f.user_id=u.id${requestPlace() ? ` AND f.family_id='${requestPlace()!.familyId}'::uuid` : ''}");
 });
});
