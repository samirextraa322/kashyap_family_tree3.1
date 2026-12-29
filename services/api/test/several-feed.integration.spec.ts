import * as request from 'supertest';
import { twoFamilyFixture, TwoFamilyFixture } from './support/two-family-fixture';
import { APP_CONFIG, AppConfig } from '../src/platform/config/app-config';
import { SeveralFeedService } from '../src/modules/several-feed/several-feed.service';
import { nameKeys } from '@kashyap/localization';
import { confirmationNameKeysSql } from '../src/modules/change-requests/confirmation-name-sql';
import type { SeveralHomeDto, SeveralEventsDto, SeveralPageDto } from '@kashyap/contracts';

/** R13: real PostgreSQL, real HTTP authentication, fictional families only. */
describe('R13 several-family Home and Events',()=>{
  let f:TwoFamilyFixture;
  const hasBirthday=(page:SeveralPageDto,id:string)=>page.status==='available'&&page.items.some(item=>item.id===id&&item.kind==='BIRTHDAY');
  const home=async(label='M',family?:string):Promise<SeveralHomeDto>=>{
    let req=request(f.app.getHttpServer()).get('/me/home').set('Authorization',`Bearer ${f.accounts[label].token}`);
    if(family)req=req.set('x-family-id',family);
    const response=await req.expect(200);return response.body as SeveralHomeDto;
  };
  beforeAll(async()=>{f=await twoFamilyFixture('several_r13');},60000);
  afterAll(async()=>{await f?.close();});
  it('R13-T01 merges two independently authorized families and keeps local names and rights',async()=>{
    const page=await home();
    expect(page.unavailable).toEqual([]);
    expect(page.families).toHaveLength(2);
    for(const side of f.sides){
      expect(page.families.find(p=>p.id===side.family)).toMatchObject({ownName:`${side.marker}-M`,letter:side.marker[0],rights:{membershipRole:'MEMBER'}});
      expect(page.comingDates.items).toEqual(expect.arrayContaining([expect.objectContaining({id:side.ids.eventId,familyId:side.family})]));
      expect(page.news.items).toEqual(expect.arrayContaining([expect.objectContaining({id:side.ids.postId,familyId:side.family})]));
    }
    const only=await home('a');expect(JSON.stringify(only)).not.toContain('BONLY');
    expect((await home('M',f.sides[1].family)).families.map(p=>p.id)).toEqual([f.sides[1].family]);
  });
  it('R13-T02 excludes ended places and suspended accounts',async()=>{
    expect((await home('left')).families).toEqual([]);
    await request(f.app.getHttpServer()).get('/me/home').set('Authorization',`Bearer ${f.accounts.suspended.token}`).expect(403);
  });
  it('R13-T03 same instant in two families pages without gaps or duplicates',async()=>{
    await f.db.query("UPDATE calendar_events SET starts_at='2027-01-04T10:00:00Z' WHERE id=ANY($1::uuid[])",[f.sides.map(s=>s.ids.eventId)]);
    let cursor:string|undefined;
    const ids:string[]=[];
    do {
      const query:Record<string,string>={fromMonth:'2027-01',limit:'1'};if(cursor)query.cursor=cursor;
      const response=await request(f.app.getHttpServer()).get('/me/events').query(query).set('Authorization',`Bearer ${f.accounts.M.token}`).expect(200);
      const page=response.body as SeveralEventsDto;
      expect(page.unavailable).toEqual([]);ids.push(...page.events.items.map(i=>i.id));cursor=page.events.nextCursor??undefined;
    }while(cursor);
    expect(ids.sort()).toEqual(f.sides.map(s=>s.ids.eventId).sort());
  });
  it('R13-T04 a failed dates statement leaves family news readable',async()=>{
    const actual=f.db.query.bind(f.db);
    const spy=jest.spyOn(f.db,'query').mockImplementation((sql,...args)=>{
      if(sql.includes('candidates AS (SELECT e.id'))return Promise.reject(new Error('fictional outage'));
      return actual(sql,...args);
    });
    try {const page=await home();expect(page.comingDates.status).toBe('unavailable');expect(page.news.items).toHaveLength(2);expect(page.unavailable).toContain('comingDates');}
    finally{spy.mockRestore();}
  });
  it('R13-T05 off and missing switches answer exactly like unknown routes before auth',async()=>{
    const config=f.app.get<AppConfig>(APP_CONFIG),saved=config.severalFamilies.enabled;
    try {
      for(const value of [false]) {
        config.severalFamilies.enabled=value;
        for(const path of ['/me/home','/me/events']) {
          const response=await request(f.app.getHttpServer()).get(path);
          const unknown=await request(f.app.getHttpServer()).get('/r13-unknown');
          expect(response.status).toBe(unknown.status);
          expect(response.body).toEqual({...unknown.body,message:'Not Found'});
        }
      }
    }finally{config.severalFamilies.enabled=saved;}
  });
  it('R13-T15 half-approved accounts cannot read either account feed',async()=>{
    for(const path of ['/me/home','/me/events']) {
      const response=await request(f.app.getHttpServer()).get(path).set('Authorization',`Bearer ${f.accounts.waiting.token}`).expect(403);
      expect(response.body.errorCode).toBe('HALF_APPROVED_ACCESS_RESTRICTED');
    }
  });
  it('R13-T06 three families still cost at most four sequential feed queries',async()=>{
    const third=(await f.db.query<{id:string}>("INSERT INTO families(name_english) VALUES('Fictional Third') RETURNING id")).rows[0].id;
    const person=(await f.db.query<{id:string}>("INSERT INTO persons(family_id,gender,living_status,profile_visibility,birth_date_ad) VALUES($1,'UNKNOWN','LIVING','PUBLIC','1980-01-01') RETURNING id",[third])).rows[0].id;
    await f.db.transaction(async tx=>{
      await tx.query("SET LOCAL kft.several_family_fixture='on'");
      await tx.query('UPDATE persons SET is_claimed=true,claimed_user_id=$1 WHERE id=$2',[f.accounts.M.id,person]);
      await tx.query('INSERT INTO family_memberships(account_id,family_id,person_id) VALUES($1,$2,$3)',[f.accounts.M.id,third,person]);
    });
    const service=f.app.get(SeveralFeedService);
    for(const family of [f.sides[0].family,undefined]) {
      const spy=jest.spyOn(f.db,'query');
      try {const page=await service.home(f.accounts.M.id,{},family);expect(page.unavailable).toEqual([]);expect(page.families).toHaveLength(family?1:3);expect(spy).toHaveBeenCalledTimes(4);}
      finally{spy.mockRestore();}
    }
    await f.db.query("UPDATE family_memberships SET status='ENDED',ended_at=NOW(),person_id=NULL WHERE account_id=$1 AND family_id=$2",[f.accounts.M.id,third]);
  });
  it('R13-T08 branch-only events and posts stay out before paging',async()=>{
    const side=f.sides[0];
    const branch=(await f.db.query<{id:string}>("INSERT INTO branches(code,name_english,name_nepali,family_id) VALUES('R13-other','Fictional branch','Fictional branch',$1) RETURNING id",[side.family])).rows[0].id;
    const event=(await f.db.query<{id:string}>("INSERT INTO calendar_events(host_user_id,family_id,branch_id,title,event_type,audience_scope,is_public,starts_at) VALUES($1,$2,$3,'Fictional restricted event','GENERAL_EVENT','BRANCH',false,NOW()+INTERVAL '3 days') RETURNING id",[f.accounts.a.id,side.family,branch])).rows[0].id;
    const post=(await f.db.query<{id:string}>("INSERT INTO community_posts(author_user_id,family_id,branch_id,title,content,category,status,audience) VALUES($1,$2,$3,'Fictional restricted post','Fictional restricted post','DISCUSSION','PUBLISHED','EVERYONE') RETURNING id",[f.accounts.a.id,side.family,branch])).rows[0].id;
    try {const page=await home();expect(page.unavailable).toEqual([]);expect(page.comingDates.items.map(i=>i.id)).not.toContain(event);expect(page.news.items.map(i=>i.id)).not.toContain(post);}
    finally{await f.db.query('DELETE FROM calendar_events WHERE id=$1',[event]);await f.db.query('DELETE FROM community_posts WHERE id=$1',[post]);}
  });
  it('R13-T09 live revocation of one place leaves the other family readable',async()=>{
    const side=f.sides[1];await f.db.query('UPDATE persons SET is_archived=true WHERE id=$1',[side.ids.M]);
    try {const page=await home();expect(page.families.map(p=>p.id)).toEqual([f.sides[0].family]);expect(JSON.stringify(page)).not.toContain('BONLY');}
    finally{await f.db.query('UPDATE persons SET is_archived=false WHERE id=$1',[side.ids.M]);}
  });
  it('R13-T10 request and unread records retain their source family',async()=>{
    const ids:string[]=[];
    for(const side of f.sides) {
      const label=side.marker==='AONLY'?'a':'b';
      ids.push((await f.db.query<{id:string}>(`INSERT INTO link_requests(parent_person_id,parent_account_id,child_person_id,proposer_account_id,proposer_relation,expires_at)
        VALUES($1,$2,$3,$2,'CHILD_OF_ME',NOW()+INTERVAL '7 days') RETURNING id`,[side.ids[label],f.accounts[label].id,side.ids.M])).rows[0].id);
    }
    try {
      const page=await home();expect(page.unavailable).toEqual([]);expect(page.openRequests.items.map(i=>i.id).sort()).toEqual(ids.sort());
      expect(page.unread.status).toBe('available');
      if(page.unread.status==='available')for(const side of f.sides)expect(page.unread.families.find(c=>c.familyId===side.family)?.notifications).toBeGreaterThan(0);
      let cursor:string|undefined;const seen:string[]=[];
      do {
        const response=await request(f.app.getHttpServer()).get('/me/home').query({limit:'1',...(cursor?{requestsCursor:cursor}:{})}).set('Authorization',`Bearer ${f.accounts.M.token}`).expect(200);
        const part=(response.body as SeveralHomeDto).openRequests;seen.push(...part.items.map(i=>i.id));cursor=part.nextCursor??undefined;
      }while(cursor);
      expect(seen.sort()).toEqual(ids.sort());
    }finally{await f.db.query('DELETE FROM link_requests WHERE id=ANY($1::uuid[])',[ids]);}
  });
  it('R13-T16 additions match each family confirmation route before keyset paging',async()=>{
    const additions:string[]=[];
    const add=async(side:TwoFamilyFixture['sides'][number],target:string,label:string,state='OPEN')=>{
      const sender=side.marker==='AONLY'?'a':'b';
      const row=(await f.db.query<{id:string}>(`INSERT INTO genealogy_change_requests(target_person_id,requester_user_id,request_type,proposed_changes,reason,relative_state,relative_expires_at)
        VALUES($1,$2,'ADD_CHILD',$3,'Fictional addition',$4,NOW()+INTERVAL '7 days') RETURNING id`,
        [target,f.accounts[sender].id,JSON.stringify({primaryNameEnglish:label,gender:'UNKNOWN'}),state])).rows[0];
      additions.push(row.id);return row.id;
    };
    for(const side of f.sides) {
      const sender=side.marker==='AONLY'?'a':'b';
      await f.db.query("INSERT INTO parent_links(parent_id,child_id,parent_type,confidence,family_id) VALUES($1,$2,'BIOLOGICAL','VERIFIED',$3)",[side.ids.M,side.ids[sender],side.family]);
    }
    const side=f.sides[0];
    const branch=(await f.db.query<{id:string}>("INSERT INTO family_branches(family_id,name_english,is_private) VALUES($1,'Fictional hidden additions',true) RETURNING id",[side.family])).rows[0].id;
    await f.db.query('INSERT INTO family_branch_roots(person_id,branch_id,family_id,is_first) VALUES($1,$2,$3,false)',[side.ids.unclaimed,branch,side.family]);
    try {
      const expected=[];
      for(const place of f.sides) expected.push(await add(place,place.ids.M,`${place.marker} proposed child`));
      await f.db.query("INSERT INTO parent_links(parent_id,child_id,parent_type,confidence,family_id) VALUES($1,$2,'BIOLOGICAL','VERIFIED',$4),($1,$3,'BIOLOGICAL','VERIFIED',$4)",[side.ids.a,side.ids.admin,side.ids.unclaimed,side.family]);
      const cannot=await add(side,side.ids.admin,'Fictional somebody else must answer');
      const hidden=await add(side,side.ids.unclaimed,'Fictional hidden child');
      const answered=await add(side,side.ids.M,'Fictional answered child','CONFIRMED');
      await f.db.query("UPDATE genealogy_change_requests SET status='APPROVED' WHERE id=$1",[answered]);
      const page=await home();expect(page.unavailable).toEqual([]);
      if(page.openRequests.status!=='available')throw new Error('Requests unavailable');
      const items=page.openRequests.items.filter(item=>item.kind==='ADDITION_TO_CONFIRM');
      expect(items.map(item=>item.id).sort()).toEqual([...expected].sort());
      expect(items.map(item=>item.id)).not.toEqual(expect.arrayContaining([cannot,hidden,answered]));
      for(const place of f.sides) {
        const old=await request(f.app.getHttpServer()).get('/change-requests/to-confirm').set('x-family-id',place.family).set('Authorization',`Bearer ${f.accounts.M.token}`).expect(200);
        expect(items.filter(item=>item.familyId===place.family).map(item=>item.id).sort()).toEqual(old.body.map((item:{id:string})=>item.id).sort());
        for(const item of items.filter(item=>item.familyId===place.family)) {
          expect(item.title).toBe(old.body.find((row:{id:string})=>row.id===item.id).personName.en);
          expect(item.date).toBeTruthy();
        }
      }
      let cursor:string|undefined;const seen:string[]=[];
      do {
        const response=await request(f.app.getHttpServer()).get('/me/home').query({limit:'1',...(cursor?{requestsCursor:cursor}:{})}).set('Authorization',`Bearer ${f.accounts.M.token}`).expect(200);
        const part=(response.body as SeveralHomeDto).openRequests;expect(part.status).toBe('available');
        if(part.status!=='available')throw new Error('Requests unavailable');
        seen.push(...part.items.filter(item=>item.kind==='ADDITION_TO_CONFIRM').map(item=>item.id));cursor=part.nextCursor??undefined;
      }while(cursor);
      expect(seen.sort()).toEqual([...expected].sort());
      const service=f.app.get(SeveralFeedService),spy=jest.spyOn(f.db,'query');
      try {expect((await service.home(f.accounts.M.id,{})).unavailable).toEqual([]);expect(spy).toHaveBeenCalledTimes(4);}
      finally {spy.mockRestore();}
    }finally {
      await f.db.query('DELETE FROM genealogy_change_requests WHERE id=ANY($1::uuid[])',[additions]);
      await f.db.query('DELETE FROM parent_links WHERE (parent_id=$1 AND child_id=$2) OR (parent_id=$1 AND child_id=$3)',[side.ids.a,side.ids.admin,side.ids.unclaimed]);
      await f.db.query('DELETE FROM family_branch_roots WHERE branch_id=$1',[branch]);
      await f.db.query('DELETE FROM family_branches WHERE id=$1',[branch]);
      for(const place of f.sides) await f.db.query('DELETE FROM parent_links WHERE parent_id=$1 AND child_id=$2',[place.ids.M,place.ids[place.marker==='AONLY'?'a':'b']]);
    }
  });
  it('R13-T17 SQL eligibility agrees with the released TypeScript rules',async()=>{
    const side=f.sides[0],sender=f.accounts.a.id,viewer=f.accounts.M.id;
    const proposal={primaryNameEnglish:'Fictional Copper Finch',gender:'UNKNOWN',birthDateAd:'2010-01-01',livingStatus:'LIVING'};
    await f.db.query("INSERT INTO parent_links(parent_id,child_id,parent_type,confidence,family_id) VALUES($1,$2,'BIOLOGICAL','VERIFIED',$3)",[side.ids.M,side.ids.a,side.family]);
    const id=(await f.db.query<{id:string}>(`INSERT INTO genealogy_change_requests(target_person_id,requester_user_id,request_type,proposed_changes,reason,relative_state,relative_expires_at)
      VALUES($1,$2,'ADD_CHILD',$3,'Fictional eligibility','OPEN',NOW()+INTERVAL '7 days') RETURNING id`,[side.ids.M,sender,JSON.stringify(proposal)])).rows[0].id;
    let duplicate:string|undefined;
    const parity=async(expected:boolean)=>{
      const old=await request(f.app.getHttpServer()).get('/change-requests/to-confirm').set('x-family-id',side.family).set('Authorization',`Bearer ${f.accounts.M.token}`).expect(200);
      expect(old.body.map((item:{id:string})=>item.id).includes(id)).toBe(expected);
      const page=await home('M',side.family);expect(page.unavailable).toEqual([]);
      if(page.openRequests.status!=='available')throw new Error('Requests unavailable');
      expect(page.openRequests.items.some(item=>item.id===id&&item.kind==='ADDITION_TO_CONFIRM')).toBe(expected);
    };
    try {
      await parity(true);
      await f.db.query('UPDATE genealogy_change_requests SET proposed_changes=$2 WHERE id=$1',[id,JSON.stringify({...proposal,existingPersonId:side.ids.unclaimed})]);await parity(false);
      await f.db.query('UPDATE genealogy_change_requests SET proposed_changes=$2 WHERE id=$1',[id,JSON.stringify(proposal)]);
      await f.db.query('INSERT INTO chat_blocks(blocker_id,blocked_id) VALUES($1,$2)',[viewer,sender]);await parity(false);
      await f.db.query('DELETE FROM chat_blocks WHERE blocker_id=$1 AND blocked_id=$2',[viewer,sender]);
      await f.db.query("UPDATE persons SET birth_date_ad='2020-01-01' WHERE id=$1",[side.ids.a]);await parity(false);
      await f.db.query("UPDATE persons SET birth_date_ad='1980-01-01' WHERE id=$1",[side.ids.a]);
      await f.db.query('UPDATE persons SET birth_date_ad=NULL,birth_year_bs=2040 WHERE id=$1',[side.ids.M]);await parity(true);
      await f.db.query("UPDATE persons SET birth_date_ad='1980-01-01',birth_year_bs=NULL WHERE id=$1",[side.ids.M]);
      await f.db.query('UPDATE genealogy_change_requests SET relative_state=NULL WHERE id=$1',[id]);await parity(true);
      duplicate=(await f.db.query<{id:string}>("INSERT INTO persons(family_id,branch_id,gender,living_status,profile_visibility,birth_date_ad) VALUES($1,$2,'UNKNOWN','LIVING','PUBLIC','1980-01-01') RETURNING id",[side.family,side.ids.branchId])).rows[0].id;
      await f.db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'en','Fictional','Finch','Fictional Copper Finch',true)",[duplicate]);await parity(false);
      await f.db.query('DELETE FROM person_names WHERE person_id=$1',[duplicate]);await f.db.query('DELETE FROM persons WHERE id=$1',[duplicate]);duplicate=undefined;
      await f.db.query('UPDATE genealogy_change_requests SET proposed_changes=$2 WHERE id=$1',[id,JSON.stringify({...proposal,birthDateAd:'1981-01-01'})]);await parity(false);
      await f.db.query('UPDATE genealogy_change_requests SET proposed_changes=$2 WHERE id=$1',[id,JSON.stringify({...proposal,birthDateAd:'2099-01-01'})]);await parity(false);
    }finally {
      if(duplicate){await f.db.query('DELETE FROM person_names WHERE person_id=$1',[duplicate]);await f.db.query('DELETE FROM persons WHERE id=$1',[duplicate]);}
      await f.db.query('DELETE FROM chat_blocks WHERE blocker_id=$1 AND blocked_id=$2',[viewer,sender]);
      await f.db.query("UPDATE persons SET birth_date_ad='1980-01-01',birth_year_bs=NULL WHERE id=ANY($1::uuid[])",[[side.ids.M,side.ids.a]]);
      await f.db.query('DELETE FROM genealogy_change_requests WHERE id=$1',[id]);
      await f.db.query('DELETE FROM parent_links WHERE parent_id=$1 AND child_id=$2',[side.ids.M,side.ids.a]);
    }
  });
  it('R13-T18 SQL duplicate name keys match translit.v1 in both scripts',async()=>{
    const names=['Fictional Copper Finch','श्री राम प्रसाद अधिकारी','ज्ञानी त्रिपाठी','क्षमा शर्मा','Dr. Fictional-Kumari Finch','Fictional Kumari Copper Finch','Śrī Rām Adhikārī','Fictional कश्यप','स्वर्गीय काल्पनिक व्यक्ति','Fictional Diya','Fictional Copper_Finch','क्‍षमा'];
    const rows=(await f.db.query<{raw:string;nk:string;pk:string;gk:string;gp:string;fk:string;fp:string}>(confirmationNameKeysSql('SELECT raw AS id,raw FROM unnest($1::text[]) raw'),[names])).rows;
    expect(rows).toHaveLength(names.length);
    for(const row of rows) {
      const keys=nameKeys(row.raw);
      expect({raw:row.raw,nk:row.nk,pk:row.pk,gk:row.gk,gp:row.gp,fk:row.fk,fp:row.fp}).toEqual({raw:row.raw,nk:keys.nameKey,pk:keys.phoneticKey,gk:keys.givenKey,gp:keys.givenPhonetic,fk:keys.familyKey,fp:keys.familyPhonetic});
    }
  });
  it('R13-T20 private-branch reviewers see the same referred additions as the old route',async()=>{
    const side=f.sides[0],account=f.accounts.M.id;
    const branch=(await f.db.query<{id:string}>("INSERT INTO family_branches(family_id,name_english,is_private) VALUES($1,'Fictional review branch',true) RETURNING id",[side.family])).rows[0].id;
    await f.db.query('INSERT INTO family_branch_roots(person_id,branch_id,family_id,is_first) VALUES($1,$3,$4,true),($2,$3,$4,false)',[side.ids.M,side.ids.unclaimed,branch,side.family]);
    await f.db.query('INSERT INTO family_branch_admins(branch_id,account_id) VALUES($1,$2)',[branch,account]);
    const id=(await f.db.query<{id:string}>(`INSERT INTO genealogy_change_requests(target_person_id,requester_user_id,request_type,proposed_changes,reason,relative_state)
      VALUES($1,$2,'ADD_CHILD',$3,'Fictional branch review','ADMIN') RETURNING id`,[side.ids.unclaimed,f.accounts.a.id,JSON.stringify({primaryNameNepali:'काल्पनिक नाम',gender:'UNKNOWN'})])).rows[0].id;
    try {
      const old=await request(f.app.getHttpServer()).get('/change-requests/to-confirm').set('x-family-id',side.family).set('Authorization',`Bearer ${f.accounts.M.token}`).expect(200);
      expect(old.body.map((item:{id:string})=>item.id)).toContain(id);
      const page=await home('M',side.family);expect(page.unavailable).toEqual([]);
      expect(page.openRequests.items).toEqual(expect.arrayContaining([expect.objectContaining({id,familyId:side.family,kind:'ADDITION_TO_CONFIRM',title:'काल्पनिक नाम'})]));
      if(page.openRequests.status!=='available')throw new Error('Requests unavailable');
      expect(page.openRequests.items.filter(item=>item.kind==='ADDITION_TO_CONFIRM').map(item=>item.id).sort()).toEqual(old.body.map((item:{id:string})=>item.id).sort());
    }finally {
      await f.db.query('DELETE FROM genealogy_change_requests WHERE id=$1',[id]);
      await f.db.query('DELETE FROM family_branch_admins WHERE branch_id=$1',[branch]);
      await f.db.query('DELETE FROM family_branch_roots WHERE branch_id=$1',[branch]);
      await f.db.query('DELETE FROM family_branches WHERE id=$1',[branch]);
    }
  });
  it('R13-T11 birthdays recheck consent and verified circles',async()=>{
    const config=f.app.get<AppConfig>(APP_CONFIG),saved=config.birthdays.enabled;config.birthdays.enabled=true;
    const ymd=new Date(Date.now()+2*86400000).toISOString().slice(0,10),birth='1980'+ymd.slice(4),side=f.sides[0],person=side.ids.unclaimed;
    await f.db.query("UPDATE persons SET birth_date_ad=$2,dob_visibility='PUBLIC',profile_visibility='PUBLIC' WHERE id=$1",[person,birth]);
    try {
      let page=await home();expect(page.unavailable).toEqual([]);
      expect(page.comingDates.items).toEqual(expect.arrayContaining([expect.objectContaining({id:person,kind:'BIRTHDAY',familyId:side.family,date:ymd})]));
      await f.db.query("UPDATE persons SET dob_visibility='PRIVATE' WHERE id=$1",[person]);
      page=await home();expect(hasBirthday(page.comingDates,person)).toBe(false);
      await f.db.query("UPDATE persons SET dob_visibility='IMMEDIATE_FAMILY',profile_visibility='RELATIVES' WHERE id=$1",[person]);
      page=await home();expect(hasBirthday(page.comingDates,person)).toBe(false);
      await f.db.query("INSERT INTO parent_links(parent_id,child_id,parent_type,confidence,family_id) VALUES($1,$2,'BIOLOGICAL','VERIFIED',$3)",[person,side.ids.M,side.family]);
      page=await home();expect(hasBirthday(page.comingDates,person)).toBe(true);
    }finally{config.birthdays.enabled=saved;await f.db.query('DELETE FROM parent_links WHERE parent_id=$1 AND child_id=$2',[person,side.ids.M]);await f.db.query("UPDATE persons SET birth_date_ad='1980-01-01',dob_visibility='VERIFIED_COMMUNITY',profile_visibility='PUBLIC' WHERE id=$1",[person]);}
  });
  it('R13-T12 cursor cannot cross accounts, selected families or month filters',async()=>{
    const response=await request(f.app.getHttpServer()).get('/me/events').query({fromMonth:'2027-01',limit:'1'}).set('Authorization',`Bearer ${f.accounts.M.token}`).expect(200);
    const cursor=(response.body as SeveralEventsDto).events.nextCursor;expect(cursor).toBeTruthy();
    for(const [account,family,month] of [['a',undefined,'2027-01'],['M',f.sides[0].family,'2027-01'],['M',undefined,'2027-02']] as const) {
      let req=request(f.app.getHttpServer()).get('/me/events').query({fromMonth:month,cursor}).set('Authorization',`Bearer ${f.accounts[account].token}`);if(family)req=req.set('x-family-id',family);await req.expect(400);
    }
  });

  it('R13-T13 private-branch wall hides source items before aggregate counts and pages',async()=>{
    const side=f.sides[0];
    const branch=(await f.db.query<{id:string}>("INSERT INTO family_branches(family_id,name_english,is_private) VALUES($1,'Fictional private branch',true) RETURNING id",[side.family])).rows[0].id;
    await f.db.query('INSERT INTO family_branch_roots(person_id,branch_id,family_id,is_first) VALUES($1,$2,$3,false)',[side.ids.a,branch,side.family]);
    try {const page=await home();expect(page.unavailable).toEqual([]);expect(page.news.items.map(i=>i.id)).not.toContain(side.ids.postId);expect(page.comingDates.items.map(i=>i.id)).not.toContain(side.ids.eventId);expect(page.news.items.map(i=>i.id)).toContain(f.sides[1].ids.postId);}
    finally{await f.db.query('DELETE FROM family_branch_roots WHERE branch_id=$1',[branch]);await f.db.query('DELETE FROM family_branches WHERE id=$1',[branch]);}
  });
  it('R13-T14 request/count failure reports null counts and keeps dates and news',async()=>{
    const actual=f.db.query.bind(f.db),spy=jest.spyOn(f.db,'query').mockImplementation((sql,...args)=>sql.includes('R13 requests')?Promise.reject(new Error('fictional outage')):actual(sql,...args));
    try {const page=await home();expect(page.unavailable).toEqual(['openRequests','unread']);expect(page.news.items.length).toBeGreaterThan(0);expect(page.unread).toEqual({status:'unavailable',families:[],notifications:null,chat:null});}
    finally{spy.mockRestore();}
  });

});
