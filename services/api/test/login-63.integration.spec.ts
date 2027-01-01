import * as request from 'supertest';
import type { Request, Response } from 'express';
import { randomUUID } from 'crypto';
import type { Pool, PoolClient } from 'pg';
import { privacyApp } from './support/privacy-app';
import { requestQueryBudget } from '../src/database/request-query-budget';
import { AuthService } from '../src/modules/auth/auth.service';
import { EmailAuthService } from '../src/modules/auth/email/email-auth.service';
import * as passwords from '../src/modules/auth/email/password.crypto';

const secret = 'fictional-courtyard-lantern-63';
const path = '/auth/email/password/login';

describe('LOGIN-63 PostgreSQL atomicity, races and statement budgets', () => {
  let f: Awaited<ReturnType<typeof privacyApp>>;
  let hash: string;
  const env = { ...process.env };
  beforeAll(async () => {
    process.env.EMAIL_OTP_HASH_KEY = 'fictional-login-63-key-at-least-32-characters';
    f = await privacyApp('login63', app => app.use(requestQueryBudget));
    hash = await passwords.hashPassword(secret);
    // Initialize both physical connections with the HTTP deadline before counting.
    await new Promise<void>((resolve, reject) => requestQueryBudget({ path, method: 'POST' } as Request, {} as Response, () => {
      (async () => {
        const clients = await Promise.all([f.db.getClient(), f.db.getClient()]);
        clients.forEach(c => c.release());
      })().then(resolve, reject);
    }));
  }, 60000);
  afterEach(() => jest.restoreAllMocks());
  afterAll(async () => { await f?.close(); process.env = env; });

  async function member(passwordHash: string | null = hash, withRole = true) {
    const id = await f.account();
    const email = `fictional-${randomUUID()}@example.invalid`;
    await f.db.query('INSERT INTO account_email_identities(user_id,email,password_hash,password_set_at) VALUES($1,$2,$3,CASE WHEN $3::text IS NULL THEN NULL ELSE now() END)', [id, email, passwordHash]);
    if (withRole) await f.db.query("INSERT INTO user_roles(user_id,role) VALUES($1,'REGISTERED_USER')", [id]);
    return { id, email };
  }
  const login = (email: string, password = secret) => request(f.app.getHttpServer()).post(path).send({ email, password });
  const sessions = async (id: string) => (await f.db.query<{ n: number }>('SELECT count(*)::int AS n FROM user_sessions WHERE user_id=$1', [id])).rows[0].n;
  const evidence = async (id: string) => (await f.db.query<{ action: string }>(
    "SELECT action FROM audit_outbox WHERE entity_id=$1 AND action IN ('LOGIN','PASSWORD_LOGIN_SUCCEEDED') ORDER BY action", [id])).rows.map(r => r.action);

  async function measured<T>(run: () => PromiseLike<T>) {
    const pool = Reflect.get(f.db, 'pool') as Pool;
    const originals = new Map<PoolClient, PoolClient['query']>();
    const sql: string[] = [];
    let active = 0, maximum = 0;
    const acquire = (client: PoolClient) => {
      active++; maximum = Math.max(maximum, active);
      const original = client.query; originals.set(client, original);
      client.query = ((...args: unknown[]) => {
        sql.push(typeof args[0] === 'string' ? args[0] : (args[0] as { text: string }).text);
        return Reflect.apply(original, client, args);
      }) as PoolClient['query'];
    };
    const release = (_error: Error | undefined, client: PoolClient) => {
      active--; const original = originals.get(client);
      if (original) client.query = original;
      originals.delete(client);
    };
    pool.on('acquire', acquire); pool.on('release', release);
    // A connection that last served a background job first gets its time limit back.
    try { const response = await run(); return { response, sql: sql.filter(q => !/^\s*(SET|RESET)\b/i.test(q)), maximum }; }
    finally { pool.removeListener('acquire', acquire); pool.removeListener('release', release); }
  }

  it('LOGIN-63 warm success has six statements, five dependency stages and two connections at most', async () => {
    const m = await member();
    const result = await measured(() => login(m.email));
    expect(result.response.status).toBe(200);
    expect(result.sql).toHaveLength(6);
    expect(result.maximum).toBeLessThanOrEqual(2);
    expect(result.sql[0]).toContain('account_email_identities');
    expect(result.sql[1]).toContain('SELECT * FROM user_accounts');
    expect(result.sql[2]).toContain('AS roles');
    expect(result.sql[3]).toBe('BEGIN');
    expect(result.sql[4]).toContain('WITH locked');
    expect(result.sql[5]).toBe('COMMIT');
    expect(await evidence(m.id)).toEqual(['LOGIN', 'PASSWORD_LOGIN_SUCCEEDED']);
  });

  it('LOGIN-63 rejection paths have identical answers, four statements and read barriers', async () => {
    const traces: string[][] = [], bodies: unknown[] = [];
    for (const state of ['unknown', 'wrong', 'no-password', 'suspended', 'deleted', 'not-invited']) {
      const m = await member(state === 'no-password' ? null : hash);
      if (state === 'suspended') await f.db.query('UPDATE user_accounts SET is_suspended=true WHERE id=$1', [m.id]);
      if (state === 'deleted') await f.db.query('UPDATE user_accounts SET deleted_at=NOW() WHERE id=$1', [m.id]);
      const invitation = jest.spyOn(f.app.get(EmailAuthService), 'isDestinationAllowed').mockResolvedValue(state !== 'not-invited');
      const result = await measured(() => login(state === 'unknown' ? `unknown-${randomUUID()}@example.invalid` : m.email,
        state === 'wrong' ? 'fictional-wrong-password-63' : secret));
      invitation.mockRestore();
      expect(result.response.status).toBe(401);
      expect(result.maximum).toBeLessThanOrEqual(2);
      expect(result.sql).toHaveLength(4);
      traces.push(result.sql); bodies.push(result.response.body);
      expect(await sessions(m.id)).toBe(0);
    }
    for (const trace of traces) expect(trace).toEqual(traces[0]);
    for (const body of bodies) expect(body).toEqual(bodies[0]);
  });

  it.each(['suspended', 'password changed', 'deleted', 'inactive', 'signed out elsewhere'])('LOGIN-63 answers rightly for an account %s during scrypt after speculative reads', async state => {
    const m = await member();
    await f.token(m.id); // Another phone is signed in.
    let ready!: () => void, release!: () => void;
    const prepared = new Promise<void>(resolve => { ready = resolve; });
    const gate = new Promise<void>(resolve => { release = resolve; });
    const originalVerify = passwords.verifyPassword;
    jest.spyOn(passwords, 'verifyPassword').mockImplementation(async (...args) => {
      const ok = await originalVerify(...args); await gate; return ok;
    });
    const auth = f.app.get(AuthService);
    const originalRead = auth.preparePasswordSession.bind(auth);
    jest.spyOn(auth, 'preparePasswordSession').mockImplementation(async id => {
      const result = await originalRead(id); ready(); return result;
    });
    const response = login(m.email).then(r => r);
    try {
      await prepared;
      if (state === 'signed out elsewhere') await f.db.query('UPDATE user_sessions SET revoked_at=NOW() WHERE user_id=$1', [m.id]);
      else if (state === 'password changed') await f.db.query('UPDATE account_email_identities SET password_hash=$2 WHERE user_id=$1',
        [m.id, await passwords.hashPassword('fictional-other-lantern-64')]);
      else if (state === 'suspended') await f.db.query('UPDATE user_accounts SET is_suspended=true WHERE id=$1', [m.id]);
      else if (state === 'deleted') await f.db.query('UPDATE user_accounts SET deleted_at=NOW() WHERE id=$1', [m.id]);
      else await f.db.query('UPDATE user_accounts SET is_active=false WHERE id=$1', [m.id]);
    } finally { release(); }
    if (state === 'signed out elsewhere') {
      // Every refresh on another phone ends its old session: that never makes a right password wrong.
      expect((await response).status).toBe(200);
      expect(await sessions(m.id)).toBe(2);
      return;
    }
    expect((await response).status).toBe(401);
    expect(await sessions(m.id)).toBe(1);
    expect(await evidence(m.id)).toEqual([]);
  });

  it('LOGIN-63 PASSWORD_LOGIN_SUCCEEDED audit insertion failure rolls back the session and deletion cancellation', async () => {
    const m = await member();
    await f.db.query("UPDATE user_accounts SET deletion_requested_at=NOW(),deletion_effective_at=NOW()+INTERVAL '2 days' WHERE id=$1", [m.id]);
    await f.db.query(`CREATE FUNCTION login63_fail_audit() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN IF NEW.action='PASSWORD_LOGIN_SUCCEEDED' THEN RAISE EXCEPTION 'Fictional audit failure'; END IF; RETURN NEW; END $$`);
    await f.db.query('CREATE TRIGGER login63_fail BEFORE INSERT ON audit_outbox FOR EACH ROW EXECUTE FUNCTION login63_fail_audit()');
    try {
      expect((await login(m.email)).status).toBe(503);
      expect(await sessions(m.id)).toBe(0);
      expect(await evidence(m.id)).toEqual([]);
      expect((await f.db.query<{ pending: boolean }>('SELECT deletion_effective_at IS NOT NULL AS pending FROM user_accounts WHERE id=$1', [m.id])).rows[0].pending).toBe(true);
    } finally {
      await f.db.query('DROP TRIGGER login63_fail ON audit_outbox');
      await f.db.query('DROP FUNCTION login63_fail_audit()');
    }
  });

  it.each([true, false])('LOGIN-63 simultaneous sign-ins both commit complete evidence (existing role: %s)', async withRole => {
    const m = await member(hash, withRole);
    const measuredResult = await measured(() => Promise.all([login(m.email), login(m.email)]));
    const result = measuredResult.response;
    // A cold connection can add a SET; the sign-in work itself stays bounded.
    expect(measuredResult.sql.filter(sql => !/^\s*(SET|RESET)\b/i.test(sql)).length).toBeLessThanOrEqual(withRole ? 12 : 14);
    expect(result.map(r => r.status)).toEqual([200, 200]);
    expect(result[0].body.refreshToken).not.toBe(result[1].body.refreshToken);
    expect(await sessions(m.id)).toBe(2);
    expect(await evidence(m.id)).toEqual(['LOGIN', 'LOGIN', 'PASSWORD_LOGIN_SUCCEEDED', 'PASSWORD_LOGIN_SUCCEEDED']);
    expect((await f.db.query<{ n: number }>('SELECT count(*)::int AS n FROM user_roles WHERE user_id=$1', [m.id])).rows[0].n).toBe(1);
  });

  it('LOGIN-63 cancels grace-period deletion with the same response and audit fields', async () => {
    const m = await member();
    await f.db.query("UPDATE user_accounts SET deletion_requested_at=NOW(),deletion_effective_at=NOW()+INTERVAL '2 days' WHERE id=$1", [m.id]);
    const result = await login(m.email);
    expect(result.status).toBe(200);
    expect(result.body.accountDeletionCancelled).toBe(true);
    const cancelled = (await f.db.query<{ new_value: unknown }>(
      "SELECT new_value FROM audit_outbox WHERE entity_id=$1 AND action='ACCOUNT_DELETION_CANCELLED'", [m.id])).rows;
    expect(cancelled).toEqual([{ new_value: { cancelledBy: 'sign_in' } }]);
  });

  it('LOGIN-63 says so when the day of deletion has come', async () => {
    const m = await member();
    await f.db.query("UPDATE user_accounts SET deletion_requested_at=NOW()-INTERVAL '9 days',deletion_effective_at=NOW()-INTERVAL '1 hour' WHERE id=$1", [m.id]);
    const result = await login(m.email);
    expect([result.status, result.body.errorCode]).toEqual([403, 'AUTH_1008']);
    expect(await sessions(m.id)).toBe(0);
    expect((await login(m.email, 'fictional-wrong-lantern')).status).toBe(401);
  });
});
