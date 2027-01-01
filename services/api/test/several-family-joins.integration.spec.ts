import { randomUUID } from 'crypto';
import * as request from 'supertest';
import { Role } from '@kashyap/contracts';
import { familyFixture, FamilyFixture } from './helpers/family-fixture';
import { APP_CONFIG, AppConfig } from '../src/platform/config/app-config';
import { runFamilyRequest, setRequestPlace } from '../src/common/family/request-place';
import { assertAccountCanJoin, assertPersonAvailable, identityTransaction, joinAccountToPerson, lockAccountAndPerson, undoApprovedJoin } from '../src/modules/claims';
import { UserRepository } from '../src/database/repositories/user.repository';

const PERSONAL = { personalProfile: { fullName:'Fictional Member',nameLanguage:'en',birthDate:{calendar:'AD',value:'1980-01-01'} } };
describe('R5 one target place (fictional families)', () => {
  let f: FamilyFixture, config: AppConfig, users: UserRepository;
  let a: string, b: string, branch: string, issuer: string, issuerPerson: string, issuerToken: string;
  const oldFlag=process.env.FAMILY_CODE_JOIN_ENABLED, oldHash=process.env.ACCESS_INVITE_HASH_KEY;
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
  const joinB = (account: string, target: string) => scoped(account,b,()=>identityTransaction(f.db,async tx=>{
    const {user,person}=await lockAccountAndPerson(tx,account,target);
    if (!user) throw new Error('Missing fictional account');
    assertAccountCanJoin(user); assertPersonAvailable(person);
    await joinAccountToPerson(tx,users,account,person,issuer);
  }));
  const call = (token: string, method:'get'|'post', path: string, family?: string, body?: object) => {
    const req=request(f.app.getHttpServer())[method](path).set('Authorization',`Bearer ${token}`);
    if (family) req.set('x-family-id',family);
    return body ? req.send(body) : req;
  };
  beforeAll(async()=>{
    process.env.FAMILY_CODE_JOIN_ENABLED='true'; process.env.ACCESS_INVITE_HASH_KEY='fictional-family-code-key-for-integration-only';
    f=await familyFixture('several_joins'); config=f.app.get(APP_CONFIG); users=f.app.get(UserRepository);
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
    if(oldFlag===undefined)delete process.env.FAMILY_CODE_JOIN_ENABLED; else process.env.FAMILY_CODE_JOIN_ENABLED=oldFlag;
    if(oldHash===undefined)delete process.env.ACCESS_INVITE_HASH_KEY; else process.env.ACCESS_INVITE_HASH_KEY=oldHash;
  });
  it('T05: A remains usable while B waits; B names-only code view works, writes refuse, decline ends only B',async()=>{
    const member=await memberA(), target=await personB(), token=await f.token(member.userId);
    const code=await call(issuerToken,'post','/genealogy/family-codes',b).expect(201);
    await call(token,'post','/family-code-join/preview',undefined,{code:code.body.code}).expect(200);
    const waiting=await call(token,'post','/family-code-join/requests',undefined,{kind:'CLAIM_EXISTING',targetPersonId:target}).expect(201);
    expect(waiting.body.status).toBe('WAITING');
    await call(token,'get',`/family-code-join/tree?familyId=${b}`).expect(200);
    await call(token,'get',`/genealogy/people/${member.personId}`,a).expect(200);
    await call(token,'post','/community/posts',b,{title:'Fictional',content:'Fictional',category:'DISCUSSION'}).expect(403);
    await call(issuerToken,'post',`/family-code-join/admin/requests/${waiting.body.id}/decide`,b,{decision:'DECLINE'}).expect(200);
    await call(token,'get',`/family-code-join/requests/${waiting.body.id}/feed`).expect(404);
    await call(token,'get',`/genealogy/people/${member.personId}`,a).expect(200);
    const places=(await f.db.query<{family_id:string;person_id:string}>('SELECT family_id,person_id FROM family_memberships WHERE account_id=$1 AND status=\'ACTIVE\'',[member.userId])).rows;
    expect(places).toEqual([{family_id:a,person_id:member.personId}]);
  });
  it('T06: two devices give one B place, preserve A pin; two accounts cannot own the same person',async()=>{
    const member=await memberA(), first=await personB(), second=await personB();
    const attempts=await Promise.allSettled([joinB(member.userId,first),joinB(member.userId,second)]);
    expect(attempts.filter(r=>r.status==='fulfilled')).toHaveLength(1);
    const owned=(await f.db.query<{id:string}>('SELECT id FROM persons WHERE claimed_user_id=$1 AND family_id=$2',[member.userId,b])).rows;
    expect(owned).toHaveLength(1);
    expect((await f.db.query<{person_id:string}>('SELECT person_id FROM user_accounts WHERE id=$1',[member.userId])).rows[0].person_id).toBe(member.personId);
    const unlinked=await f.account(PERSONAL,Role.REGISTERED_USER), contender=await f.account(PERSONAL,Role.REGISTERED_USER), free=await personB();
    const racing=await Promise.allSettled([joinB(unlinked,free),joinB(contender,free)]);
    expect(racing.filter(r=>r.status==='fulfilled')).toHaveLength(1);
  });
  it('T06: switch off refuses with 409, direct SQL stays closed, switch on allows without fixture GUC',async()=>{
    const member=await memberA(), target=await personB();
    // Direct SQL without server transaction-local setting stays closed.
    await expect(f.db.query('UPDATE persons SET claimed_user_id=$1,is_claimed=true WHERE id=$2',[member.userId,target])).rejects.toThrow('Several family');
    // Switch off: refused with 409 instead of 500.
    config.severalFamilies.enabled=false;
    try {
      await expect(joinB(member.userId,target)).rejects.toMatchObject({status:409});
    } finally {
      config.severalFamilies.enabled=true;
    }
    expect((await f.db.query<{claimed_user_id:string|null}>('SELECT claimed_user_id FROM persons WHERE id=$1',[target])).rows[0].claimed_user_id).toBeNull();
    // Switch on: product sets transaction-local GUC itself and allows the second place.
    await joinB(member.userId,target);
    expect((await f.db.query<{claimed_user_id:string|null}>('SELECT claimed_user_id FROM persons WHERE id=$1',[target])).rows[0].claimed_user_id).toBe(member.userId);
  });
  it('T12: undo B ends only B membership, roles and relatives posts; A pointer, role and posts remain',async()=>{
    const member=await memberA(), target=await personB(); await joinB(member.userId,target);
    const claim=randomUUID(), since=new Date(Date.now()-60000);
    await f.db.query("INSERT INTO profile_claims(id,target_person_id,claimant_user_id,status,relationship_description,statement_of_truth,created_at) VALUES($1,$2,$3,'APPROVED','Fictional join',true,$4)",[claim,target,member.userId,since]);
    const makePost=async(family:string)=>(await f.db.query<{id:string}>("INSERT INTO community_posts(author_user_id,title,content,category,audience,family_id,status) VALUES($1,'Fictional story','Fictional story','DISCUSSION','RELATIVES',$2,'PUBLISHED') RETURNING id",[member.userId,family])).rows[0].id;
    const postA=await makePost(a),postB=await makePost(b);
    await scoped(issuer,b,()=>identityTransaction(f.db,tx=>undoApprovedJoin(tx,{id:claim,claimant_user_id:member.userId,target_person_id:target,status:'APPROVED',reviewed_by:issuer,created_at:since},issuer,'Fictional undo')));
    expect((await f.db.query<{person_id:string}>('SELECT person_id FROM user_accounts WHERE id=$1',[member.userId])).rows[0].person_id).toBe(member.personId);
    expect((await f.db.query<{family_id:string}>('SELECT family_id FROM family_memberships WHERE account_id=$1 AND status=\'ACTIVE\'',[member.userId])).rows.map(r=>r.family_id)).toEqual([a]);
    expect((await f.db.query<{status:string}>('SELECT status FROM community_posts WHERE id=$1',[postA])).rows[0].status).toBe('PUBLISHED');
    expect((await f.db.query<{status:string}>('SELECT status FROM community_posts WHERE id=$1',[postB])).rows[0].status).toBe('DELETED');
    expect((await f.db.query('SELECT 1 FROM user_roles WHERE user_id=$1 AND branch_id=$2 AND role=\'VERIFIED_MEMBER\'',[member.userId,branch])).rows).toHaveLength(0);
    expect((await f.db.query('SELECT 1 FROM user_roles WHERE user_id=$1 AND branch_id=$2 AND role=\'VERIFIED_MEMBER\'',[member.userId,f.branchId])).rows).toHaveLength(1);
  });
});
