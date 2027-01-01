import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import * as request from 'supertest';
import { randomUUID } from 'crypto';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { UserRepository } from '../src/database/repositories/user.repository';
import { SessionRepository } from '../src/database/repositories/session.repository';
import { NotificationDispatcherService } from '../src/modules/notifications/notification-dispatcher.service';
import { NotificationInboxService } from '../src/modules/notifications/notification-inbox.service';
import { ChatService } from '../src/modules/chat/chat.service';
import { getJwtSecret, JWT_ALGORITHM, JWT_AUDIENCE, JWT_ISSUER } from '../src/modules/auth/auth.constants';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

describe('Private durable notification inbox (real PostgreSQL and HTTP)',()=>{
 let iso:DisposableDatabase,app:INestApplication,db:DatabaseService,dispatcher:NotificationDispatcherService,inbox:NotificationInboxService;
 let owner:{id:string;token:string;personId:string},other:{id:string;token:string;personId:string};
 const auth=(u:{token:string})=>`Bearer ${u.token}`;
 const event=async(action:string,recipient:string,entityType='PROFILE_CLAIM',entityId:string=randomUUID())=>{
  return (await db.query(`INSERT INTO audit_outbox(action,entity_type,entity_id,actor_id,status,notification_status)
    VALUES($1,$2,$3,$4,'PENDING','PENDING') RETURNING *`, [action,entityType,entityId,recipient])).rows[0];
 };
 beforeAll(async()=>{
  iso=await createDisposableDatabase('inbox');await assertDatabaseIsolation(iso.client,iso.dbName);
  const module=await Test.createTestingModule({imports:[AppModule]}).compile();
  app=module.createNestApplication();await app.init();
  db=module.get(DatabaseService);dispatcher=module.get(NotificationDispatcherService);
  inbox=module.get(NotificationInboxService);await assertDatabaseIsolation(db,iso.dbName);
  async function member(phone:string){
   const user=await module.get(UserRepository).findOrCreateByPhone(phone);
   const person=(await db.query("INSERT INTO persons(gender,living_status,generation,birth_year_bs,is_claimed,claimed_user_id) VALUES('MALE','LIVING',3,2040,TRUE,$1) RETURNING id",[user.id])).rows[0];
   await db.query('UPDATE user_accounts SET person_id=$2 WHERE id=$1',[user.id,person.id]);
   const session=await module.get(SessionRepository).createSession({userId:user.id,refreshTokenHash:randomUUID(),devicePlatform:'WEB',
     ipAddress:'127.0.0.1',userAgent:'inbox-fixture',expiresAt:new Date(Date.now()+3600000)});
   const token=module.get(JwtService).sign({sub:user.id,sid:session.id,phoneNumber:phone,tokenType:'access'},
     {secret:getJwtSecret(),issuer:JWT_ISSUER,audience:JWT_AUDIENCE,algorithm:JWT_ALGORITHM});
   return {id:user.id,token,personId:person.id};
  }
  owner=await member('+9779847391111');other=await member('+9779847391112');
  await db.query("INSERT INTO user_roles(user_id,role) VALUES($1,'VERIFIED_MEMBER'),($2,'VERIFIED_MEMBER')",[owner.id,other.id]);
  await db.query('INSERT INTO notification_preferences(user_id,push_enabled,sms_enabled,email_enabled) VALUES($1,false,false,false)',[owner.id]);
  await db.query('INSERT INTO notification_preferences(user_id,push_enabled,sms_enabled,email_enabled) VALUES($1,false,false,false)',[other.id]);
 },60000);
 afterAll(async()=>{if(app)await app.close();if(iso)await iso.drop();});

 it('requires a session, scopes entries to their owner and marks read durably across requests',async()=>{
  await request(app.getHttpServer()).get('/notifications').expect(401);
  const record=await event('CLAIM_SUBMIT',owner.id);
  expect(await dispatcher.processRecord(record)).toHaveLength(0); // external channels disabled
  await dispatcher.processRecord(record);
  const ownerPage=(await request(app.getHttpServer()).get('/notifications').set('Authorization',auth(owner)).expect(200)).body;
  expect(ownerPage.items).toHaveLength(1);expect(ownerPage.unreadCount).toBe(1);
  expect(ownerPage.items[0]).not.toHaveProperty('broadcastId');
  expect(JSON.stringify(ownerPage)).not.toContain(record.entity_id); // no private claim IDs or evidence
  const id=ownerPage.items[0].id;
  await request(app.getHttpServer()).post(`/notifications/${id}/read`).set('Authorization',auth(other)).expect(404);
  const read=(await request(app.getHttpServer()).post(`/notifications/${id}/read`).set('Authorization',auth(owner)).expect(201)).body;
  const again=(await request(app.getHttpServer()).post(`/notifications/${id}/read`).set('Authorization',auth(owner)).expect(201)).body;
  expect(again.readAt).toBe(read.readAt);
  expect((await request(app.getHttpServer()).get('/notifications').set('Authorization',auth(owner)).expect(200)).body.unreadCount).toBe(0);
  await request(app.getHttpServer()).post(`/notifications/${id}/unread`).set('Authorization',auth(other)).expect(404);
  await request(app.getHttpServer()).post(`/notifications/${id}/unread`).set('Authorization',auth(owner)).expect(201);
  expect((await request(app.getHttpServer()).get('/notifications').set('Authorization',auth(owner)).expect(200)).body.unreadCount).toBe(1);
  expect((await request(app.getHttpServer()).get('/notifications').set('Authorization',auth(other)).expect(200)).body.items).toHaveLength(0);
 });

 it('uses independent preferences, stable cursor pagination and read-all without clearing history',async()=>{
  await request(app.getHttpServer()).patch('/notifications/preferences').set('Authorization',auth(owner))
    .send({chatEnabled:false,workflowEnabled:false}).expect(200);
  await dispatcher.processRecord(await event('CLAIM_SUBMIT',owner.id));
  expect((await inbox.list(owner.id)).items).toHaveLength(1);
  await request(app.getHttpServer()).patch('/notifications/preferences').set('Authorization',auth(owner))
    .send({workflowEnabled:true}).expect(200);
  await request(app.getHttpServer()).patch('/notifications/preferences').set('Authorization',auth(owner))
    .send({workflowEnabled:'no'}).expect(400);
  for(let i=0;i<3;i++)await dispatcher.processRecord(await event('CHANGE_REQUEST_SUBMIT',owner.id,'GENEALOGY_CHANGE_REQUEST'));
  const page1=(await request(app.getHttpServer()).get('/notifications?limit=2').set('Authorization',auth(owner)).expect(200)).body;
  expect(page1.items).toHaveLength(2);expect(page1.nextCursor).toBeTruthy();
  const page2=(await request(app.getHttpServer()).get(`/notifications?limit=2&cursor=${encodeURIComponent(page1.nextCursor)}`)
    .set('Authorization',auth(owner)).expect(200)).body;
  expect(page2.items).toHaveLength(2);
  expect(new Set([...page1.items,...page2.items].map(n=>n.id)).size).toBe(4);
  await request(app.getHttpServer()).get('/notifications?limit=999').set('Authorization',auth(owner)).expect(400);
  await request(app.getHttpServer()).post('/notifications/read-all').set('Authorization',auth(owner)).expect(201);
  const rest=(await request(app.getHttpServer()).get('/notifications').set('Authorization',auth(owner)).expect(200)).body;
  expect(rest.items).toHaveLength(4);expect(rest.unreadCount).toBe(0);
 });

 it('rechecks chat membership and blocks before displaying an old private notification',async()=>{
  await inbox.updatePreferences(owner.id,{chatEnabled:true});
  const conversation=(await db.query(`INSERT INTO chat_conversations(conversation_type,is_group,created_by,title)
    VALUES('DIRECT',false,$1,'Fictional direct chat') RETURNING id`,[other.id])).rows[0].id;
  await db.query('INSERT INTO chat_participants(conversation_id,user_id) VALUES($1,$2),($1,$3)',[conversation,owner.id,other.id]);
  const message=(await db.query('INSERT INTO chat_messages(conversation_id,sender_id,message_text) VALUES($1,$2,$3) RETURNING id',
    [conversation,other.id,'PRIVATE EVIDENCE MUST NOT APPEAR IN INBOX'])).rows[0].id;
  await dispatcher.processRecord(await event('CHAT_MESSAGE_CREATED',other.id,'chat_message',message));
  const page=(await inbox.list(owner.id)).items;
  const notice=page.find(n=>n.category==='CHAT');expect(notice).toBeDefined();
  expect(notice).not.toHaveProperty('broadcastId');
  expect(JSON.stringify(page)).not.toContain('PRIVATE EVIDENCE');
  expect(JSON.stringify(page)).not.toContain(message);
  await db.query('INSERT INTO chat_blocks(blocker_id,blocked_id) VALUES($1,$2)',[owner.id,other.id]);
  expect((await inbox.list(owner.id)).items.some(n=>n.id===notice!.id)).toBe(false);
  await request(app.getHttpServer()).post(`/notifications/${notice!.id}/read`).set('Authorization',auth(owner)).expect(404);
  await db.query('DELETE FROM chat_blocks WHERE blocker_id=$1 AND blocked_id=$2',[owner.id,other.id]);
  await db.query('UPDATE chat_participants SET left_at=NOW() WHERE conversation_id=$1 AND user_id=$2',[conversation,owner.id]);
  expect((await inbox.list(owner.id)).items.some(n=>n.id===notice!.id)).toBe(false);
 });
 it('hides queued direct notices and unread counts when either current profile becomes protected or unlinked',async()=>{
  const conversation=(await db.query("INSERT INTO chat_conversations(conversation_type,is_group,created_by,title) VALUES('DIRECT',false,$1,'Fictional protected notice') RETURNING id",[other.id])).rows[0].id;
  await db.query('INSERT INTO chat_participants(conversation_id,user_id) VALUES($1,$2),($1,$3)',[conversation,owner.id,other.id]);
  const message=(await db.query("INSERT INTO chat_messages(conversation_id,sender_id,message_text) VALUES($1,$2,'Fictional message') RETURNING id",[conversation,other.id])).rows[0].id;
  await dispatcher.processRecord(await event('CHAT_MESSAGE_CREATED',other.id,'chat_message',message));
  const visible=await inbox.list(owner.id);const notice=visible.items.find(n=>n.category==='CHAT');expect(notice).toBeDefined();
  for(const participant of [owner,other]){
   await db.query('UPDATE persons SET is_minor_protected=TRUE WHERE id=$1',[participant.personId]);
   try{
    const hidden=(await request(app.getHttpServer()).get('/notifications').set('Authorization',auth(owner)).expect(200)).body;
    expect(hidden.items.some((n:any)=>n.id===notice!.id)).toBe(false);expect(hidden.unreadCount).toBe(visible.unreadCount-1);
    await request(app.getHttpServer()).post(`/notifications/${notice!.id}/read`).set('Authorization',auth(owner)).expect(404);
    await request(app.getHttpServer()).post(`/notifications/${notice!.id}/unread`).set('Authorization',auth(owner)).expect(404);
    await inbox.markAllRead(owner.id);
    expect((await db.query('SELECT read_at FROM notification_inbox WHERE id=$1',[notice!.id])).rows[0].read_at).toBeNull();
   }finally{await db.query('UPDATE persons SET is_minor_protected=FALSE WHERE id=$1',[participant.personId]);}
  }
  await db.query('UPDATE user_accounts SET person_id=NULL WHERE id=$1',[other.id]);
  try{expect((await inbox.list(owner.id)).items.some(n=>n.id===notice!.id)).toBe(false);}
  finally{await db.query('UPDATE user_accounts SET person_id=$2 WHERE id=$1',[other.id,other.personId]);}
  expect((await inbox.list(owner.id)).items.some(n=>n.id===notice!.id)).toBe(true);
 });

 it('limits follows to authorized targets, deduplicates overlapping scopes and stops future fanout after unfollow',async()=>{
  const branch=(await db.query("INSERT INTO branches(code,name_nepali,name_english) VALUES('NOTIF_A','काल्पनिक क','Fictional A') RETURNING id")).rows[0].id;
  const outside=(await db.query("INSERT INTO branches(code,name_nepali,name_english) VALUES('NOTIF_B','काल्पनिक ख','Fictional B') RETURNING id")).rows[0].id;
  async function person(userId:string,firstName:string){
    const id=(await db.query('UPDATE persons SET branch_id=$1 WHERE claimed_user_id=$2 RETURNING id',[branch,userId])).rows[0].id;
    await db.query(`INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary)
      VALUES($1,'en',$2,'Adhikari',$3,true)`,[id,firstName,`${firstName} Adhikari`]);
    await db.query('UPDATE user_accounts SET person_id=$2 WHERE id=$1',[userId,id]);return id;
  }
  const target=await person(owner.id,'Fictional target'),parent=await person(other.id,'Fictional parent');
  await db.query("INSERT INTO parent_links(parent_id,child_id,confidence) VALUES($1,$2,'VERIFIED')",[parent,target]);
  await request(app.getHttpServer()).post('/notifications/follows').set('Authorization',auth(other))
    .send({targetType:'BRANCH',branchId:outside}).expect(403);
  await request(app.getHttpServer()).post('/notifications/follows').set('Authorization',auth(other))
    .send({targetType:'IMMEDIATE_FAMILY',personId:target}).expect(400);
  const follow=(await request(app.getHttpServer()).post('/notifications/follows').set('Authorization',auth(other))
    .send({targetType:'PERSON',personId:target}).expect(201)).body;
  const replay=(await request(app.getHttpServer()).post('/notifications/follows').set('Authorization',auth(other))
    .send({targetType:'PERSON',personId:target}).expect(201)).body;
  expect(replay.id).toBe(follow.id);
  const family=(await request(app.getHttpServer()).post('/notifications/follows').set('Authorization',auth(other))
    .send({targetType:'IMMEDIATE_FAMILY'}).expect(201)).body;
  const group=(await request(app.getHttpServer()).post('/notifications/follows').set('Authorization',auth(other))
    .send({targetType:'RELATIONSHIP_GROUP',relationshipGroup:'CHILDREN'}).expect(201)).body;
  const change=(await db.query(`INSERT INTO genealogy_change_requests(target_person_id,requester_user_id,request_type,status,proposed_changes,reason)
    VALUES($1,$2,'EDIT_PERSON','APPROVED','{}','Fictional approved test correction') RETURNING id`,[target,owner.id])).rows[0].id;
  const entry=await event('CHANGE_REQUEST_APPROVED_AND_MERGED',owner.id,'CHANGE_REQUEST',change);
  await dispatcher.processRecord(entry);
  const fetched=(await request(app.getHttpServer()).get('/notifications').set('Authorization',auth(other)).expect(200)).body;
  expect(fetched.items.filter(n=>n.action==='CHANGE_REQUEST_APPROVED_AND_MERGED')).toHaveLength(1);
  // The follower learns that the record changed; the one who asked learns what became of the request.
  expect(fetched.items.find(n=>n.action==='CHANGE_REQUEST_APPROVED_AND_MERGED').messageEn).toBe('The details in the family tree were changed.');
  const mine=(await inbox.list(owner.id)).items.find((n:any)=>n.action==='CHANGE_REQUEST_APPROVED_AND_MERGED') as any;
  expect(mine).toMatchObject({messageEn:'Your request to correct your details was accepted.',messageNe:'आफ्नो विवरण सच्याउने तपाईंको अनुरोध स्वीकार भयो।'});
  // Whom the reader may see is a chain of questions to a far database: once for the whole page (DEPTH-62).
  const circles=(inbox as unknown as {circles:{forPerson:(...args:unknown[])=>unknown}}).circles;
  for(const reader of [owner.id,other.id]){
   const looked=jest.spyOn(circles,'forPerson');
   await inbox.list(reader);
   expect(looked.mock.calls.filter(call=>call[1]===true).length).toBe(1);
   looked.mockRestore();
  }
  await request(app.getHttpServer()).delete(`/notifications/follows/${follow.id}`).set('Authorization',auth(owner)).expect(404);
  for(const item of [follow,family,group])await request(app.getHttpServer()).delete(`/notifications/follows/${item.id}`).set('Authorization',auth(other)).expect(200);
  await dispatcher.processRecord(await event('CHANGE_REQUEST_APPROVED_AND_MERGED',owner.id,'CHANGE_REQUEST',change));
  expect((await inbox.list(other.id)).items.filter(n=>n.action==='CHANGE_REQUEST_APPROVED_AND_MERGED')).toHaveLength(1);
  await db.query("UPDATE persons SET profile_visibility='PRIVATE' WHERE id=$1",[target]);
  await request(app.getHttpServer()).post('/notifications/follows').set('Authorization',auth(other))
    .send({targetType:'PERSON',personId:target}).expect(404);
 });

 it('keeps inbox history when an external gateway fails and revokes access with the account session',async()=>{
  await db.query('UPDATE notification_preferences SET push_enabled=true WHERE user_id=$1',[other.id]);
  const previous=process.env.ALLOW_SIMULATED_NOTIFICATIONS;delete process.env.ALLOW_SIMULATED_NOTIFICATIONS;
  try{
   const record=await event('CLAIM_APPROVED_AND_LINKED',other.id);
   const results=await dispatcher.processRecord(record);
   expect(results).toMatchObject([{channel:'PUSH',status:'FAILED'}]);
   const page=(await request(app.getHttpServer()).get('/notifications').set('Authorization',auth(other)).expect(200)).body;
   expect(page.items.filter((item:any)=>item.action==='CLAIM_APPROVED_AND_LINKED')).toHaveLength(1);
   expect(page.items.some((item:any)=>item.action==='CHANGE_REQUEST_APPROVED_AND_MERGED')).toBe(true);
   expect(page.unreadCount).toBeGreaterThanOrEqual(1);
   expect((await db.query('SELECT delivery_status FROM notification_dispatches WHERE outbox_id=$1',[record.id])).rows[0].delivery_status).toBe('FAILED');
   await db.query('UPDATE user_sessions SET revoked_at=NOW() WHERE user_id=$1',[other.id]);
   await request(app.getHttpServer()).get('/notifications').set('Authorization',auth(other)).expect(401);
  }finally{if(previous===undefined)delete process.env.ALLOW_SIMULATED_NOTIFICATIONS;else process.env.ALLOW_SIMULATED_NOTIFICATIONS=previous;}
 });

 it('keeps one line per chat with the name and count, and reads it with the chat',async()=>{
  const chat=app.get(ChatService);
  const reader={id:owner.id,roles:['VERIFIED_MEMBER'],branchIds:[]} as never;
  const say=async(conversation:string,count:number)=>{
   const ids:{id:string;sequence:number}[]=[];
   for(let i=0;i<count;i++){
    const row=(await db.query("INSERT INTO chat_messages(conversation_id,sender_id,message_text) VALUES($1,$2,'PRIVATE WORDS') RETURNING id,sequence::int AS sequence",[conversation,other.id])).rows[0];
    ids.push(row);
    await dispatcher.processRecord(await event('CHAT_MESSAGE_CREATED',other.id,'chat_message',row.id));
   }
   return ids;
  };
  const make=async(type:string,title:string)=>{
   const id=(await db.query('INSERT INTO chat_conversations(conversation_type,is_group,created_by,title) VALUES($1,$2,$3,$4) RETURNING id',[type,type!=='DIRECT',other.id,title])).rows[0].id;
   await db.query('INSERT INTO chat_participants(conversation_id,user_id) VALUES($1,$2),($1,$3)',[id,owner.id,other.id]);
   return id as string;
  };
  await db.query(`INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary)
    VALUES($1,'en','Sender','Test','Sender Test',true) ON CONFLICT DO NOTHING`,[other.personId]);
  await db.query("UPDATE person_names SET full_name='Sender Test' WHERE person_id=$1 AND language='en'",[other.personId]);
  await db.query("UPDATE persons SET profile_visibility='VERIFIED_COMMUNITY' WHERE id=$1",[other.personId]);
  await inbox.markAllRead(owner.id);
  const direct=await make('DIRECT','Fictional lines'),group=await make('GROUP','Picnic plans');
  const sent=await say(direct,3);await say(group,2);
  const lines=async()=>{
   const page=await inbox.list(owner.id);
   return {unread:page.unreadCount,items:page.items.filter((n:any)=>[direct,group].includes(n.conversationId))};
  };
  let now=await lines();
  expect(now.items.map((n:any)=>[n.subjectEn,n.messageEn,n.readAt===null])).toEqual([
    ['Picnic plans','2 new messages',true],['Sender Test','3 new messages',true]]);
  expect(now.unread).toBe(2);
  expect(JSON.stringify(now)).not.toContain('PRIVATE WORDS');
  // Reading the chat reads its line, and a late notice for a read message stays read.
  await chat.read(direct,reader,sent[2].sequence);
  await inbox.record(await event('CHAT_MESSAGE_CREATED',other.id,'chat_message',sent[1].id),owner.id,{chat_enabled:true,in_app_enabled:true});
  now=await lines();
  expect(now.items.find((n:any)=>n.conversationId===direct)).toMatchObject({messageEn:'No new messages',messageCount:0});
  expect(now.items.find((n:any)=>n.conversationId===direct)!.readAt).not.toBeNull();
  expect(now.unread).toBe(1);
  // Opening the group's line reads all of its notices.
  await inbox.markRead(owner.id,now.items.find((n:any)=>n.conversationId===group)!.id);
  expect((await lines()).unread).toBe(0);
  // A name the reader may not see is left out rather than shown.
  await db.query("UPDATE persons SET profile_visibility='PRIVATE' WHERE id=$1",[other.personId]);
  expect((await lines()).items.find((n:any)=>n.conversationId===direct)).not.toHaveProperty('subject');
 });
});
