import * as request from 'supertest';
import { twoFamilyFixture, TwoFamilyFixture } from './support/two-family-fixture';
import { APP_CONFIG, AppConfig } from '../src/platform/config/app-config';
import { SeveralFeedService } from '../src/modules/several-feed/several-feed.service';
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
          expect(response.body).toEqual({...unknown.body,message:`Cannot GET ${path}`});
        }
      }
    }finally{config.severalFamilies.enabled=saved;}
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
