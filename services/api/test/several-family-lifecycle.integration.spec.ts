import { mkdtempSync, rmSync } from 'fs';
import { tmpdir } from 'os';
import { join } from 'path';
import { ProfileService } from '../src/modules/profile/profile.service';
import { FamiliesService } from '../src/modules/families/families.service';
import { randomUUID } from 'crypto';
import * as request from 'supertest';
import { Role } from '@kashyap/contracts';
import { familyFixture, FamilyFixture } from './helpers/family-fixture';
import { APP_CONFIG, AppConfig } from '../src/platform/config/app-config';
import { runFamilyRequest, setRequestPlace } from '../src/common/family/request-place';
import { assertAccountCanJoin, assertPersonAvailable, identityTransaction, joinAccountToPerson, lockAccountAndPerson, undoApprovedJoin } from '../src/modules/claims';
import { UserRepository } from '../src/database/repositories/user.repository';

const PERSONAL = { personalProfile: { fullName:'Fictional Member',nameLanguage:'en',birthDate:{calendar:'AD',value:'1980-01-01'} } };
describe('R5 lifecycle and join choices (fictional families)', () => {
  let f: FamilyFixture, config: AppConfig, users: UserRepository, storage:string;
  const oldStorage=process.env.STORAGE_PATH;
  let a: string, b: string, branch: string, issuer: string, issuerPerson: string, issuerToken: string;
  const oldFlag=process.env.FAMILY_CODE_JOIN_ENABLED, oldHash=process.env.ACCESS_INVITE_HASH_KEY;
  const oldRelative=process.env.RELATIVE_INVITES_ENABLED,oldStart=process.env.FAMILIES_START_ENABLED;
  const scoped = <T>(accountId: string, familyId: string, work: () => Promise<T>) => runFamilyRequest(() => {
    setRequestPlace({accountId,familyId,personId:null}); return work();
  });
  const personB = async () => {
    const id=randomUUID();
    await f.db.query("INSERT INTO persons(id,family_id,branch_id,gender,living_status,profile_visibility,birth_date_ad) VALUES($1,$2,$3,'UNKNOWN','LIVING','PUBLIC','1980-01-01')",[id,b,branch]);
    await f.db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'en','Fictional','Beta','Fictional Beta',true)",[id]);
    return id;
  };
  const memberA = async () => {
    const member=await f.member('Fictional Alpha');
    await f.db.query('UPDATE user_accounts SET unlinked_profile=$1 WHERE id=$2',[PERSONAL,member.userId]);
    await f.db.query('INSERT INTO family_memberships(account_id,family_id,person_id) VALUES($1,$2,$3)',[member.userId,a,member.personId]);
    return member;
  };
  const joinB = (account: string, target: string, fixture=true) => scoped(account,b,()=>identityTransaction(f.db,async tx=>{
    if (fixture) await tx.query("SET LOCAL kft.several_family_fixture='on'");
    const {user,person}=await lockAccountAndPerson(tx,account,target);
    if (!user) throw new Error('Missing fictional account');
    assertAccountCanJoin(user); assertPersonAvailable(person);
    await joinAccountToPerson(tx,users,account,person,issuer);
  }));
  const call = (token: string, method:'get'|'post'|'delete', path: string, family?: string, body?: object) => {
    const req=request(f.app.getHttpServer())[method](path).set('Authorization',`Bearer ${token}`);
    if (family) req.set('x-family-id',family);
    return body ? req.send(body) : req;
  };
  beforeAll(async()=>{
    process.env.FAMILY_CODE_JOIN_ENABLED='true'; process.env.RELATIVE_INVITES_ENABLED='true'; process.env.FAMILIES_START_ENABLED='true'; process.env.ACCESS_INVITE_HASH_KEY='fictional-family-code-key-for-integration-only';
    storage=mkdtempSync(join(tmpdir(),'kft-join-profile-'));process.env.STORAGE_PATH=storage;
    f=await familyFixture('several_lifecycle'); config=f.app.get(APP_CONFIG); users=f.app.get(UserRepository);
    a=(await f.db.query<{family_id:string}>('SELECT family_id FROM branches WHERE id=$1',[f.branchId])).rows[0].family_id;
    b=randomUUID(); branch=randomUUID();
    await f.db.query("INSERT INTO families(id,name_english) VALUES($1,'Fictional Beta Family')",[b]);
    await f.db.query("INSERT INTO branches(id,code,name_nepali,name_english,family_id) VALUES($1,'FICT-R5','Fictional Beta','Fictional Beta',$2)",[branch,b]);
    issuer=await f.account(PERSONAL,Role.REGISTERED_USER); issuerPerson=await personB();
    await f.db.query('UPDATE user_accounts SET person_id=$1 WHERE id=$2',[issuerPerson,issuer]);
    await f.db.query('UPDATE persons SET claimed_user_id=$1,is_claimed=true WHERE id=$2',[issuer,issuerPerson]);
    await f.db.query("INSERT INTO family_memberships(account_id,family_id,person_id,role) VALUES($1,$2,$3,'OWNER')",[issuer,b,issuerPerson]);
    issuerToken=await f.token(issuer); config.severalFamilies.enabled=true;
  },180000);
  afterAll(async()=>{
    if(config)config.severalFamilies.enabled=false; await f?.close();
    if(storage)rmSync(storage,{recursive:true,force:true});
    if(oldStorage===undefined)delete process.env.STORAGE_PATH;else process.env.STORAGE_PATH=oldStorage;
    if(oldRelative===undefined)delete process.env.RELATIVE_INVITES_ENABLED;else process.env.RELATIVE_INVITES_ENABLED=oldRelative;
    if(oldStart===undefined)delete process.env.FAMILIES_START_ENABLED;else process.env.FAMILIES_START_ENABLED=oldStart;
    if(oldFlag===undefined)delete process.env.FAMILY_CODE_JOIN_ENABLED; else process.env.FAMILY_CODE_JOIN_ENABLED=oldFlag;
    if(oldHash===undefined)delete process.env.ACCESS_INVITE_HASH_KEY; else process.env.ACCESS_INVITE_HASH_KEY=oldHash;
  });

  it('T05: code choice is private, copied once, and applied only on approval', async () => {
    const member=await memberA(), target=await personB(), token=await f.token(member.userId);
    const copiedPhoto=randomUUID();
    await f.db.query(`INSERT INTO media_assets(id,uploader_user_id,storage_key,bucket,file_name,mime_type,byte_size,sha256_checksum,is_private,quarantine_status,retention_status)
      VALUES($1::uuid,$2,($1::uuid)::text,'private-profiles','fictional-copy.png','image/png',1,'fictional',true,'CLEAN','ACTIVE')`,[copiedPhoto,member.userId]);
    await f.db.query('UPDATE persons SET avatar_asset_id=$1 WHERE id=$2',[copiedPhoto,member.personId]);
    const code=await call(issuerToken,'post','/genealogy/family-codes',b).expect(201);
    await call(token,'post','/family-code-join/preview',undefined,{code:code.body.code}).expect(200);
    const waiting=await call(token,'post','/family-code-join/requests',undefined,{kind:'CLAIM_EXISTING',targetPersonId:target,joinProfile:{copyFromFamilyId:a}}).expect(201);
    expect(JSON.stringify(waiting.body)).not.toContain('copyFromFamilyId');
    expect(JSON.stringify(waiting.body)).not.toContain('join_profile');
    const name=async(id:string)=>(await f.db.query<{full_name:string}>('SELECT full_name FROM person_names WHERE person_id=$1',[id])).rows.map(n=>n.full_name);
    expect(await name(target)).toEqual(['Fictional Beta']);
    await f.db.query("UPDATE person_names SET full_name='Fictional Changed' WHERE person_id=$1",[member.personId]);
    // Fixture-only second-place release: the production barrier remains closed.
    const service=f.app.get(FamiliesService);
    const original=f.db.transaction.bind(f.db);
    const spy=jest.spyOn(f.db,'transaction').mockImplementation(work=>original(async tx=>{await tx.query("SET LOCAL kft.several_family_fixture='on'");return work(tx);}));
    try { await call(issuerToken,'post',`/family-code-join/admin/requests/${waiting.body.id}/decide`,b,{decision:'APPROVE'}).expect(200); }
    finally { spy.mockRestore(); }
    expect(await name(target)).toEqual(['Fictional Alpha']);
    expect((await f.db.query('SELECT avatar_asset_id FROM persons WHERE id=$1',[target])).rows[0].avatar_asset_id).toBe(copiedPhoto);
    expect((await f.db.query('SELECT join_profile FROM family_code_join_requests WHERE id=$1',[waiting.body.id])).rows[0].join_profile).toBeNull();
    await f.db.query("UPDATE person_names SET full_name='Fictional Later' WHERE person_id=$1",[member.personId]);
    expect(await name(target)).toEqual(['Fictional Alpha']);
    expect(service).toBeDefined();
  });
  it('T05: a foreign source is refused, withdrawal drops the private wish',async()=>{
    const member=await memberA(), target=await personB(), token=await f.token(member.userId);
    const code=await call(issuerToken,'post','/genealogy/family-codes',b).expect(201);
    await call(token,'post','/family-code-join/preview',undefined,{code:code.body.code}).expect(200);
    await call(token,'post','/family-code-join/requests',undefined,{kind:'CLAIM_EXISTING',targetPersonId:target,joinProfile:{copyFromFamilyId:b}}).expect(409);
    const waiting=await call(token,'post','/family-code-join/requests',undefined,{kind:'CLAIM_EXISTING',targetPersonId:target,joinProfile:{fullName:'Fictional Choice',nameLanguage:'en'}}).expect(201);
    await call(token,'post',`/family-code-join/requests/${waiting.body.id}/withdraw`).expect(200);
    expect((await f.db.query('SELECT join_profile FROM family_code_join_requests WHERE id=$1',[waiting.body.id])).rows[0].join_profile).toBeNull();
    expect((await f.db.query('SELECT full_name FROM person_names WHERE person_id=$1',[target])).rows[0].full_name).toBe('Fictional Beta');
  });
  it('T12: leave B retains persons, photos, posts, A roles and account sessions; repeat has no effects',async()=>{
    const member=await memberA(), target=await personB(); await joinB(member.userId,target);
    const token=await f.token(member.userId);
    const post=(await f.db.query<{id:string}>("INSERT INTO community_posts(author_user_id,title,content,category,audience,family_id,status) VALUES($1,'Fictional','Fictional','DISCUSSION','RELATIVES',$2,'PUBLISHED') RETURNING id",[member.userId,b])).rows[0].id;
    const before=(await f.db.query('SELECT id,revoked_at FROM user_sessions WHERE user_id=$1 ORDER BY id',[member.userId])).rows;
    await call(token,'post',`/families/${b}/leave`,a).expect(403);
    await scoped(member.userId,b,()=>f.app.get(FamiliesService).leave(member.userId,b));
    expect((await f.db.query('SELECT claimed_user_id,is_claimed FROM persons WHERE id=$1',[target])).rows[0]).toEqual({claimed_user_id:null,is_claimed:false});
    expect((await f.db.query('SELECT status FROM community_posts WHERE id=$1',[post])).rows[0].status).toBe('PUBLISHED');
    expect((await f.db.query('SELECT id,revoked_at FROM user_sessions WHERE user_id=$1 ORDER BY id',[member.userId])).rows).toEqual(before);
    await call(token,'get',`/genealogy/people/${member.personId}`,a).expect(200);
    await expect(scoped(member.userId,b,()=>f.app.get(FamiliesService).leave(member.userId,b))).rejects.toThrow();
  });
  it('T12: sole owner must hand over even when alone',async()=>{
    await expect(scoped(issuer,b,()=>f.app.get(FamiliesService).leave(issuer,b))).rejects.toMatchObject({response:{errorCode:'FAMILY_HAND_OVER_FIRST'}});
    expect((await f.db.query("SELECT role FROM family_memberships WHERE account_id=$1 AND family_id=$2",[issuer,b])).rows[0].role).toBe('OWNER');
  });
  it('T12: unlink and owner removal affect only B; concurrent handovers leave one owner',async()=>{
    const first=await memberA(), second=await memberA(), p1=await personB(), p2=await personB();
    await joinB(first.userId,p1); await joinB(second.userId,p2);
    const service=f.app.get(FamiliesService);
    await scoped(first.userId,b,()=>service.leave(first.userId,b));
    await scoped(issuer,b,()=>service.leave(issuer,b,second.userId));
    expect((await f.db.query("SELECT family_id FROM family_memberships WHERE account_id=ANY($1::uuid[]) AND status='ACTIVE' ORDER BY account_id",[[first.userId,second.userId]])).rows).toEqual([{family_id:a},{family_id:a}]);
    const third=await memberA(),fourth=await memberA(),p3=await personB(),p4=await personB();
    await joinB(third.userId,p3); await joinB(fourth.userId,p4);
    const raced=await Promise.allSettled([scoped(issuer,b,()=>service.handOver(issuer,b,{personId:p3})),scoped(issuer,b,()=>service.handOver(issuer,b,{personId:p4}))]);
    expect(raced.filter(r=>r.status==='fulfilled')).toHaveLength(1);
    expect((await f.db.query("SELECT account_id FROM family_memberships WHERE family_id=$1 AND status='ACTIVE' AND role='OWNER'",[b])).rows).toHaveLength(1);
  });

  it('T05: declining a requested new photo drops the wish and preserves the tree',async()=>{
    const member=await memberA(), target=await personB(),asset=randomUUID(),token=await f.token(member.userId);
    await f.db.query(`INSERT INTO media_assets(id,uploader_user_id,storage_key,bucket,file_name,mime_type,byte_size,sha256_checksum,is_private,quarantine_status,retention_status)
      VALUES($1::uuid,$2,($1::uuid)::text,'private-profiles','fictional.png','image/png',1,'fictional',true,'CLEAN','ACTIVE')`,[asset,member.userId]);
    const code=await call(issuerToken,'post','/genealogy/family-codes',b).expect(201);
    await call(token,'post','/family-code-join/preview',undefined,{code:code.body.code}).expect(200);
    const waiting=await call(token,'post','/family-code-join/requests',undefined,{kind:'CLAIM_EXISTING',targetPersonId:target,joinProfile:{photoAssetId:asset}}).expect(201);
    expect((await f.db.query('SELECT avatar_asset_id FROM persons WHERE id=$1',[target])).rows[0].avatar_asset_id).toBeNull();
    await call(issuerToken,'post',`/family-code-join/admin/requests/${waiting.body.id}/decide`,b,{decision:'DECLINE'}).expect(200);
    expect((await f.db.query('SELECT join_profile FROM family_code_join_requests WHERE id=$1',[waiting.body.id])).rows[0].join_profile).toBeNull();
    expect((await f.db.query('SELECT avatar_asset_id FROM persons WHERE id=$1',[target])).rows[0].avatar_asset_id).toBeNull();
  });
  it('T05: relative invitation keeps its choice private and withdraws from B with A still active',async()=>{
    const member=await memberA(),target=await personB(),token=await f.token(member.userId);
    await f.db.query("INSERT INTO parent_links(parent_id,child_id,parent_type,confidence,family_id) VALUES($1,$2,'BIOLOGICAL','VERIFIED',$3)",[issuerPerson,target,b]);
    const invitation=await call(issuerToken,'post','/relative-invitations',b,{personId:target}).expect(201);
    const bearer=invitation.body.link.split('#')[1];
    await call(token,'post','/relative-invitations/answer',undefined,{token:bearer,isMe:true,joinProfile:{fullName:'Fictional Local Choice',nameLanguage:'en'}}).expect(200);
    const request=(await f.db.query('SELECT id,join_profile FROM relative_invitations WHERE target_person_id=$1',[target])).rows[0];
    expect(request.join_profile.names[0].full_name).toBe('Fictional Local Choice');
    expect((await f.db.query('SELECT full_name FROM person_names WHERE person_id=$1',[target])).rows[0].full_name).toBe('Fictional Beta');
    await call(token,'post','/relative-invitations/withdraw',undefined,{familyId:b}).expect(200);
    expect((await f.db.query('SELECT status,join_profile FROM relative_invitations WHERE id=$1',[request.id])).rows[0]).toEqual({status:'WITHDRAWN',join_profile:null});
    await call(token,'get',`/genealogy/people/${member.personId}`,a).expect(200);
  });
  it('T12: a half-approved B member can leave B without ending A',async()=>{
    const member=await memberA(),target=await personB(),token=await f.token(member.userId);
    const code=await call(issuerToken,'post','/genealogy/family-codes',b).expect(201);
    await call(token,'post','/family-code-join/preview',undefined,{code:code.body.code}).expect(200);
    const waiting=await call(token,'post','/family-code-join/requests',undefined,{kind:'CLAIM_EXISTING',targetPersonId:target}).expect(201);
    await call(token,'post',`/families/${b}/leave`).expect(200);
    expect((await f.db.query('SELECT status FROM family_code_join_requests WHERE id=$1',[waiting.body.id])).rows[0].status).toBe('WITHDRAWN');
    await call(token,'get',`/family-code-join/requests/${waiting.body.id}/feed`).expect(404);
    await call(token,'get',`/genealogy/people/${member.personId}`,a).expect(200);
  });
  it('T06/T12: two starts create one new family and keep A pin, name and role',async()=>{
    const member=await memberA(),key=randomUUID(),service=f.app.get(FamiliesService),body={clientRequestId:key,nameEnglish:'Fictional New Family'};
    const original=f.db.transaction.bind(f.db);
    const spy=jest.spyOn(f.db,'transaction').mockImplementation(work=>original(async tx=>{await tx.query("SET LOCAL kft.several_family_fixture='on'");return work(tx);}));
    let created:string;
    try {
      const results=await Promise.all([scoped(member.userId,a,()=>service.start(member.userId,body)),scoped(member.userId,a,()=>service.start(member.userId,body))]);
      expect(results[0].familyId).toBe(results[1].familyId);created=results[0].familyId;
    } finally {spy.mockRestore();}
    expect((await f.db.query('SELECT person_id FROM user_accounts WHERE id=$1',[member.userId])).rows[0].person_id).toBe(member.personId);
    expect((await f.db.query('SELECT full_name FROM person_names WHERE person_id=$1',[member.personId])).rows[0].full_name).toBe('Fictional Alpha');
    expect((await f.db.query("SELECT family_id FROM family_memberships WHERE account_id=$1 AND status='ACTIVE'",[member.userId])).rows).toHaveLength(2);
    expect(created!).not.toBe(a);
  });
  it('T12: after the last place ends the same session can start as a newcomer',async()=>{
    const member=await memberA(),token=await f.token(member.userId);
    await call(token,'post',`/families/${a}/unlink`).expect(200);
    const started=await call(token,'post','/families',undefined,{clientRequestId:randomUUID(),nameEnglish:'Fictional Fresh Start'}).expect(201);
    expect(started.body.role).toBe('OWNER');
    expect(started.body.familyId).not.toBe(a);
    expect((await f.db.query('SELECT claimed_user_id FROM persons WHERE id=$1',[member.personId])).rows[0].claimed_user_id).toBeNull();
  });

  it('T06: exact invitation copies into B once under two-device redemption and keeps A',async()=>{
    const member=await memberA(),target=await personB(),token=await f.token(member.userId);
    const phone=(await f.db.query('SELECT phone_number FROM user_accounts WHERE id=$1',[member.userId])).rows[0].phone_number as string;
    const invitation=await call(issuerToken,'post','/person-invitations',b,{creationKey:randomUUID(),personId:target,recipient:{channel:'PHONE',value:phone},reason:'Fictional exact place invitation'}).expect(201);
    const original=f.db.transaction.bind(f.db);
    const spy=jest.spyOn(f.db,'transaction').mockImplementation(work=>original(async tx=>{await tx.query("SET LOCAL kft.several_family_fixture='on'");return work(tx);}));
    try {
      const responses=await Promise.all([call(token,'post','/person-invitations/redeem',undefined,{token:invitation.body.token,joinProfile:{copyFromFamilyId:a}}),call(token,'post','/person-invitations/redeem',undefined,{token:invitation.body.token,joinProfile:{copyFromFamilyId:a}})]);
      expect(responses.map(r=>r.status)).toEqual([201,201]);
      expect(responses.map(r=>r.body.alreadyRedeemed).sort()).toEqual([false,true]);
    } finally {spy.mockRestore();}
    expect((await f.db.query('SELECT full_name FROM person_names WHERE person_id=$1',[target])).rows[0].full_name).toBe('Fictional Alpha');
    expect((await f.db.query('SELECT person_id FROM user_accounts WHERE id=$1',[member.userId])).rows[0].person_id).toBe(member.personId);
    expect((await f.db.query("SELECT id FROM family_memberships WHERE account_id=$1 AND family_id=$2 AND status='ACTIVE'",[member.userId,b])).rows).toHaveLength(1);
  });

  it('T05: a claim retains a private copy wish without editing its target before approval',async()=>{
    const member=await memberA(),target=await personB(),token=await f.token(member.userId);
    // Existing unplaced access permits a claim, without granting a placed person or any role.
    await f.db.query("INSERT INTO family_memberships(account_id,family_id) VALUES($1,$2)",[member.userId,b]);
    const claim=await call(token,'post','/claims',b,{creationKey:randomUUID(),targetPersonId:target,relationshipDescription:'Fictional identity request',statementOfTruth:true,joinProfile:{copyFromFamilyId:a}}).expect(201);
    expect((await f.db.query('SELECT full_name FROM person_names WHERE person_id=$1',[target])).rows[0].full_name).toBe('Fictional Beta');
    const saved=(await f.db.query('SELECT join_profile FROM profile_claims WHERE id=$1',[claim.body.id])).rows[0].join_profile;
    expect(saved.names[0].full_name).toBe('Fictional Alpha');
    expect(JSON.stringify(saved)).not.toContain(a);
    expect(JSON.stringify(claim.body)).not.toContain('join_profile');
    await call(token,'post',`/claims/${claim.body.id}/withdraw`,b,{}).expect(201);
    expect((await f.db.query('SELECT join_profile FROM profile_claims WHERE id=$1',[claim.body.id])).rows[0].join_profile).toBeNull();
  });

  it('T12: the B owner removes waiting B access at once while A and its session survive',async()=>{
    const member=await memberA(),target=await personB(),token=await f.token(member.userId);
    const code=await call(issuerToken,'post','/genealogy/family-codes',b).expect(201);
    await call(token,'post','/family-code-join/preview',undefined,{code:code.body.code}).expect(200);
    const waiting=await call(token,'post','/family-code-join/requests',undefined,{kind:'CLAIM_EXISTING',targetPersonId:target}).expect(201);
    const owner=(await f.db.query("SELECT account_id FROM family_memberships WHERE family_id=$1 AND role='OWNER' AND status='ACTIVE'",[b])).rows[0].account_id as string;
    await call(await f.token(owner),'delete',`/families/${b}/members/${member.userId}`).expect(200);
    expect((await f.db.query('SELECT status FROM family_code_join_requests WHERE id=$1',[waiting.body.id])).rows[0].status).toBe('WITHDRAWN');
    await call(token,'get',`/family-code-join/requests/${waiting.body.id}/feed`).expect(404);
    await call(token,'get',`/genealogy/people/${member.personId}`,a).expect(200);
  });

  it('T05: a pending photo survives removal in A and is applied to B without restoring A',async()=>{
    const member=await memberA(),target=await personB(),token=await f.token(member.userId);
    const uploaded=await runFamilyRequest(()=>{
      setRequestPlace({accountId:member.userId,familyId:a,personId:member.personId});
      return f.app.get(ProfileService).uploadPhoto(member.userId,'image/png','iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAACXBIWXMAAAPoAAAD6AG1e1JrAAAAEUlEQVQImWMQCdYVCdZlgFAAD9oCUV/9UZEAAAAASUVORK5CYII=');
    });
    const asset=uploaded.assetId;
    const code=await call(issuerToken,'post','/genealogy/family-codes',b).expect(201);
    await call(token,'post','/family-code-join/preview',undefined,{code:code.body.code}).expect(200);
    const waiting=await call(token,'post','/family-code-join/requests',undefined,{kind:'CLAIM_EXISTING',targetPersonId:target,joinProfile:{copyFromFamilyId:a}}).expect(201);
    await runFamilyRequest(()=>{
      setRequestPlace({accountId:member.userId,familyId:a,personId:member.personId});
      return f.app.get(ProfileService).removePhoto(member.userId);
    });
    expect((await f.db.query('SELECT retention_status FROM media_assets WHERE id=$1',[asset])).rows[0].retention_status).toBe('ACTIVE');
    const original=f.db.transaction.bind(f.db);
    const spy=jest.spyOn(f.db,'transaction').mockImplementation(work=>original(async tx=>{await tx.query("SET LOCAL kft.several_family_fixture='on'");return work(tx);}));
    try {await call(issuerToken,'post',`/family-code-join/admin/requests/${waiting.body.id}/decide`,b,{decision:'APPROVE'}).expect(200);}
    finally {spy.mockRestore();}
    expect((await f.db.query('SELECT avatar_asset_id FROM persons WHERE id=$1',[target])).rows[0].avatar_asset_id).toBe(asset);
    expect((await f.db.query('SELECT avatar_asset_id FROM persons WHERE id=$1',[member.personId])).rows[0].avatar_asset_id).toBeNull();
  });
  it('T05: a first joining request captures the current legacy photo before any family read',async()=>{
    const member=await memberA(),target=await personB(),token=await f.token(member.userId),asset=randomUUID();
    await f.db.query(`INSERT INTO media_assets(id,uploader_user_id,storage_key,bucket,file_name,mime_type,byte_size,sha256_checksum,is_private,quarantine_status,retention_status)
      VALUES($1::uuid,$2,($1::uuid)::text,'private-profiles','fictional-legacy.png','image/png',1,'fictional',true,'CLEAN','ACTIVE')`,[asset,member.userId]);
    await f.db.query('UPDATE user_accounts SET avatar_asset_id=$1,family_photo_initialized=false WHERE id=$2',[asset,member.userId]);
    const code=await call(issuerToken,'post','/genealogy/family-codes',b).expect(201);
    await call(token,'post','/family-code-join/preview',undefined,{code:code.body.code}).expect(200);
    const waiting=await call(token,'post','/family-code-join/requests',undefined,{kind:'CLAIM_EXISTING',targetPersonId:target,joinProfile:{copyFromFamilyId:a}}).expect(201);
    expect((await f.db.query('SELECT join_profile FROM family_code_join_requests WHERE id=$1',[waiting.body.id])).rows[0].join_profile.avatar).toBe(asset);
    await call(token,'post',`/family-code-join/requests/${waiting.body.id}/withdraw`).expect(200);
  });

});
