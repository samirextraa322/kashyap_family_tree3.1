import { EventEmitter } from 'events';
import type { Request, Response } from 'express';
import type { Pool, PoolClient } from 'pg';
import { DatabaseService } from '../src/database/database.service';
import { requestQueryBudget } from '../src/database/request-query-budget';
import { tripProbe } from './support/trip-probe';
import { NotificationInboxService } from '../src/modules/notifications/notification-inbox.service';
import { CalendarService } from '../src/modules/calendar/calendar.service';
import type { CalendarEventDetailDto } from '@kashyap/contracts';
import * as direct from '../src/modules/chat/direct-chat-safety';
import * as community from '../src/modules/community/community-notice-eligibility';
import * as wall from '../src/database/repositories/branch-wall';
import * as calendar from '../src/modules/calendar/calendar-eligibility';
import * as requests from '../src/modules/notifications/request-notices';
import * as joined from '../src/modules/notifications/relative-joined-notices';
import * as asking from '../src/modules/notifications/asking-notices';

const bounded = <T>(run: () => Promise<T>) => new Promise<T>((resolve, reject) =>
  requestQueryBudget({path:'/notifications',method:'GET'} as Request, {} as Response,
    () => { run().then(resolve, reject); }));

describe('DEPTH-62 physical trips', () => {
  afterEach(() => {jest.useRealTimers();jest.restoreAllMocks();});
  function fixture() {
    const pool = new EventEmitter();
    const clients = Array.from({length:2}, () => {
      const client = {query: jest.fn(async () => ({rows:[]})), release: () => pool.emit('release', undefined, client)};
      return client;
    });
    let next = 0;
    Object.assign(pool, {connect: async () => {
      const client = clients[next++ % clients.length];
      pool.emit('acquire', client);
      return client;
    }});
    const db = new DatabaseService(); Object.assign(db, {pool});
    return {pool: pool as unknown as Pool, clients, db};
  }
  it('distinguishes serial depth from equal statement counts under the two-connection cap', async () => {
    jest.useFakeTimers();
    const {pool, db} = fixture();
    // Warm both physical connections outside the measurement.
    await bounded(async () => {const clients = await Promise.all([db.getClient(),db.getClient()]);clients.forEach(c=>c.release());});
    const probe = tripProbe(pool);
    try {
      const serial = probe.measure(() => bounded(async () => {for(let i=0;i<4;i++)await db.query('SELECT 1');}));
      await jest.runAllTimersAsync();
      expect(await serial).toMatchObject({elapsedMs:80,calls:4,maximum:1});
      const parallel = probe.measure(() => bounded(async () => {await Promise.all(Array.from({length:4},()=>db.query('SELECT 1')));}));
      await jest.runAllTimersAsync();
      expect(await parallel).toMatchObject({elapsedMs:40,calls:4,maximum:2});
      expect(probe.snapshot().active).toBe(0);
    } finally {probe.stop();}
  });
  it('counts exactly one client.query per warm statement; only cold checkout adds a SET', async () => {
    jest.useFakeTimers();
    const {pool, clients, db} = fixture(); const probe = tripProbe(pool);
    const queries = clients.map(c=>c.query);
    try {
      const cold = probe.measure(() => bounded(async () => {await db.query('SELECT 1');await db.query('SELECT 2');}));
      await jest.runAllTimersAsync();
      expect(await cold).toMatchObject({calls:4,elapsedMs:80});
      const warm = probe.measure(() => bounded(async () => {await db.query('SELECT 1');await db.query('SELECT 2');}));
      await jest.runAllTimersAsync();
      expect(await warm).toMatchObject({calls:2,elapsedMs:40});
      expect(clients.map(c=>c.query)).toEqual(queries);
      expect(queries.flatMap(q=>q.mock.calls)).toHaveLength(6);
    } finally {probe.stop();}
  });
  it('restores physical methods after rejection and counts transaction control', async () => {
    jest.useFakeTimers();
    const {pool, clients, db} = fixture(); const probe = tripProbe(pool);
    const query = clients[0].query;
    const failure = new Error('fictional failure'); query.mockRejectedValueOnce(failure as never);
    try {
      const failed = expect(db.query('SELECT 1')).rejects.toBe(failure);
      await jest.runAllTimersAsync(); await failed;
      expect(clients[0].query).toBe(query);
      const run = probe.measure(()=>db.transaction(async (client: PoolClient)=>{await client.query('SELECT 2');}));
      await jest.runAllTimersAsync();
      expect(await run).toMatchObject({calls:3,elapsedMs:60});
      expect(probe.snapshot().active).toBe(0);
    } finally {probe.stop();}
  });

  it('30 event/chat notices share one names/revisions trip after the list and preserve wording', async () => {
    jest.spyOn(direct, 'eligibleDirectConversationIds').mockResolvedValue([]);
    jest.spyOn(community, 'postAnswers').mockResolvedValue(new Map());
    jest.spyOn(wall, 'branchHidden').mockResolvedValue({accounts:[],persons:[]});
    jest.spyOn(calendar, 'syncLateClaimerCalendarInbox').mockResolvedValue();
    jest.spyOn(requests, 'requestNotices').mockResolvedValue(new Map());
    jest.spyOn(joined, 'relativeJoinedTexts').mockResolvedValue(new Map());
    jest.spyOn(asking, 'askingNotices').mockResolvedValue(new Map());
    const viewer='62000000-0000-4000-8000-000000000001',host='62000000-0000-4000-8000-000000000002';
    const names=[{id:host,person:{},name:'Fictional Host',name_ne:null,name_en:'Fictional Host'}];
    const events=[{id:host,version:1,host_user_id:host,reason:null,revisions:[]}];
    const page=Array.from({length:30},(_,i)=>({id:String(i),category:i%2?'CHAT':'EVENT',
      action:i%2?'CHAT_MESSAGE_CREATED':'CALENDAR_EVENT_UPDATED',message:'Fictional notice',
      ...(i%2?{chat:{type:'DIRECT'},chat_sender_id:host}:{calendar_event_id:host,event_actor_id:host}),unread_count:0}));
    const query=jest.fn(async(sql:string)=>({rows:sql.includes('unread_count')?page
      :sql.includes(' AS names,')?[{names,events}]:sql.includes('json_build_object(\'id\',person.id')?names:events}));
    const result=await new NotificationInboxService({query} as unknown as DatabaseService).list(viewer,'30');
    expect(query).toHaveBeenCalledTimes(2);
    expect(result.items).toHaveLength(30);
    expect(result.items[0].messageEn).toBe('Fictional Host changed this event.');
    expect(result.items[1].subjectEn).toBe('Fictional Host');
    expect(query.mock.calls[1][0]).toContain('json_agg(n)');
    expect(query.mock.calls[1][0]).toContain('json_agg(e)');
  });

  it('calendar inviter rendering combines host and reader identities in one trip without broadening names', async () => {
    const query=jest.fn(async(sql:string)=>({rows:sql.includes('FROM person_names')
      ?[{person_id:'visible-person',language:'en',full_name:'Fictional Host'}]
      :sql.includes('u.id=ANY')?[{id:'host',person_id:'visible-person',reader_person_id:'reader-person'},
        {id:'hidden-host',person_id:'hidden-person',reader_person_id:'reader-person'}]:[{person_id:'reader-person'}]}));
    const namesShownTo=jest.fn(async()=>new Set(['visible-person']));
    const service=new CalendarService({query} as unknown as DatabaseService,{} as never,{namesShownTo} as never,{} as never);
    const events=[{id:'event',createdByUserId:'host'},{id:'hidden-event',createdByUserId:'hidden-host'}] as CalendarEventDetailDto[];
    const render=service as unknown as {withInviters(events:CalendarEventDetailDto[],actor:{id:string;roles:string[]}):Promise<CalendarEventDetailDto[]>};
    const result=await render.withInviters(events,{id:'reader',roles:[]});
    expect(query).toHaveBeenCalledTimes(2); // identities, then authorized names
    expect(namesShownTo).toHaveBeenCalledWith({userId:'reader',personId:'reader-person',roles:[]},['visible-person','hidden-person'],expect.anything());
    expect(JSON.stringify(result)).toBe(JSON.stringify([
      {...events[0],invitedBy:{nameEnglish:'Fictional Host'}},events[1],
    ]));
    expect(query.mock.calls[0][0]).toContain('reader_person_id');
  });

  it('remembrance reads the fresh branch wall while circles are pending, and still omits hidden names', async () => {
    let finish!:()=>void;
    const pending=new Promise<void>(resolve=>{finish=resolve;});
    const forPerson=jest.fn(async()=>{await pending;return {seen:new Set(['visible','hidden'])};});
    const hidden=jest.spyOn(wall,'branchHidden').mockResolvedValue({accounts:[],persons:['hidden']});
    const query=jest.fn(async(sql:string)=>({rows:sql.includes('FROM person_names')
      ?[{person_id:'visible',language:'en',full_name:'Fictional Person'}]:[{person_id:'reader-person'}]}));
    const service=new NotificationInboxService({query} as unknown as DatabaseService,undefined,{forPerson} as never);
    const render=service as unknown as {remembranceNames(userId:string,ids:string[]):Promise<Map<string,unknown>>};
    const result=render.remembranceNames('reader',['visible','hidden']);
    try {
      for(let i=0;i<10;i++)await Promise.resolve();
      expect(forPerson).toHaveBeenCalledWith('reader-person',true);
      expect(hidden).toHaveBeenCalledTimes(1);
    } finally {finish();await result;}
    expect([...(await result).keys()]).toEqual(['visible']);
    expect(query).toHaveBeenLastCalledWith(expect.stringContaining('FROM person_names'),[['visible']]);
  });
});
