import { familyOfAccountSql } from '../src/database/repositories/families';
import { mkdtempSync, rmSync } from 'fs';
import { tmpdir } from 'os';
import { join } from 'path';
import { ProfileService } from '../src/modules/profile/profile.service';
import { ImageDerivativesService } from '../src/media/image-derivatives.service';
import * as request from 'supertest';
import { randomUUID } from 'crypto';
import { ThrottlerStorage } from '@nestjs/throttler';
import { Role } from '@kashyap/contracts';
import { familyFixture, FamilyFixture } from './helpers/family-fixture';
import { APP_CONFIG, AppConfig } from '../src/platform/config/app-config';
import { readFamilyContext } from '../src/modules/auth/family-context';
import { runFamilyRequest, setRequestPlace } from '../src/common/family/request-place';
import { memberNames } from '../src/common/names/member-names';
import { branchHidden } from '../src/database/repositories/branch-wall';
import { FamilyCirclesService, PersonPhotoService } from '../src/modules/genealogy';

describe('R4 request place isolation (fictional families)', () => {
  let f: FamilyFixture, config: AppConfig;
  let account: string, token: string, a: string, b: string, pa: string, pb: string, branchB: string;
  let root: string, outsider: string, storage: string;
  const oldStorage = process.env.STORAGE_PATH;
  const id = async (sql: string, values: unknown[] = []) => (await f.db.query<{id:string}>(sql, values)).rows[0].id;
  const get = (family: string, url: string) => request(f.app.getHttpServer()).get(url)
    .set('Authorization', `Bearer ${token}`).set('x-family-id', family);
  const scoped = async <T>(family: string, work: () => Promise<T>) => runFamilyRequest(async () => {
    const place = await readFamilyContext(f.db, account, { headers: { 'x-family-id': family } });
    if (!place) throw new Error('Missing fictional place');
    setRequestPlace(place); return work();
  });
  beforeAll(async () => {
    storage = mkdtempSync(join(tmpdir(), 'kft-r4-')); process.env.STORAGE_PATH = storage;
    f = await familyFixture('several_reads'); config = f.app.get<AppConfig>(APP_CONFIG);
    jest.spyOn(f.moduleRef.get<ThrottlerStorage>(ThrottlerStorage, { strict: false }), 'increment')
      .mockResolvedValue({totalHits:1,timeToExpire:60,isBlocked:false,timeToBlockExpire:0});
    const first = await f.member('Fictional Alpha'); account = first.userId; pa = first.personId;
    a = (await f.db.query<{family_id:string}>('SELECT family_id FROM persons WHERE id=$1',[pa])).rows[0].family_id;
    await f.db.query("INSERT INTO family_memberships(account_id,family_id,person_id,role) VALUES($1,$2,$3,'OWNER')",[account,a,pa]);
    b = await id("INSERT INTO families(name_english) VALUES('Fictional Beta Family') RETURNING id");
    branchB = await id("INSERT INTO branches(code,name_nepali,name_english,family_id) VALUES('FICT-B','Fictional Beta','Fictional Beta',$1) RETURNING id",[b]);
    pb = await id(`INSERT INTO persons(family_id,branch_id,gender,living_status,profile_visibility,birth_date_ad)
      VALUES($1,$2,'FEMALE','LIVING','PUBLIC','1980-01-01') RETURNING id`,[b,branchB]);
    await f.db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'en','Fictional','Beta','Fictional Beta',true)",[pb]);
    await f.db.transaction(async tx => {
      await tx.query("SET LOCAL kft.several_family_fixture='on'");
      await tx.query('UPDATE persons SET claimed_user_id=$1,is_claimed=true WHERE id=$2',[account,pb]);
      await tx.query('INSERT INTO family_memberships(account_id,family_id,person_id) VALUES($1,$2,$3)',[account,b,pb]);
    });
    root = await f.person('Fictional Private Ancestor',{visibility:'PUBLIC'});
    outsider = await f.person('Fictional Public Outsider',{visibility:'PUBLIC'}); await f.parent(root,pa);
    const privateBranch = await id("INSERT INTO family_branches(family_id,name_english,is_private) VALUES($1,'Fictional Private',true) RETURNING id",[a]);
    await f.db.query('INSERT INTO family_branch_roots(person_id,branch_id,family_id,is_first) VALUES($1,$2,$3,true)',[root,privateBranch,a]);
    token = await f.token(account); config.severalFamilies.enabled = true;
  },180000);
  afterAll(async () => { if (config) config.severalFamilies.enabled = false; await f?.close(); if (storage) rmSync(storage,{recursive:true,force:true});
    if (oldStorage === undefined) delete process.env.STORAGE_PATH; else process.env.STORAGE_PATH = oldStorage; });

  it('T01: B search/count/detail/tree/branches never disclose A despite the shared account and A pin', async () => {
    const search = await get(b,'/genealogy/search?query=Fictional').expect(200);
    expect(search.body.items.map((p:{id:string})=>p.id)).toEqual([pb]); expect(search.body.total).toBe(1);
    expect(search.text).not.toContain('Alpha');
    expect((await get(b,'/genealogy/branches').expect(200)).text).not.toContain(f.branchId);
    const detail = await get(b,`/genealogy/people/${pb}`).expect(200);
    expect(detail.text).toContain('Beta'); expect(detail.text).not.toContain(pa);
    expect((await get(b,`/genealogy/people/${pb}/tree`).expect(200)).text).not.toContain(pa);
    const hidden = await get(b,`/genealogy/people/${pa}`), absent = await get(b,`/genealogy/people/${randomUUID()}`);
    expect(hidden.status).toBe(absent.status); expect(hidden.body.errorCode).toBe(absent.body.errorCode);
    expect(hidden.text).not.toContain('Alpha');
    const [alpha,beta] = await Promise.all([get(a,`/genealogy/people/${pa}`),get(b,`/genealogy/people/${pb}`)]);
    expect(alpha.text).toContain('Alpha'); expect(alpha.text).not.toContain('Beta');
    expect(beta.text).toContain('Beta'); expect(beta.text).not.toContain('Alpha');
  });
  it('T01: names/photos use the selected person; circles never walk the legacy person', async () => {
    expect((await scoped(b,()=>memberNames(f.db,[account],account))).get(account)?.name).toBe('Fictional Beta');
    expect((await scoped(a,()=>memberNames(f.db,[account],account))).get(account)?.name).toBe('Fictional Alpha');
    const circles = await scoped(b,()=>f.app.get(FamilyCirclesService).withCircles({userId:account,personId:pa,roles:[Role.VERIFIED_MEMBER],isVerifiedMember:true}));
    expect(circles.personId).toBe(pb);
    expect((await scoped(b,()=>f.db.query<{family:string}>(`SELECT ${familyOfAccountSql('$1')} AS family`,[account]))).rows[0].family).toBe(b);
    const photos = f.app.get(PersonPhotoService);
    const spy = jest.spyOn(photos,'personPhotos').mockImplementation(async ids => new Map(ids.map(person=>[person,'fictional-version'])));
    try {
      expect((await scoped(b,()=>photos.memberPhotos([account],{id:account,personId:pb,roles:[Role.VERIFIED_MEMBER],branchIds:[],phoneNumber:'',roleAssignments:[],sessionId:'fictional'}))).get(account)?.personId).toBe(pb);
      expect((await scoped(a,()=>photos.memberPhotos([account],{id:account,personId:pa,roles:[Role.VERIFIED_MEMBER],branchIds:[],phoneNumber:'',roleAssignments:[],sessionId:'fictional'}))).get(account)?.personId).toBe(pa);
    } finally { spy.mockRestore(); }
  });
  it('T01: each family uses its own photo asset, never broadcasts the account avatar', async () => {
    const png = 'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAACXBIWXMAAAPoAAAD6AG1e1JrAAAAEUlEQVQImWMQCdYVCdZlgFAAD9oCUV/9UZEAAAAASUVORK5CYII=';
    const asset = (await f.app.get(ProfileService).uploadPhoto(account,'image/png',png)).assetId;
    await f.app.get(ImageDerivativesService).processPending();
    // Existing account avatar stays pinned to A; B has not chosen to copy it.
    await f.db.query(`UPDATE persons p SET avatar_asset_id=u.avatar_asset_id FROM user_accounts u JOIN family_memberships m ON m.account_id=u.id AND m.status='ACTIVE' WHERE p.id=m.person_id AND p.family_id=u.legacy_family_id AND p.avatar_asset_id IS NULL AND u.avatar_asset_id IS NOT NULL`);
    const snapshot = (await f.db.query<{id:string}>('SELECT id FROM persons WHERE avatar_asset_id=$1 AND claimed_user_id=$2',[asset,account])).rows;
    expect(snapshot.map(p=>p.id)).toEqual([pa]);
    await get(a,`/genealogy/people/${pa}/photo`).expect('Vary','Authorization, X-Family-Id').expect(200);
    await get(b,`/genealogy/people/${pb}/photo`).expect(404);
    await f.db.query('UPDATE persons SET avatar_asset_id=$1 WHERE id=$2',[asset,pb]);
    await get(b,`/genealogy/people/${pb}/photo`).expect(200);
    await get(b,`/genealogy/people/${pa}/photo`).expect(404);
    await f.db.query('UPDATE persons SET avatar_asset_id=NULL WHERE id=$1',[pb]);
  });
  it('T02: A owner cannot read A through B or export with B member authority', async () => {
    expect((await get(b,'/genealogy/export?format=json')).status).toBe(403);
    expect((await get(b,`/genealogy/people/${pa}`)).status).toBe(404);
    expect((await get(a,`/genealogy/people/${pa}`)).status).toBe(200);
  });
  it('T04: A private branch never hides B or the shared account; A ancestors stay visible', async () => {
    const hiddenB = await scoped(b,()=>branchHidden(f.db,account));
    expect(hiddenB.persons).toEqual([]); expect(hiddenB.accounts).toEqual([]);
    const hiddenA = await scoped(a,()=>branchHidden(f.db,account));
    expect(hiddenA.persons).not.toContain(root); expect(hiddenA.persons).not.toContain(pb);
    const search = await get(b,'/genealogy/search?query=Fictional').expect(200);
    expect(search.body.total).toBe(1); expect(search.text).toContain('Beta'); expect(search.text).not.toContain(outsider);
    expect((await get(a,`/genealogy/people/${pb}`)).status).toBe(404);
  });


  it('T04: a peer hidden in A remains visible by B name and B person, in both directions', async () => {
    const peer = await f.member('Fictional Hidden Alpha');
    const ancestor = await f.person('Fictional Other Ancestor',{visibility:'PUBLIC'});
    await f.parent(ancestor,peer.personId);
    const branch = await id("INSERT INTO family_branches(family_id,name_english,is_private) VALUES($1,'Fictional Other Private',true) RETURNING id",[a]);
    await f.db.query('INSERT INTO family_branch_roots(person_id,branch_id,family_id,is_first) VALUES($1,$2,$3,true)',[ancestor,branch,a]);
    await f.db.query('INSERT INTO family_memberships(account_id,family_id,person_id) VALUES($1,$2,$3)',[peer.userId,a,peer.personId]);
    const peerB = await id("INSERT INTO persons(family_id,branch_id,gender,living_status,birth_date_ad,profile_visibility) VALUES($1,$2,'FEMALE','LIVING','1980-01-01','PUBLIC') RETURNING id",[b,branchB]);
    await f.db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'en','Fictional','Peer Beta','Fictional Peer Beta',true)",[peerB]);
    await f.db.transaction(async tx => {
      await tx.query("SET LOCAL kft.several_family_fixture='on'");
      await tx.query('UPDATE persons SET claimed_user_id=$1,is_claimed=true WHERE id=$2',[peer.userId,peerB]);
      await tx.query('INSERT INTO family_memberships(account_id,family_id,person_id) VALUES($1,$2,$3)',[peer.userId,b,peerB]);
    });
    expect((await scoped(a,()=>branchHidden(f.db,account))).persons).toContain(peer.personId);
    expect((await scoped(b,()=>branchHidden(f.db,account))).accounts).not.toContain(peer.userId);
    expect((await scoped(b,()=>memberNames(f.db,[peer.userId],account))).get(peer.userId)?.name).toBe('Fictional Peer Beta');
    expect((await get(b,`/genealogy/people/${peerB}`).expect(200)).text).toContain('Fictional Peer Beta');
    await get(a,`/genealogy/people/${peer.personId}`).expect(404);
    await get(a,`/genealogy/people/${peerB}`).expect(404);
  });
  it('T04: an explicit A–C connection opens only its existing door, never B; objection closes it', async () => {
    const before = process.env.FAMILIES_CONNECT_ENABLED; process.env.FAMILIES_CONNECT_ENABLED='true';
    try {
      const c = await id("INSERT INTO families(name_english) VALUES('Fictional Gamma') RETURNING id");
      const person = async (name:string) => {
        const p = await id("INSERT INTO persons(family_id,gender,living_status,birth_date_ad,profile_visibility) VALUES($1,'FEMALE','LIVING','1980-01-01','PUBLIC') RETURNING id",[c]);
        await f.db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'en',$2,'Fictional',$2,true)",[p,name]); return p;
      };
      const pc = await person('Fictional Gamma Partner'), copy = await person('Fictional Gamma Copy');
      await f.spouses(pa,outsider);
      await f.db.query("INSERT INTO spouse_links(person_id,spouse_id,family_id,confidence,status) VALUES($1,$2,$3,'VERIFIED','CURRENT')",[pc,copy,c]);
      const connection = await id(`INSERT INTO family_connections(family_a,a_person_id,a_spouse_id,family_b,b_person_id,b_spouse_id,status,token_hash,expires_at,confirmed_at,opens_at)
        VALUES($1,$2,$3,$4,$5,$6,'ANSWERED',repeat('0',64),now()+interval '1 day',now(),now()-interval '1 second') RETURNING id`,[a,pa,outsider,c,pc,copy]);
      await get(a,`/genealogy/people/${pc}`).expect(200);
      await get(b,`/genealogy/people/${pc}`).expect(404);
      expect((await get(b,'/genealogy/search?query=Gamma').expect(200)).body.total).toBe(0);
      await f.db.query('UPDATE family_connections SET objected_b_at=now() WHERE id=$1',[connection]);
      await get(a,`/genealogy/people/${pc}`).expect(404);
    } finally { if (before===undefined) delete process.env.FAMILIES_CONNECT_ENABLED; else process.env.FAMILIES_CONNECT_ENABLED=before; }
  });

  it('T01/T02: A-only and B-only readers cannot discover the other place or inherit X authority', async () => {
    const y=await f.member('Fictional Alpha Only');
    await f.db.query('INSERT INTO family_memberships(account_id,family_id,person_id) VALUES($1,$2,$3)',[y.userId,a,y.personId]);
    const z=await f.account();
    const pz=await id("INSERT INTO persons(family_id,branch_id,gender,living_status,birth_date_ad,profile_visibility) VALUES($1,$2,'FEMALE','LIVING','1980-01-01','PUBLIC') RETURNING id",[b,branchB]);
    await f.db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'en','Fictional','Beta Only','Fictional Beta Only',true)",[pz]);
    await f.link(z,pz);
    await f.db.query('INSERT INTO family_memberships(account_id,family_id,person_id) VALUES($1,$2,$3)',[z,b,pz]);
    const read=(session:string,family:string,url:string)=>request(f.app.getHttpServer()).get(url).set('Authorization',`Bearer ${session}`).set('x-family-id',family);
    const yt=await f.token(y.userId),zt=await f.token(z);
    const ys=await read(yt,a,'/genealogy/search?query=Fictional').expect(200);
    expect(ys.text).not.toContain('Beta'); expect(ys.text).not.toContain(pb); expect(ys.text).not.toContain(b);
    const zs=await read(zt,b,'/genealogy/search?query=Fictional').expect(200);
    expect(zs.text).not.toContain('Alpha'); expect(zs.text).not.toContain(pa);
    expect(zs.text).not.toContain(root); expect(zs.text).not.toContain(outsider);
    await read(yt,a,`/genealogy/people/${pb}`).expect(404);
    await read(zt,b,`/genealogy/people/${pa}`).expect(404);
    const forbidden=await read(yt,b,`/genealogy/people/${pb}`).expect(403);
    expect(forbidden.text).not.toContain('Beta');
    const ordinary=await read(zt,b,'/genealogy/export?format=json');
    const shared=await get(b,'/genealogy/export?format=json');
    expect(shared.status).toBe(ordinary.status); expect(shared.body.message).toEqual(ordinary.body.message);
  });
  it('T15: after A ends, an old request with no family reads the sole B place despite the stale A pin', async () => {
    await f.db.query("UPDATE family_memberships SET status='ENDED',person_id=NULL,role='MEMBER',ended_at=now() WHERE account_id=$1 AND family_id=$2",[account,a]);
    await f.db.query('UPDATE persons SET claimed_user_id=NULL,is_claimed=false WHERE id=$1',[pa]);
    const result = await request(f.app.getHttpServer()).get(`/genealogy/people/${pb}`).set('Authorization',`Bearer ${token}`).expect(200);
    expect(result.text).toContain('Beta'); expect(result.text).not.toContain('Alpha');
  });

});
