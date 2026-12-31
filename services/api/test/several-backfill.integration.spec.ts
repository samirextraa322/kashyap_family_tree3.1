import { readFileSync } from 'fs';
import { randomUUID } from 'crypto';
import { fork } from 'child_process';
import { resolve } from 'path';
import { Pool } from 'pg';
import { AppConfig, severalFamiliesEnabled } from '../src/platform/config/app-config';
import { DatabaseService } from '../src/database/database.service';
import { SeveralBackfillService } from '../src/database/several-backfill.service';
import { createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

// All sessions use the helper's fictional disposable database; no server shell required.
describe('SEVERAL hosted runner database recovery', () => {
  let iso: DisposableDatabase;
  let pool: Pool;
  const services: SeveralBackfillService[] = [];
  function runner(role: 'api' | 'worker' = 'worker') {
    const config = {role, severalFamilies: {enabled: true, backfillsReady: false}} as AppConfig;
    const db = {getClient: () => pool.connect()} as unknown as DatabaseService;
    const service = new SeveralBackfillService(db, config);
    jest.spyOn(service, 'pause').mockResolvedValue();
    services.push(service);
    return {service, config};
  }
  beforeAll(async () => {
    iso = await createDisposableDatabase('several_runner');
    pool = new Pool({connectionString: iso.databaseUrl, max: 4});
  }, 180000);
  afterAll(async () => {
    await Promise.all(services.map(s => s.onModuleDestroy()));
    await pool?.end(); await iso?.drop();
  });
  beforeEach(async () => { await iso.client.query('DELETE FROM background_backfill_files'); });

  it('empty database finishes all scripts in autocommit and API peers use the ledger', async () => {
    const api = runner('api');
    expect(await api.service.tick()).toBe(false);
    expect(severalFamiliesEnabled(api.config)).toBe(false);
    const worker = runner();
    await worker.service.tick();
    expect((await iso.client.query('SELECT * FROM background_backfill_files')).rowCount).toBe(3);
    expect(await api.service.tick()).toBe(true);
    expect(severalFamiliesEnabled(api.config)).toBe(true);
  });

  it('filled database: interruption commits only the batch, resumes, and accepts released-server writes', async () => {
    const account = (await iso.client.query('INSERT INTO user_accounts DEFAULT VALUES RETURNING id')).rows[0].id as string;
    await iso.client.query('ALTER TABLE notification_follows DISABLE TRIGGER notification_follows_source');
    try {
      await iso.client.query(`WITH p AS (INSERT INTO persons(gender,living_status)
        SELECT 'UNKNOWN','LIVING' FROM generate_series(1,1001) RETURNING id)
        INSERT INTO notification_follows(user_id,target_type,target_key,person_id)
        SELECT $1,'PERSON',id::text,id FROM p`, [account]);
    } finally { await iso.client.query('ALTER TABLE notification_follows ENABLE TRIGGER notification_follows_source'); }
    const worker = runner(); let pauses = 0;
    jest.spyOn(worker.service, 'pause').mockImplementation(async () => { if (++pauses === 3) throw new Error('simulated interruption'); });
    await expect(worker.service.tick()).rejects.toThrow('simulated interruption');
    expect((await iso.client.query('SELECT count(*)::int AS n FROM notification_follows WHERE user_id=$1 AND family_id IS NOT NULL', [account])).rows[0].n).toBe(500);
    expect((await iso.client.query('SELECT * FROM background_backfill_files')).rowCount).toBe(0);
    jest.spyOn(worker.service, 'pause').mockResolvedValue();
    await worker.service.tick();
    expect((await iso.client.query('SELECT count(*)::int AS n FROM notification_follows WHERE user_id=$1 AND family_id IS NULL', [account])).rows[0].n).toBe(0);
    // Same insert shape as the old binary, after completion.
    const person = (await iso.client.query("INSERT INTO persons(gender,living_status) VALUES('UNKNOWN','LIVING') RETURNING id,family_id")).rows[0];
    const follow = await iso.client.query("INSERT INTO notification_follows(user_id,target_type,target_key,person_id) VALUES($1,'PERSON',$2::text,$2) RETURNING family_id", [account, person.id]);
    expect(follow.rows[0].family_id).toBe(person.family_id);
    const broadcast = (await iso.client.query(`INSERT INTO notification_broadcasts(created_by_user_id,request_id,title,body,scope,family_id)
      VALUES($1,$2,'Fictional notice','Fictional notice','ALL',$3) RETURNING id`, [account, randomUUID(), person.family_id])).rows[0].id as string;
    // The old binary omits family_id on both writes after the runner has finished.
    const outbox = (await iso.client.query(`INSERT INTO audit_outbox(action,entity_type,entity_id)
      VALUES('NOTIFICATION_BROADCAST','NOTIFICATION_BROADCAST',$1) RETURNING id,family_id`, [broadcast])).rows[0];
    expect(outbox.family_id).toBe(person.family_id);
    const inbox = await iso.client.query(`INSERT INTO notification_inbox(outbox_id,recipient_user_id,category,action,message,destination)
      VALUES($1,$2,'BROADCAST','NOTIFICATION_BROADCAST','Fictional notice','/broadcasts') RETURNING family_id`, [outbox.id, account]);
    expect(inbox.rows[0].family_id).toBe(person.family_id);
  });


  it('a legacy writer locking the last pending row cannot cause false completion', async () => {
    const account = (await iso.client.query('INSERT INTO user_accounts DEFAULT VALUES RETURNING id')).rows[0].id as string;
    const person = (await iso.client.query("INSERT INTO persons(gender,living_status) VALUES('UNKNOWN','LIVING') RETURNING id")).rows[0].id as string;
    const row = (await iso.client.query("INSERT INTO notification_follows(user_id,target_type,target_key,person_id) VALUES($1,'PERSON',$2::text,$2) RETURNING id", [account, person])).rows[0].id as string;
    await iso.client.query('ALTER TABLE notification_follows DISABLE TRIGGER notification_follows_source');
    try { await iso.client.query('UPDATE notification_follows SET family_id=NULL WHERE id=$1', [row]); }
    finally { await iso.client.query('ALTER TABLE notification_follows ENABLE TRIGGER notification_follows_source'); }
    const blocker = await pool.connect();
    try {
      await blocker.query('BEGIN');
      await blocker.query('SELECT id FROM notification_follows WHERE id=$1 FOR UPDATE', [row]);
      await expect(runner().service.tick()).rejects.toMatchObject({code:'55P03'});
      expect((await iso.client.query('SELECT * FROM background_backfill_files')).rowCount).toBe(0);
    } finally { await blocker.query('ROLLBACK'); blocker.release(true); }
    await runner().service.tick();
    expect((await iso.client.query('SELECT family_id FROM notification_follows WHERE id=$1', [row])).rows[0].family_id).not.toBeNull();
  });

  it('two worker sessions never overlap; an interrupted lock holder releases ownership', async () => {
    const first = runner(); const second = runner();
    let resume!: () => void; let reached!: () => void;
    const started = new Promise<void>(resolve => { reached = resolve; });
    const wait = new Promise<void>(resolve => { resume = resolve; });
    jest.spyOn(first.service, 'pause').mockImplementationOnce(async () => { reached(); await wait; });
    const running = first.service.tick();
    await started;
    try {
      expect(await second.service.tick()).toBe(false);
      expect((await iso.client.query('SELECT * FROM background_backfill_files')).rowCount).toBe(0);
    } finally { resume(); }
    await running;
    expect(await second.service.tick()).toBe(true);
  });


  it('another OS process owns the advisory lock until it crashes', async () => {
    const child = fork(resolve(__dirname, 'helpers/several-lock-process.cjs'), [], {stdio: ['ignore','ignore','ignore','ipc']});
    const exited = new Promise<void>(done => child.once('exit', () => done()));
    try {
      const acquired = new Promise<unknown>((done, reject) => {
        const timeout = setTimeout(() => reject(new Error('lock process timed out')), 10_000);
        child.once('message', message => { clearTimeout(timeout); done(message); });
        child.once('error', error => { clearTimeout(timeout); reject(error); });
        child.once('exit', () => reject(new Error('lock process exited')));
      });
      child.send(iso.databaseUrl);
      expect(await acquired).toBe('locked');
      const worker = runner();
      expect(await worker.service.tick()).toBe(false);
      expect((await iso.client.query('SELECT * FROM background_backfill_files')).rowCount).toBe(0);
      child.kill('SIGKILL'); await exited;
      let ready = false;
      for (let attempt = 0; attempt < 20 && !ready; attempt++) {
        ready = await worker.service.tick();
        if (!ready) await new Promise<void>(done => setTimeout(done, 25));
      }
      expect(ready).toBe(true);
    } finally { child.kill('SIGKILL'); await exited; }
  });

  it('repairs a real invalid index left by canceled concurrent CREATE', async () => {
    await iso.client.query('DROP INDEX CONCURRENTLY IF EXISTS notification_follows_family_idx');
    const blocker = await pool.connect(); const builder = await pool.connect();
    try {
      await blocker.query('BEGIN');
      await blocker.query('UPDATE notification_follows SET family_id=family_id WHERE false');
      await builder.query("SET statement_timeout='250ms'");
      await expect(builder.query('CREATE INDEX CONCURRENTLY notification_follows_family_idx ON notification_follows(user_id,family_id,id)')).rejects.toMatchObject({code:'57014'});
    } finally {
      await blocker.query('ROLLBACK'); blocker.release(true); builder.release(true);
    }
    expect((await iso.client.query("SELECT indisvalid FROM pg_index WHERE indexrelid='notification_follows_family_idx'::regclass")).rows[0].indisvalid).toBe(false);
    await runner().service.tick();
    expect((await iso.client.query("SELECT indisvalid FROM pg_index WHERE indexrelid='notification_follows_family_idx'::regclass")).rows[0].indisvalid).toBe(true);
  });
  it('174 rollback removes bookkeeping and compatibility triggers without deleting user rows', async () => {
    const before = (await iso.client.query('SELECT count(*)::int AS n FROM notification_follows')).rows[0].n;
    const migration = (suffix: string) => readFileSync(resolve(__dirname, '../../../database/migrations/174_background_backfill_files' + suffix + '.sql'), 'utf8');
    try {
      await iso.client.query('BEGIN'); await iso.client.query(migration('.down')); await iso.client.query('COMMIT');
      expect((await iso.client.query("SELECT to_regclass('background_backfill_files') AS table_name")).rows[0].table_name).toBeNull();
      expect((await iso.client.query('SELECT count(*)::int AS n FROM notification_follows')).rows[0].n).toBe(before);
    } finally {
      await iso.client.query('ROLLBACK');
      await iso.client.query('BEGIN'); await iso.client.query(migration('')); await iso.client.query('COMMIT');
    }
  });

});
