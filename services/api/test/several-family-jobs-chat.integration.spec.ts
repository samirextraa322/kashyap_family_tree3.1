import { expectCalendarListParity } from './helpers/calendar-list-parity';
import { CalendarRecurrenceService } from '../src/modules/calendar/calendar-recurrence.service';
import { MediaStorageService } from '../src/media/media-storage.service';
import { ChatAttachmentsService } from '../src/modules/chat/chat-attachments.service';
import { ChatCallsService } from '../src/modules/chat/chat-calls.service';
import { runFamilyJob } from '../src/common/family/family-job';
import { CalendarDeliveryService } from '../src/modules/calendar/calendar-delivery.service';
import { adToBs } from '@kashyap/localization';
import { ShraddhaService } from '../src/modules/calendar/shraddha.service';
import { WebSocket } from 'ws';
import * as request from 'supertest';
import { randomUUID, createHash } from 'crypto';
import { AppConfig, APP_CONFIG } from '../src/platform/config/app-config';
import { startedFamilies, StartedFamilies } from './helpers/started-families';
import { readFamilyContext } from '../src/modules/auth/family-context';
import { runFamilyRequest, setRequestPlace } from '../src/common/family/request-place';
import type { AuthenticatedUser } from '../src/modules/auth';
import { ChatService } from '../src/modules/chat';
import { BirthdayService } from '../src/modules/calendar/birthday.service';
import { birthdayNoticeStillValid } from '../src/modules/calendar/birthday-eligibility';
import { NotificationDispatcherService } from '../src/modules/notifications/notification-dispatcher.service';
import { connectedPeople } from '../src/database/repositories/family-door';
import { CalendarService } from '../src/modules/calendar/calendar.service';
import { CommunityService } from '../src/modules/community/community.service';

describe('T07-T09 family jobs and personal pair chats',()=>{
 let t:StartedFamilies,config:AppConfig;
 type Family=Awaited<ReturnType<StartedFamilies['start']>>;
 let personalChat:string;
 const assets:Array<{bucket:string;file_name:string;storage_key:string;storage_path:string}>=[];
 const groups:string[]=[];
 let guestA:Awaited<ReturnType<StartedFamilies['member']>>;
 let a:Family,b:Family,y:Awaited<ReturnType<StartedFamilies['member']>>,xb:string,yb:string,copy:string;
 const oldConnect=process.env.FAMILIES_CONNECT_ENABLED,oldShraddha=process.env.SHRADDHA_REMINDERS_ENABLED;
 const scoped=<T>(family:string,work:(actor:AuthenticatedUser)=>Promise<T>,id?:string)=>runFamilyRequest(async()=>{
   const place=await readFamilyContext(t.db,id??a.who.userId,{headers:{'x-family-id':family}});
   if(!place)throw new Error('Missing fictional place');setRequestPlace(place);
   return work({id:place.accountId,sessionId:'fictional',phoneNumber:'',personId:place.personId??undefined,roles:place.roles,branchIds:place.branchIds,roleAssignments:place.roleAssignments,familyContext:place});
 });
 const get=(family:string,url:string)=>request(t.f.app.getHttpServer()).get(url).set('Authorization',`Bearer ${a.who.token}`).set('x-family-id',family);
 beforeAll(async()=>{
   process.env.FAMILIES_CONNECT_ENABLED='true';process.env.SHRADDHA_REMINDERS_ENABLED='true';t=await startedFamilies('several_jobs_chat');
   a=await t.start('Fictional Alder','Fictional Alder Family');b=await t.start('Fictional Birch','Fictional Birch Family');
   y=await t.member(a.branch,'Fictional Cedar');guestA=await t.member(a.branch,'Fictional Elm');await t.parent(guestA.personId,a.who.personId);
   xb=await t.person(b.branch,'Fictional Alder B');yb=await t.person(b.branch,'Fictional Cedar B');
   await t.db.transaction(async tx=>{
     await tx.query("SET LOCAL kft.several_family_fixture='on'");
     for(const [account,person] of [[a.who.userId,xb],[y.userId,yb]]){
       await tx.query('UPDATE persons SET claimed_user_id=$1,is_claimed=true WHERE id=$2',[account,person]);
       await tx.query('INSERT INTO family_memberships(account_id,family_id,person_id) VALUES($1,$2,$3)',[account,b.family,person]);
     }
   });
   await t.parent(a.who.personId,y.personId);await t.parent(xb,yb);
   copy=await t.person(a.branch,'Fictional Birch copy');
   for(const [p,q,family] of [[a.who.personId,copy,a.family],[b.who.personId,xb,b.family]])await t.db.query("INSERT INTO spouse_links(person_id,spouse_id,status,confidence,family_id) VALUES($1,$2,'CURRENT','VERIFIED',$3)",[p,q,family]);
   await t.db.query(`INSERT INTO family_connections(family_a,a_person_id,a_spouse_id,family_b,b_person_id,b_spouse_id,status,token_hash,expires_at,confirmed_at,opens_at)
     VALUES($1,$2,$3,$4,$5,$6,'ANSWERED',$7,NOW()+INTERVAL '1 day',NOW(),NOW()-INTERVAL '1 second')`,[a.family,a.who.personId,copy,b.family,b.who.personId,xb,'f'.repeat(64)]);
   config=t.f.app.get<AppConfig>(APP_CONFIG);config.severalFamilies.enabled=true;config.birthdays.enabled=true;
   await t.f.app.listen(0,'127.0.0.1');
 },180000);
 afterAll(async()=>{if(config){config.severalFamilies.enabled=false;config.birthdays.enabled=false;}if(t)for(const asset of assets)await t.f.app.get(MediaStorageService).remove(asset);await t?.close();if(oldConnect===undefined)delete process.env.FAMILIES_CONNECT_ENABLED;else process.env.FAMILIES_CONNECT_ENABLED=oldConnect;if(oldShraddha===undefined)delete process.env.SHRADDHA_REMINDERS_ENABLED;else process.env.SHRADDHA_REMINDERS_ENABLED=oldShraddha;});
 it('T08 same pair opens once in either family; local groups reject guessed IDs in both directions',async()=>{
   const chat=t.f.app.get(ChatService);
   const directA=await scoped(a.family,actor=>chat.create(actor,{type:'DIRECT',personId:y.personId}));
   const directB=await scoped(b.family,actor=>chat.create(actor,{type:'DIRECT',personId:yb}));
   expect(directA.id).toBe(directB.id);personalChat=directA.id;
   await t.db.query("UPDATE persons SET birth_date_ad='2020-01-01' WHERE id=$1",[yb]);
   await scoped(b.family,actor=>expect(chat.access(personalChat,actor)).rejects.toThrow('Direct conversation is unavailable'));
   await t.db.query("UPDATE persons SET birth_date_ad='1980-01-01' WHERE id=$1",[yb]);
   await scoped(a.family,actor=>chat.send(personalChat,actor,{content:'Fictional personal message',clientMessageId:randomUUID()}));
   await chat.applyBlock(a.who.userId,y.userId);
   await scoped(b.family,async actor=>expect(await chat.mayShowTyping(personalChat,actor)).toBe(false));
   await chat.removeBlock(a.who.userId,y.userId);
   for(const [family,other,person] of [[a.family,b.family,y.personId],[b.family,a.family,yb]]){
     const group=await scoped(family,actor=>chat.createGroup(actor,{title:'Fictional group',memberPersonIds:[person]}));
     groups.push(group.id);
     expect((await t.db.query('SELECT family_id FROM chat_conversations WHERE id=$1',[group.id])).rows[0].family_id).toBe(family);
     const message=await scoped(family,actor=>chat.send(group.id,actor,{content:'Fictional local message',clientMessageId:randomUUID()}));
     const buffer=Buffer.from('Fictional attachment'),file='attachment_'+randomUUID()+'.pdf',bucket='private-chat';
     const path=await t.f.app.get(MediaStorageService).put(bucket,file,buffer,'application/pdf',a.who.userId);
     assets.push({bucket,file_name:file,storage_key:file,storage_path:path});
     const asset=(await t.db.query(`INSERT INTO media_assets(uploader_user_id,storage_key,bucket,file_name,mime_type,byte_size,storage_path,sha256_checksum,quarantine_status,retention_status)
       VALUES($1,$2,$3,$2,'application/pdf',$4,$5,$6,'CLEAN','ACTIVE') RETURNING id`,[a.who.userId,file,bucket,buffer.length,path,createHash('sha256').update(buffer).digest('hex')])).rows[0].id as string;
     await t.db.query('INSERT INTO chat_message_attachments(message_id,asset_id) VALUES($1,$2)',[message.id,asset]);
     await scoped(family,async actor=>expect((await t.f.app.get(ChatAttachmentsService).download(group.id,message.id,actor)).buffer).toEqual(buffer));
     await scoped(other,actor=>expect(t.f.app.get(ChatAttachmentsService).download(group.id,message.id,actor)).rejects.toThrow('Conversation not found'));
     const oldCalls=process.env.CHAT_CALLS_ENABLED;process.env.CHAT_CALLS_ENABLED='true';
     try{
       await scoped(family,actor=>t.f.app.get(ChatCallsService).manage(group.id,actor));
       await scoped(other,actor=>expect(t.f.app.get(ChatCallsService).manage(group.id,actor)).rejects.toThrow('Conversation not found'));
     }finally{if(oldCalls===undefined)delete process.env.CHAT_CALLS_ENABLED;else process.env.CHAT_CALLS_ENABLED=oldCalls;}

     await scoped(other,actor=>expect(chat.messages(group.id,actor)).rejects.toThrow('Conversation not found'));
     await scoped(other,actor=>expect(chat.searchMessages(group.id,actor,'Fictional',undefined)).rejects.toThrow('Conversation not found'));
     await get(other,`/chat/conversations/${group.id}/messages`).expect(404);
   }
 });
 it.each([0,1])('T03/T07 connected direction %i reads relatives posts and invited events while its own family is open; never writes',async side=>{
   const home=side?b:a,remote=side?a:b;
   const user=home.who.userId;
   await scoped(home.family,async actor=>{
     expect((await connectedPeople(t.db,user)).has(remote.who.personId)).toBe(true);
     const post=(await t.db.query("INSERT INTO community_posts(author_user_id,family_id,title,content,category,status,audience) VALUES($1,$2,'Fictional connected','Fictional words','DISCUSSION','PUBLISHED','RELATIVES') RETURNING id",[remote.who.userId,remote.family])).rows[0].id as string;
     const event=(await t.db.query("INSERT INTO calendar_events(host_user_id,family_id,title,event_type,audience_scope,starts_at) VALUES($1,$2,'Fictional connected event','GENERAL_EVENT','INVITED_ONLY',NOW()+INTERVAL '2 days') RETURNING id",[remote.who.userId,remote.family])).rows[0].id as string;
     await t.db.query('INSERT INTO event_invitations(event_id,invited_user_id) VALUES($1,$2)',[event,user]);
     expect((await t.f.app.get(CommunityService).visiblePost(post,actor)).id).toBe(post);
     expect((await t.f.app.get(CalendarService).getEvent(event,actor)).id).toBe(event);
     expect((await expectCalendarListParity(t.f.app.get(CalendarService),actor)).map(e=>e.id)).toContain(event);
     const http=(url:string)=>request(t.f.app.getHttpServer()).get(url).set('Authorization',`Bearer ${home.who.token}`).set('x-family-id',home.family);
     await http(`/community/posts/${post}`).expect(200);await http(`/calendar/events/${event}`).expect(200);
     expect(JSON.stringify(await t.f.app.get(CommunityService).feedPosts(actor,{q:'Fictional connected'}))).toContain(post);
     const branch=(await t.db.query("INSERT INTO family_branches(family_id,name_english,is_private,created_by) VALUES($1,'Fictional private branch',true,$2) RETURNING id",[remote.family,remote.who.userId])).rows[0].id as string;
     await t.db.query('INSERT INTO family_branch_roots(person_id,branch_id,family_id,is_first) VALUES($1,$2,$3,true)',[remote.who.personId,branch,remote.family]);
     try{await http(`/community/posts/${post}`).expect(200);await http(`/calendar/events/${event}`).expect(200);}
     finally{await t.db.query('DELETE FROM family_branches WHERE id=$1',[branch]);}

     await expect(t.db.transaction(tx=>t.f.app.get(CommunityService).visiblePost(post,actor,tx))).rejects.toThrow('Post not found');
     await expect(t.f.app.get(CalendarService).rsvpEvent(event,user,{response:'GOING'})).rejects.toThrow('Event not found');
     const source=(await t.db.query('SELECT * FROM calendar_events WHERE id=$1',[event])).rows[0];
     const guest=side?home.who:guestA;
     await t.db.query('INSERT INTO event_invitations(event_id,invited_user_id) VALUES($1,$2) ON CONFLICT DO NOTHING',[event,guest.userId]);
     await scoped(home.family,async guestActor=>expect((await expectCalendarListParity(t.f.app.get(CalendarService),guestActor)).map(e=>e.id)).toContain(event),guest.userId);
     const outbox=await runFamilyJob(remote.family,()=>t.db.transaction(tx=>t.f.app.get(CalendarDeliveryService).recordNotice(source,'CALENDAR_EVENT_REMINDER_DUE',remote.who.userId,tx,guest.userId)));
     expect((await t.db.query('SELECT user_id FROM calendar_notification_recipients WHERE outbox_id=$1',[outbox])).rows.map(r=>r.user_id)).toEqual([guest.userId]);
     await t.db.query("UPDATE family_connections SET status='UNDONE' WHERE family_a=$1 AND family_b=$2",[a.family,b.family]);
     try{
       const record=(await t.db.query('SELECT * FROM audit_outbox WHERE id=$1',[outbox])).rows[0];
       expect(await t.f.app.get(NotificationDispatcherService).processRecord(record)).toEqual([]);
       expect((await t.db.query('SELECT 1 FROM notification_dispatches WHERE outbox_id=$1 AND recipient_user_id=$2',[outbox,guest.userId])).rows).toHaveLength(0);
     }finally{await t.db.query("UPDATE family_connections SET status='ANSWERED' WHERE family_a=$1 AND family_b=$2",[a.family,b.family]);}

   },user);
 });

 it.each([0,1])('T08 sockets direction %i close on a guessed other-family group',async side=>{
   const address=t.f.app.getHttpServer().address() as {port:number};
   const code=await new Promise<number>((resolve,reject)=>{
     const ws=new WebSocket(`ws://127.0.0.1:${address.port}/chat/socket`);
     const timer=setTimeout(()=>{ws.terminate();reject(new Error('Socket deadline'));},10000);
     ws.on('open',()=>ws.send(JSON.stringify({type:'auth',token:a.who.token,familyId:[a.family,b.family][side]})));
     ws.on('message',data=>{const frame=JSON.parse(data.toString()) as {type:string};if(frame.type==='authenticated')ws.send(JSON.stringify({type:'subscribe',conversationId:groups[1-side]}));});
     ws.on('close',value=>{clearTimeout(timer);resolve(value);});ws.on('error',error=>{clearTimeout(timer);ws.terminate();reject(error);});
   });
   expect(code).toBe(4403);
 });


 it.each([0,1])('T08 sockets direction %i deliver only the selected group snapshot',async side=>{
   const address=t.f.app.getHttpServer().address() as {port:number};
   const snapshot=await new Promise<string>((resolve,reject)=>{
     const ws=new WebSocket(`ws://127.0.0.1:${address.port}/chat/socket`);
     const timer=setTimeout(()=>{ws.terminate();reject(new Error('Socket deadline'));},10000);
     ws.on('open',()=>ws.send(JSON.stringify({type:'auth',token:a.who.token,familyId:[a.family,b.family][side]})));
     ws.on('message',data=>{const frame=JSON.parse(data.toString()) as {type:string};
       if(frame.type==='authenticated')ws.send(JSON.stringify({type:'subscribe',conversationId:groups[side]}));
       if(frame.type==='snapshot'){clearTimeout(timer);resolve(data.toString());ws.close();}
     });
     ws.on('close',code=>{clearTimeout(timer);if(code!==1005&&code!==1000)reject(new Error(`Unexpected socket close ${code}`));});
     ws.on('error',error=>{clearTimeout(timer);ws.terminate();reject(error);});
   });
   expect(snapshot).toContain(groups[side]);expect(snapshot).not.toContain(groups[1-side]);
   expect(snapshot).not.toContain(side?'Fictional Alder Family':'Fictional Birch Family');
 });
 it('T02/T07 role removal after authentication cannot authorize content moderation',async()=>{
   await t.db.query("INSERT INTO user_roles(user_id,role,branch_id) VALUES($1,'COMMUNITY_MODERATOR',$2)",[a.who.userId,b.branch]);
   const post=(await t.db.query("INSERT INTO community_posts(author_user_id,family_id,title,content,category,status) VALUES($1,$2,'Fictional role check','Fictional words','DISCUSSION','PUBLISHED') RETURNING id",[y.userId,b.family])).rows[0].id as string;
   await scoped(b.family,async actor=>{
     await t.db.query("DELETE FROM user_roles WHERE user_id=$1 AND role='COMMUNITY_MODERATOR' AND branch_id=$2",[a.who.userId,b.branch]);
     await expect(t.db.transaction(tx=>t.f.app.get(CommunityService).visiblePost(post,actor,tx))).rejects.toThrow('Content unavailable');
   });
 });

 it('T07 annual reminders use independent local approval and one source family per occurrence',async()=>{
   const reviewer=await t.member(a.branch,'Fictional independent reviewer');
   const reviewerB=await t.person(b.branch,'Fictional local reviewer B');
   await t.db.transaction(async tx=>{
     await tx.query("SET LOCAL kft.several_family_fixture='on'");
     await tx.query('UPDATE persons SET is_claimed=true,claimed_user_id=$1 WHERE id=$2',[reviewer.userId,reviewerB]);
     await tx.query("INSERT INTO family_memberships(account_id,family_id,person_id,role) VALUES($1,$2,$3,'ADMIN')",[reviewer.userId,b.family,reviewerB]);
     await tx.query("UPDATE family_memberships SET role='ADMIN' WHERE account_id=$1 AND family_id=$2",[reviewer.userId,a.family]);
   });
   const service=t.f.app.get(CalendarRecurrenceService),rules:string[]=[];
   for(const family of [a.family,b.family]){
     const source=(await t.db.query(`INSERT INTO calendar_events(host_user_id,family_id,title,event_type,audience_scope,starts_at,provenance)
       VALUES($1,$2,'Fictional annual source','GENERAL_EVENT','PRIVATE','2020-01-01T03:15:00Z','{"source":"ORGANIZER_SUPPLIED_AD"}') RETURNING id,version`,[a.who.userId,family])).rows[0] as {id:string;version:number};
     const rule=await scoped(family,actor=>service.propose(actor.id,{sourceEventId:source.id,sourceVersion:source.version,localTime:'09:00',leapDayPolicy:'FEBRUARY_28',sourceRef:'Fictional date evidence verified independently',consent:true}));rules.push(rule.id);
     await scoped(family,actor=>service.decide(actor.id,rule.id,{version:rule.version,decision:'APPROVED',reason:'Fictional independent approval'}),reviewer.userId);
   }
   expect(await service.materializeDue()).toBeGreaterThanOrEqual(2);expect(await service.materializeDue()).toBe(0);
   const events=(await t.db.query<{family_id:string}>("SELECT family_id FROM calendar_events WHERE recurrence_rule_id=ANY($1::uuid[]) AND starts_at>NOW()",[rules])).rows;
   expect(new Set(events.map(e=>e.family_id))).toEqual(new Set([a.family,b.family]));
   for(const family of [a.family,b.family])await scoped(family,actor=>expectCalendarListParity(t.f.app.get(CalendarService),actor));
 });
 it('T07/T09 shraddha jobs resolve each local place without copying dates or text',async()=>{
   const at=new Date('2027-01-01T03:00:00Z'),day='2027-01-02',bsYear=adToBs(new Date(`${day}T06:15:00Z`))?.year;
   if(bsYear===undefined)throw new Error('Fixture date unavailable');
   const subjects:string[]=[];
   for(const [branch,parent,actor] of [[a.branch,a.who.personId,a.who.userId],[b.branch,xb,b.who.userId]]){
     const person=await t.person(branch,'Fictional remembered relative');subjects.push(person);
     await t.db.query("UPDATE persons SET living_status='DECEASED' WHERE id=$1",[person]);
     await t.parent(person,parent);
     await t.db.query('INSERT INTO shraddha_people(person_id,remember,updated_by) VALUES($1,true,$2)',[person,actor]);
     await t.db.query("INSERT INTO shraddha_days(person_id,year_bs,calendar,date_ad,entered_by) VALUES($1,$2,'AD',$3,$4)",[person,bsYear,day,actor]);
   }
   const service=t.f.app.get(ShraddhaService);await service.sendReminders(at);await service.sendReminders(at);
   const notices=(await t.db.query<{family_id:string}>(`SELECT o.family_id FROM audit_outbox o JOIN shraddha_notice_recipients r ON r.outbox_id=o.id
     WHERE r.user_id=$1 AND r.person_id=ANY($2::uuid[])`,[a.who.userId,subjects])).rows;
   expect(notices.map(r=>r.family_id).sort()).toEqual([a.family,b.family].sort());
 });
 it('T07/T09 no-request birthday job uses both local places once, with source labels; leaving one revokes only that roster',async()=>{
   const birthdays=t.f.app.get(BirthdayService),at=new Date('2027-01-01T03:00:00Z');
   await birthdays.materializeToday(at);await birthdays.emitDue(at);await birthdays.emitDue(at);
   expect((await t.db.query('SELECT status,skip_reason FROM birthday_occurrences')).rows).toEqual(expect.arrayContaining([expect.objectContaining({status:'EMITTED'})]));
   const notices=(await t.db.query<{id:string;family_id:string}>(`SELECT o.id,o.family_id FROM audit_outbox o JOIN birthday_notification_recipients r ON r.outbox_id=o.id JOIN birthday_occurrences bo ON bo.id=r.occurrence_id
     WHERE bo.person_id=ANY($2::uuid[]) AND r.user_id=$1 AND o.action='BIRTHDAY_TODAY' ORDER BY o.family_id`,[a.who.userId,[y.personId,yb]])).rows;
   // A block belongs to the two accounts: it stops the notice of every family, not only of the first one.
   for(const [blocker,blocked] of [[a.who.userId,y.userId],[y.userId,a.who.userId]]){
     await t.db.query('INSERT INTO chat_blocks(blocker_id,blocked_id) VALUES($1,$2)',[blocker,blocked]);
     for(const n of notices)expect((await t.db.query(`SELECT 1 WHERE ${birthdayNoticeStillValid('$1','$2')}`,[n.id,a.who.userId])).rows).toHaveLength(0);
     await t.db.query('DELETE FROM chat_blocks WHERE blocker_id=$1 AND blocked_id=$2',[blocker,blocked]);
   }
   expect(notices.map(n=>n.family_id).sort()).toEqual([a.family,b.family].sort());
   for(const notice of notices){
     const record=(await t.db.query('SELECT * FROM audit_outbox WHERE id=$1',[notice.id])).rows[0];
     await t.f.app.get(NotificationDispatcherService).processRecord(record);
     const payloads=(await t.db.query<{payload:{familyId:string;message:string}}>('SELECT payload FROM notification_dispatches WHERE outbox_id=$1 AND recipient_user_id=$2',[notice.id,a.who.userId])).rows;
     expect(payloads.length).toBeGreaterThan(0);
     for(const row of payloads){expect(row.payload.familyId).toBe(notice.family_id);expect(row.payload.message).toContain(notice.family_id===a.family?'Fictional Alder Family':'Fictional Birch Family');expect(row.payload.message).not.toContain(notice.family_id===a.family?'Fictional Birch Family':'Fictional Alder Family');}
   }
   expect((await t.call(a.who,'post',`/families/${b.family}/leave`)).status).toBe(200);
   expect((await t.db.query('SELECT left_at FROM chat_participants WHERE conversation_id=$1 AND user_id=$2',[groups[1],a.who.userId])).rows[0].left_at).not.toBeNull();
   expect((await t.db.query('SELECT left_at FROM chat_participants WHERE conversation_id=$1 AND user_id=$2',[groups[0],a.who.userId])).rows[0].left_at).toBeNull();
   expect((await t.db.query('SELECT left_at FROM chat_participants WHERE conversation_id=$1 AND user_id=$2',[personalChat,a.who.userId])).rows[0].left_at).toBeNull();
   await scoped(a.family,actor=>t.f.app.get(ChatService).messages(personalChat,actor));
   for(const n of notices){const valid=await t.db.query(`SELECT 1 WHERE ${birthdayNoticeStillValid('$1','$2')}`,[n.id,a.who.userId]);expect(valid.rows.length).toBe(n.family_id===a.family?1:0);}
 });
});
