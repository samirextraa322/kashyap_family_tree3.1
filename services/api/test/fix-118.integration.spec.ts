import type { AuthenticatedUser } from '../src/modules/auth';
import { Role } from '@kashyap/contracts';
import { FamilyCodeJoinService } from '../src/modules/family-code-join/family-code-join.service';
import { joinReviewReceivers } from '../src/modules/family-code-join/family-code-join-notices';
import { NotificationDispatcherService } from '../src/modules/notifications/notification-dispatcher.service';
import { NotificationInboxService } from '../src/modules/notifications/notification-inbox.service';
import { nptDateString } from '../src/modules/calendar/calendar-notification-time';
import { branchFamily, type BranchFamily } from './helpers/branch-family';

const ENV = {
  FAMILY_CODE_JOIN_ENABLED: 'true', ACCESS_INVITE_HASH_KEY: 'fictional-local-code-key-for-tests-only',
  ALLOW_SIMULATED_NOTIFICATIONS: 'true', BIRTHDAY_NOTIFICATIONS_ENABLED: 'true',
};
const gate = () => {
  let release!: () => void;
  const promise = new Promise<void>(resolve => { release = resolve; });
  return { promise, release };
};

describe('FIX-118 code locks, live reviewers and inbox facts', () => {
  const saved = Object.fromEntries(Object.keys(ENV).map(k => [k, process.env[k]]));
  let t: BranchFamily;
  let serial = 0;
  const q = (sql: string, args?: unknown[]) => t.db.query(sql, args);
  beforeAll(async () => {
    Object.assign(process.env, ENV);
    t = await branchFamily('fix_118');
    await q(`INSERT INTO notification_preferences(user_id,push_enabled,sms_enabled,email_enabled)
      VALUES($1,TRUE,FALSE,FALSE) ON CONFLICT(user_id) DO UPDATE SET push_enabled=TRUE`, [t.who.Pokowner.userId]);
  }, 300000);
  afterAll(async () => {
    await t?.close();
    for (const [k, v] of Object.entries(saved)) {
      if (v === undefined) delete process.env[k]; else process.env[k] = v;
    }
  });
  const ask = async (maker = t.who.Pokowner) => {
    // Each test retires its code before the next one makes another.
    await q('UPDATE family_codes SET revoked_at=NOW() WHERE revoked_at IS NULL');
    const userId = await t.f.account({ personalProfile: { fullName: `Fictional Applicant${++serial}`, nameLanguage: 'en',
      birthDate: { calendar: 'AD', value: '1990-01-01' } } }, Role.REGISTERED_USER);
    await q('INSERT INTO account_email_identities(email,user_id,verified_at) VALUES($1,$2,NOW())', [`fictional-fix118-${serial}@example.test`, userId]);
    await q('UPDATE user_accounts SET is_phone_verified=TRUE WHERE id=$1', [userId]);
    const who = { userId, personId: '', token: await t.f.token(userId) };
    const code = await t.must(maker, 'post', '/genealogy/family-codes');
    await t.must(who, 'post', '/family-code-join/preview', { code: code.code });
    const request = await t.must(who, 'post', '/family-code-join/requests', {
      kind: 'ADD_SELF', relativePersonId: t.p.Harka, relationToRelative: 'CHILD', proposedName: `Fictional Person${serial}`,
    });
    return { who, code, request };
  };

  it('F1 code precedes request against keep-waiting revocation (two connections)', async () => {
    const { who, code, request } = await ask();
    const reminder = await t.db.getClient();
    const revoker = await t.db.getClient();
    const paused = gate();
    const resume = gate();
    const query = reminder.query;
    let intercepted = false;
    // Only the action's transaction uses this connection. Pause after its request lock.
    const spy = jest.spyOn(t.db, 'getClient').mockResolvedValue(new Proxy(reminder, {
      get(target, key) {
        if (key === 'release') return () => undefined;
        if (key === 'query') return async (...args: unknown[]) => {
          const result = await Reflect.apply(query, reminder, args);
          if (!intercepted && typeof args[0] === 'string' && /SELECT \* FROM family_code_join_requests/.test(args[0]) && /FOR UPDATE/.test(args[0])) {
            intercepted = true; paused.release(); await resume.promise;
          }
          return result;
        };
        return Reflect.get(target, key);
      },
    }));
    let pending: Promise<unknown> | undefined;
    let revoking: Promise<unknown> | undefined;
    try {
      await reminder.query("SET statement_timeout='8s'");
      await revoker.query('BEGIN');
      await revoker.query("SET LOCAL statement_timeout='8s'");
      const pid = (await revoker.query<{ pid: number }>('SELECT pg_backend_pid() AS pid')).rows[0].pid;
      const service = t.f.moduleRef.get(FamilyCodeJoinService, { strict: false });
      const actor: AuthenticatedUser = { id: who.userId, phoneNumber: 'fictional', sessionId: 'fictional-session', roles: [Role.REGISTERED_USER], branchIds: [], roleAssignments: [] };
      pending = service.remindAdmin(actor, request.id);
      // Attach handlers immediately: the old code deadlocks when resumed.
      const outcome = pending.then(value => ({ value }), error => ({ error }));
      let timer: ReturnType<typeof setTimeout> | undefined;
      try {
        await Promise.race([paused.promise, new Promise<never>((_, reject) => {
          timer = setTimeout(() => reject(new Error('Reminder did not reach its request lock')), 5000);
        })]);
      } finally { clearTimeout(timer); }
      spy.mockRestore();
      // Real revocation's relevant locks, on the second connection only.
      revoking = (async () => {
        await revoker.query('UPDATE family_codes SET revoked_at=NOW() WHERE id=$1', [code.id]);
        await revoker.query('SELECT id FROM family_code_join_requests WHERE code_id=$1 FOR UPDATE', [code.id]);
        await revoker.query('COMMIT');
      })();
      const revoked = revoking.then(() => null, error => error);
      let blocked = false;
      for (let i = 0; i < 200; i++) {
        blocked = (await reminder.query<{ blocked: boolean }>('SELECT cardinality(pg_blocking_pids($1))>0 AS blocked', [pid])).rows[0].blocked;
        if (blocked) break;
        await new Promise(resolve => setTimeout(resolve, 10));
      }
      expect(blocked).toBe(true);
      resume.release();
      expect(await outcome).not.toHaveProperty('error');
      expect(await revoked).toBeNull();
    } finally {
      resume.release(); spy.mockRestore();
      await Promise.allSettled([pending, revoking]);
      await revoker.query('ROLLBACK');
      await reminder.query('RESET statement_timeout');
      reminder.release(); revoker.release();
    }
  }, 30000);

  it.each(['revoked', 'expired', 'use', 'issuer', 'family'].flatMap(ending =>
    ['FAMILY_CODE_JOIN_WAITING', 'FAMILY_CODE_JOIN_CHAT_MESSAGE'].map(action => [ending, action] as const),
  ))('F2 delayed first sending and retry after %s: %s', async (ending, action) => {
    const { code, request } = await ask(t.who.Poksis);
    const admin = t.who.Pokowner.userId;
    const dispatcher = t.f.moduleRef.get(NotificationDispatcherService, { strict: false });
    let waiting = (await q("SELECT * FROM audit_outbox WHERE entity_id=$1 AND action='FAMILY_CODE_JOIN_WAITING' ORDER BY created_at DESC LIMIT 1", [request.id])).rows[0];
    expect(waiting).toBeDefined();
    if (action === 'FAMILY_CODE_JOIN_CHAT_MESSAGE') {
      waiting = (await q(`INSERT INTO audit_outbox(action,entity_type,entity_id,actor_id,new_value,family_id)
        SELECT $2,entity_type,entity_id,actor_id,new_value,family_id FROM audit_outbox WHERE id=$1 RETURNING *`,
      [waiting.id, action])).rows[0];
    }
    const notice = { action, entity_id: request.id, actor_id: null };
    expect(await joinReviewReceivers(t.db, notice, [admin])).toEqual([admin]);
    delete process.env.ALLOW_SIMULATED_NOTIFICATIONS;
    try { await dispatcher.processRecord(waiting); } finally { process.env.ALLOW_SIMULATED_NOTIFICATIONS = 'true'; }
    expect((await q("SELECT 1 FROM notification_dispatches WHERE outbox_id=$1 AND delivery_status='FAILED'", [waiting.id])).rowCount).toBeGreaterThan(0);
    try {
      if (ending === 'revoked') await t.must(t.who.Pokowner, 'post', `/genealogy/family-codes/${code.id}/revoke`, { removeWaiting: false });
      if (ending === 'expired') await q("UPDATE family_codes SET expires_at=NOW()-INTERVAL '1 second' WHERE id=$1", [code.id]);
      if (ending === 'use') await q('UPDATE family_code_uses SET ended_at=NOW() WHERE code_id=$1', [code.id]);
      if (ending === 'issuer') await q('UPDATE user_accounts SET is_suspended=TRUE WHERE id=$1', [t.who.Poksis.userId]);
      if (ending === 'family') await q("UPDATE families SET status='CLOSED' WHERE id=$1", [t.family]);
      expect((await q('SELECT status FROM family_code_join_requests WHERE id=$1', [request.id])).rows[0].status).toBe('WAITING');
      for (const action of ['FAMILY_CODE_JOIN_WAITING', 'FAMILY_CODE_JOIN_CHAT_MESSAGE']) {
        expect(await joinReviewReceivers(t.db, { ...notice, action }, [admin])).toEqual([]);
      }
      await q("UPDATE notification_dispatches SET next_retry_at=NULL WHERE outbox_id=$1", [waiting.id]);
      await dispatcher.retryFailedDispatches();
      // A different outbox row exercises a delayed first send independently of the failed dispatch.
      const delayed = { ...waiting, id: (await q('SELECT gen_random_uuid() AS id')).rows[0].id };
      await q(`INSERT INTO audit_outbox(id,action,entity_type,entity_id,actor_id,new_value,family_id)
        SELECT $2,action,entity_type,entity_id,actor_id,new_value,family_id FROM audit_outbox WHERE id=$1`, [waiting.id, delayed.id]);
      await dispatcher.processRecord(delayed);
      expect((await q("SELECT 1 FROM notification_dispatches WHERE outbox_id=ANY($1::uuid[]) AND delivery_status IN ('SENT','SIMULATED')", [[waiting.id, delayed.id]])).rows).toEqual([]);
    } finally {
      await q('UPDATE user_accounts SET is_suspended=FALSE WHERE id=$1', [t.who.Poksis.userId]);
      await q("UPDATE families SET status='ACTIVE' WHERE id=$1", [t.family]);
    }
  }, 60000);

  it('F3 facts travel once; a held off-page notice changes unread count; an ordinary page uses one list query', async () => {
    const reader = t.who.Pokowner.userId;
    const subject = t.p.Pokchild;
    const today = nptDateString(new Date());
    await q("UPDATE persons SET birth_date_ad=$2,dob_visibility='VERIFIED_COMMUNITY',profile_visibility='VERIFIED_COMMUNITY' WHERE id=$1", [subject, `1980-${today.slice(5)}`]);
    for (const ago of [0, 1]) {
      const occurrence = (await q(`INSERT INTO birthday_occurrences(person_id,occurrence_year,celebrate_on,due_at,status)
        VALUES($1,$2,$3::date - ($4 * INTERVAL '1 year'),NOW(),'EMITTED') RETURNING id`,
      [subject, Number(today.slice(0, 4)) - ago, today, ago])).rows[0].id;
      const outbox = (await q(`INSERT INTO audit_outbox(action,entity_type,entity_id)
        VALUES('BIRTHDAY_TODAY','BIRTHDAY_OCCURRENCE',$1) RETURNING id`, [occurrence])).rows[0].id;
      await q('UPDATE birthday_occurrences SET outbox_id=$2 WHERE id=$1', [occurrence, outbox]);
      await q('INSERT INTO birthday_notification_recipients(occurrence_id,outbox_id,user_id) VALUES($1,$2,$3)', [occurrence, outbox, reader]);
      await q(`INSERT INTO notification_inbox(recipient_user_id,outbox_id,category,action,message,destination,created_at,read_at)
        VALUES($1,$2,'BIRTHDAY','BIRTHDAY_TODAY','Fictional birthday','/calendar',NOW()-($3 * INTERVAL '1 year'),
          CASE WHEN $3=1 THEN NOW() END)`, [reader, outbox, ago]);
    }
    // Keep a person's old read history as well as several newer page rows.
    await q(`WITH made AS (
      INSERT INTO audit_outbox(action,entity_type,entity_id,created_at)
      SELECT 'CLAIM_APPROVED','CLAIM',gen_random_uuid()::text,NOW()+INTERVAL '1 minute' * g
      FROM generate_series(1,4) g RETURNING id,created_at
    ) INSERT INTO notification_inbox(recipient_user_id,outbox_id,category,action,message,destination,created_at)
      SELECT $1,id,'WORKFLOW','CLAIM_APPROVED','Fictional update','/claims',created_at FROM made`, [reader]);
    const inbox = t.f.moduleRef.get(NotificationInboxService, { strict: false });
    const original = t.db.query.bind(t.db);
    const batches: Array<Array<Record<string, unknown>>> = [];
    const spy = jest.spyOn(t.db, 'query').mockImplementation(async (sql, params) => {
      const result = await original(sql, params);
      if (sql.includes('AS person_notices')) batches.push(result.rows);
      return result;
    });
    try {
      const before = await inbox.list(reader, '2');
      expect(batches).toHaveLength(1);
      expect(batches[0].filter(r => r.person_notices != null)).toHaveLength(1);
      expect(batches[0][0].person_notices).toHaveLength(2);
      expect(batches[0][0].person_notices).toEqual(expect.arrayContaining([expect.objectContaining({ person_id: subject })]));
      batches.length = 0;
      await q("UPDATE persons SET dob_visibility='PRIVATE' WHERE id=$1", [subject]);
      const after = await inbox.list(reader, '2');
      expect(after.items).toEqual(before.items);
      expect(after.unreadCount).toBe(before.unreadCount - 1);
      expect(batches).toHaveLength(2);
      expect(batches[1].every(r => r.person_notices == null)).toBe(true);
    } finally { spy.mockRestore(); }
  }, 60000);
});
