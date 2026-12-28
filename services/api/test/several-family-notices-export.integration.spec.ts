import { AdminLookupService } from '../src/modules/admin-lookup/admin-lookup.service';
import type { PoolClient } from 'pg';
import { ClaimsService } from '../src/modules/claims/claims.service';
import { ChangeRequestsService } from '../src/modules/change-requests/change-requests.service';
import { tellAccountKeepers } from '../src/database/repositories/safety-notices';
import { AuditOutboxRepository } from '../src/database/repositories/audit-outbox.repository';
import { Role } from '@kashyap/contracts';
import { canReviewEvidenceContext } from '../src/media/evidence-access.policy';
import { claimReviewers } from '../src/database/repositories/addition-reviewers';
import { DuplicateService } from '../src/modules/genealogy/duplicate.service';
import * as request from 'supertest';
import { randomUUID } from 'crypto';
import { APP_CONFIG, AppConfig } from '../src/platform/config/app-config';
import { startedFamilies, StartedFamilies } from './helpers/started-families';
import { runFamilyRequest, setRequestPlace } from '../src/common/family/request-place';
import { readFamilyContext } from '../src/modules/auth/family-context';
import { NotificationFollowsService } from '../src/modules/notifications/notification-follows.service';
import { NotificationBroadcastsService } from '../src/modules/notifications/notification-broadcasts.service';
import { NotificationInboxService } from '../src/modules/notifications/notification-inbox.service';
import { NotificationDispatcherService } from '../src/modules/notifications/notification-dispatcher.service';
import { ProfileExportService } from '../src/modules/profile/profile-export.service';
import { AccountDeletionService } from '../src/modules/profile/account-deletion.service';
import { AuthenticatedUser } from '../src/modules/auth';
import { FamiliesService } from '../src/modules/families/families.service';
import { broadcastEligibility } from '../src/modules/notifications/broadcast-eligibility';
import { noticeFamilyAccessSql } from '../src/modules/notifications/notice-family';
import { loadAccountBirthDate } from '../src/modules/profile';

describe('T09/T11-T13 source-family notices and own export',()=>{
 let t:StartedFamilies,config:AppConfig;
 type Family=Awaited<ReturnType<StartedFamilies['start']>>;
 let a:Family,b:Family,x:Awaited<ReturnType<StartedFamilies['member']>>,xb:string;
 const scoped=<T>(family:string,work:(actor:AuthenticatedUser)=>Promise<T>,account?:string)=>runFamilyRequest(async()=>{
  const place=await readFamilyContext(t.db,account??x.userId,{headers:{'x-family-id':family}});
  if(!place)throw new Error('Missing fictional place');setRequestPlace(place);
  return work({id:place.accountId,sessionId:'fictional',phoneNumber:'',personId:place.personId??undefined,roles:place.roles,branchIds:place.branchIds,roleAssignments:place.roleAssignments,familyContext:place});
 });
 const get=(family:string,url:string)=>request(t.f.app.getHttpServer()).get(url).set('Authorization',`Bearer ${x.token}`).set('x-family-id',family);
 const oldCode=process.env.FAMILY_CODE_JOIN_ENABLED,oldHash=process.env.ACCESS_INVITE_HASH_KEY;
 beforeAll(async()=>{
  process.env.FAMILY_CODE_JOIN_ENABLED='true';process.env.ACCESS_INVITE_HASH_KEY='fictional-local-code-key-for-tests-only';
  t=await startedFamilies('several_notices_export');a=await t.start('Fictional Amber');b=await t.start('Fictional Blue');
  x=await t.member(a.branch,'Fictional Echo A');xb=await t.person(b.branch,'Fictional Echo B');
  await t.db.transaction(async tx=>{await tx.query("SET LOCAL kft.several_family_fixture='on'");
   await tx.query('UPDATE persons SET claimed_user_id=$1,is_claimed=true WHERE id=$2',[x.userId,xb]);
   await tx.query('INSERT INTO family_memberships(account_id,family_id,person_id) VALUES($1,$2,$3)',[x.userId,b.family,xb]);});
  config=t.f.app.get<AppConfig>(APP_CONFIG);config.severalFamilies.enabled=true;
 },180000);
 afterAll(async()=>{if(config)config.severalFamilies.enabled=false;await t?.close();if(oldCode===undefined)delete process.env.FAMILY_CODE_JOIN_ENABLED;else process.env.FAMILY_CODE_JOIN_ENABLED=oldCode;if(oldHash===undefined)delete process.env.ACCESS_INVITE_HASH_KEY;else process.env.ACCESS_INVITE_HASH_KEY=oldHash;});
 it.each([0,1])('T09 follows use local place; guessed foreign subscription IDs refuse both ways %i',async side=>{
  const family=side?b:a,other=side?a:b,person=side?xb:x.personId;
  const follows=t.f.app.get(NotificationFollowsService);
  await scoped(family.family,actor=>expect(follows.create(actor,{targetType:'PERSON',personId:side?x.personId:xb})).rejects.toThrow('Person not found'));
  const saved=await scoped(family.family,actor=>follows.create(actor,{targetType:'IMMEDIATE_FAMILY'}));
  expect(saved.personId).toBe(person);
  expect((await t.db.query('SELECT family_id FROM notification_follows WHERE id=$1',[saved.id])).rows[0].family_id).toBe(family.family);
  await scoped(other.family,actor=>expect(follows.remove(actor,saved.id)).rejects.toThrow('Follow not found'));
  expect((await scoped(family.family,actor=>follows.list(actor))).some(f=>f.id===saved.id)).toBe(true);
  expect((await scoped(other.family,actor=>follows.list(actor))).some(f=>f.id===saved.id)).toBe(false);
  expect(await scoped(family.family,()=>follows.recipientsForPerson(person))).toContain(x.userId);
 });
 it('T09 generation broadcasts read each recipient local person, not A pin',async()=>{
  await t.db.query('UPDATE persons SET generation=3 WHERE id=$1',[xb]);
  await scoped(b.family,async()=>{
   const result=await t.db.query(`SELECT u.id FROM user_accounts u CROSS JOIN (VALUES($1::uuid,3::int,'GENERATION'::text,NULL::uuid,NULL::uuid[])) b(family_id,generation,scope,branch_id,target_user_ids) WHERE u.id=$2 AND ${broadcastEligibility()}`,[b.family,x.userId]);
   expect(result.rows.map(r=>r.id)).toEqual([x.userId]);
  });
 });
 it('T09 broadcast detail/list and push targets never open the other family by guessed IDs',async()=>{
  for(const [home,other] of [[a,b],[b,a]]){
   const notice=await scoped(home.family,actor=>t.f.app.get(NotificationBroadcastsService).send(actor,{requestId:randomUUID(),title:'Fictional local notice',body:'Fictional words',scope:'ALL'}),home.who.userId);
   await get(other.family,`/notifications/broadcasts/${notice.id}`).expect(404);
   await get(home.family,`/notifications/broadcasts/${notice.id}`).expect(200);
   const out=(await t.db.query(`SELECT * FROM audit_outbox WHERE entity_id=$1 AND action='NOTIFICATION_BROADCAST_CREATED'`,[notice.id])).rows[0];
   const dispatch=(await t.db.query(`INSERT INTO notification_dispatches(outbox_id,recipient_user_id,channel,event_type,payload) VALUES($1,$2,'PUSH',$3,'{}') RETURNING id`,[out.id,x.userId,out.action])).rows[0].id as string;
   await get(other.family,`/notifications/deliveries/${dispatch}/target`).expect(404);
   const target=await get(home.family,`/notifications/deliveries/${dispatch}/target`).expect(200);
   expect(target.body.familyId).toBe(home.family);
  }
 });
 it('T09 revoking a waiting code cancels its queued notice without changing another family',async()=>{
  const pending=await t.member(a.branch,'Fictional Pending'),free=await t.person(b.branch,'Fictional Pending B');
  const issue=await request(t.f.app.getHttpServer()).post('/genealogy/family-codes').set('Authorization',`Bearer ${b.who.token}`).set('x-family-id',b.family).expect(201);
  await t.call(pending,'post','/family-code-join/preview',{code:issue.body.code}).expect(200);
  const waiting=await t.call(pending,'post','/family-code-join/requests',{kind:'CLAIM_EXISTING',targetPersonId:free}).expect(201);
  const out=(await t.db.query(`INSERT INTO audit_outbox(action,entity_type,entity_id,family_id) VALUES('FAMILY_ADMIN_ADDED','FAMILY',$1::text,$1::uuid) RETURNING id`,[b.family])).rows[0].id as string;
  const dispatcher=t.f.app.get(NotificationDispatcherService) as unknown as {deliverNotification:(channel:string,user:string,payload:Record<string,unknown>,dispatch?:string,eligibilityOnly?:boolean)=>Promise<{status:string}>};
  const payload={action:'FAMILY_ADMIN_ADDED',outboxId:out,entityId:b.family};
  expect((await dispatcher.deliverNotification('PUSH',pending.userId,payload,undefined,true)).status).toBe('ELIGIBLE');
  await t.db.query('UPDATE family_codes SET revoked_at=NOW() WHERE id=(SELECT code_id FROM family_code_join_requests WHERE id=$1)',[waiting.body.id]);
  expect((await dispatcher.deliverNotification('PUSH',pending.userId,payload,undefined,true)).status).toBe('SKIPPED');
  const still=await scoped(a.family,()=>t.db.query(`SELECT 1 WHERE ${noticeFamilyAccessSql('$1::uuid','$2::uuid')}`,[pending.userId,a.family]),pending.userId);
  expect(still.rows).toHaveLength(1);
 });
 it('T02 self-service facts use the selected family without changing the pinned record',async()=>{
  await t.db.query("UPDATE persons SET gender='UNKNOWN',birth_date_ad=NULL WHERE id=$1",[xb]);
  for(const [route,body] of [['my-gender',{gender:'FEMALE'}],['my-birth-date',{calendar:'AD',value:'1990-01-01'}]] as const)
    await request(t.f.app.getHttpServer()).post('/change-requests/'+route).set('Authorization',`Bearer ${x.token}`).set('x-family-id',b.family).send(body).expect(201);
  expect((await t.db.query('SELECT gender,birth_date_ad::text AS dob FROM persons WHERE id=$1',[xb])).rows[0]).toEqual({gender:'FEMALE',dob:'1990-01-01'});
  expect((await t.db.query('SELECT gender,birth_date_ad::text AS dob FROM persons WHERE id=$1',[x.personId])).rows[0]).toEqual({gender:'MALE',dob:'1980-01-01'});
 });
 it('T02 review recusal includes the second-family parent and never opens private evidence',async()=>{
  const child=await t.person(b.branch,'Fictional Child');await t.parent(xb,child);
  await t.db.query("INSERT INTO user_roles(user_id,role,branch_id) VALUES($1,'BRANCH_VERIFIER',$2)",[x.userId,b.branch]);
  const claimant=await t.newcomer('Fictional Applicant');
  const claim=(await t.db.query(`INSERT INTO profile_claims(target_person_id,claimant_user_id,status,relationship_description,statement_of_truth)
    VALUES($1,$2,'PENDING_TIER1','Fictional application',true) RETURNING id`,[child,claimant.userId])).rows[0].id as string;
  await scoped(b.family,async()=>{
    expect(await canReviewEvidenceContext(t.db,{kind:'CLAIM',target_person_id:child,requester_user_id:claimant.userId,branch_id:b.branch},{id:x.userId,roles:[Role.SUPER_ADMIN]})).toBe(false);
    expect(await claimReviewers(t.db,claim)).not.toContain(x.userId);
    const claims=t.f.app.get(ClaimsService) as unknown as {validateFamilyRecusal:(tx:PoolClient,actor:AuthenticatedUser,claim:{target_person_id:string})=>Promise<void>};
    const changes=t.f.app.get(ChangeRequestsService) as unknown as {validateFamilyRecusal:(tx:PoolClient,actor:AuthenticatedUser,req:Record<string,unknown>)=>Promise<void>};
    await scoped(b.family,actor=>expect(t.db.transaction(tx=>claims.validateFamilyRecusal(tx,actor,{target_person_id:child}))).rejects.toThrow('Family recusal'));
    await scoped(b.family,actor=>expect(t.db.transaction(tx=>changes.validateFamilyRecusal(tx,actor,{target_person_id:child,request_type:'EDIT_PERSON',proposed_changes:{}}))).rejects.toThrow('Family recusal'));
  });
 });
 it('T02 exact account lookup never reveals a person or role in a foreign family',async()=>{
  const admin=await t.f.member('Fictional System Admin');
  const first=(await t.db.query('SELECT family_id FROM persons WHERE id=$1',[admin.personId])).rows[0].family_id as string;
  await t.db.query("INSERT INTO user_roles(user_id,role) VALUES($1,'SUPER_ADMIN')",[admin.userId]);
  await t.db.query('INSERT INTO family_memberships(account_id,family_id,person_id) VALUES($1,$2,$3) ON CONFLICT DO NOTHING',[admin.userId,first,admin.personId]);
  const lookup=(id:string)=>scoped(first,actor=>t.f.app.get(AdminLookupService).lookup({...actor,roles:[Role.SUPER_ADMIN]},'USER',id),admin.userId);
  await expect(lookup(b.who.userId)).rejects.toMatchObject({status:404});await expect(lookup(randomUUID())).rejects.toMatchObject({status:404});
  expect((await lookup(admin.userId)).result.personId).toBe(admin.personId);
 });
 it('T12 safety notices keep each place independent when deleting an account',async()=>{
  await t.parent(a.who.personId,x.personId);await t.parent(b.who.personId,xb);
  await t.db.transaction(tx=>tellAccountKeepers(tx,t.f.app.get(AuditOutboxRepository),x.userId,{action:'FAMILY_SAFETY_DELETION',entityType:'user_accounts',entityId:x.userId}));
  const notices=(await t.db.query("SELECT family_id,new_value FROM audit_outbox WHERE action='FAMILY_SAFETY_DELETION' AND entity_id=$1",[x.userId])).rows;
  expect(notices.map(n=>n.family_id).sort()).toEqual([a.family,b.family].sort());
  expect(notices.find(n=>n.family_id===a.family)?.new_value.recipientIds).toContain(a.who.userId);
  expect(notices.find(n=>n.family_id===b.family)?.new_value.recipientIds).toContain(b.who.userId);
  expect(notices.find(n=>n.family_id===a.family)?.new_value.recipientIds).not.toContain(b.who.userId);
 });
 it('T13 merge in B moves its place and follows while A stays intact; cross-family destructive merge refuses',async()=>{
  const member=await t.member(a.branch,'Fictional Merge A'),from=await t.person(b.branch,'Fictional Merge B'),to=await t.person(b.branch,'Fictional Merge B');
  await t.db.transaction(async tx=>{await tx.query("SET LOCAL kft.several_family_fixture='on'");await tx.query('UPDATE persons SET claimed_user_id=$1,is_claimed=true WHERE id=$2',[member.userId,from]);await tx.query('INSERT INTO family_memberships(account_id,family_id,person_id) VALUES($1,$2,$3)',[member.userId,b.family,from]);});
  const merge=async(stays:string,goes:string)=>scoped(b.family,async actor=>{
    const versions=(await t.db.query('SELECT id,version FROM persons WHERE id=ANY($1::uuid[])',[[stays,goes]])).rows;
    return t.db.transaction(async tx=>{await tx.query("SET LOCAL kft.several_family_fixture='on'");return t.f.app.get(DuplicateService).mergePersons({survivingPersonId:stays,mergedPersonId:goes,justificationReason:'Fictional duplicate review',survivingPersonVersion:versions.find(r=>r.id===stays)?.version??1,mergedPersonVersion:versions.find(r=>r.id===goes)?.version??1},actor,tx);});
  },b.who.userId);
  await merge(to,from);
  expect((await t.db.query('SELECT person_id FROM family_memberships WHERE account_id=$1 AND family_id=$2',[member.userId,b.family])).rows[0].person_id).toBe(to);
  expect((await t.db.query('SELECT person_id FROM user_accounts WHERE id=$1',[member.userId])).rows[0].person_id).toBe(member.personId);
  await expect(merge(to,member.personId)).rejects.toMatchObject({status:404});
  await expect(merge(to,randomUUID())).rejects.toMatchObject({status:404});
 });
 it('T11 account export groups own local names/writing and never reads relatives details',async()=>{
  for(const [home,title] of [[a,'Fictional own Amber writing'],[b,'Fictional own Blue writing']] as const)await request(t.f.app.getHttpServer()).post('/community/posts').set('Authorization',`Bearer ${x.token}`).set('x-family-id',home.family).send({title,content:'Fictional own words',category:'DISCUSSION'}).expect(201);
  const result=await t.f.app.get(ProfileExportService).exportAccount(x.userId) as unknown as {families?:Array<{familyId:string;person:Record<string,unknown>|null}>};
  expect(result.families?.map(f=>f.familyId).sort()).toEqual([a.family,b.family].sort());
  expect(result.families?.find(f=>f.familyId===a.family)?.person?.id).toBe(x.personId);
  expect(result.families?.find(f=>f.familyId===b.family)?.person?.id).toBe(xb);
  expect(JSON.stringify(result)).toContain('Fictional own Amber writing');expect(JSON.stringify(result)).toContain('Fictional own Blue writing');
  expect(JSON.stringify(result)).not.toContain('Fictional Amber');expect(JSON.stringify(result)).not.toContain('Fictional Blue');
 });
 it('T11 family exports exclude the other family even with another place; guessed branch refuses',async()=>{
  for(const [home,other] of [[a,b],[b,a]]){
   const own=await request(t.f.app.getHttpServer()).get('/genealogy/export').set('Authorization',`Bearer ${home.who.token}`).set('x-family-id',home.family).expect(200);
   expect(JSON.stringify(own.body)).not.toContain(other.who.personId);
   await request(t.f.app.getHttpServer()).get('/genealogy/export').query({branchId:other.branch}).set('Authorization',`Bearer ${home.who.token}`).set('x-family-id',home.family).expect(403);
  }
 });
 it('T09/T12 queued A broadcast is refused after leave; B remains valid with labels and target',async()=>{
  const dispatcher=t.f.app.get(NotificationDispatcherService);
  const deliver=dispatcher as unknown as {deliverNotification:(channel:string,user:string,payload:Record<string,unknown>,dispatch?:string,eligibilityOnly?:boolean)=>Promise<{status:string}>};
  const outs=(await t.db.query("SELECT * FROM audit_outbox WHERE action='NOTIFICATION_BROADCAST_CREATED' ORDER BY created_at")).rows;
  await scoped(a.family,()=>t.f.app.get(FamiliesService).leave(x.userId,a.family));
  for(const out of outs){
   const result=await deliver.deliverNotification('PUSH',x.userId,{action:out.action,outboxId:out.id,entityId:out.entity_id},undefined,true);
   expect(result.status).toBe(out.family_id===a.family?'SKIPPED':'ELIGIBLE');
  }
  expect((await t.db.query('SELECT is_archived,claimed_user_id FROM persons WHERE id=$1',[x.personId])).rows[0]).toMatchObject({is_archived:false,claimed_user_id:null});
  expect((await get(b.family,'/notifications/broadcasts').expect(200)).body.length).toBeGreaterThan(0);
 });
 it('T12 account deletion unclaims every place without erasing either genealogy',async()=>{
  const newcomer=await t.member(a.branch,'Fictional Delete');const second=await t.person(b.branch,'Fictional Delete B');
  await t.db.transaction(async tx=>{await tx.query("SET LOCAL kft.several_family_fixture='on'");await tx.query('UPDATE persons SET claimed_user_id=$1,is_claimed=true WHERE id=$2',[newcomer.userId,second]);await tx.query('INSERT INTO family_memberships(account_id,family_id,person_id) VALUES($1,$2,$3)',[newcomer.userId,b.family,second]);});
  await t.db.query("UPDATE user_accounts SET deletion_requested_at=NOW()-INTERVAL '31 days',deletion_effective_at=NOW()-INTERVAL '1 day' WHERE id=$1",[newcomer.userId]);
  expect((await t.f.app.get(AccountDeletionService).runDue()).completed).toBe(1);
  expect((await t.db.query('SELECT claimed_user_id,is_archived FROM persons WHERE id=ANY($1::uuid[])',[ [newcomer.personId,second] ])).rows).toEqual([{claimed_user_id:null,is_archived:false},{claimed_user_id:null,is_archived:false}]);
 });
 it('T02 local age reads the selected place without reusing the pinned adult record',async()=>{
  await t.db.query("UPDATE persons SET birth_date_ad='2020-01-01' WHERE id=$1",[xb]);
  expect((await scoped(b.family,()=>loadAccountBirthDate(t.db,x.userId))).birthDate).toBe('2020-01-01');
 });
});
