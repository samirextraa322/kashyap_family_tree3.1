import { promises as files, mkdtempSync } from 'fs';
import * as os from 'os';
import * as path from 'path';
import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import * as request from 'supertest';
import { readFileSync } from 'fs';
import { randomUUID } from 'crypto';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { UserRepository } from '../src/database/repositories/user.repository';
import { SessionRepository } from '../src/database/repositories/session.repository';
import { ChatService } from '../src/modules/chat/chat.service';
import { Role } from '@kashyap/contracts';
import { getJwtSecret, JWT_ISSUER, JWT_AUDIENCE, JWT_ALGORITHM } from '../src/modules/auth/auth.constants';
import { createDisposableDatabase, DisposableDatabase, assertDatabaseIsolation } from './helpers/disposable-db';

describe('voice messages in chat (real PostgreSQL)',()=>{
 let iso:DisposableDatabase,app:INestApplication,db:DatabaseService,chat:ChatService;
 let branch:string,otherBranch:string,author:any,reader:any,outsider:any,group:string,direct:string;
 const oldStorage=process.env.STORAGE_PATH;let storage:string;
 // A minimal file that starts like an Android AAC recording.
 const voice=Buffer.concat([Buffer.from([0,0,0,24]),Buffer.from('ftypmp42','ascii'),Buffer.alloc(64,1)]);
 const auth=(u:any)=>`Bearer ${u.token}`;
 beforeAll(async()=>{
  storage=mkdtempSync(path.join(os.tmpdir(),'kashyap-chat-files-'));process.env.STORAGE_PATH=storage;
  iso=await createDisposableDatabase('chat_voice');await assertDatabaseIsolation(iso.client,iso.dbName);
  const module=await Test.createTestingModule({imports:[AppModule]}).compile();app=module.createNestApplication();await app.listen(0, '127.0.0.1');
  db=module.get(DatabaseService);chat=module.get(ChatService);await assertDatabaseIsolation(db,iso.dbName);
  branch=(await db.query("INSERT INTO branches(code,name_nepali,name_english) VALUES('VOICE_A','परीक्षण अ','Fictional A') RETURNING id")).rows[0].id;
  otherBranch=(await db.query("INSERT INTO branches(code,name_nepali,name_english) VALUES('VOICE_B','परीक्षण ब','Fictional B') RETURNING id")).rows[0].id;
  async function user(phone:string,role:Role,b:string){
   const u=await module.get(UserRepository).findOrCreateByPhone(phone);await module.get(UserRepository).assignRole(u.id,role,b);
   const person=(await db.query("INSERT INTO persons(gender,living_status,generation,branch_id,birth_year_bs,is_claimed,claimed_user_id) VALUES('MALE','LIVING',3,$1,2040,true,$2) RETURNING id",[b,u.id])).rows[0];
   await db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'en','Fictional','Participant','Fictional Participant',true)",[person.id]);
   await db.query('UPDATE user_accounts SET person_id=$2 WHERE id=$1',[u.id,person.id]);
   const session=await module.get(SessionRepository).createSession({userId:u.id,refreshTokenHash:randomUUID(),devicePlatform:'WEB',ipAddress:'127.0.0.1',userAgent:'chat-test',expiresAt:new Date(Date.now()+3600000)});
   const token=module.get(JwtService).sign({sub:u.id,sid:session.id,phoneNumber:phone,tokenType:'access'},{secret:getJwtSecret(),issuer:JWT_ISSUER,audience:JWT_AUDIENCE,algorithm:JWT_ALGORITHM});
   return {id:u.id,personId:person.id,sessionId:session.id,token,roles:[role],branchIds:[b],roleAssignments:[{role,branchId:b}]};
  }
  author=await user('+9779847310001',Role.BRANCH_ADMIN,branch);reader=await user('+9779847310002',Role.VERIFIED_MEMBER,branch);outsider=await user('+9779847310003',Role.BRANCH_ADMIN,otherBranch);
  group=(await chat.create(author,{type:'GROUP',title:'Fictional receipt group',memberPersonIds:[reader.personId]})).id;
  direct=(await chat.create(author,{type:'DIRECT',personId:reader.personId})).id;
 });
 afterAll(async()=>{if(app)await app.close();if(iso)await iso.drop();if(storage)await files.rm(storage,{recursive:true,force:true});if(oldStorage===undefined)delete process.env.STORAGE_PATH;else process.env.STORAGE_PATH=oldStorage;});
 const http=()=>request(app.getHttpServer());
 const intent=(u:any,conv:string,body:object={})=>http().post(`/chat/conversations/${conv}/attachment-intents`).set('Authorization',auth(u)).send({mimeType:'audio/mp4',byteSize:voice.length,durationSeconds:42,...body});
 const put=(u:any,target:string,bytes:Buffer)=>http().put(target).set('Authorization',auth(u)).set('Content-Type','audio/mp4').send(bytes);
 const attach=(u:any,conv:string,intentId:string,clientMessageId=randomUUID())=>http().post(`/chat/conversations/${conv}/attachments`).set('Authorization',auth(u)).send({content:'Voice message',clientMessageId,intentId});
 async function ready(u:any,conv:string){const made=(await intent(u,conv).expect(201)).body;await put(u,made.upload.url,voice).expect(200);return made.intentId as string;}
 it('sends, lists and downloads a voice message with its length, never through image processing',async()=>{
  const sent=(await attach(author,group,await ready(author,group)).expect(201)).body;
  const rows=(await http().get(`/chat/conversations/${group}/messages`).set('Authorization',auth(reader)).expect(200)).body;
  const row=rows.find((m:any)=>m.id===sent.id);
  expect(row.attachment).toMatchObject({mimeType:'audio/mp4',byteSize:voice.length,durationSeconds:42});
  expect(row.attachment.fileName).toMatch(/^attachment_[0-9a-f-]{36}\.m4a$/);
  const file=await http().get(`/chat/conversations/${group}/messages/${sent.id}/attachment`).set('Authorization',auth(reader)).buffer(true)
   .parse((res,done)=>{const chunks:Buffer[]=[];res.on('data',c=>chunks.push(c));res.on('end',()=>done(null,Buffer.concat(chunks)));}).expect(200);
  expect(file.body).toEqual(voice);expect(file.headers['content-type']).toContain('audio/mp4');
  expect((await db.query('SELECT count(*)::int AS n FROM media_image_jobs WHERE source_asset_id=$1',[row.attachment.id])).rows[0].n).toBe(0);
  const list=(await http().get('/chat/conversations').set('Authorization',auth(reader)).expect(200)).body;
  expect(list.find((c:any)=>c.id===group)).toMatchObject({lastMessageIsVoice:true,lastMessage:{kind:'VOICE',isMine:false}});
  const audit=(await db.query("SELECT new_value FROM audit_outbox WHERE action='CHAT_MESSAGE_CREATED' AND entity_id=$1",[sent.id])).rows[0];
  expect(audit.new_value.voice).toBe(true);
  await http().post(`/chat/conversations/${group}/messages`).set('Authorization',auth(author)).send({content:'Fictional text',clientMessageId:randomUUID()}).expect(201);
  const after=(await http().get('/chat/conversations').set('Authorization',auth(reader)).expect(200)).body;
  expect(after.find((c:any)=>c.id===group)).toMatchObject({lastMessageIsVoice:false,lastMessage:{kind:'TEXT',text:'Fictional text',isMine:false}});
  const mine=(await http().get('/chat/conversations').set('Authorization',auth(author)).expect(200)).body;
  expect(mine.find((c:any)=>c.id===group).lastMessage.isMine).toBe(true);
  expect(mine.find((c:any)=>c.id===group)).not.toHaveProperty('_last');
 });
 it('treats a fresh upload of the same file as the same message when the reply was lost',async()=>{
  const client=randomUUID();
  const first=(await attach(author,group,await ready(author,group),client).expect(201)).body;
  const again=(await attach(author,group,await ready(author,group),client).expect(201)).body;
  expect(again.id).toBe(first.id);
 });
 it('refuses a wrong header, too large a file and a length out of range',async()=>{
  const made=(await intent(author,group).expect(201)).body;
  await put(author,made.upload.url,Buffer.concat([Buffer.from('%PDF-1.7'),Buffer.alloc(voice.length-8)])).expect(400);
  await attach(author,group,made.intentId).expect(409);
  await intent(author,group,{byteSize:2*1024*1024+1}).expect(400);
  await intent(author,group,{durationSeconds:301}).expect(400);
  await intent(author,group,{durationSeconds:0}).expect(400);
 });
 it('refuses a non-member and a blocked partner',async()=>{
  await intent(outsider,group).expect(404);
  const sent=(await attach(author,direct,await ready(author,direct)).expect(201)).body;
  await http().get(`/chat/conversations/${direct}/messages/${sent.id}/attachment`).set('Authorization',auth(outsider)).expect(404);
  await chat.block(direct,reader);
  await intent(author,direct).expect(403);
  await http().get(`/chat/conversations/${direct}/messages/${sent.id}/attachment`).set('Authorization',auth(reader)).expect(404);
 });
 it('can be rolled back without losing sent voice messages, and applied again',async()=>{
  const sql=(name:string)=>readFileSync(path.resolve(__dirname,'../../../database/migrations',name),'utf8');
  const count=async()=>(await db.query("SELECT count(*)::int AS n FROM chat_attachment_uploads WHERE mime_type='audio/mp4'")).rows[0].n;
  const before=await count();expect(before).toBeGreaterThan(0);
  await db.query(sql('115_chat_voice_messages.down.sql'));
  expect(await count()).toBe(before);
  await expect(db.query("INSERT INTO chat_attachment_uploads(conversation_id,user_id,mime_type,declared_byte_size,expires_at) VALUES($1,$2,'audio/mp4',10,now())",[group,author.id])).rejects.toThrow();
  await db.query(sql('115_chat_voice_messages.sql'));
  await intent(author,group).expect(201);
 });
});
