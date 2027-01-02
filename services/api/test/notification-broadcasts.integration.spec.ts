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
import { getJwtSecret, JWT_ALGORITHM, JWT_AUDIENCE, JWT_ISSUER } from '../src/modules/auth/auth.constants';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

describe('Governed broadcast notices (disposable PostgreSQL and HTTP)', () => {
  let iso: DisposableDatabase, app: INestApplication, db: DatabaseService, dispatcher: NotificationDispatcherService;
  let admin: {id:string;token:string}, branchAdmin: {id:string;token:string};
  let memberA: {id:string;token:string}, memberB: {id:string;token:string}, otherGen: {id:string;token:string};
  let branchA: string, branchB: string;
  const header = (u:{token:string}) => `Bearer ${u.token}`;
  const send = (u:{token:string}, data:any) => request(app.getHttpServer()).post('/notifications/broadcasts')
    .set('Authorization',header(u)).send(data);

  beforeAll(async () => {
    iso = await createDisposableDatabase('broadcast');
    await assertDatabaseIsolation(iso.client, iso.dbName);
    const module = await Test.createTestingModule({imports:[AppModule]}).compile();
    app = module.createNestApplication();await app.init();
    db = module.get(DatabaseService);dispatcher = module.get(NotificationDispatcherService);
    await assertDatabaseIsolation(db, iso.dbName);
    branchA = (await db.query("INSERT INTO branches(code,name_nepali,name_english) VALUES('NOT_A','काल्पनिक अ','Fictional A') RETURNING id")).rows[0].id;
    branchB = (await db.query("INSERT INTO branches(code,name_nepali,name_english) VALUES('NOT_B','काल्पनिक ब','Fictional B') RETURNING id")).rows[0].id;
    async function account(phone:string,role:string,branch?:string,generation?:number){
      const u = await module.get(UserRepository).findOrCreateByPhone(phone);
      const session = await module.get(SessionRepository).createSession({userId:u.id,refreshTokenHash:randomUUID(),
        devicePlatform:'WEB',ipAddress:'127.0.0.1',userAgent:'broadcast-fixture',expiresAt:new Date(Date.now()+3600000)});
      const token = module.get(JwtService).sign({sub:u.id,sid:session.id,phoneNumber:phone,tokenType:'access'},
        {secret:getJwtSecret(),issuer:JWT_ISSUER,audience:JWT_AUDIENCE,algorithm:JWT_ALGORITHM});
      await db.query('INSERT INTO user_roles(user_id,role,branch_id) VALUES($1,$2,$3)',[u.id,role,branch??null]);
      await db.query('INSERT INTO notification_preferences(user_id,push_enabled,sms_enabled,email_enabled) VALUES($1,false,false,false)',[u.id]);
      if(branch&&generation){
        const person=(await db.query("INSERT INTO persons(branch_id,generation,gender,living_status) VALUES($1,$2,'UNKNOWN','LIVING') RETURNING id",
          [branch,generation])).rows[0].id;
        await db.query('UPDATE user_accounts SET person_id=$2 WHERE id=$1',[u.id,person]);
      }
      return {id:u.id,token};
    }
    admin=await account('+9779847395511','SUPER_ADMIN');
    branchAdmin=await account('+9779847395512','BRANCH_ADMIN',branchA);
    memberA=await account('+9779847395513','VERIFIED_MEMBER',branchA,3);
    memberB=await account('+9779847395514','VERIFIED_MEMBER',branchB,3);
    otherGen=await account('+9779847395515','VERIFIED_MEMBER',branchA,4);
  },60000);
  afterAll(async()=>{if(app)await app.close();if(iso)await iso.drop();});

  it('authorizes scope before preview and send, snapshots exactly the intended branch audience, and audits a replay once',async()=>{
    await request(app.getHttpServer()).post('/notifications/broadcasts').send({scope:'ALL'}).expect(401);
    const payload={requestId:randomUUID(),title:'Fictional branch notice',body:'Fictional family meeting on Saturday',scope:'BRANCH',branchId:branchA};
    await send(memberA,payload).expect(403);
    await send(branchAdmin,{...payload,scope:'ALL',branchId:undefined}).expect(403);
    await send(branchAdmin,{...payload,branchId:branchB}).expect(403);
    await send(branchAdmin,{...payload,scope:'GENERATION',branchId:undefined,generation:3}).expect(403);
    const preview=(await request(app.getHttpServer()).post('/notifications/broadcasts/preview')
      .set('Authorization',header(branchAdmin)).send({scope:'BRANCH',branchId:branchA}).expect(201)).body;
    expect(preview.recipientCount).toBeGreaterThanOrEqual(3); // branch administrator and two claimed members
    const created=(await send(branchAdmin,payload).expect(201)).body;
    expect(created.recipientCount).toBe(preview.recipientCount);expect(created.alreadySent).toBe(false);
    expect((await send(branchAdmin,payload).expect(201)).body).toMatchObject({id:created.id,alreadySent:true,recipientCount:created.recipientCount});
    await send(branchAdmin,{...payload,body:'Different notice under the same request ID'}).expect(409);
    const audits=await db.query("SELECT * FROM audit_outbox WHERE entity_type='NOTIFICATION_BROADCAST' AND entity_id=$1",[created.id]);
    expect(audits.rows).toHaveLength(1);
    expect(JSON.stringify(audits.rows[0].new_value)).not.toContain(payload.body);
    const record=audits.rows[0];
    await dispatcher.processRecord(record);await dispatcher.processRecord(record);
    const rows=await db.query('SELECT recipient_user_id,message FROM notification_inbox WHERE outbox_id=$1',[record.id]);
    expect(rows.rows).toHaveLength(created.recipientCount);
    const ids=rows.rows.map(r=>r.recipient_user_id);
    for(const expected of [branchAdmin.id,memberA.id,otherGen.id])expect(ids).toContain(expected);
    expect(ids).not.toContain(memberB.id);
    expect(JSON.stringify(rows.rows)).not.toContain(payload.body);
    const inbox=(await request(app.getHttpServer()).get('/notifications').set('Authorization',header(memberA)).expect(200)).body;
    expect(inbox.items.find((n:any)=>n.action==='NOTIFICATION_BROADCAST_CREATED')).toMatchObject({destination:'/broadcasts',category:'BROADCAST',broadcastId:created.id});
    expect(inbox.items[0].id).not.toBe(created.id);
    const detail=(await request(app.getHttpServer()).get(`/notifications/broadcasts/${created.id}`)
      .set('Authorization',header(memberA)).expect(200)).body;
    expect(detail.body).toBe(payload.body);
    await request(app.getHttpServer()).get(`/notifications/broadcasts/${created.id}`).set('Authorization',header(memberB)).expect(404);
    await request(app.getHttpServer()).get('/notifications/broadcasts').set('Authorization',header(memberB)).expect(200)
      .then(res=>expect(res.body).toHaveLength(0));
  });

  it('routes an authenticated inbox notice to its exact source after it leaves the latest fifty broadcasts',async()=>{
    const payload={requestId:randomUUID(),title:'Fictional older exact-source notice',body:'Fictional retained source body',scope:'BRANCH',branchId:branchA};
    const created=(await send(branchAdmin,payload).expect(201)).body;
    await db.query("UPDATE notification_broadcasts SET created_at=NOW()-INTERVAL '1 day' WHERE id=$1",[created.id]);
    const record=(await db.query('SELECT * FROM audit_outbox WHERE entity_type=$1 AND entity_id=$2',['NOTIFICATION_BROADCAST',created.id])).rows[0];
    await dispatcher.processRecord(record);
    const newer=(await db.query(`INSERT INTO notification_broadcasts(created_by_user_id,request_id,title,body,scope,branch_id)
      SELECT $1,uuid_generate_v4(),'Fictional newer notice '||sequence,'Fictional newer body','BRANCH',$2
      FROM generate_series(1,50) sequence RETURNING id`,[admin.id,branchA])).rows;
    await db.query('INSERT INTO notification_broadcast_recipients(broadcast_id,user_id) SELECT unnest($1::uuid[]),$2',[newer.map(row=>row.id),memberA.id]);
    const latest=(await request(app.getHttpServer()).get('/notifications/broadcasts').set('Authorization',header(memberA)).expect(200)).body;
    expect(latest).toHaveLength(50);expect(latest.some((notice:any)=>notice.id===created.id)).toBe(false);
    await request(app.getHttpServer()).get('/notifications').expect(401);
    const page=(await request(app.getHttpServer()).get('/notifications').set('Authorization',header(memberA)).expect(200)).body;
    const notice=page.items.find((item:any)=>item.broadcastId===created.id);expect(notice).toMatchObject({category:'BROADCAST',destination:'/broadcasts'});
    const source=(await request(app.getHttpServer()).get(`/notifications/broadcasts/${notice.broadcastId}`).set('Authorization',header(memberA)).expect(200)).body;
    expect(source).toMatchObject({id:created.id,title:payload.title,body:payload.body});
    await request(app.getHttpServer()).get(`/notifications/broadcasts/${notice.broadcastId}`).set('Authorization',header(memberB)).expect(404);
    const outsiders=(await request(app.getHttpServer()).get('/notifications').set('Authorization',header(memberB)).expect(200)).body;
    expect(JSON.stringify(outsiders)).not.toContain(created.id);
  });

  it('withdraws the exact inbox source ID and detail when current branch eligibility changes',async()=>{
    const created=(await send(admin,{requestId:randomUUID(),title:'Fictional branch B exact source',body:'Fictional scoped body',scope:'BRANCH',branchId:branchB}).expect(201)).body;
    const record=(await db.query('SELECT * FROM audit_outbox WHERE entity_type=$1 AND entity_id=$2',['NOTIFICATION_BROADCAST',created.id])).rows[0];await dispatcher.processRecord(record);
    const page=(await request(app.getHttpServer()).get('/notifications').set('Authorization',header(memberB)).expect(200)).body;
    const notice=page.items.find((item:any)=>item.broadcastId===created.id);expect(notice).toBeDefined();
    await db.query('UPDATE user_roles SET branch_id=$2 WHERE user_id=$1 AND role=$3',[memberB.id,branchA,'VERIFIED_MEMBER']);
    await db.query('UPDATE persons SET branch_id=$2 WHERE id=(SELECT person_id FROM user_accounts WHERE id=$1)',[memberB.id,branchA]);
    try{
      const hidden=(await request(app.getHttpServer()).get('/notifications').set('Authorization',header(memberB)).expect(200)).body;
      expect(hidden.items.some((item:any)=>item.id===notice.id)).toBe(false);expect(JSON.stringify(hidden)).not.toContain(created.id);
      await request(app.getHttpServer()).get(`/notifications/broadcasts/${notice.broadcastId}`).set('Authorization',header(memberB)).expect(404);
      await request(app.getHttpServer()).post(`/notifications/${notice.id}/read`).set('Authorization',header(memberB)).expect(404);
    }finally{
      await db.query('UPDATE user_roles SET branch_id=$2 WHERE user_id=$1 AND role=$3',[memberB.id,branchB,'VERIFIED_MEMBER']);
      await db.query('UPDATE persons SET branch_id=$2 WHERE id=(SELECT person_id FROM user_accounts WHERE id=$1)',[memberB.id,branchB]);
    }
  });

  it('limits generations to the current branch authority and withdraws old inbox/detail access on role revocation',async()=>{
    const generated={requestId:randomUUID(),title:'Fictional generation notice',body:'Fictional generation invitation',
      scope:'GENERATION',generation:3,branchId:branchA};
    const created=(await send(branchAdmin,generated).expect(201)).body;
    expect(created.recipientCount).toBeGreaterThanOrEqual(1); // memberA; branchAdmin has no linked person
    const record=(await db.query('SELECT * FROM audit_outbox WHERE entity_id=$1',[created.id])).rows[0];
    await dispatcher.processRecord(record);
    const page=(await request(app.getHttpServer()).get('/notifications').set('Authorization',header(memberA)).expect(200)).body;
    const notice=page.items.find((n:any)=>n.broadcastId===created.id);
    expect(notice).toBeTruthy();expect(notice.broadcastId).toBe(created.id);
    await db.query('DELETE FROM user_roles WHERE user_id=$1 AND role=$2',[memberA.id,'VERIFIED_MEMBER']);
    await request(app.getHttpServer()).get(`/notifications/broadcasts/${created.id}`).set('Authorization',header(memberA)).expect(403);
    const hidden=(await request(app.getHttpServer()).get('/notifications').set('Authorization',header(memberA)).expect(200)).body;
    expect(hidden.items).toEqual([]);expect(JSON.stringify(hidden)).not.toContain(created.id);
    await request(app.getHttpServer()).post(`/notifications/${notice.id}/read`).set('Authorization',header(memberA)).expect(404);
    expect((await request(app.getHttpServer()).get(`/notifications/broadcasts/${created.id}`)
      .set('Authorization',header(branchAdmin)).expect(200)).body.title).toBe(generated.title);
    await send(branchAdmin,{...generated,requestId:randomUUID(),branchId:branchB}).expect(403);
    await send(admin,{...generated,requestId:randomUUID(),branchId:undefined}).expect(201);
  });

  it('lets admins select a bounded, current verified audience without exposing full phone numbers',async()=>{
    await request(app.getHttpServer()).get('/notifications/broadcasts/eligible-members?query=5514').expect(401);
    await request(app.getHttpServer()).get('/notifications/broadcasts/eligible-members?query=5514')
      .set('Authorization',header(memberB)).expect(403);
    await request(app.getHttpServer()).get('/notifications/broadcasts/eligible-members?query=55')
      .set('Authorization',header(admin)).expect(400);
    const denied=(await request(app.getHttpServer()).get(`/notifications/broadcasts/eligible-members?query=5514&branchId=${branchA}`)
      .set('Authorization',header(branchAdmin)).expect(200)).body;
    expect(denied).toEqual([]);
    const matched=(await request(app.getHttpServer()).get('/notifications/broadcasts/eligible-members?query=5514')
      .set('Authorization',header(admin)).expect(200)).body;
    expect(matched).toEqual([{id:memberB.id,label:'••••5514'}]);
    expect(JSON.stringify(matched)).not.toContain('+977');
    const chosen={requestId:randomUUID(),title:'Fictional selected audience',body:'Fictional selected member note',
      scope:'DEFINED',branchId:branchA,targetUserIds:[otherGen.id,memberB.id]};
    await request(app.getHttpServer()).post('/notifications/broadcasts/preview')
      .set('Authorization',header(branchAdmin)).send(chosen).expect(403);
    await send(branchAdmin,chosen).expect(403);
    const limited={...chosen,targetUserIds:[otherGen.id]};
    expect((await send(branchAdmin,limited).expect(201)).body.recipientCount).toBe(1);
    const global={...chosen,requestId:randomUUID(),branchId:undefined,targetUserIds:[memberB.id,otherGen.id]};
    expect((await request(app.getHttpServer()).post('/notifications/broadcasts/preview')
      .set('Authorization',header(admin)).send(global).expect(201)).body.recipientCount).toBe(2);
    const sent=(await send(admin,global).expect(201)).body;
    expect(sent.recipientCount).toBe(2);
    expect((await send(admin,{...global,targetUserIds:[otherGen.id,memberB.id]}).expect(201)).body.alreadySent).toBe(true);
    await send(admin,{...global,targetUserIds:[memberB.id]}).expect(409);
    const snapshot=await db.query('SELECT user_id FROM notification_broadcast_recipients WHERE broadcast_id=$1',[sent.id]);
    expect(snapshot.rows.map(row=>row.user_id).sort()).toEqual([memberB.id,otherGen.id].sort());
  });

  it('reaches notices older than the newest fifty, only for someone who can read them', async () => {
    const early = (await send(branchAdmin,{requestId:randomUUID(),title:'Fictional hall arrangements',body:'Fictional text',scope:'BRANCH',branchId:branchA}).expect(201)).body;
    for (let i = 0; i < 50; i++) await send(branchAdmin,{requestId:randomUUID(),title:`Fictional later notice ${i}`,body:'Fictional text',scope:'BRANCH',branchId:branchA}).expect(201);
    // (memberA has lost the member role in an earlier test; otherGen is also in this branch.)
    const list = (u:{token:string}, query = '') => request(app.getHttpServer()).get(`/notifications/broadcasts${query}`).set('Authorization',header(u));
    const newest = (await list(otherGen).expect(200)).body;
    expect(newest).toHaveLength(50);
    expect(newest.map((n:any) => n.id)).not.toContain(early.id);
    const older = (await list(otherGen, `?before=${newest[49].id}`).expect(200)).body;
    expect(older.map((n:any) => n.id)).toContain(early.id);
    expect(older.filter((n:any) => newest.some((m:any) => m.id === n.id))).toHaveLength(0);
    // The other branch's member can neither read them nor use one as a place to start.
    await list(memberB, `?before=${newest[49].id}`).expect(404);
    await list(otherGen, '?before=not-an-id').expect(400);
  }, 60000);
});
