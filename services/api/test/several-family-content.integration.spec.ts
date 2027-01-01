import { FamiliesService } from '../src/modules/families/families.service';
import * as request from 'supertest';
import { mkdtempSync, rmSync } from 'fs';
import { join } from 'path';
import { tmpdir } from 'os';
import { ImageDerivativesService } from '../src/media/image-derivatives.service';
import { ProfileService } from '../src/modules/profile/profile.service';
import { MalwareScannerService, ScanResultStatus } from '../src/modules/profile';
import { randomUUID } from 'crypto';
import { CulturalPicturesService } from '../src/modules/cultural-rules/cultural-pictures.service';
import { CulturalContentService } from '../src/modules/cultural-rules/cultural-content.service';
import { ThrottlerStorage } from '@nestjs/throttler';
import { familyFixture, FamilyFixture } from './helpers/family-fixture';
import { APP_CONFIG, AppConfig } from '../src/platform/config/app-config';
import { readFamilyContext } from '../src/modules/auth/family-context';
import { runFamilyRequest, setRequestPlace } from '../src/common/family/request-place';
import { CommunityService } from '../src/modules/community/community.service';
import { CalendarService } from '../src/modules/calendar/calendar.service';
import type { AuthenticatedUser } from '../src/modules/auth';

describe('R6/R7 T03/T07 selected family content', () => {
  let f: FamilyFixture, config: AppConfig, account: string, token: string;
  let a: string, b: string, pa: string, pb: string, branchB: string, storage: string;
  const previousStorage=process.env.STORAGE_PATH;
  const png='iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAACXBIWXMAAAPoAAAD6AG1e1JrAAAAEUlEQVQImWMQCdYVCdZlgFAAD9oCUV/9UZEAAAAASUVORK5CYII=';
  const posts: string[] = [], events: string[] = [];
  const relatives: Array<{token:string;personId:string;userId:string}>=[];
  const sqlId = async (sql: string, params: unknown[] = []) => (await f.db.query<{id:string}>(sql, params)).rows[0].id;
  const get = (family: string, url: string, bearer = token) => request(f.app.getHttpServer()).get(url).set('Authorization',`Bearer ${bearer}`).set('x-family-id',family);
  const scoped = <T>(family: string, work: (actor: AuthenticatedUser) => Promise<T>): Promise<T> => runFamilyRequest(async () => {
    const place = await readFamilyContext(f.db,account,{headers:{'x-family-id':family}});
    if (!place) throw new Error('Missing fictional place');
    setRequestPlace(place);
    return work({id:account,phoneNumber:'',personId:place.personId ?? undefined,roles:place.roles,roleAssignments:place.roleAssignments,
      branchIds:place.branchIds,sessionId:'fictional',familyContext:place});
  });
  beforeAll(async () => {
    storage=mkdtempSync(join(tmpdir(),'kft-r67-content-'));process.env.STORAGE_PATH=storage;
    f = await familyFixture('several_content'); config = f.app.get<AppConfig>(APP_CONFIG);
    jest.spyOn(f.moduleRef.get<ThrottlerStorage>(ThrottlerStorage,{strict:false}),'increment')
      .mockResolvedValue({totalHits:1,timeToExpire:60,isBlocked:false,timeToBlockExpire:0});
    const alpha = await f.member('Fictional Alpha',{visibility:'PUBLIC'}); account=alpha.userId;pa=alpha.personId;
    a=(await f.db.query<{family_id:string}>('SELECT family_id FROM persons WHERE id=$1',[pa])).rows[0].family_id;
    await f.db.query("INSERT INTO family_memberships(account_id,family_id,person_id,role) VALUES($1,$2,$3,'OWNER')",[account,a,pa]);
    b=await sqlId("INSERT INTO families(name_english) VALUES('Fictional Beta Family') RETURNING id");
    branchB=await sqlId("INSERT INTO branches(code,name_nepali,name_english,family_id) VALUES('FICT-CB','Fictional Beta','Fictional Beta',$1) RETURNING id",[b]);
    pb=await sqlId("INSERT INTO persons(family_id,branch_id,gender,living_status,profile_visibility,birth_date_ad) VALUES($1,$2,'FEMALE','LIVING','PUBLIC','1980-01-01') RETURNING id",[b,branchB]);
    await f.db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'en','Fictional','Beta','Fictional Beta',true)",[pb]);
    await f.db.transaction(async tx => {
      await tx.query("SET LOCAL kft.several_family_fixture='on'");
      await tx.query('UPDATE persons SET claimed_user_id=$1,is_claimed=true WHERE id=$2',[account,pb]);
      await tx.query('INSERT INTO family_memberships(account_id,family_id,person_id) VALUES($1,$2,$3)',[account,b,pb]);
    });
    for (const [family,label] of [[a,'Alpha'],[b,'Beta']]) {
      posts.push(await sqlId("INSERT INTO community_posts(author_user_id,family_id,title,content,category,status,audience) VALUES($1,$2,$3,'Fictional words','DISCUSSION','PUBLISHED','EVERYONE') RETURNING id",[account,family,`Fictional ${label}`]));
      events.push(await sqlId("INSERT INTO calendar_events(host_user_id,family_id,title,event_type,audience_scope,is_public,starts_at) VALUES($1,$2,$3,'GENERAL_EVENT','PUBLIC',true,NOW()+INTERVAL '2 days') RETURNING id",[account,family,`Fictional ${label}`]));
    }
    for(const [side,family] of [a,b].entries()) {
      const userId=await f.account();
      const branch=side?branchB:f.branchId;
      const personId=await sqlId("INSERT INTO persons(family_id,branch_id,gender,living_status,profile_visibility,birth_date_ad) VALUES($1,$2,'FEMALE','LIVING','PUBLIC','1980-01-01') RETURNING id",[family,branch]);
      await f.db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'en','Fictional','Relative',$2,true)",[personId,`Fictional Relative ${side}`]);
      await f.link(userId,personId);
      await f.db.query('DELETE FROM user_roles WHERE user_id=$1',[userId]);
      await f.db.query("INSERT INTO user_roles(user_id,role,branch_id) VALUES($1,'VERIFIED_MEMBER',$2)",[userId,branch]);
      await f.db.query('INSERT INTO family_memberships(account_id,family_id,person_id) VALUES($1,$2,$3)',[userId,family,personId]);
      await f.db.query("INSERT INTO parent_links(parent_id,child_id,parent_type,confidence,family_id) VALUES($1,$2,'BIOLOGICAL','VERIFIED',$3)",[[pa,pb][side],personId,family]);
      relatives.push({userId,personId,token:await f.token(userId)});
    }
    token=await f.token(account);config.severalFamilies.enabled=true;config.severalFamilies.backfillsReady=true;
  },180000);
  afterAll(async () => {if(config)config.severalFamilies.enabled=false;await f?.close();if(storage)rmSync(storage,{recursive:true,force:true});if(previousStorage===undefined)delete process.env.STORAGE_PATH;else process.env.STORAGE_PATH=previousStorage;});
  it.each([0,1])('T03: direction %i list/search/names/counts and direct service guesses stay inside the selected family',async side => {
    const family=[a,b][side], other=1-side;
    const feed=await get(family,'/community/posts?q=Fictional').expect(200);
    expect(feed.body.items.map((p:{id:string})=>p.id)).toEqual([posts[side]]);
    expect(feed.body.items[0].authorName).toBe(side ? 'Fictional Beta' : 'Fictional Alpha');
    expect(feed.body.items[0].commentsCount).toBe(0);
    expect(feed.text).not.toContain(side ? 'Fictional Alpha' : 'Fictional Beta');
    await scoped(family,async actor => {await expect(f.app.get(CommunityService).visiblePost(posts[other],actor)).rejects.toThrow('Post not found');});
    for (const suffix of ['', '/comments','/reactions','/revisions',`/media/${randomUUID()}`])await get(family,`/community/posts/${posts[other]}${suffix}`).expect(404);
    await get(family,`/community/posts/${posts[side]}`).expect(200);
  });
  it.each([0,1])('T07: direction %i host list/detail/search/media and old saved links cannot cross scope',async side => {
    const family=[a,b][side], other=1-side;
    await scoped(family,async actor => {
      const listed=await f.app.get(CalendarService).browseEvents(actor,{q:'Fictional'});
      expect(JSON.stringify(listed)).toContain(events[side]);expect(JSON.stringify(listed)).not.toContain(events[other]);
      await expect(f.app.get(CalendarService).getEvent(events[other],actor)).rejects.toThrow('Calendar event not found');
    });
    for(const suffix of ['','/roster','/history','/photos',`/photos/${randomUUID()}`])await get(family,`/calendar/events/${events[other]}${suffix}`).expect(404);
    await get(family,`/calendar/events/${events[side]}`).expect(200);
  });
  it.each([0,1])('T03: direction %i distinct relatives see comments/reactions and nobody learns about the other place',async side => {
    const family=[a,b][side],relative=relatives[side],other=1-side;
    await f.db.query("UPDATE community_posts SET audience='RELATIVES' WHERE id=$1",[posts[side]]);
    const visible=await get(family,`/community/posts/${posts[side]}`,relative.token).expect(200);
    expect(visible.body.authorName).toBe(side?'Fictional Beta':'Fictional Alpha');
    const send=(url:string,body:object,method:'post'|'put'='post')=>request(f.app.getHttpServer())[method](url).set('Authorization',`Bearer ${relative.token}`).set('x-family-id',family).send(body);
    await send(`/community/posts/${posts[side]}/comments`,{content:'Fictional local answer'}).expect(201);
    await send(`/community/posts/${posts[side]}/like`,{liked:true},'put').expect(200);
    const counted=await get(family,`/community/posts/${posts[side]}`).expect(200);
    expect(counted.body.commentsCount).toBe(1);expect(counted.body.likesCount).toBe(1);
    const comments=await get(family,`/community/posts/${posts[side]}/comments`).expect(200);
    expect(comments.text).toContain(`Fictional Relative ${side}`);expect(comments.text).not.toContain(`Fictional Relative ${other}`);
    await get(family,`/community/posts/${posts[other]}`,relative.token).expect(404);
    expect((await get([a,b][other],'/community/posts',relative.token)).status).toBe(403);
    await send(`/community/posts/${posts[other]}/comments`,{content:'Fictional wrong answer'}).expect(404);
    await send(`/community/posts/${posts[other]}/like`,{liked:true},'put').expect(404);
  });
  it.each([0,1])('T03: direction %i story draft and published picture IDs fail closed before storage',async side => {
    const family=[a,b][side],otherFamily=[b,a][side];
    const document=await sqlId('INSERT INTO cultural_documents(slug,family_id) VALUES($1,$2) RETURNING id',[`fictional-${randomUUID()}`,otherFamily]);
    await scoped(family,async actor => {
      await expect(f.db.transaction(tx=>f.app.get(CulturalContentService).document(tx,document,actor))).rejects.toThrow('Story not found');
      await expect(f.app.get(CulturalPicturesService).publishedPicture(document)).rejects.toThrow('Picture not found');
    });
  });
  it.each([0,1])('T03/T07: direction %i new posts and event RSVP keep immutable local actor snapshots',async side => {
    const family=[a,b][side],person=[pa,pb][side];
    const send=(url:string,body:object)=>request(f.app.getHttpServer()).post(url).set('Authorization',`Bearer ${token}`).set('x-family-id',family).send(body);
    const post=await send('/community/posts',{title:'Fictional local source',content:'Fictional local words',category:'DISCUSSION',audience:'RELATIVES'}).expect(201);
    const postSource=(await f.db.query<{source_actor:{personId:string;familyId:string}}>('SELECT source_actor FROM community_posts WHERE id=$1',[post.body.id])).rows[0].source_actor;
    expect(postSource).toMatchObject({personId:person,familyId:family});
    const event=await send('/calendar/events',{title:'Fictional local event',eventType:'GENERAL_EVENT',audienceScope:'PUBLIC',startsAt:new Date(Date.now()+2*86400000).toISOString()}).expect(201);
    await send(`/calendar/events/${event.body.id}/rsvp`,{response:'GOING'}).expect(201);
    const invited=(await f.db.query<{invited_person_id:string}>('SELECT invited_person_id FROM event_invitations WHERE event_id=$1 AND invited_user_id=$2',[event.body.id,account])).rows;
    expect(invited.map(i=>i.invited_person_id)).toEqual([person]);
    const eventSource=(await f.db.query<{source_actor:{personId:string;familyId:string}}>('SELECT source_actor FROM calendar_events WHERE id=$1',[event.body.id])).rows[0].source_actor;
    expect(eventSource).toMatchObject({personId:person,familyId:family});
    await expect(f.db.query('UPDATE community_posts SET family_id=$2 WHERE id=$1',[post.body.id,[b,a][side]])).rejects.toMatchObject({code:'23514'});
    await expect(f.db.query('UPDATE calendar_events SET source_actor=NULL WHERE id=$1',[event.body.id])).rejects.toMatchObject({code:'23514'});
  });
  it.each([0,1])('T03: direction %i author photos and saved media links stay local',async side => {
    const family=[a,b][side],other=[b,a][side],post=posts[side];
    await scoped(family,()=>f.app.get(ProfileService).uploadPhoto(account,'image/png',png));
    await f.app.get(ImageDerivativesService).processPending();
    const before=await get(family,`/community/posts/${post}`).expect(200);
    expect(before.body.authorPhoto.personId).toBe([pa,pb][side]);
    const scanner=jest.spyOn(f.app.get(MalwareScannerService),'scanFile').mockResolvedValue({status:ScanResultStatus.CLEAN,scannerVersion:'fictional-test',scannedAt:new Date(),evidence:{scanner:'fictional-test',engineVersion:'fixture',status:'CLEAN',scannedAt:new Date().toISOString(),durationMs:0,sha256:'fictional',byteSize:0}} );
    try {
      const uploaded=await request(f.app.getHttpServer()).post(`/community/posts/${post}/media`).set('Authorization',`Bearer ${token}`).set('x-family-id',family)
        .send({version:before.body.version,clientUploadId:randomUUID(),mimeType:'image/png',dataBase64:png}).expect(201);
      await f.app.get(ImageDerivativesService).processPending();
      const link=`/community/posts/${post}/media/${uploaded.body.assetId}`;
      await get(family,link).expect(200);await get(other,link).expect(404);
      await get(family,`/genealogy/people/${[pa,pb][side]}/photo`).expect(200);
      await get(other,`/genealogy/people/${[pa,pb][side]}/photo`).expect(404);
    }finally{scanner.mockRestore();}
  });
  it.each([0,1])('T07: direction %i local guest invitations and proxy answers cannot use the other family',async side => {
    const family=[a,b][side],guest=relatives[side];
    const send=(url:string,body:object)=>request(f.app.getHttpServer()).post(url).set('Authorization',`Bearer ${token}`).set('x-family-id',family).send(body);
    const created=await send('/calendar/events',{title:'Fictional guest gathering',eventType:'GENERAL_EVENT',audienceScope:'INVITED_ONLY',invitedUserIds:[guest.userId],startsAt:new Date(Date.now()+2*86400000).toISOString()}).expect(201);
    await get(family,`/calendar/events/${created.body.id}`,guest.token).expect(200);
    const child=await sqlId("INSERT INTO persons(family_id,branch_id,gender,living_status,profile_visibility) VALUES($1,$2,'FEMALE','LIVING','PUBLIC') RETURNING id",[family,side?branchB:f.branchId]);
    await f.db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'en','Fictional','Proxy','Fictional Proxy',true)",[child]);
    await f.db.query('INSERT INTO event_invitations(event_id,invited_person_id) VALUES($1,$2)',[created.body.id,child]);
    await send(`/calendar/events/${created.body.id}/rsvp`,{response:'GOING',onBehalfOfPersonId:child}).expect(201);
    expect((await f.db.query<{rsvp_status:string}>('SELECT rsvp_status FROM event_invitations WHERE event_id=$1 AND invited_person_id=$2',[created.body.id,child])).rows[0].rsvp_status).toBe('GOING');
    const hidden=await send(`/calendar/events/${created.body.id}/rsvp`,{response:'GOING',onBehalfOfPersonId:[pb,pa][side]});
    expect(hidden.status).toBeGreaterThanOrEqual(400);expect(hidden.status).toBeLessThan(500);
    await f.db.query('UPDATE event_invitations SET revoked_at=NOW() WHERE event_id=$1 AND invited_user_id=$2',[created.body.id,guest.userId]);
    await get(family,`/calendar/events/${created.body.id}`,guest.token).expect(404);
  });
  it('T03/T07: branch mismatches are refused like unknown branches',async () => {
    for(const [url,body] of [
      ['/community/posts',{title:'Fictional wrong destination',content:'Fictional words',category:'DISCUSSION'}],
      ['/calendar/events',{title:'Fictional wrong destination',eventType:'GENERAL_EVENT',audienceScope:'PUBLIC',startsAt:new Date(Date.now()+2*86400000).toISOString()}],
    ] as const) {
      const send=(branchId:string)=>request(f.app.getHttpServer()).post(url).set('Authorization',`Bearer ${token}`).set('x-family-id',a).send({...body,branchId});
      const hidden=await send(branchB), absent=await send(randomUUID());
      expect(hidden.status).toBeGreaterThanOrEqual(400);expect(hidden.status).toBeLessThan(500);expect(hidden.status).toBe(absent.status);
    }
  });
  it('D30/T03/T07 departed authors retain relatives posts, comments, photos and family events for remaining relatives only',async()=>{
    const author=await f.member('Fictional Departing Author',{visibility:'PUBLIC'});
    await f.db.query('INSERT INTO family_memberships(account_id,family_id,person_id) VALUES($1,$2,$3)',[author.userId,a,author.personId]);
    await f.parent(author.personId,relatives[0].personId);
    const bearer=await f.token(author.userId);
    const send=(url:string,body:object)=>request(f.app.getHttpServer()).post(url).set('Authorization',`Bearer ${bearer}`).set('x-family-id',a).send(body);
    const post=await send('/community/posts',{title:'Fictional retained post',content:'Fictional retained words',category:'DISCUSSION',audience:'RELATIVES'}).expect(201);
    await f.db.query("UPDATE community_posts SET status='PUBLISHED' WHERE id=$1",[post.body.id]);
    await send(`/community/posts/${post.body.id}/comments`,{content:'Fictional retained comment'}).expect(201);
    const version=(await get(a,`/community/posts/${post.body.id}`,bearer)).body.version;
    const scanner=jest.spyOn(f.app.get(MalwareScannerService),'scanFile').mockResolvedValue({status:ScanResultStatus.CLEAN,scannerVersion:'fictional-test',scannedAt:new Date(),evidence:{scanner:'fictional-test',engineVersion:'fixture',status:'CLEAN',scannedAt:new Date().toISOString(),durationMs:0,sha256:'fictional',byteSize:0}});
    let asset:string;
    try {
      const photo=await send(`/community/posts/${post.body.id}/media`,{version,clientUploadId:randomUUID(),mimeType:'image/png',dataBase64:png}).expect(201);
      asset=photo.body.assetId;
      await f.app.get(ImageDerivativesService).processPending();
    }finally{scanner.mockRestore();}
    await f.db.query("UPDATE community_posts SET status='PUBLISHED' WHERE id=$1",[post.body.id]);
    // No invitations: visibility must use the retained local host person, not an invitation fallback.
    const event=await sqlId(`INSERT INTO calendar_events(host_user_id,family_id,title,event_type,audience_scope,starts_at,source_actor)
      VALUES($1,$2,'Fictional retained event','GENERAL_EVENT','IMMEDIATE_FAMILY',NOW()+INTERVAL '2 days',family_content_actor($1,$2)) RETURNING id`,[author.userId,a]);
    // Released/off servers omit source_actor. These rows must survive departure too.
    const legacyPost=await sqlId(`INSERT INTO community_posts(author_user_id,family_id,title,content,category,status,audience)
      VALUES($1,$2,'Fictional legacy post','Fictional words','DISCUSSION','PUBLISHED','RELATIVES') RETURNING id`,[author.userId,a]);
    const legacyEvent=await sqlId(`INSERT INTO calendar_events(host_user_id,family_id,title,event_type,audience_scope,starts_at)
      VALUES($1,$2,'Fictional legacy event','GENERAL_EVENT','IMMEDIATE_FAMILY',NOW()+INTERVAL '2 days') RETURNING id`,[author.userId,a]);
    const paths=[`/community/posts/${post.body.id}`,`/community/posts/${post.body.id}/comments`,
      `/community/posts/${post.body.id}/media/${asset}`,`/calendar/events/${event}`,
      `/community/posts/${legacyPost}`,`/calendar/events/${legacyEvent}`];
    for(const path of paths)await get(a,path,relatives[0].token).expect(200);
    await f.app.get(FamiliesService).leave(author.userId,a);
    for(const path of paths){
      await get(a,path,relatives[0].token).expect(200);
      await get(a,path,bearer).expect(403);
      await get(b,path,relatives[1].token).expect(404);
    }
    expect((await get(a,paths[1],relatives[0].token)).text).toContain('Fictional retained comment');
    // Account ownership remains historical; it gives the departed account no current audience grant.
    expect((await f.db.query('SELECT author_user_id FROM community_posts WHERE id=$1',[post.body.id])).rows[0].author_user_id).toBe(author.userId);
  });

});
