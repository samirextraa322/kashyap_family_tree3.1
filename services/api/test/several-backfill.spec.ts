import { SeveralBackfillService, severalBackfillFiles } from '../src/database/several-backfill.service';
import { DatabaseService } from '../src/database/database.service';
import { AppConfig, severalFamiliesEnabled } from '../src/platform/config/app-config';
import { Logger } from '@nestjs/common';
import { Request, Response } from 'express';
import { CapabilitiesController } from '../src/modules/capabilities/capabilities.controller';
import { registerFamilySqlPolicy, familySqlScopeEnabled } from '../src/common/family/request-place';
import { readFileSync } from 'fs';
import { resolve } from 'path';

function fixture() {
  const config = { severalFamilies: { enabled: true, backfillsReady: false } } as AppConfig;
  const query = jest.fn(async (_sql: string, _params?: unknown[]): Promise<{rows: object[]; rowCount: number}> => ({ rows: [], rowCount: 0 }));
  const release = jest.fn();
  const db = { getClient: async () => ({ query, release }), getIsMemoryDb: () => false } as unknown as DatabaseService;
  const service = new SeveralBackfillService(db, config);
  return {config, query, release, service};
}

describe('SEVERAL hosted background preparation', () => {
  afterEach(() => { jest.restoreAllMocks(); jest.useRealTimers(); });
  it('holds the flag off until every shipped content hash is complete', async () => {
    const f = fixture();
    expect(severalFamiliesEnabled(f.config)).toBe(false);
    f.query.mockImplementation(async sql => ({ rows: sql.startsWith('SELECT name') ? severalBackfillFiles().map(file => ({name: file.name, content_hash: file.hash, completed_at: 'done'})) : [], rowCount: 0 }));
    expect(await f.service.tick()).toBe(true);
    expect(severalFamiliesEnabled(f.config)).toBe(true);
    expect(f.query.mock.calls.filter(([sql]) => sql.startsWith('SELECT'))).toHaveLength(1);
    expect(f.release).toHaveBeenCalledWith(undefined);
  });
  it('manifest cannot override or reset runner time limits', () => {
    expect(severalBackfillFiles().flatMap(file => file.statements).some(sql => /^(SET|RESET)\b/.test(sql))).toBe(false);
  });
  it('174 infers every released notice source without waiting for recipient insertion', () => {
    const sql = readFileSync(resolve(__dirname, '../../../database/migrations/174_background_backfill_files.sql'), 'utf8');
    for (const source of ['calendar_events', 'birthday_occurrences', 'chat_messages', 'shraddha_days']) expect(sql).toContain('FROM ' + source);
    expect(sql).toContain('FROM persons WHERE id=source_id');
  });
  it('yields after one batch, explicitly unlocks and restores pooled session limits', async () => {
    const f = fixture();
    f.query.mockImplementation(async sql => ({rows: sql.includes('pg_try_advisory_lock') ? [{locked:true}] : [], rowCount:500}));
    await f.service.tick();
    const statements = f.query.mock.calls.map(([sql]) => sql);
    expect(statements.filter(sql => sql.startsWith('WITH'))).toHaveLength(1);
    expect(statements).toContain('SELECT pg_advisory_unlock($1)');
    expect(statements.slice(-2)).toEqual(['RESET lock_timeout', 'RESET statement_timeout']);
    expect(f.release).toHaveBeenCalledWith(undefined);
    expect(statements.some(sql => sql.startsWith('INSERT'))).toBe(false);
  });
  it('checks for remaining rows before a second scan and resets limits before checkpoint', async () => {
    const f = fixture();
    f.query.mockImplementation(async sql => ({rows: sql.includes('pg_try_advisory_lock') ? [{locked:true}] : sql.startsWith('SELECT EXISTS') ? [{remaining:false}] : [], rowCount:0}));
    await f.service.tick();
    const statements = f.query.mock.calls.map(([sql]) => sql);
    expect(statements.filter(sql => sql.startsWith('WITH'))).toHaveLength(1);
    expect(statements.some(sql => sql.startsWith('SELECT EXISTS'))).toBe(true);
    const checkpoint = statements.findIndex(sql => sql.startsWith('INSERT'));
    expect(statements.slice(checkpoint - 2, checkpoint)).toEqual(["SET lock_timeout = '2s'", "SET statement_timeout = '30s'"]);
  });
  it('limits invalid index repair to one DDL step', async () => {
    const f = fixture();
    f.query.mockImplementation(async sql => ({rows: sql.startsWith('SELECT name') ? severalBackfillFiles().slice(0,1).map(file => ({name:file.name,content_hash:file.hash,completed_at:'done'})) : sql.includes('pg_try_advisory_lock') ? [{locked:true}] : sql.includes('pg_index') ? [{indisvalid:false}] : [], rowCount:0}));
    await f.service.tick();
    const statements = f.query.mock.calls.map(([sql]) => sql);
    expect(statements.filter(sql => sql.startsWith('DROP INDEX'))).toHaveLength(1);
    expect(statements.some(sql => sql.startsWith('CREATE INDEX'))).toBe(false);
  });
  it('gate closes after ledger rollback and logs once on each opening', async () => {
    const f = fixture(); f.config.role = 'api';
    const log = jest.spyOn(Logger.prototype, 'log').mockImplementation(() => undefined);
    f.query.mockImplementation(async sql => ({rows: sql.startsWith('SELECT name') ? severalBackfillFiles().map(file => ({name:file.name,content_hash:file.hash,completed_at:'done'})) : [],rowCount:0}));
    await f.service.tick(); await f.service.tick();
    expect(log).toHaveBeenCalledTimes(1);
    f.query.mockRejectedValueOnce(new Error('missing ledger'));
    await expect(f.service.tick()).rejects.toThrow();
    expect(severalFamiliesEnabled(f.config)).toBe(false);
  });
  it('missing SQL has a distinct sanitized diagnostic', async () => {
    jest.spyOn(require('fs') as typeof import('fs'), 'existsSync').mockReturnValue(false);
    await expect(fixture().service.tick()).rejects.toThrow('SEVERAL_BACKFILL_MISSING_SQL');
  });
  it('resumes every statement across fresh workers and enables only completed files', async () => {
    const ledger = new Map<string, {name:string;content_hash:string;next_statement:number;completed_at:string|null}>();
    const f = fixture();
    f.query.mockImplementation(async (sql, params) => {
      if (sql.startsWith('SELECT name')) return {rows:[...ledger.values()],rowCount:ledger.size};
      if (sql.startsWith('SELECT next_statement')) {
        const row = ledger.get(String(params?.[0]));
        return {rows:row && row.content_hash === params?.[1] ? [row] : [],rowCount:0};
      }
      if (sql.includes('pg_try_advisory_lock')) return {rows:[{locked:true}],rowCount:1};
      if (sql.startsWith('INSERT INTO background')) {
        const [name,hash,position,done] = params ?? [];
        ledger.set(String(name), {name:String(name),content_hash:String(hash),next_statement:Number(position),completed_at:done ? 'done' : null});
      }
      return {rows:[],rowCount:0};
    });
    const db = {getClient:async () => ({query:f.query,release:f.release})} as unknown as DatabaseService;
    const count = severalBackfillFiles().reduce((sum,file) => sum + file.statements.length,0);
    for (let i=0;i<count;i++) {
      expect(await new SeveralBackfillService(db,f.config).tick()).toBe(false);
      expect(severalFamiliesEnabled(f.config)).toBe(false);
    }
    expect(await f.service.tick()).toBe(true);
    expect([...ledger.values()].every(row => row.completed_at)).toBe(true);
  });
  it('probes locked remaining work with at most two updates and keeps it uncheckpointed', async () => {
    const f = fixture();
    f.query.mockImplementation(async sql => ({rows:sql.includes('pg_try_advisory_lock') ? [{locked:true}] : sql.startsWith('SELECT EXISTS') ? [{remaining:true}] : [],rowCount:0}));
    await f.service.tick();
    const statements = f.query.mock.calls.map(([sql]) => sql);
    expect(statements.filter(sql => sql.startsWith('WITH'))).toHaveLength(2);
    expect(statements.some(sql => sql.startsWith('INSERT'))).toBe(false);
    expect(statements).toContain('SELECT pg_advisory_unlock($1)');
  });
  it('does no work when another process holds the lock', async () => {
    const f = fixture();
    f.query.mockImplementation(async sql => ({rows: sql.includes('pg_try_advisory_lock') ? [{locked:false}] : [], rowCount:0}));
    expect(await f.service.tick()).toBe(false);
    expect(f.query.mock.calls.some(([sql]) => sql.startsWith('WITH'))).toBe(false);
  });
  it('interruption does not record an unfinished file and releases the locked session', async () => {
    const f = fixture();
    f.query.mockImplementation(async sql => {
      if (sql.startsWith('WITH')) throw new Error('private database message');
      return {rows: sql.includes('pg_try_advisory_lock') ? [{locked:true}] : [], rowCount:0};
    });
    await expect(f.service.tick()).rejects.toThrow();
    expect(f.query.mock.calls.some(([sql]) => sql.startsWith('INSERT INTO background'))).toBe(false);
    expect(f.release).toHaveBeenCalledWith(true);
    expect(severalFamiliesEnabled(f.config)).toBe(false);
  });
  it('HTTP capabilities and background SQL policy remain off together until ready', async () => {
    const f = fixture();
    const unregister = registerFamilySqlPolicy(() => severalFamiliesEnabled(f.config));
    const json = jest.fn();
    const response = {setHeader: jest.fn(), status: jest.fn().mockReturnThis(), json} as unknown as Response;
    try {
      const controller = new CapabilitiesController(f.config);
      await controller.get({headers:{}} as Request, response);
      expect(json.mock.calls[0][0]).not.toHaveProperty('severalFamilies');
      expect(familySqlScopeEnabled()).toBe(false);
      f.config.severalFamilies.backfillsReady = true;
      await controller.get({headers:{}} as Request, response);
      expect(json.mock.calls[1][0]).toHaveProperty('severalFamilies', true);
      expect(familySqlScopeEnabled()).toBe(true);
    } finally { unregister(); }
  });
  it('checks within seconds without awaiting work; retries with growing pauses and sanitized logs', async () => {
    jest.useFakeTimers(); jest.spyOn(Math, 'random').mockReturnValue(0);
    const warn = jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
    const f = fixture();
    const tick = jest.spyOn(f.service, 'tick').mockRejectedValue(new Error('PRIVATE SQL AND DATA'));
    f.service.onApplicationBootstrap();
    expect(tick).not.toHaveBeenCalled();
    await jest.advanceTimersByTimeAsync(5_000);
    expect(tick).toHaveBeenCalledTimes(1);
    await jest.advanceTimersByTimeAsync(59_999);
    expect(tick).toHaveBeenCalledTimes(1);
    await jest.advanceTimersByTimeAsync(1);
    expect(tick).toHaveBeenCalledTimes(2);
    await jest.advanceTimersByTimeAsync(119_999);
    expect(tick).toHaveBeenCalledTimes(2);
    await jest.advanceTimersByTimeAsync(1);
    expect(tick).toHaveBeenCalledTimes(3);
    expect(JSON.stringify(warn.mock.calls)).not.toContain('PRIVATE');
    expect(warn.mock.calls.filter(([message]) => String(message).includes('held off'))).toHaveLength(1);
    await jest.advanceTimersByTimeAsync(240_000);
    expect(tick).toHaveBeenCalledTimes(4);
    await jest.advanceTimersByTimeAsync(300_000);
    expect(tick).toHaveBeenCalledTimes(5);
    await jest.advanceTimersByTimeAsync(300_000);
    expect(tick).toHaveBeenCalledTimes(6);
    await f.service.onModuleDestroy();
  });
  it('a changed file hash reruns only that file and cannot enable early', async () => {
    const f = fixture();
    f.query.mockImplementation(async sql => {
      if (sql.startsWith('SELECT name')) return {rows: severalBackfillFiles().map(file => ({name:file.name,content_hash:file.name.startsWith('173') ? '0'.repeat(64) : file.hash,completed_at:'done'})),rowCount:3};
      if (sql.includes('pg_try_advisory_lock')) return {rows:[{locked:true}],rowCount:1};
      return {rows:[],rowCount:0};
    });
    expect(await f.service.tick()).toBe(false);
    expect(severalFamiliesEnabled(f.config)).toBe(false);
    const calls = f.query.mock.calls;
    expect(calls.filter(([sql]) => sql.startsWith('CREATE INDEX'))).toHaveLength(1);
    expect(calls.some(([sql]) => sql.startsWith('WITH'))).toBe(false);
  });
  it('API role only checks readiness and never acquires the work lock', async () => {
    const f = fixture(); f.config.role = 'api';
    expect(await f.service.tick()).toBe(false);
    expect(f.query.mock.calls.some(([sql]) => sql.includes('advisory'))).toBe(false);
  });
  it('ships SQL in the Render Docker runtime and gates both socket paths', () => {
    const root = resolve(__dirname, '../../..');
    expect(readFileSync(resolve(root, 'infra/docker/api.Dockerfile'),'utf8')).toContain('database/backfills/ ./database/backfills/');
    const socket = readFileSync(resolve(__dirname, '../src/modules/chat/chat.gateway.ts'),'utf8');
    expect(socket).not.toContain('this.config?.severalFamilies.enabled');
    expect(socket.match(/severalFamiliesEnabled\(this.config\)/g)).toHaveLength(2);
  });
});
