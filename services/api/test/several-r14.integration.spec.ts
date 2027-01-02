import * as request from 'supertest';
import { Client } from 'pg';
import { randomUUID } from 'crypto';
import type sharpFactory from 'sharp';
const sharp:typeof sharpFactory=require('sharp');
import { twoFamilyFixture, TwoFamilyFixture } from './support/two-family-fixture';
import { APP_CONFIG, AppConfig } from '../src/platform/config/app-config';
import { ImageDerivativesService } from '../src/media/image-derivatives.service';
import { MalwareScannerService } from '../src/modules/profile';
import { DatabaseService } from '../src/database/database.service';

describe('R14 personal chats, place cache tokens and family pictures',()=>{
 let f:TwoFamilyFixture, config:AppConfig;
 let photo:Buffer;
 const previousStart=process.env.FAMILIES_START_ENABLED;
 const call=(who:string,method:'get'|'post'|'put'|'delete'|'patch',url:string,body?:object,family?:string)=>{
  const r=request(f.app.getHttpServer())[method](url).set('Authorization',`Bearer ${f.accounts[who].token}`);
  if(family)r.set('x-family-id',family);
  return r.send(body);
 };
 beforeAll(async()=>{
  process.env.FAMILIES_START_ENABLED='true';
  f=await twoFamilyFixture('several_r14');config=f.app.get<AppConfig>(APP_CONFIG);
  // The general matrix ledger serializes journal rows; this focused worker test uses normal production locking.
  await f.db.query('DROP TRIGGER privacy_test_mutation ON media_upload_intents');
  photo=await sharp({create:{width:20,height:20,channels:3,background:'#837445'}}).png().toBuffer();
 },180000);
 afterAll(async()=>{if(f)await f.close();if(previousStart===undefined)delete process.env.FAMILIES_START_ENABLED;else process.env.FAMILIES_START_ENABLED=previousStart;});
 it('R14-T01 existing direct allows unselected read, send, receipt; groups and creation still require a place',async()=>{
  const base=`/chat/conversations/${f.accountDirect.id}`;
  const sent=await call('M','post',base+'/messages',{content:'Fictional private words',clientMessageId:randomUUID()}).expect(201);
  expect(sent.body.id).toBeTruthy();
  const read=await call('M','get',base+'/messages').expect(200);
  expect(JSON.stringify(read.body)).toContain('Fictional private words');
  expect(JSON.stringify(read.body)).not.toContain(f.sides[0].family);
  expect(JSON.stringify(read.body)).not.toContain(f.sides[1].family);
  await call('M','post',base+'/read',{sequence:sent.body.sequence}).expect(201);
  await call('M','post','/chat/conversations',{type:'DIRECT',personId:f.sides[1].ids.b}).expect(403);
  await call('M','post',`/chat/conversations/${f.sides[0].ids.conversationId}/messages`,{content:'Fictional group',clientMessageId:randomUUID()}).expect(403);
  await call('outsider','get',base+'/messages').expect(403);
  await call('a','post',base+'/messages',{content:'Fictional forbidden',clientMessageId:randomUUID()}).expect(404);
 });
 it('R14-T02 personal photo upload intents and signed raw uploads work without a family selector',async()=>{
  const base=`/chat/conversations/${f.accountDirect.id}`;
  const intent=await call('M','post',base+'/attachment-intents',{mimeType:'image/png',byteSize:photo.length}).expect(201);
  await request(f.app.getHttpServer()).put(intent.body.upload.url).set('Authorization',`Bearer ${f.accounts.M.token}`).set('Content-Type','image/png').send(photo).expect(200);
  const attached=await call('M','post',base+'/attachments',{intentId:intent.body.intentId,clientMessageId:randomUUID(),content:'Fictional photo'}).expect(201);
  expect(attached.body.id).toBeTruthy();
  await call('M','get',`${base}/messages/${attached.body.id}/attachment?variant=original`).expect(200);
  // The same intention gate accepts voice, whose existing byte/duration pipeline is unchanged.
  const voice=Buffer.alloc(24);voice.writeUInt32BE(24,0);voice.write('ftypM4A ',4);
  const voiceIntent=await call('M','post',base+'/attachment-intents',{mimeType:'audio/mp4',byteSize:voice.length,durationSeconds:1}).expect(201);
  await request(f.app.getHttpServer()).put(voiceIntent.body.upload.url).set('Authorization',`Bearer ${f.accounts.M.token}`).set('Content-Type','audio/mp4').send(voice).expect(200);
  const voiceMessage=await call('M','post',base+'/attachments',{intentId:voiceIntent.body.intentId,clientMessageId:randomUUID(),content:'Fictional voice'}).expect(201);
  await call('M','get',`${base}/messages/${voiceMessage.body.id}/attachment?variant=original`).expect(200);
 });
 const versions=async()=>{
  const mine=await call('M','get','/families/mine').expect(200);
  const caps=await call('M','get','/capabilities').expect(200);
  for(const family of mine.body.families) {
   expect(family.placeVersion).toMatch(/^[a-f0-9]{32}$/);
   expect(family).toHaveProperty('ownNameEnglish');
   expect(family).toHaveProperty('ownNameNepali');
   expect(['OWNER','ADMIN','BRANCH_ADMIN','MEMBER','WAITING']).toContain(family.placeRole);
   expect(family.visiblePeopleCount).toBeNull();
   expect(caps.body.places.find((p:{familyId:string})=>p.familyId===family.familyId).placeVersion).toBe(family.placeVersion);
  }
  return Object.fromEntries(mine.body.families.map((p:{familyId:string;placeVersion:string})=>[p.familyId,p.placeVersion]));
 };
 it('R14-T03 local role, branch and membership edits invalidate only their place; global visibility invalidates both',async()=>{
  const a=f.sides[0],b=f.sides[1];let old=await versions();
  const capsBefore=await call('M','get','/capabilities').expect(200);
  await request(f.app.getHttpServer()).get('/capabilities').set('Authorization',`Bearer ${f.accounts.M.token}`).set('If-None-Match',capsBefore.headers.etag).expect(304);
  for(const change of [
   ()=>f.db.query("UPDATE family_memberships SET role='ADMIN' WHERE account_id=$1 AND family_id=$2",[f.accounts.M.id,b.family]),
   ()=>f.db.query("UPDATE branches SET description='Fictional edited branch' WHERE id=$1",[b.ids.branchId]),
   async()=>f.db.query("UPDATE persons SET profile_visibility='PRIVATE' WHERE id=$1",[(await f.db.query('SELECT person_id FROM family_memberships WHERE account_id=$1 AND family_id=$2',[f.accounts.M.id,b.family])).rows[0].person_id]),
  ]) {
   await change();const next=await versions();expect(next[b.family]).not.toBe(old[b.family]);expect(next[a.family]).toBe(old[a.family]);old=next;
  }
  await f.db.query("UPDATE application_settings SET version=version+1,value=CASE WHEN value='5'::jsonb THEN '4'::jsonb ELSE '5'::jsonb END,updated_by=$1,reason='Fictional visibility revision' WHERE setting_key='visibility.relatives_generations'",[f.accounts.admin.id]);
  const next=await versions();expect(next[a.family]).not.toBe(old[a.family]);expect(next[b.family]).not.toBe(old[b.family]);
  await request(f.app.getHttpServer()).get('/capabilities').set('Authorization',`Bearer ${f.accounts.M.token}`).set('If-None-Match',capsBefore.headers.etag).expect(200);
 });
 it('R14-T08 directory reuses home names and ignores unrelated person and sign-in writes',async()=>{
  const mine=await call('M','get','/families/mine').expect(200);
  const home=await call('M','get','/me/home').expect(200);
  for(const place of mine.body.families) {
   expect(place.ownName).toBe(home.body.families.find((p:{id:string})=>p.id===place.familyId).ownName);
   const names=(await f.db.query('SELECT language,full_name FROM person_names WHERE person_id=$1 ORDER BY is_primary DESC,id',[place.personId])).rows;
   expect(place.ownNameEnglish).toBe(names.find((n:{language:string})=>n.language==='en')?.full_name??null);
   expect(place.ownNameNepali).toBe(names.find((n:{language:string})=>n.language==='ne')?.full_name??null);
  }
  const before=await versions();
  await f.db.query('UPDATE user_accounts SET updated_at=NOW() WHERE id=$1',[f.accounts.M.id]);
  await f.db.query('UPDATE persons SET updated_at=NOW() WHERE id=$1',[f.sides[0].ids.a]);
  expect(await versions()).toEqual(before);
 });
 it('R14-T04 disabled capabilities retains its old payload and makes no place-version query',async()=>{
  // Same membership state as the pre-change comparison, independent of T03's edits.
  await f.db.query("UPDATE family_memberships SET role='MEMBER' WHERE account_id=$1 AND family_id=$2",[f.accounts.M.id,f.sides[1].family]);
  config.severalFamilies.enabled=false;
  const spy=jest.spyOn(f.app.get(DatabaseService),'query');
  let statements=0;const raw=Client.prototype.query;
  const driver=jest.spyOn(Client.prototype,'query').mockImplementation(function(this:Client,...args:unknown[]){statements++;return Reflect.apply(raw,this,args);});
  try {
   const result=await call('M','get','/capabilities').expect(200);
   expect(result.body).not.toHaveProperty('places');
   const capsCount=statements;statements=0;
   const mine=await call('M','get','/families/mine').expect(200);
   expect(mine.body.families.every((p:Record<string,unknown>)=>p.placeVersion===undefined)).toBe(true);
   // TRIPS-99: /families/mine reads without BEGIN and COMMIT, two statements fewer.
    expect({capabilities:capsCount,mine:statements}).toEqual({capabilities:2,mine:6});
   process.stdout.write(`R14 disabled driver statements: capabilities=${capsCount} families/mine=${statements}\n`);
   expect(spy.mock.calls.filter(([sql])=>typeof sql==='string'&&sql.includes('access_version'))).toHaveLength(0);
  }finally{driver.mockRestore();spy.mockRestore();config.severalFamilies.enabled=true;}
 });
 it('R14-T05 picture shares profile validation and private variants; family admins only, even with the switch off',async()=>{
  const a=f.sides[0],b=f.sides[1],url=`/families/${a.family}/picture`;
  const input={mimeType:'image/png',dataBase64:photo.toString('base64')};
  await call('a','post',url,input).expect(403);
  await call('outsider','post',url,input).expect(403);
  await call('admin','post',url,{...input,dataBase64:'bm90LWEtcG5n'}).expect(400);
  config.severalFamilies.enabled=false;
  const uploaded=await call('admin','post',url,input).expect(201);
  const original=`${url}?assetId=${uploaded.body.assetId}&variant=original`;
  const saved=(await f.db.query('SELECT bucket,storage_path FROM media_assets WHERE id=$1',[uploaded.body.assetId])).rows[0];
  expect(saved.bucket).toBe('private-family-pictures');
  expect(saved.storage_path).toContain('family-pictures');
  await call('a','get',original).expect(200);
  await call('b','get',original).expect(404);
  await call('outsider','get',original).expect(404);
  // Profile uploader/admin privileges must not open family pictures through another endpoint.
  await call('admin','get',`/profile/media/${uploaded.body.assetId}`).expect(404);
  await call('admin','get',`/claims/evidence/${uploaded.body.assetId}`).expect(404);
  await expect(f.db.query("INSERT INTO claim_evidence_attachments(claim_id,media_asset_id,document_type) VALUES($1,$2,'family_photo')",[a.ids.claimId,uploaded.body.assetId])).rejects.toMatchObject({code:'23514'});
  await f.app.get(ImageDerivativesService).processPending(30);
  const picture=await call('a','get',uploaded.body.url).expect(200);
  expect(picture.headers['cache-control']).toBe('private, no-store');
  const mine=await call('admin','get','/families/mine').expect(200);
  expect(mine.body.families.find((p:{familyId:string})=>p.familyId===a.family).pictureUrl).toBe(uploaded.body.url);
  config.severalFamilies.enabled=true;
  for(const endpoint of ['/me/home','/me/events?fromMonth=2026-12']) {
   const res=await call('M','get',endpoint).expect(200);
   expect(res.body.families.find((p:{id:string})=>p.id===a.family).pictureUrl).toBe(uploaded.body.url);
   expect(res.body.families.find((p:{id:string})=>p.id===b.family).pictureUrl).toBeNull();
  }
  await call('admin','delete',url).expect(200);
  await call('a','get',original).expect(404);
  await call('admin','get',`/profile/media/${uploaded.body.assetId}`).expect(404);
  expect((await f.db.query("SELECT 1 FROM audit_outbox WHERE action='FAMILY_PICTURE_CHANGED' AND entity_id=$1",[a.family])).rows.length).toBe(2);
 });
 it('R14-T06 demotion during the image scan cannot set a family picture',async()=>{
  const a=f.sides[0];const scanner=f.app.get(MalwareScannerService),real=scanner.scanFile.bind(scanner);
  const before=(await f.db.query('SELECT count(*)::int AS n FROM media_assets')).rows[0].n;
  const scan=jest.spyOn(scanner,'scanFile').mockImplementationOnce(async(buffer,fileName)=>{
   await f.db.query("UPDATE family_memberships SET role='MEMBER' WHERE family_id=$1 AND account_id=$2",[a.family,f.accounts.admin.id]);
   return real(buffer,fileName);
  });
  try {
   await call('admin','post',`/families/${a.family}/picture`,{mimeType:'image/png',dataBase64:photo.toString('base64')}).expect(403);
   expect(scan).toHaveBeenCalledTimes(1);
   expect((await f.db.query('SELECT picture_asset_id FROM families WHERE id=$1',[a.family])).rows[0].picture_asset_id).toBeNull();
   expect((await f.db.query('SELECT count(*)::int AS n FROM media_assets')).rows[0].n).toBe(before);
  }finally {
   scan.mockRestore();await f.db.query("UPDATE family_memberships SET role='ADMIN' WHERE family_id=$1 AND account_id=$2",[a.family,f.accounts.admin.id]);
  }
 });

 it('R14-T07 an empty existing direct remains personal after its shared membership ends',async()=>{
  const a=f.sides[0],peer=f.accounts.a.id;
  const direct=(await f.db.query(`INSERT INTO chat_conversations(created_by,conversation_type,direct_key,is_group,family_scope_version)
   VALUES($1,'DIRECT',$2,false,1) RETURNING id`,[f.accounts.M.id,[f.accounts.M.id,peer].sort().join(':')])).rows[0].id;
  await f.db.query('INSERT INTO chat_participants(conversation_id,user_id) VALUES($1,$2),($1,$3)',[direct,f.accounts.M.id,peer]);
  await f.db.query("UPDATE family_memberships SET status='ENDED',ended_at=NOW(),person_id=NULL,role='MEMBER' WHERE account_id=$1 AND family_id=$2",[peer,a.family]);
  try {
   await call('M','get',`/chat/conversations/${direct}/messages`).expect(200);
   await call('M','post',`/chat/conversations/${direct}/messages`,{content:'Fictional existing personal contact',clientMessageId:randomUUID()}).expect(201);
   const list=await call('M','get','/chat/conversations').expect(200);
   expect(list.body.some((c:{id:string})=>c.id===direct)).toBe(true);
  }finally {
   await f.db.query("UPDATE family_memberships SET status='ACTIVE',ended_at=NULL,person_id=$3 WHERE account_id=$1 AND family_id=$2",[peer,a.family,a.ids.a]);
  }
 });

});
