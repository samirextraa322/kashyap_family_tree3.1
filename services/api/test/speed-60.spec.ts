import { mkdtempSync, writeFileSync, rmSync } from 'fs';
import { tmpdir } from 'os';
import { join } from 'path';
import { AuditAction } from '@kashyap/contracts';
import { DatabaseService } from '../src/database/database.service';
import { MigrationService } from '../src/database/migration.service';
import { AuditRepository } from '../src/database/repositories/audit.repository';
import { NotificationInboxService } from '../src/modules/notifications/notification-inbox.service';
import * as names from '../src/common/names/member-names';
import * as direct from '../src/modules/chat/direct-chat-safety';
import * as community from '../src/modules/community/community-notice-eligibility';
import * as wall from '../src/database/repositories/branch-wall';
import * as calendar from '../src/modules/calendar/calendar-eligibility';
import * as requests from '../src/modules/notifications/request-notices';
import * as joined from '../src/modules/notifications/relative-joined-notices';
const actor = '00000000-0000-4000-8000-000000000001';
describe('SPEED-60 sequential round trips', () => {
  afterEach(() => jest.restoreAllMocks());
  it('batches chat and event names and starts independent detail lanes before requests settle', async () => {
    jest.spyOn(direct, 'eligibleDirectConversationIds').mockResolvedValue([]);
    jest.spyOn(community, 'postAnswers').mockResolvedValue(new Map());
    jest.spyOn(wall, 'branchHidden').mockResolvedValue({accounts:[],persons:[]} as Awaited<ReturnType<typeof wall.branchHidden>>);
    jest.spyOn(calendar, 'syncLateClaimerCalendarInbox').mockResolvedValue();
    const memberNames = jest.spyOn(names, 'memberNames').mockResolvedValue(new Map());
    let finish!: () => void;
    const pending = new Promise<void>(resolve => { finish = resolve; });
    jest.spyOn(requests, 'requestNotices').mockImplementation(async () => { await pending; return new Map(); });
    const relative = jest.spyOn(joined, 'relativeJoinedTexts').mockResolvedValue(new Map());
    const query = jest.fn(async (sql: string) => ({ rows: sql.includes('count(DISTINCT') ? [{count:0}] : [
      {id:'event',category:'EVENT',action:'CALENDAR_EVENT_CREATED',event_actor_id:'event-actor',message:'Fictional event'},
      {id:'chat',category:'CHAT',action:'CHAT_MESSAGE_CREATED',chat:{type:'DIRECT'},chat_sender_id:'chat-actor',message:'Fictional message'},
    ] }));
    const result = new NotificationInboxService({query} as unknown as DatabaseService).list(actor);
    try {
      for (let i=0;i<20;i++) await Promise.resolve();
      expect(memberNames).toHaveBeenCalledTimes(1);
      expect(memberNames.mock.calls[0][1]).toEqual(['event-actor','chat-actor']);
      expect(relative).toHaveBeenCalledTimes(1);
    } finally { finish(); await result; }
  });
  it('batches a full page of event updates instead of two sequential statements per notice', async () => {
    jest.spyOn(direct, 'eligibleDirectConversationIds').mockResolvedValue([]);
    jest.spyOn(community, 'postAnswers').mockResolvedValue(new Map());
    jest.spyOn(wall, 'branchHidden').mockResolvedValue({accounts:[],persons:[]});
    jest.spyOn(calendar, 'syncLateClaimerCalendarInbox').mockResolvedValue();
    jest.spyOn(names, 'memberNames').mockResolvedValue(new Map());
    const page = Array.from({length:50},(_,i)=>({id:String(i),calendar_event_id:actor,category:'EVENT',action:'CALENDAR_EVENT_UPDATED',message:'Fictional update'}));
    const event = {id:actor,version:1,host_user_id:actor,reason:null,revisions:[]};
    const query = jest.fn(async (sql:string) => ({rows:
      sql.includes('count(DISTINCT') ? [{count:0}] : sql.includes('SELECT n.id,n.outbox_id') ? page :
      sql.includes('FROM calendar_event_revisions WHERE') ? [] : [event]}));
    const body = await new NotificationInboxService({query} as unknown as DatabaseService).list(actor,'50');
    expect(body.items).toHaveLength(50);
    expect(query).toHaveBeenCalledTimes(3); // Page, unread count, one revision batch.
  });
  it.each([null, '127.0.0.1'])('normalizes IP %s with the chain head after locking, including an empty chain', async ip => {
    const query = jest.fn(async (sql: string, params?: unknown[]) => {
      if (sql.includes('FROM (SELECT 1) anchor')) return {rows:[{current_record_hash:null,ip}]};
      if (sql.includes('SELECT host')) return {rows:[{ip}]};
      if (sql.includes('INSERT INTO audit_logs')) return {rows:[{prev_record_hash:params?.[10],ip_address:params?.[3]}]};
      return {rows:[]};
    });
    const repo = new AuditRepository({query} as unknown as DatabaseService);
    const record = await repo.appendAuditLog(AuditAction.LOGIN,'test',actor,undefined,undefined,undefined,undefined,ip ?? undefined,undefined,{query} as never);
    expect(query).toHaveBeenCalledTimes(3);
    expect(query.mock.calls[0][0]).toContain('pg_advisory_xact_lock');
    expect(query.mock.calls[1][0]).toContain('host($1::inet)');
    expect(record.prev_record_hash).toBe('0'.repeat(64));
    expect(record.ip_address).toBe(ip);
  });
  it('runs migration 176 outside BEGIN and retries an interrupted concurrent build before recording success', async () => {
    const dir = mkdtempSync(join(tmpdir(),'speed60-'));
    writeFileSync(join(dir,'176_calendar_notice_lookup.sql'),'CREATE INDEX CONCURRENTLY idx_audit_outbox_calendar_notice ON audit_outbox(entity_id);');
    let fail = true;
    const statements: string[] = [];
    const query = jest.fn(async (sql: string) => {
      statements.push(sql);
      if (sql.startsWith('CREATE INDEX') && fail) { fail=false; throw new Error('Fictional interrupted build'); }
      return {rows:[]};
    });
    const release = jest.fn();
    const service = new MigrationService({getIsMemoryDb:()=>false,getClient:async()=>({query,release})} as unknown as DatabaseService);
    jest.spyOn(service as unknown as {resolveMigrationsDir:()=>string},'resolveMigrationsDir').mockReturnValue(dir);
    try {
      await expect(service.runMigrations()).rejects.toThrow('Fictional interrupted build');
      expect(statements.some(sql=>sql.startsWith('INSERT INTO schema_migrations'))).toBe(false);
      await service.runMigrations();
      expect(statements).not.toContain('BEGIN');
      expect(statements.filter(sql=>sql.startsWith('DROP INDEX CONCURRENTLY'))).toHaveLength(2);
      expect(statements.filter(sql=>sql.startsWith('INSERT INTO schema_migrations'))).toHaveLength(1);
      expect(release).toHaveBeenCalledTimes(2);
    } finally { rmSync(dir,{recursive:true,force:true}); }
  });
});

import { eventNoticeDetail, eventNoticeDetails } from '../src/modules/calendar';
import type { SqlQueryExecutor } from '../src/modules/calendar/calendar-late-claimer';
describe('SPEED-60 event detail batch', () => {
  it('renders 50 updated/cancelled notices in one statement with the legacy text and invitation rules', async () => {
    const revisions = [
      {version:1,starts_at:'2030-01-01T10:00:00Z',location:'Fictional A',scope:'INVITED',invited:false},
      {version:2,starts_at:'2030-01-01T11:00:00Z',location:'Fictional B',scope:'INVITED',invited:true},
      {version:3,starts_at:'2030-01-01T12:00:00Z',location:'Fictional C',scope:'INVITED',invited:true},
    ];
    const events = [
      {id:actor,version:3,host_user_id:'fictional-host',reason:' Fictional cancellation ',revisions},
      {id:'00000000-0000-4000-8000-000000000002',version:2,host_user_id:'fictional-host',reason:null,revisions:revisions.slice(0,2)},
    ];
    const query = jest.fn(async (sql:string, params?:unknown[]) => {
      if (sql.includes('json_agg')) return {rows:events};
      const event = events.find(e=>e.id===params?.[0]);
      return {rows:sql.includes('FROM calendar_event_revisions') ? event?.revisions ?? [] : event ? [event] : []};
    });
    const db = {query} as unknown as SqlQueryExecutor;
    const notices = Array.from({length:50},(_,i)=>({id:String(i),eventId:events[i%2].id,action:i%3===0?'CALENDAR_EVENT_CANCELLED':'CALENDAR_EVENT_UPDATED'}));
    const batch = await eventNoticeDetails(db,notices,'fictional-viewer');
    expect(query).toHaveBeenCalledTimes(1);
    for (const notice of notices) {
      const legacy = await eventNoticeDetail(db,notice.eventId,'fictional-viewer',notice.action);
      expect(batch.get(notice.id) ?? null).toEqual(legacy);
    }
    expect(batch.get('1')).toBeUndefined(); // Not invited to the prior version.
    expect(batch.get('2')?.en).toContain('Fictional B');
    query.mockClear();
    expect(await eventNoticeDetails(db,[],'fictional-viewer')).toEqual(new Map());
    expect(query).not.toHaveBeenCalled();
  });
});
