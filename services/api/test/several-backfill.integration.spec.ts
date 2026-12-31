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
    services.push(service);
    return {service, config};
  }
  async function finish(service: SeveralBackfillService): Promise<void> {
    for (let n = 0; n < 60; n++) if (await service.tick()) return;
    throw new Error('Runner did not finish within bounded turns');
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
    await finish(worker.service);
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
    const worker = runner();
    await worker.service.tick();
    expect((await iso.client.query('SELECT count(*)::int AS n FROM notification_follows WHERE user_id=$1 AND family_id IS NOT NULL', [account])).rows[0].n).toBe(500);
    expect((await iso.client.query('SELECT * FROM background_backfill_files')).rowCount).toBe(0);
    // A fresh process resumes the committed batch without a held connection/lock.
    await finish(runner().service);
    expect((await iso.client.query('SELECT count(*)::int AS n FROM notification_follows WHERE user_id=$1 AND family_id IS NULL', [account])).rows[0].n).toBe(0);
    // Same insert shape as the old binary, after completion.
    const person = (await iso.client.query("INSERT INTO persons(gender,living_status) VALUES('UNKNOWN','LIVING') RETURNING id,family_id")).rows[0];
    const follow = await iso.client.query("INSERT INTO notification_follows(user_id,target_type,target_key,person_id) VALUES($1,'PERSON',$2::text,$2::uuid) RETURNING family_id", [account, person.id]);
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


  it('old writers infer calendar, birthday, chat and both Shraddha sources before recipient insertion', async () => {
    const account = (await iso.client.query('INSERT INTO user_accounts DEFAULT VALUES RETURNING id')).rows[0].id as string;
    const person = (await iso.client.query("INSERT INTO persons(gender,living_status) VALUES('UNKNOWN','LIVING') RETURNING id,family_id")).rows[0];
    const event = (await iso.client.query(`INSERT INTO calendar_events(host_user_id,family_id,title,event_type,audience_scope,starts_at)
      VALUES($1,$2,'Fictional event','GENERAL_EVENT','INVITED_ONLY',now()) RETURNING id`, [account,person.family_id])).rows[0].id;
    const birthday = (await iso.client.query(`INSERT INTO birthday_occurrences(person_id,occurrence_year,celebrate_on,due_at)
      VALUES($1,2027,'2027-01-01',now()) RETURNING id`, [person.id])).rows[0].id;
    const conversation = (await iso.client.query(`INSERT INTO chat_conversations(created_by,event_id,conversation_type,is_group)
      VALUES($1,$2,'EVENT',true) RETURNING id`, [account,event])).rows[0].id;
    const message = (await iso.client.query(`INSERT INTO chat_messages(conversation_id,sender_id,message_text)
      VALUES($1,$2,'Fictional message') RETURNING id`, [conversation,account])).rows[0].id;
    const day = (await iso.client.query(`INSERT INTO shraddha_days(person_id,year_bs,calendar,date_ad,entered_by)
      VALUES($1,2083,'AD','2027-01-01',$2) RETURNING id`, [person.id,account])).rows[0].id;
    for (const [type,id,action] of [['CALENDAR_EVENT',event,'EVENT_CREATED'],['BIRTHDAY_OCCURRENCE',birthday,'BIRTHDAY'],
      ['CHAT_MESSAGE',message,'CHAT_MESSAGE_CREATED'],['SHRADDHA',day,'REMEMBRANCE_DAY'],['SHRADDHA',person.id,'REMEMBRANCE_ASK']]) {
      const outbox = (await iso.client.query(`INSERT INTO audit_outbox(action,entity_type,entity_id)
        VALUES($1,$2,$3) RETURNING id,family_id`, [action,type,id])).rows[0];
      expect(outbox.family_id).toBe(person.family_id);
      const inbox = (await iso.client.query(`INSERT INTO notification_inbox(outbox_id,recipient_user_id,category,action,message,destination)
        VALUES($1,$2,'WORKFLOW',$3,'Fictional notice','/calendar') RETURNING family_id`, [outbox.id,account,action])).rows[0];
      expect(inbox.family_id).toBe(person.family_id);
    }
  });

  it('a legacy writer locking the last pending row cannot cause false completion', async () => {
    const account = (await iso.client.query('INSERT INTO user_accounts DEFAULT VALUES RETURNING id')).rows[0].id as string;
    const person = (await iso.client.query("INSERT INTO persons(gender,living_status) VALUES('UNKNOWN','LIVING') RETURNING id")).rows[0].id as string;
    const row = (await iso.client.query("INSERT INTO notification_follows(user_id,target_type,target_key,person_id) VALUES($1,'PERSON',$2::text,$2::uuid) RETURNING id", [account, person])).rows[0].id as string;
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

  it('two workers resume persisted progress and release ownership after each turn', async () => {
    const first = runner(); const second = runner();
    await first.service.tick();
    const client = await pool.connect();
    try {
      expect((await client.query('SELECT pg_try_advisory_lock(2027010174) AS locked')).rows[0].locked).toBe(true);
      expect(await second.service.tick()).toBe(false);
      await client.query('SELECT pg_advisory_unlock(2027010174)');
    } finally { client.release(); }
    await finish(second.service);
    expect(await first.service.tick()).toBe(true);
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
    await finish(runner().service);
    expect((await iso.client.query("SELECT indisvalid FROM pg_index WHERE indexrelid='notification_follows_family_idx'::regclass")).rows[0].indisvalid).toBe(true);
  });
  it('174 rollback removes bookkeeping and compatibility triggers without deleting user rows', async () => {
    const before = (await iso.client.query('SELECT count(*)::int AS n FROM notification_follows')).rows[0].n;
    const migration = (suffix: string) => readFileSync(resolve(__dirname, '../../../database/migrations/174_background_backfill_files' + suffix + '.sql'), 'utf8');
    const api = runner('api');
    await finish(runner().service);
    expect(await api.service.tick()).toBe(true);
    try {
      await iso.client.query('BEGIN'); await iso.client.query(migration('.down')); await iso.client.query('COMMIT');
      await expect(api.service.tick()).rejects.toMatchObject({code:'42P01'});
      expect(severalFamiliesEnabled(api.config)).toBe(false);
      expect((await iso.client.query("SELECT to_regclass('background_backfill_files') AS table_name")).rows[0].table_name).toBeNull();
      expect((await iso.client.query('SELECT count(*)::int AS n FROM notification_follows')).rows[0].n).toBe(before);
    } finally {
      await iso.client.query('ROLLBACK');
      await iso.client.query('BEGIN'); await iso.client.query(migration('')); await iso.client.query('COMMIT');
    }
  });

});
