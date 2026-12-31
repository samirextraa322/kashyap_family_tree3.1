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
  jest.spyOn(service, 'pause').mockResolvedValue();
  return {config, query, release, service};
}

describe('SEVERAL hosted background preparation', () => {
  afterEach(() => { jest.restoreAllMocks(); jest.useRealTimers(); });
  it('holds the flag off until every shipped content hash is complete', async () => {
    const f = fixture();
    expect(severalFamiliesEnabled(f.config)).toBe(false);
    f.query.mockImplementation(async sql => ({ rows: sql.startsWith('SELECT name') ? severalBackfillFiles().map(file => ({name: file.name, content_hash: file.hash})) : [], rowCount: 0 }));
    expect(await f.service.tick()).toBe(true);
    expect(severalFamiliesEnabled(f.config)).toBe(true);
    expect(f.query.mock.calls.filter(([sql]) => sql.startsWith('SELECT'))).toHaveLength(1);
    expect(f.release).toHaveBeenCalledWith(true);
  });
  it('drains batches in autocommit and repairs invalid indexes before create', async () => {
    const f = fixture(); let batches = 0;
    f.query.mockImplementation(async sql => {
      if (sql.includes('pg_try_advisory_lock')) return {rows: [{locked: true}], rowCount: 1};
      if (sql.includes('pg_index')) return {rows: [{indisvalid: false}], rowCount: 1};
      return {rows: [], rowCount: sql.startsWith('WITH') && batches++ < 2 ? 500 : 0};
    });
    await f.service.tick();
    const statements = f.query.mock.calls.map(([sql]) => sql);
    expect(statements.filter(sql => sql.startsWith('WITH')).length).toBeGreaterThan(10);
    expect(statements.some(sql => sql.startsWith('WITH') && !sql.includes('SKIP LOCKED'))).toBe(true);
    expect(statements.indexOf('DROP INDEX CONCURRENTLY IF EXISTS "notification_follows_family_idx"')).toBeLessThan(statements.findIndex(sql => sql.startsWith('CREATE INDEX')));
    expect(statements.some(sql => /^(BEGIN|COMMIT)/.test(sql))).toBe(false);
    expect(statements.filter(sql => sql.startsWith('INSERT INTO background'))).toHaveLength(3);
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
  it('starts late without awaiting work; retries with growing pauses and sanitized logs', async () => {
    jest.useFakeTimers(); jest.spyOn(Math, 'random').mockReturnValue(0);
    const warn = jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
    const f = fixture();
    const tick = jest.spyOn(f.service, 'tick').mockRejectedValue(new Error('PRIVATE SQL AND DATA'));
    f.service.onApplicationBootstrap();
    expect(tick).not.toHaveBeenCalled();
    await jest.advanceTimersByTimeAsync(60_000);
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
    await f.service.onModuleDestroy();
    await jest.advanceTimersByTimeAsync(3_600_000);
    expect(tick).toHaveBeenCalledTimes(3);
  });
  it('a changed file hash reruns only that file and cannot enable early', async () => {
    const f = fixture();
    f.query.mockImplementation(async sql => {
      if (sql.startsWith('SELECT name')) return {rows: severalBackfillFiles().map(file => ({name:file.name,content_hash:file.name.startsWith('173') ? '0'.repeat(64) : file.hash})),rowCount:3};
      if (sql.includes('pg_try_advisory_lock')) return {rows:[{locked:true}],rowCount:1};
      return {rows:[],rowCount:0};
    });
    expect(await f.service.tick()).toBe(false);
    expect(severalFamiliesEnabled(f.config)).toBe(false);
    const calls = f.query.mock.calls;
    expect(calls.filter(([sql]) => sql.startsWith('INSERT INTO background'))).toHaveLength(1);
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
