import { EventEmitter } from 'events';
import { readFileSync } from 'fs';
import { join } from 'path';
import type { Server } from 'http';
import type { Response } from 'express';
import { NestFactory } from '@nestjs/core';
import { Module } from '@nestjs/common';
import { HealthController } from '../src/health/health.controller';
import * as place from '../src/common/family/request-place';
import { RedisService } from '../src/redis/redis.service';
import { DatabaseService } from '../src/database/database.service';
import { ChatGateway } from '../src/modules/chat/chat.gateway';
import { PushBatchService } from '../src/modules/notifications/push-batch.service';
import { FcmPushProvider } from '../src/modules/notifications/fcm-push.provider';
import { NameKeyBackfillService } from '../src/database/name-key-backfill.service';
import { CalendarDeliveryService } from '../src/modules/calendar/calendar-delivery.service';
import { CalendarRecurrenceService } from '../src/modules/calendar/calendar-recurrence.service';
import { BirthdayService } from '../src/modules/calendar/birthday.service';
import { ShraddhaService } from '../src/modules/calendar/shraddha.service';
import { CalendarAudienceReresolveService } from '../src/modules/calendar/calendar-audience-reresolve.service';
import { NewcomersService } from '../src/modules/newcomers/newcomers.service';
import { FamilyConnectionsService } from '../src/modules/families/connections.service';
import { FamilyAddService } from '../src/modules/change-requests/family-add.service';
import { FamilyCodeJoinReminderService } from '../src/modules/family-code-join/family-code-join-reminders.service';
import * as runtime from '../src/platform/runtime/drain';

const gate = <T = void>() => {
  let resolve!: (value: T) => void;
  const promise = new Promise<T>(done => { resolve = done; });
  return { promise, resolve };
};
const flush = async () => { for (let i = 0; i < 30; i++) await Promise.resolve(); };

describe('DRAIN-91 installed Nest lifecycle', () => {
  it('proves destroy precedes beforeApplicationShutdown and disposal in the installed runtime', async () => {
    const order: string[] = [];
    const provider = { onModuleDestroy: () => order.push('destroy'), beforeApplicationShutdown: () => order.push('before'), onApplicationShutdown: () => order.push('shutdown') };
    @Module({ providers: [{ provide: 'probe', useValue: provider }] })
    class ProbeModule {}
    const app = await NestFactory.createApplicationContext(ProbeModule, { logger: false });
    // Application contexts have no HTTP adapter; instrument the actual disposal seam.
    Object.assign(app, { dispose: async () => { order.push('dispose'); } });
    await app.close();
    expect(order).toEqual(['destroy', 'before', 'dispose', 'shutdown']);
  });
  it.each(['main.ts', 'main.worker.ts'])('wires the pre-destroy signal owner in %s', file => {
    const source = readFileSync(join(__dirname, '../src', file), 'utf8');
    expect(source).toContain('installDrain(app');
    expect(source).not.toContain('enableShutdownHooks');
  });
});

describe('DRAIN-91 HTTP-first signal drain', () => {
  let drain: typeof runtime;
  let remove: (() => void) | undefined;
  beforeEach(() => { jest.useFakeTimers(); jest.isolateModules(() => { drain = require('../src/platform/runtime/drain'); }); });
  afterEach(() => { remove?.(); jest.clearAllTimers(); jest.useRealTimers(); });
  const httpFake = () => {
    const request = gate();
    const http = { close: jest.fn((done: () => void) => { void request.promise.then(done); }), closeIdleConnections: jest.fn(), closeAllConnections: jest.fn() };
    return { request, http };
  };
  it('refuses readiness immediately, closes idle connections, and preserves dependencies until a running request finishes; a second signal joins', async () => {
    const { http, request } = httpFake();
    const exit = jest.fn(), sockets = jest.fn(async () => undefined), close = jest.fn(async () => undefined);
    remove = drain.installDrain({ close }, { http: http as unknown as Server, sockets, exit, requestMs: 20, totalMs: 25 });
    process.emit('SIGTERM');
    expect(drain.isDraining()).toBe(true);
    expect(http.close).toHaveBeenCalledTimes(1);
    expect(http.closeIdleConnections).toHaveBeenCalledTimes(1);
    expect(sockets).toHaveBeenCalledTimes(1);
    process.emit('SIGINT');
    await flush();
    expect(close).not.toHaveBeenCalled();
    request.resolve();await flush();
    expect(close).toHaveBeenCalledTimes(1);
    expect(exit).toHaveBeenCalledWith(0);
    expect(http.close).toHaveBeenCalledTimes(1);
    expect(jest.getTimerCount()).toBe(0);
  });
  it('forces a hanging request off at the request deadline before destroying dependencies', async () => {
    const { http } = httpFake();const close = jest.fn(async () => undefined), exit = jest.fn();
    remove = drain.installDrain({ close }, { http: http as unknown as Server, exit, requestMs: 20, totalMs: 25 });
    process.emit('SIGTERM');await jest.advanceTimersByTimeAsync(19);expect(close).not.toHaveBeenCalled();
    await jest.advanceTimersByTimeAsync(1);expect(http.closeAllConnections).toHaveBeenCalledTimes(1);expect(close).toHaveBeenCalledTimes(1);
    expect(exit).toHaveBeenCalledWith(0);
  });
  it('awaits an active job after HTTP, stops new passes, and bounds a hanging job', async () => {
    const work = jest.fn(() => gate().promise);
    drain.trackedInterval(work, 1);await jest.advanceTimersByTimeAsync(1);
    const close = jest.fn(async () => undefined), exit = jest.fn();
    remove = drain.installDrain({ close }, { exit, totalMs: 2500 });process.emit('SIGTERM');
    await jest.advanceTimersByTimeAsync(1999);expect(close).not.toHaveBeenCalled();
    await jest.advanceTimersByTimeAsync(1);expect(close).toHaveBeenCalledTimes(1);expect(work).toHaveBeenCalledTimes(1);expect(exit).toHaveBeenCalledWith(0);
  });
  it('bounds registered existing workers once, then lets Nest close dependencies', async () => {
    const job={onModuleDestroy:jest.fn(()=>gate().promise)};
    drain.registerDrainJob(job);
    const closed=jest.fn();const exit=jest.fn();
    remove=drain.installDrain({close:async()=>{await job.onModuleDestroy();closed();}},{exit,totalMs:2500});
    process.emit('SIGTERM');await flush();expect(closed).not.toHaveBeenCalled();
    await jest.advanceTimersByTimeAsync(2000);expect(closed).toHaveBeenCalledTimes(1);expect(exit).toHaveBeenCalledWith(0);
  });
  it('enforces the total deadline even when a destroy hook hangs and a second signal arrives', async () => {
    const exit = jest.fn(), close = jest.fn(() => gate().promise);
    remove = drain.installDrain({ close }, { exit, totalMs: 25 });process.emit('SIGTERM');await flush();process.emit('SIGINT');
    await jest.advanceTimersByTimeAsync(25);expect(exit).toHaveBeenCalledTimes(1);expect(exit).toHaveBeenCalledWith(1);expect(close).toHaveBeenCalledTimes(1);
  });
});

describe('DRAIN-91 readiness budgets', () => {
  beforeEach(() => jest.useFakeTimers());
  afterEach(() => { jest.clearAllTimers();jest.useRealTimers();jest.restoreAllMocks(); });
  function setup() {
    const db = { getIsMemoryDb: () => false, isReady: () => true, checkHealth: jest.fn().mockResolvedValue({status:'up',isMemoryDb:false,latencyMs:1}), query: jest.fn().mockResolvedValue({rows:[{event_audience_stale_seconds:12}]}) };
    const storage = { checkHealth: jest.fn().mockResolvedValue('up') }, redis = { checkHealth: jest.fn().mockResolvedValue('up') };
    const controller = new HealthController(db as never, storage as never, redis as never);
    const res = { status: jest.fn().mockReturnThis(), json: jest.fn().mockReturnThis() };
    return { db, storage, redis, controller, res, probe: () => controller.getReadiness(res as unknown as Response) };
  }
  it('says Redis is down without asking the host for a restart, and preserves the old response fields', async () => {
    const x = setup();x.redis.checkHealth.mockResolvedValue('down');await x.probe();
    expect(x.res.status).toHaveBeenCalledWith(200);expect(x.res.json).toHaveBeenCalledWith(expect.objectContaining({status:'degraded',database:'up',mediaStorage:'up',redis:'down',databaseType:'real-postgresql',dbLatencyMs:1,draining:false}));
  });
  it('bounds a hanging Redis PING at one second', async () => {
    const x = setup();x.redis.checkHealth.mockReturnValue(gate().promise);const probe=x.probe();
    await jest.advanceTimersByTimeAsync(1000);await probe;expect(x.res.status).toHaveBeenCalledWith(200);expect(x.res.json).toHaveBeenCalledWith(expect.objectContaining({status:'degraded',redis:'down'}));expect(jest.getTimerCount()).toBe(0);
  });
  it('bounds the entire probe at four seconds when the database is slow', async () => {
    const x = setup();x.db.checkHealth.mockReturnValue(gate().promise);const probe=x.probe();
    await jest.advanceTimersByTimeAsync(3999);expect(x.res.json).not.toHaveBeenCalled();
    await jest.advanceTimersByTimeAsync(1);expect(x.res.status).toHaveBeenCalledWith(503);await probe;
  });
  it('serves cached staleness without running that query on the probe path', async () => {
    const x = setup();await x.probe();expect(x.db.query).not.toHaveBeenCalled();x.controller.onModuleInit();
    await jest.advanceTimersByTimeAsync(60000);expect(x.db.query).toHaveBeenCalledTimes(1);
    x.db.query.mockReturnValue(gate().promise);await x.probe();expect(x.db.query).toHaveBeenCalledTimes(1);
    expect(x.res.json).toHaveBeenLastCalledWith(expect.objectContaining({event_audience_stale_seconds:12}));await x.controller.onModuleDestroy();
  });
  it('returns 503 immediately during drain without starting dependency probes; liveness stays unchanged', async () => {
    const x = setup();jest.spyOn(runtime,'isDraining').mockReturnValue(true);await x.probe();
    expect(x.db.checkHealth).not.toHaveBeenCalled();expect(x.redis.checkHealth).not.toHaveBeenCalled();expect(x.res.status).toHaveBeenCalledWith(503);
    expect(x.res.json).toHaveBeenCalledWith(expect.objectContaining({draining:true,dbLatencyMs:0}));
    expect(x.controller.getLiveness()).toEqual({status:'ok',uptime:expect.any(Number),timestamp:expect.any(String)});
  });
});

describe('DRAIN-91 Redis and chat shutdown', () => {
  beforeEach(() => jest.useFakeTimers());
  afterEach(() => { jest.clearAllTimers();jest.useRealTimers(); });
  it('requires ready connection plus a bounded PONG, and disconnects if QUIT hangs', async () => {
    const redis = new RedisService(), command = jest.fn().mockImplementation((value: { promise: Promise<unknown> }) => value.promise), disconnect = jest.fn();
    Object.assign(redis,{isConnected:true,client:{status:'ready',sendCommand:command,quit:()=>gate().promise,disconnect}});
    const probe=redis.checkHealth();await jest.advanceTimersByTimeAsync(1000);expect(await probe).toBe('down');
    const stop=redis.onModuleDestroy();await jest.advanceTimersByTimeAsync(1000);await stop;expect(disconnect).toHaveBeenCalledTimes(1);expect(redis.isReady()).toBe(false);
    command.mockResolvedValue('PONG');expect(await redis.checkHealth()).toBe('down'); // no connected flag
  });
  it('Redis needs both an actually ready connection and a PONG', async () => {
    const redis=new RedisService();
    const sendCommand=jest.fn((command: { resolve: (value:string)=>void; promise:Promise<string> })=>{command.resolve(Buffer.from('PONG') as never);return command.promise;} /* raw bytes, as the real connection gives */);
    const client={status:'ready',sendCommand};Object.assign(redis,{client,isConnected:true});
    expect(await redis.checkHealth()).toBe('up');client.status='reconnecting';expect(await redis.checkHealth()).toBe('down');
    expect(sendCommand).toHaveBeenCalledTimes(1);
  });
  it('sends restart close code 1012 and waits for acknowledgement before forcing a stuck socket', async () => {
    const ws=Object.assign(new EventEmitter(),{close:jest.fn(),terminate:jest.fn()}), off=jest.fn();
    const chat=new ChatGateway({} as never,{} as never,{} as never,{} as never,{} as never,{} as never,{} as never);
    Object.assign(chat,{server:{clients:new Set([ws])},httpServer:{off},upgrade:()=>undefined});
    const stop=chat.drain();expect(ws.close).toHaveBeenCalledWith(1012,'Service restart');expect(off).toHaveBeenCalledWith('upgrade',expect.any(Function));
    expect(ws.terminate).not.toHaveBeenCalled();await jest.advanceTimersByTimeAsync(1000);await stop;expect(ws.terminate).toHaveBeenCalledTimes(1);
  });
});

describe('DRAIN-91 every formerly fire-and-forget timer awaits its pass', () => {
  beforeEach(() => jest.useFakeTimers());
  afterEach(() => { jest.clearAllTimers();jest.useRealTimers(); });
  it.each([
    CalendarDeliveryService, CalendarRecurrenceService, BirthdayService, ShraddhaService, CalendarAudienceReresolveService,
    NewcomersService, FamilyConnectionsService, FamilyAddService, FamilyCodeJoinReminderService,
  ])('%p destruction waits for its running timer pass, bounded', async Service => {
    // Exercise each actual destroy hook with the same tracked timer its initializer now creates.
    const pass=gate();const timer=runtime.trackedInterval(()=>pass.promise,1);await jest.advanceTimersByTimeAsync(1);
    const instance=Object.create(Service.prototype) as {timer:NodeJS.Timeout;onModuleDestroy:()=>Promise<void>};instance.timer=timer;
    let done=false;const stop=Promise.resolve(instance.onModuleDestroy()).then(()=>{done=true;});await flush();expect(done).toBe(false);
    pass.resolve();await stop;expect(done).toBe(true);expect(jest.getTimerCount()).toBe(0);
  });
});

describe('DRAIN-91 startup backfill is tracked', () => {
  it('awaits the startup name-key pass, not just periodic ticks', async () => {
    const saved={...process.env};jest.useFakeTimers();process.env.NODE_ENV='development';process.env.ROLE='all';
    const service=new NameKeyBackfillService({getIsMemoryDb:()=>false} as never);const pass=gate<number>();
    jest.spyOn(service,'backfillAll').mockReturnValue(pass.promise);
    try {
      service.onModuleInit();service.onApplicationBootstrap();let done=false;
      const stop=service.onModuleDestroy().then(()=>{done=true;});await flush();expect(done).toBe(false);
      pass.resolve(0);await stop;expect(done).toBe(true);
    } finally {jest.restoreAllMocks();jest.clearAllTimers();jest.useRealTimers();process.env={...saved};}
  });
});

describe('DRAIN-91 lease-safe push lanes', () => {
  beforeEach(() => jest.useFakeTimers());
  afterEach(() => { jest.clearAllTimers();jest.useRealTimers();jest.restoreAllMocks(); });
  it('caps 500 devices to 200 claims in one lane, 25 with several families, and leaves the remainder for the next pass', async () => {
    const ids=Array.from({length:500},(_,i)=>String(i));
    const query=jest.fn(async(sql:string)=>({rows:sql.includes('RETURNING id')?[{id:'dispatch'}]:sql.includes('SELECT id FROM push_delivery_attempts')?ids.map(id=>({id})):[],rowCount:0}));
    const service=new PushBatchService({query} as never,{} as never,{push:{batchSize:500,maxParallelBatches:1}} as never);
    const internals=service as unknown as {decide:()=>Promise<Map<string,unknown>>;plan:()=>Promise<void>;sendChunk:(ids:string[])=>Promise<{sent:number;deferred:number}>;finalize:()=>Promise<void>};
    jest.spyOn(internals,'decide').mockResolvedValue(new Map([['dispatch',{decision:'SEND',timeZone:null}]]));jest.spyOn(internals,'plan').mockResolvedValue();jest.spyOn(internals,'finalize').mockResolvedValue();
    const sent=jest.spyOn(internals,'sendChunk').mockImplementation(async chunk=>({sent:chunk.length,deferred:0}));
    const result=await service.runOnce({noticeEligibility:'TRUE',resumeAt:()=>null});expect(sent).toHaveBeenCalledTimes(1);expect(sent.mock.calls[0][0]).toEqual(ids.slice(0,200));expect(result).toMatchObject({sent:200,backlog:true});
    // Next pass sees the still PLANNED devices; no accepted id is selected a second time.
    ids.splice(0,200);await service.runOnce({noticeEligibility:'TRUE',resumeAt:()=>null});expect(sent.mock.calls[1][0]).toEqual(ids.slice(0,200));
    expect(new Set(sent.mock.calls.flatMap(call=>call[0])).size).toBe(400);
    const off=place.registerFamilySqlPolicy(()=>true);
    try {await place.runFamilyRequest(async()=>{place.setRequestPlace({familyId:'00000000-0000-4000-8000-000000000001'} as never);await service.runOnce({noticeEligibility:'TRUE',resumeAt:()=>null});});} finally {off();}
    expect(sent.mock.calls[2][0]).toHaveLength(25);
  });
  it('proves the 104s sending envelope with 25 workers, 8s OAuth, 40s permission checks and 8s HTTP', async () => {
    const provider=new FcmPushProvider();
    const internals=provider as unknown as {credentials:()=>unknown;accessToken:()=>Promise<string>;request:()=>Promise<unknown>};
    jest.spyOn(internals,'credentials').mockReturnValue({project:'fictional'});
    jest.spyOn(internals,'accessToken').mockImplementation(()=>new Promise(resolve=>setTimeout(()=>resolve('fictional'),8000)));
    let active=0,peak=0;
    jest.spyOn(internals,'request').mockImplementation(()=>{active++;peak=Math.max(peak,active);return new Promise(resolve=>setTimeout(()=>{
      active--;resolve({ok:true,status:200,body:{name:'projects/fictional/messages/receipt'}});
    },8000));});
    const start=performance.now();let done=false;
    const batch=provider.sendBatch(Array.from({length:50},()=>({token:'fictional-device-token',deliveryId:'00000000-0000-4000-8000-000000000001',deadlineAt:start+110000,
      authorize:()=>new Promise<boolean>(resolve=>setTimeout(()=>resolve(true),40000)),
    }))).then(out=>{done=true;return out;});
    await jest.advanceTimersByTimeAsync(103999);expect(done).toBe(false);
    await jest.advanceTimersByTimeAsync(1);expect((await batch).every(out=>out.status==='ACCEPTED')).toBe(true);expect(peak).toBe(25);
  });
  it('permission checks cannot hang a batch or cause a late send after the lease cutoff', async () => {
    const provider=new FcmPushProvider();
    const internals=provider as unknown as {sendOneOfBatch:(item:unknown,credentials:unknown,access:string)=>Promise<unknown>;request:()=>Promise<unknown>};
    const request=jest.spyOn(internals,'request').mockResolvedValue({});const permission=gate<boolean>();
    let outcome: unknown;
    const send=internals.sendOneOfBatch({token:'fictional-device-token',deliveryId:'00000000-0000-4000-8000-000000000001',authorize:()=>permission.promise,deadlineAt:performance.now()+110000},{project:'fictional'},'fictional').then(value=>{outcome=value;return value;});
    await jest.advanceTimersByTimeAsync(40000);expect(outcome).toEqual({status:'TRANSIENT'});await send;permission.resolve(true);await flush();expect(request).not.toHaveBeenCalled();
  });
});
