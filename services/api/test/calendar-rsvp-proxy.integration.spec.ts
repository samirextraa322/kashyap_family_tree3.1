import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import * as request from 'supertest';
import { randomUUID } from 'crypto';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { UserRepository } from '../src/database/repositories/user.repository';
import { SessionRepository } from '../src/database/repositories/session.repository';
import { CalendarService } from '../src/modules/calendar/calendar.service';
import { CalendarDeliveryService } from '../src/modules/calendar/calendar-delivery.service';
import { EventAudienceScope, Role } from '@kashyap/contracts';
import { getJwtSecret, JWT_ALGORITHM, JWT_AUDIENCE, JWT_ISSUER } from '../src/modules/auth/auth.constants';
import { createDisposableDatabase, DisposableDatabase, assertDatabaseIsolation } from './helpers/disposable-db';

describe('RSVP on behalf of an invited Person (PostgreSQL/HTTP)',()=>{
  let iso:DisposableDatabase,app:INestApplication,db:DatabaseService,calendar:CalendarService,module:any;
  let host:any,hari:any,anil:any,unlinked:any,branch:string,event:any,kamala:string,bishnu:string,kamalaAccount:any;
  const auth=(user:any)=>({Authorization:`Bearer ${user.token}`});
  async function account(phone:string,fullName:string,withPerson=true){
    const u=await module.get(UserRepository).findOrCreateByPhone(phone);
    let personId:string|null=null;
    if(withPerson){
      personId=(await db.query("INSERT INTO persons(gender,living_status,generation,branch_id,birth_year_bs,is_claimed,claimed_user_id) VALUES('MALE','LIVING',3,$1,2040,true,$2) RETURNING id",[branch,u.id])).rows[0].id;
      await db.query('INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,\'en\',\'Fictional\',\'Member\',$2,true)',[personId,fullName]);
      await db.query('UPDATE user_accounts SET person_id=$2 WHERE id=$1',[u.id,personId]);
      await module.get(UserRepository).assignRole(u.id,Role.VERIFIED_MEMBER,branch);
    }
    await db.query('INSERT INTO notification_preferences(user_id,push_enabled,sms_enabled,email_enabled) VALUES($1,false,false,false) ON CONFLICT(user_id) DO NOTHING',[u.id]);
    const session=await module.get(SessionRepository).createSession({userId:u.id,refreshTokenHash:randomUUID(),devicePlatform:'WEB',ipAddress:'127.0.0.1',userAgent:'calendar-proxy-fixture',expiresAt:new Date(Date.now()+3600000)});
    const token=module.get(JwtService).sign({sub:u.id,sid:session.id,phoneNumber:phone,tokenType:'access'},{secret:getJwtSecret(),issuer:JWT_ISSUER,audience:JWT_AUDIENCE,algorithm:JWT_ALGORITHM});
    return {id:u.id,token,personId};
  }
  beforeAll(async()=>{
    iso=await createDisposableDatabase('calendar_rsvp_proxy');await assertDatabaseIsolation(iso.client,iso.dbName);
    module=await Test.createTestingModule({imports:[AppModule]}).compile();app=module.createNestApplication();await app.init();
    db=module.get(DatabaseService);calendar=module.get(CalendarService);await assertDatabaseIsolation(db,iso.dbName);
    branch=(await db.query("INSERT INTO branches(code,name_nepali,name_english) VALUES('CAL_RSVP','परीक्षण','Fictional') RETURNING id")).rows[0].id;
    host=await account('+9779847444441','Fictional Host');
    hari=await account('+9779847444442','Fictional Hari');
    anil=await account('+9779847444443','Fictional Anil');
    unlinked=await account('+9779847444444','Fictional Unlinked',false);
    await module.get(UserRepository).assignRole(unlinked.id,Role.BRANCH_ADMIN,branch);
    kamala=(await db.query("INSERT INTO persons(gender,living_status,generation,branch_id,birth_year_bs,is_claimed) VALUES('FEMALE','LIVING',1,$1,1980,false) RETURNING id",[branch])).rows[0].id;
    bishnu=(await db.query("INSERT INTO persons(gender,living_status,generation,branch_id,birth_year_bs,is_claimed) VALUES('MALE','LIVING',2,$1,2010,false) RETURNING id",[branch])).rows[0].id;
    await db.query("INSERT INTO parent_links(parent_id,child_id,confidence) VALUES($1,$2,'VERIFIED'),($2,$3,'VERIFIED')",[kamala,bishnu,anil.personId]);
    await db.query("INSERT INTO spouse_links(person_id,spouse_id,status,confidence) VALUES($1,$2,'CURRENT','VERIFIED')",[hari.personId,kamala]);
    // Hari is married to Anil's grandmother; the host is Anil's brother, so he may invite both.
    await db.query("INSERT INTO parent_links(parent_id,child_id,confidence) VALUES($1,$2,'VERIFIED')",[bishnu,host.personId]);
    event=await calendar.createEvent(host.id,{title:'Fictional proxy gathering',eventType:'GENERAL_EVENT',audienceScope:EventAudienceScope.BRANCH,branchId:branch,
      startsAt:new Date(Date.now()+86400000*2).toISOString(),reminderOffsets:[60],invitedUserIds:[hari.id,anil.id]});
    await db.query("INSERT INTO event_invitations(event_id,invited_person_id,rsvp_status) VALUES($1,$2,'INVITED')",[event.id,kamala]);
  },60000);
  afterAll(async()=>{if(app)await app.close();if(iso)await iso.drop();});
  const rsvp=(user:any,body:any)=>request(app.getHttpServer()).post(`/calendar/events/${event.id}/rsvp`).set(auth(user)).send(body);
  const invitation=async()=>(await db.query('SELECT * FROM event_invitations WHERE event_id=$1 AND invited_person_id=$2 AND revoked_at IS NULL',[event.id,kamala])).rows[0];
  const history=async()=>(await db.query('SELECT * FROM event_rsvp_history WHERE event_id=$1 AND invited_person_id=$2 ORDER BY recorded_at,id',[event.id,kamala])).rows;

  it('rejects a relative two steps away',async()=>{
    await rsvp(anil,{response:'GOING',onBehalfOfPersonId:kamala}).expect(403);
    expect(await history()).toHaveLength(0);
  });
  it('accepts a verified spouse proxy and attributes it on the organizer roster',async()=>{
    await rsvp(hari,{response:'GOING',onBehalfOfPersonId:kamala}).expect(201);
    const row=await invitation();
    expect(row).toMatchObject({rsvp_status:'GOING',proxy_by:hari.id,invited_person_id:kamala});
    const rows=await history();
    expect(rows).toHaveLength(1);expect(rows[0]).toMatchObject({rsvp_status:'GOING',proxy_by:hari.id,invited_user_id:null});
    const detail=(await request(app.getHttpServer()).get(`/calendar/events/${event.id}`).set(auth(host)).expect(200)).body;
    expect(detail.rsvpProxies).toEqual([{personId:kamala,userId:null,response:'GOING',proxyBy:hari.id,proxyByName:'Fictional Hari'}]);
    expect(detail.rsvpCounts.going).toBe(1);
    await module.get(CalendarDeliveryService).emitDueRsvpNotices(new Date(Date.now()+3*60*1000));
    const notices=(await db.query("SELECT * FROM audit_outbox WHERE entity_id=$1 AND action='CALENDAR_EVENT_RSVP_CHANGED'",[event.id])).rows;
    expect(notices).toHaveLength(1);
    expect((await db.query('SELECT user_id FROM calendar_notification_recipients WHERE outbox_id=$1',[notices[0].id])).rows).toEqual([{user_id:host.id}]);
  });
  it('lets the organizer also answer and audits every proxy action',async()=>{
    await rsvp(host,{response:'MAYBE',onBehalfOfPersonId:kamala}).expect(201);
    expect((await invitation()).proxy_by).toBe(host.id);
    expect(await history()).toHaveLength(2);
    const audit=(await db.query("SELECT * FROM audit_outbox WHERE entity_id=$1 AND action='CALENDAR_EVENT_RSVP_PROXIED' ORDER BY created_at,id",[event.id])).rows;
    expect(audit).toHaveLength(2);
    expect(new Set(audit.map((r:any)=>r.actor_id))).toEqual(new Set([hari.id,host.id]));
    for(const row of audit){
      expect(row.new_value).toMatchObject({invitedPersonId:kamala,proxyBy:row.actor_id});
      expect((await db.query('SELECT 1 FROM calendar_notification_recipients WHERE outbox_id=$1',[row.id])).rows).toHaveLength(0);
    }
  });
  it('rejects an unlinked account that tries to proxy',async()=>{
    await rsvp(unlinked,{response:'GOING',onBehalfOfPersonId:kamala}).expect(403);
    expect(await history()).toHaveLength(2);
  });
  it('lets the claimed invitee override the proxy and keeps both answers in history',async()=>{
    kamalaAccount=await account('+9779847444445','Fictional Kamala',false);
    await module.get(UserRepository).assignRole(kamalaAccount.id,Role.VERIFIED_MEMBER,branch);
    await db.query('UPDATE user_accounts SET person_id=$2 WHERE id=$1',[kamalaAccount.id,kamala]);
    await db.query('UPDATE persons SET is_claimed=TRUE,claimed_user_id=$2 WHERE id=$1',[kamala,kamalaAccount.id]);
    kamalaAccount={...kamalaAccount,personId:kamala};
    const mine=(await request(app.getHttpServer()).get(`/calendar/events/${event.id}`).set(auth(kamalaAccount)).expect(200)).body;
    expect(mine.myRsvp).toBe('MAYBE');
    expect(mine.myRsvpProxyBy).toBe(host.id);
    expect(mine.myRsvpProxyByName).toBe('Fictional Host');
    await rsvp(kamalaAccount,{response:'GOING'}).expect(201);
    const row=await invitation();
    expect(row).toMatchObject({rsvp_status:'GOING',proxy_by:null});
    const rows=await history();
    expect(rows).toHaveLength(3);
    expect(rows.filter((r:any)=>r.proxy_by!==null)).toHaveLength(2);
    expect(rows.filter((r:any)=>r.proxy_by===null)).toEqual([expect.objectContaining({rsvp_status:'GOING',invited_user_id:kamalaAccount.id,invited_person_id:kamala})]);
    const detail=(await request(app.getHttpServer()).get(`/calendar/events/${event.id}`).set(auth(host)).expect(200)).body;
    expect(detail.rsvpProxies).toEqual([]);
    const afterMine=(await request(app.getHttpServer()).get(`/calendar/events/${event.id}`).set(auth(kamalaAccount)).expect(200)).body;
    expect(afterMine.myRsvp).toBe('GOING');
    expect(afterMine.myRsvpProxyBy).toBeUndefined();
    expect((await db.query("SELECT 1 FROM calendar_event_reminders WHERE event_id=$1 AND recipient_user_id=$2",[event.id,kamalaAccount.id])).rows.length).toBeGreaterThan(0);
  });
  it('refuses a proxy answer once the invitee uses the app, leaving their answer and reminders untouched',async()=>{
    const pending=async()=>(await db.query("SELECT count(*)::int n FROM calendar_event_reminders WHERE event_id=$1 AND recipient_user_id=$2 AND status='PENDING'",[event.id,kamalaAccount.id])).rows[0].n;
    const before=await pending();
    await rsvp(hari,{response:'DECLINED',onBehalfOfPersonId:kamala}).expect(409);
    await rsvp(host,{response:'DECLINED',onBehalfOfPersonId:kamala}).expect(409);
    expect(await invitation()).toMatchObject({rsvp_status:'GOING',proxy_by:null});
    expect(await pending()).toBe(before);
    expect(await history()).toHaveLength(3);
  });
  it('ANSWER-FOR: returns answerFor only to eligible actors, excludes deceased and hidden people, and caps organizer list at 50',async()=>{
    const laxmi=(await db.query("INSERT INTO persons(gender,living_status,generation,branch_id,birth_year_bs,is_claimed,profile_visibility) VALUES('FEMALE','LIVING',1,$1,1982,false,'VERIFIED_COMMUNITY') RETURNING id",[branch])).rows[0].id;
    await db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'en','Fictional','Laxmi','Fictional Laxmi',true),($1,'ne','काल्पनिक','लक्ष्मी','काल्पनिक लक्ष्मी',true)",[laxmi]);
    const deceased=(await db.query("INSERT INTO persons(gender,living_status,generation,branch_id,birth_year_bs,death_year_bs,is_claimed,profile_visibility) VALUES('MALE','DECEASED',1,$1,1970,2060,false,'VERIFIED_COMMUNITY') RETURNING id",[branch])).rows[0].id;
    const hidden=(await db.query("INSERT INTO persons(gender,living_status,generation,branch_id,birth_year_bs,is_claimed,profile_visibility) VALUES('FEMALE','LIVING',2,$1,2000,false,'PRIVATE') RETURNING id",[branch])).rows[0].id;
    await db.query("INSERT INTO spouse_links(person_id,spouse_id,status,confidence) VALUES($1,$2,'CURRENT','VERIFIED')",[hari.personId,laxmi]);
    await db.query("INSERT INTO parent_links(parent_id,child_id,confidence) VALUES($1,$2,'VERIFIED')",[laxmi,host.personId]);

    const evt=await calendar.createEvent(host.id,{title:'Fictional answer-for event',eventType:'GENERAL_EVENT',audienceScope:EventAudienceScope.BRANCH,branchId:branch,
      startsAt:new Date(Date.now()+86400000*4).toISOString(),reminderOffsets:[],invitedUserIds:[hari.id,anil.id]});
    await db.query("INSERT INTO event_invitations(event_id,invited_person_id,rsvp_status) VALUES($1,$2,'INVITED'),($1,$3,'INVITED'),($1,$4,'INVITED')",[evt.id,laxmi,deceased,hidden]);

    const forHari=(await request(app.getHttpServer()).get(`/calendar/events/${evt.id}`).set(auth(hari)).expect(200)).body;
    expect(forHari.answerFor).toEqual([
      expect.objectContaining({
        personId:laxmi,
        displayNameEnglish:'Fictional Laxmi',
        displayNameNepali:'काल्पनिक लक्ष्मी',
        response:'INVITED',
        proxyBy:null,
        answeredByMe:false,
        isCloseRelative:true,
      }),
    ]);
    expect(['Fictional Laxmi','काल्पनिक लक्ष्मी']).toContain(forHari.answerFor[0].displayName);

    const forAnil=(await request(app.getHttpServer()).get(`/calendar/events/${evt.id}`).set(auth(anil)).expect(200)).body;
    expect(forAnil.answerFor).toEqual([]);

    const forUnlinked=(await request(app.getHttpServer()).get(`/calendar/events/${evt.id}`).set(auth(unlinked)).expect(200)).body;
    expect(forUnlinked.answerFor).toEqual([]);

    // Roster for a non-host branch admin must not widen who may answer.
    const adminRoster=(await request(app.getHttpServer()).get(`/calendar/events/${evt.id}/roster`).set(auth(unlinked)).expect(200)).body;
    const laxmiAdminRow=adminRoster.people.find((p:any)=>p.personId===laxmi);
    expect(laxmiAdminRow?.canAnswerFor).toBe(false);

    // Two relatives answering at the same time serialize cleanly under the event lock.
    const [r1,r2]=await Promise.all([
      request(app.getHttpServer()).post(`/calendar/events/${evt.id}/rsvp`).set(auth(hari)).send({response:'GOING',onBehalfOfPersonId:laxmi}),
      request(app.getHttpServer()).post(`/calendar/events/${evt.id}/rsvp`).set(auth(host)).send({response:'DECLINED',onBehalfOfPersonId:laxmi}),
    ]);
    expect(r1.status).toBe(201);
    expect(r2.status).toBe(201);
    const hist=(await db.query('SELECT * FROM event_rsvp_history WHERE event_id=$1 AND invited_person_id=$2',[evt.id,laxmi])).rows;
    expect(hist).toHaveLength(2);

    // Organizer list caps at 50 while roster exposes all with canAnswerFor.
    // Link the 52 extra relatives into the host's family circle so circles permit seeing them;
    // also invite one unlinked person outside the host's circles and assert they stay hidden.
    const outside=(await db.query("INSERT INTO persons(gender,living_status,generation,branch_id,birth_year_bs,is_claimed,profile_visibility) VALUES('MALE','LIVING',3,$1,2030,false,'VERIFIED_COMMUNITY') RETURNING id",[branch])).rows[0].id;
    await db.query("INSERT INTO event_invitations(event_id,invited_person_id,rsvp_status) VALUES($1,$2,'INVITED')",[evt.id,outside]);
    for(let i=0;i<52;i++){
      const pid=(await db.query("INSERT INTO persons(gender,living_status,generation,branch_id,birth_year_bs,is_claimed,profile_visibility) VALUES('MALE','LIVING',3,$1,2030,false,'VERIFIED_COMMUNITY') RETURNING id",[branch])).rows[0].id;
      await db.query("INSERT INTO parent_links(parent_id,child_id,confidence) VALUES($1,$2,'VERIFIED')",[bishnu,pid]);
      await db.query("INSERT INTO event_invitations(event_id,invited_person_id,rsvp_status) VALUES($1,$2,'INVITED')",[evt.id,pid]);
    }
    const forHost=(await request(app.getHttpServer()).get(`/calendar/events/${evt.id}`).set(auth(host)).expect(200)).body;
    expect(forHost.answerFor).toHaveLength(50);
    expect(forHost.answerForTotal).toBe(53);
    expect(forHost.answerFor[0].personId).toBe(laxmi);
    expect(forHost.answerFor.some((p:any)=>p.personId===outside)).toBe(false);

    const hostRoster=(await request(app.getHttpServer()).get(`/calendar/events/${evt.id}/roster`).set(auth(host)).expect(200)).body;
    expect(hostRoster.people.filter((p:any)=>p.canAnswerFor===true)).toHaveLength(53);
    expect(hostRoster.people.find((p:any)=>p.personId===outside)?.canAnswerFor).toBe(false);

    // List endpoint also returns answerFor with isCloseRelative so Home can count close family only.
    const list=(await request(app.getHttpServer()).get('/calendar/events').set(auth(hari)).expect(200)).body;
    const listed=list.find((item:any)=>item.id===evt.id);
    expect(listed.answerFor).toEqual([expect.objectContaining({personId:laxmi,isCloseRelative:true})]);
  });
});
