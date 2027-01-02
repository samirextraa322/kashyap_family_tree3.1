import * as eligibility from '../src/modules/calendar/calendar-eligibility';
import { FamilyCirclesService, viewerCircleDataSql, viewerCircles, type ViewerCircleData } from '../src/modules/genealogy';
import { syncLateClaimerRemindersWithVisibility } from '../src/modules/calendar/calendar-late-claimer';
import { loadCalendarPage } from '../src/modules/calendar/calendar-page';
import { LivingStatus, PrivacyVisibility, Role } from '@kashyap/contracts';
import type { AuthenticatedUser } from '../src/modules/auth';
import { CalendarService } from '../src/modules/calendar/calendar.service';
import { CalendarAudienceService } from '../src/modules/calendar/calendar-audience.service';
import { CalendarDeliveryService } from '../src/modules/calendar/calendar-delivery.service';
import { ApplicationSettingsService } from '../src/modules/application-settings';
import { DatabaseService } from '../src/database/database.service';

const actor:AuthenticatedUser={id:'00000000-0000-4000-8000-000000000011',roles:[Role.VERIFIED_MEMBER],
  phoneNumber:'',branchIds:[],roleAssignments:[],sessionId:''};
const host='00000000-0000-4000-8000-000000000012';

function fixture(size:number,tripMs=0,named=false) {
  let active=0,maximum=0;
  const waiting:Array<()=>void>=[];
  const events=Array.from({length:size},(_,i)=>({
    id:`00000000-0000-4000-8000-${String(i+100).padStart(12,'0')}`,title:`Fictional event ${i}`,
    host_user_id:host,event_type:'GENERAL_EVENT',audience_scope:'PUBLIC',lifecycle_state:'ACTIVE',
    recurrence_rule_id:null,starts_at:null,date_bs:null,created_at:new Date('2026-01-01T00:00:00Z'),
    updated_at:new Date('2026-01-01T00:00:00Z'),version:1,reminder_offsets:[],
  }));
  const calls:Array<{sql:string;params:unknown[]|undefined}>=[];
  const query=jest.fn(async(sql:string,params?:unknown[])=>{
    calls.push({sql,params});
    if(tripMs){
      if(active===2)await new Promise<void>(resolve=>waiting.push(resolve));
      active++;maximum=Math.max(maximum,active);
      await new Promise(resolve=>setTimeout(resolve,tripMs));
      active--;waiting.shift()?.();
    }
    if(sql.startsWith('WITH events AS MATERIALIZED'))return {rows:[{
      details:events.map(e=>({id:e.id,invitation:{rsvp_status:'GOING',party_size:2,proxy_by:null},can_manage:false,
        selection:null,counts:null,proxies:null,invited_ids:null})),
      candidates:[],viewer:null,hosts:named?[{id:host,person_id:host}]:[],people:[],
      names:named?[{person_id:host,language:'en',full_name:'Fictional Host'}]:[],behind:{accounts:[],persons:[]},
      proxy_circles:{links:[],subjects:[]},name_circles:{links:[],subjects:[]},
    }]};
    if(sql.includes('ORDER BY COALESCE(e.starts_at::text'))return {rows:events};
    if(sql.includes('FROM application_settings'))return {rows:[]};
    if(sql.includes('SELECT i.rsvp_status,i.party_size,i.proxy_by'))return {rows:[{rsvp_status:'GOING',party_size:2,proxy_by:null}]};
    return {rows:[]};
  });
  const db={query} as unknown as DatabaseService;
  const settings={familyReach:async()=>{
    await query('SELECT setting_key,value FROM application_settings');
    return {relativesGenerations:3,lineGenerations:null};
  }} as unknown as ApplicationSettingsService;
  const audiences={namesShownIn:()=>new Set(named?[host]:[]),namesShownTo:async()=>new Set()} as unknown as CalendarAudienceService;
  const service=new CalendarService(db,{} as CalendarDeliveryService,audiences,settings);
  return {service,calls,events,query,maximum:()=>maximum};
}

describe('DEPTH-62 calendar page bulk reads',()=>{
  it('a refusal before the first question leaves no failure that nobody handles (it would stop the server)',async()=>{
    const {service}=fixture(1);
    const unheard:unknown[]=[];const listen=(error:unknown)=>{unheard.push(error);};
    process.on('unhandledRejection',listen);
    const refused=jest.spyOn(eligibility,'recurrenceVisibility').mockImplementation(()=>{throw new Error('FAMILY_NOT_CHOSEN');});
    Reflect.set(service,'settings',{familyReach:async()=>{throw new Error('FAMILY_NOT_CHOSEN');}});
    try{
      await expect(service.listEvents(actor)).rejects.toThrow('FAMILY_NOT_CHOSEN');
      await expect(service.browseEvents(actor)).rejects.toThrow('FAMILY_NOT_CHOSEN');
      await expect(service.periodEvents(actor,{source:'AD',view:'DAY',date:'2027-01-01'})).rejects.toThrow('FAMILY_NOT_CHOSEN');
      await new Promise(resolve=>setTimeout(resolve,20));
      expect(unheard).toEqual([]);
    }finally{refused.mockRestore();process.removeListener('unhandledRejection',listen);}
  });
  it('DEPTH-62: five and forty events use five statements and the same single uuid-array projection',async()=>{
    for(const size of [5,40]){
      const {service,calls,events}=fixture(size);
      const result=await service.listEvents(actor);
      expect(result).toHaveLength(size);
      expect(result.map(e=>e.id)).toEqual(events.map(e=>e.id));
      expect(result.every(e=>e.myRsvp==='GOING'&&e.myPartySize===2&&!e.canManage)).toBe(true);
      expect(calls).toHaveLength(5);
      const bulk=calls.filter(c=>c.sql.startsWith('WITH events AS MATERIALIZED'));
      expect(bulk).toHaveLength(1);
      expect(bulk[0].params?.[0]).toEqual(events.map(e=>e.id));
      expect(bulk[0].sql).toContain('e.id=ANY($1::uuid[])');
    }
  });

  it('DEPTH-62: five trips finish in three waves with two connections for both page sizes',async()=>{
    jest.useFakeTimers();
    try{
      for(const size of [5,40]){
        const {service,calls,maximum}=fixture(size,60);
        const start=Date.now(),result=service.listEvents(actor);
        await jest.runAllTimersAsync();
        expect(await result).toHaveLength(size);
        expect(calls).toHaveLength(5);
        expect(maximum()).toBe(2);
        expect(Date.now()-start).toBe(3*60);
        const http=fixture(size,60),requestStart=Date.now();
        const request=(async()=>{await http.query('SELECT authenticated reader');return http.service.listEvents(actor);})();
        await jest.runAllTimersAsync();
        expect(await request).toHaveLength(size);
        expect(http.calls).toHaveLength(6);
        expect(Date.now()-requestStart).toBe(4*60);
      }
    }finally{jest.useRealTimers();}
  });

  it('DEPTH-62: JSON projections retain native count/proxy key order and nameless proxy fallback',async()=>{
    const person='00000000-0000-4000-8000-000000000030';
    const db={query:async()=>({rows:[{
      details:[{id:'event',can_manage:true,invitation:null,selection:null,
        counts:{awaiting:4,declined:3,going:1,maybe:2},
        proxies:[{byPersonId:person,personId:'guest',proxyBy:host,proxyByName:'Fictional Host',response:'GOING',userId:null}],
        invited_ids:[{invited_user_id:null},{invited_user_id:actor.id}]}],
      people:[{id:person,branch_id:null,living_status:LivingStatus.LIVING,is_archived:false,is_minor_protected:false,
        profile_visibility:PrivacyVisibility.PUBLIC,claimed_user_id:host,birth_date_ad:null,birth_date_bs:null,birth_year_bs:2040}],
      candidates:[],viewer:null,hosts:[],names:[],behind:{accounts:[],persons:[]},
      proxy_circles:{links:[],subjects:[]},name_circles:{links:[],subjects:[]},
    }]})} as unknown as DatabaseService;
    const audiences={namesShownIn:()=>new Set([person])} as unknown as CalendarAudienceService;
    const page=await loadCalendarPage(db,['event'],actor,audiences,{relativesGenerations:3,lineGenerations:null},false);
    const detail=page.details.get('event')!;
    expect(JSON.stringify(detail.counts)).toBe('{"going":1,"maybe":2,"declined":3,"awaiting":4}');
    expect(JSON.stringify(detail.proxies)).toBe(JSON.stringify([{
      personId:'guest',userId:null,response:'GOING',proxyBy:host,proxyByName:'Fictional Host',
    }]));
    expect(detail.invitedUserIds).toEqual([actor.id]);
    expect(page.proxy.names.get(person)).toEqual({displayName:'Member',displayNameNepali:null,displayNameEnglish:null});
  });

  it('DEPTH-62: page reminder catch-up contains both unchanged scalar inserts with the same parameters',async()=>{
    const calls:Array<{sql:string;params:unknown[]}>=[];
    const executor={query:async(sql:string,params:unknown[])=>{calls.push({sql,params});return {rows:[]};}};
    const now=new Date('2027-01-01T00:00:00Z');
    await syncLateClaimerRemindersWithVisibility(executor,'canonical_visibility',actor.id,{now});
    expect(calls).toHaveLength(2);
    const native=[...calls];calls.length=0;
    await syncLateClaimerRemindersWithVisibility(executor,'canonical_visibility',actor.id,{now,combineStatements:true});
    expect(calls).toHaveLength(1);
    expect(calls[0].sql).toContain(native[0].sql+' RETURNING event_id');
    expect(calls[0].sql).toContain(native[1].sql.replace(/\$2\b/g,'$3'));
    expect(calls[0].params).toEqual(native[0].params);
  });

  it('DEPTH-62: bulk circles use the native classifier and leave caller parameter references intact',async()=>{
    const data:ViewerCircleData={links:[{kind:'P',a:'parent',b:'child'}],subjects:[
      {id:'parent',profile_visibility:'PUBLIC',deceased:false,living_minor:false,show_in_family_line:true},
      {id:'child',profile_visibility:'PUBLIC',deceased:false,living_minor:false,show_in_family_line:true},
    ]};
    // TRIPS-99: forPerson reads through this same bulk statement now (one trip instead of two).
    // TRIPS-103: the two reach settings come back in that statement too.
    const rows=[{setting_key:'visibility.relatives_generations',value:3},{setting_key:'visibility.family_line_generations',value:12}];
    const db={query:async()=>({rows:[{...data,reach:rows}]})} as unknown as DatabaseService;
    const reach={relativesGenerations:3,lineGenerations:12};
    const service=new FamilyCirclesService(db,{} as ApplicationSettingsService);
    for(const verified of [false,true])expect(viewerCircles('parent',verified,reach,data)).toEqual(await service.forPerson('parent',verified));
    const sql=viewerCircleDataSql('v.person_id','v.verified','$3::int','$4::int');
    expect(sql).toContain('COALESCE($4::int,40)');
    expect(sql).not.toContain('v.verified::int');
  });

  it('DEPTH-62: device time precedes inviter names in the original serialized field order',async()=>{
    const {service,events}=fixture(1,0,true);
    Object.assign(events[0],{starts_at:'2027-01-02T00:00:00Z'});
    const [event]=await service.listEvents(actor,{tz:'Europe/London'});
    expect(event.invitedBy).toEqual({nameEnglish:'Fictional Host'});
    const keys=Object.keys(event);
    expect(keys.indexOf('deviceLocal')).toBeGreaterThan(-1);
    expect(keys.indexOf('deviceLocal')).toBeLessThan(keys.indexOf('invitedBy'));
  });

  it('DEPTH-62: list and preparation failures propagate while all started promises are observed',async()=>{
    const {service}=fixture(5);
    const settings=Reflect.get(service,'settings') as ApplicationSettingsService;
    jest.spyOn(settings,'familyReach').mockRejectedValueOnce(new Error('settings unavailable'));
    await expect(service.listEvents(actor)).rejects.toThrow('settings unavailable');
  });
});
