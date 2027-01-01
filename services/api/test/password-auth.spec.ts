import 'reflect-metadata';
import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  ServiceUnavailableException,
  UnauthorizedException,
  ValidationPipe,
} from '@nestjs/common';
import { createHmac } from 'crypto';
import type { Request, Response } from 'express';
import { Role } from '@kashyap/contracts';
import type { AuthenticatedUser } from '../src/modules/auth/decorators/current-user.decorator';
import { EmailAuthController } from '../src/modules/auth/email/email-auth.controller';
import { PasswordLoginDto, SetEmailPasswordDto } from '../src/modules/auth/email/email.dto';
import {
  PasswordAuthService,
  PasswordRateLimitException,
} from '../src/modules/auth/email/password-auth.service';
import * as passwordCrypto from '../src/modules/auth/email/password.crypto';
import type { UserAccountRecord } from '../src/database/repositories/user.repository';

const HASH_KEY = 'unit-test-email-hash-key-at-least-32-chars';

const makeUser = (overrides: Partial<UserAccountRecord> = {}): UserAccountRecord => ({
  id: '00000000-0000-4000-8000-000000000001',
  phone_number: null,
  is_phone_verified: false,
  is_active: true,
  is_suspended: false,
  suspension_reason: null,
  preferred_language: 'ne',
  person_id: null,
  consent_given: true,
  consent_version: '1.0',
  consent_timestamp: new Date(),
  created_at: new Date(),
  updated_at: new Date(),
  deleted_at: null,
  ...overrides,
});

const makeOwner = (userId = '00000000-0000-4000-8000-000000000001'): AuthenticatedUser => ({
  id: userId,
  phoneNumber: '',
  roles: [Role.REGISTERED_USER],
  branchIds: [],
  roleAssignments: [{ role: Role.REGISTERED_USER, branchId: null }],
  sessionId: '00000000-0000-4000-8000-000000000010',
});

describe('AUTH-1 PasswordAuthService (unit)', () => {
  let validHash: string;
  const origEnv = process.env;

  beforeAll(async () => {
    validHash = await passwordCrypto.hashPassword('courtyard-lamp-9');
  }, 30000);

  beforeEach(() => {
    process.env = { ...origEnv, EMAIL_OTP_HASH_KEY: HASH_KEY };
  });

  afterEach(() => {
    process.env = origEnv;
    jest.restoreAllMocks();
  });

  function createHarness(opts?: {
    redisReady?: boolean;
    redisCount?: number;
    redisTtl?: number;
    invited?: boolean;
    fresh?: boolean;
  }) {
    const redis = {
      isReady: jest.fn(() => opts?.redisReady ?? true),
      eval: jest.fn().mockResolvedValue([opts?.redisCount ?? 1, opts?.redisTtl ?? 900]),
      del: jest.fn().mockResolvedValue(1),
    };
    const db = {
      query: jest.fn(),
      transaction: jest.fn(),
    };
    const users = {
      findById: jest.fn().mockResolvedValue(makeUser()),
    };
    const audit = {
      recordAuditIntent: jest.fn().mockResolvedValue({ id: 'audit-1' }),
    };
    const sessionResponse = {
      accessToken: 'access-tok',
      refreshToken: 'refresh-tok',
      expiresIn: 900,
      user: {
        id: makeUser().id,
        phoneNumber: '',
        roles: [Role.REGISTERED_USER],
        personId: null,
        isClaimed: false,
        isProfileComplete: false,
      },
    };
    const auth = {
      createVerifiedSession: jest.fn().mockResolvedValue(sessionResponse),
      preparePasswordSession: jest.fn().mockResolvedValue({ roles: [] }),
    };
    const emailAuth = {
      digest: jest.fn((value: string) =>
        createHmac('sha256', HASH_KEY).update(value).digest('hex'),
      ),
      isDestinationAllowed: jest.fn().mockResolvedValue(opts?.invited ?? true),
      isFreshOwner: jest.fn().mockResolvedValue(opts?.fresh ?? true),
    };
    const service = new PasswordAuthService(
      redis as unknown as ConstructorParameters<typeof PasswordAuthService>[0],
      db as unknown as ConstructorParameters<typeof PasswordAuthService>[1],
      users as unknown as ConstructorParameters<typeof PasswordAuthService>[2],
      audit as unknown as ConstructorParameters<typeof PasswordAuthService>[3],
      auth as unknown as ConstructorParameters<typeof PasswordAuthService>[4],
      emailAuth as unknown as ConstructorParameters<typeof PasswordAuthService>[5],
    );
    return { service, redis, db, users, audit, auth, emailAuth, sessionResponse };
  }

  it('logs in with valid password, clears throttle counter, uses createVerifiedSession and audits without secrets', async () => {
    const h = createHarness();
    h.db.query.mockResolvedValueOnce({
      rows: [{
        user_id: makeUser().id,
        password_hash: validHash,
        is_active: true,
        is_suspended: false,
        deleted_at: null,
      }],
    });

    const result = await h.service.login(
      { email: 'member@example.org', password: 'courtyard-lamp-9' },
      '127.0.0.1',
      'unit-agent',
    );

    expect(result).toEqual(h.sessionResponse);
    // Throttle key uses keyed digest, never plain email
    const keyArg = h.redis.eval.mock.calls[0][2] as string;
    expect(keyArg).not.toContain('member@example.org');
    expect(h.redis.del).toHaveBeenCalledWith(keyArg);
    expect(h.auth.createVerifiedSession).toHaveBeenCalledTimes(1);
    expect(h.audit.recordAuditIntent).not.toHaveBeenCalled();
    expect((h.auth.createVerifiedSession.mock.calls as unknown[][])[0].slice(5)).toEqual([
      undefined, { roles: [], passwordHash: expect.any(String) },
    ]);
  }, 30000);

  it.each([
    ['unknown email', [], true],
    ['no password set', [{ user_id: 'u1', password_hash: null, is_active: true, is_suspended: false, deleted_at: null }], true],
    ['wrong password', [{ user_id: 'u1', password_hash: 'REPLACE', is_active: true, is_suspended: false, deleted_at: null }], true],
    ['suspended account', [{ user_id: 'u1', password_hash: 'REPLACE', is_active: true, is_suspended: true, deleted_at: null }], true],
    ['deleted account', [{ user_id: 'u1', password_hash: 'REPLACE', is_active: false, is_suspended: false, deleted_at: new Date() }], true],
    ['not invited', [{ user_id: 'u1', password_hash: 'REPLACE', is_active: true, is_suspended: false, deleted_at: null }], false],
  ])('returns identical generic 401 and runs exactly one scrypt verify for %s', async (_label, rows, invited) => {
    const h = createHarness({ invited });
    const hydrated = rows.map((r) =>
      r.password_hash === 'REPLACE' ? { ...r, password_hash: validHash } : r,
    );
    h.db.query.mockResolvedValueOnce({ rows: hydrated });
    const verifySpy = jest.spyOn(passwordCrypto, 'verifyPassword');

    const submitted = _label === 'wrong password' ? 'wrong-secret-word' : 'courtyard-lamp-9';
    await expect(
      h.service.login({ email: 'member@example.org', password: submitted }, '127.0.0.1', 'agent'),
    ).rejects.toThrow(new UnauthorizedException('Email or password is incorrect'));

    expect(verifySpy).toHaveBeenCalledTimes(1);
    if (hydrated.length === 0 || !hydrated[0].password_hash) {
      expect(verifySpy).toHaveBeenCalledWith(submitted, passwordCrypto.DUMMY_PASSWORD_HASH);
    }
    expect(h.redis.del).not.toHaveBeenCalled();
    expect(h.auth.createVerifiedSession).not.toHaveBeenCalled();
    // LOGIN-63: identical read count/order for every rejection, including unknown.
    expect(h.users.findById).toHaveBeenCalledTimes(1);
    expect(h.auth.preparePasswordSession).toHaveBeenCalledTimes(1);
    expect(h.db.query).toHaveBeenCalledTimes(1);
    expect(h.users.findById.mock.invocationCallOrder[0]).toBeLessThan(
      h.auth.preparePasswordSession.mock.invocationCallOrder[0]);
    expect(h.auth.preparePasswordSession.mock.invocationCallOrder[0]).toBeLessThan(
      h.audit.recordAuditIntent.mock.invocationCallOrder[0]);
    const auditCall = h.audit.recordAuditIntent.mock.calls[0][0];
    expect(auditCall.action).toBe('PASSWORD_LOGIN_REJECTED');
    expect(JSON.stringify(auditCall)).not.toContain('member@example.org');
    expect(JSON.stringify(auditCall)).not.toContain(submitted);
    expect(auditCall.actorId).toBeUndefined();
  }, 60000);

  it.each(['unknown', 'wrong', 'no-password', 'suspended', 'deleted', 'not-invited'])(
    'LOGIN-63 %s starts both read lanes during scrypt and waits at the same barriers', async state => {
    const h = createHarness({ invited: state !== 'not-invited' });
    h.db.query.mockResolvedValue({ rows: state === 'unknown' ? [] : [{
      user_id: makeUser().id, password_hash: state === 'no-password' ? null : validHash,
      is_active: true, is_suspended: state === 'suspended', deleted_at: state === 'deleted' ? new Date() : null,
    }] });
    let finishPassword!: (ok: boolean) => void;
    let finishReads!: (user: UserAccountRecord) => void;
    jest.spyOn(passwordCrypto, 'verifyPassword').mockImplementation(() => new Promise(resolve => { finishPassword = resolve; }));
    h.users.findById.mockImplementation(() => new Promise(resolve => { finishReads = resolve; }));
    const result = h.service.login({ email: 'fictional@example.invalid', password: 'fictional' }, '127.0.0.1', 'agent');
    const rejected = expect(result).rejects.toThrow(UnauthorizedException);
    await new Promise<void>(resolve => setImmediate(resolve));
    expect(h.users.findById).toHaveBeenCalledTimes(1);
    expect(h.emailAuth.isDestinationAllowed).toHaveBeenCalledTimes(1);
    finishPassword(state !== 'wrong');
    await new Promise<void>(resolve => setImmediate(resolve));
    expect(h.audit.recordAuditIntent).not.toHaveBeenCalled();
    finishReads(makeUser());
    await rejected;
    expect(h.auth.preparePasswordSession).toHaveBeenCalledTimes(1);
  });

  it('LOGIN-63 maps a locked suspension or changed password to the identical answer', async () => {
    const h = createHarness();
    h.db.query.mockResolvedValue({ rows: [{ user_id: makeUser().id, password_hash: validHash,
      is_active: true, is_suspended: false, deleted_at: null }] });
    jest.spyOn(passwordCrypto, 'verifyPassword').mockResolvedValue(true);
    h.auth.createVerifiedSession.mockRejectedValue(new UnauthorizedException('Email or password is incorrect'));
    await expect(h.service.login({ email: 'fictional@example.invalid', password: 'fictional' },
      '127.0.0.1', 'agent')).rejects.toThrow(new UnauthorizedException('Email or password is incorrect'));
    expect(h.audit.recordAuditIntent).toHaveBeenCalledWith(expect.objectContaining({ action: 'PASSWORD_LOGIN_REJECTED' }));
  });

  it('returns 429 with retryAfter when above 10 attempts for both existing and unknown addresses', async () => {
    const h = createHarness({ redisCount: 11, redisTtl: 420 });
    await expect(
      h.service.login({ email: 'nobody@example.org', password: 'courtyard-lamp-9' }, '127.0.0.1', 'agent'),
    ).rejects.toMatchObject({ status: 429, retryAfterSeconds: 420 });
    expect(h.db.query).not.toHaveBeenCalled();
  });

  it('returns 503 when Redis is not ready and never skips throttle', async () => {
    const h = createHarness({ redisReady: false });
    await expect(
      h.service.login({ email: 'member@example.org', password: 'courtyard-lamp-9' }, '127.0.0.1', 'agent'),
    ).rejects.toBeInstanceOf(ServiceUnavailableException);
    expect(h.db.query).not.toHaveBeenCalled();
  });

  it('reports password status without exposing hash or email', async () => {
    const h = createHarness();
    h.db.query.mockResolvedValueOnce({ rows: [] });
    expect(await h.service.status(makeOwner())).toEqual({ available: false, set: false });
    h.db.query.mockResolvedValueOnce({ rows: [{ password_hash: null }] });
    expect(await h.service.status(makeOwner())).toEqual({ available: true, set: false });
    h.db.query.mockResolvedValueOnce({ rows: [{ password_hash: validHash }] });
    expect(await h.service.status(makeOwner())).toEqual({ available: true, set: true });
  });

  it('rejects setPassword with 409 when account has no email identity', async () => {
    const h = createHarness();
    h.db.query.mockResolvedValueOnce({ rows: [] });
    await expect(
      h.service.setPassword(makeOwner(), { password: 'new-garden-path' }, '127.0.0.1'),
    ).rejects.toBeInstanceOf(ConflictException);
  });

  it('requires currentPassword when session is stale and throttles wrong guesses', async () => {
    const h = createHarness({ fresh: false });
    h.db.query.mockResolvedValueOnce({
      rows: [{ email: 'member@example.org', password_hash: validHash }],
    });
    await expect(
      h.service.setPassword(makeOwner(), { password: 'new-garden-path' }, '127.0.0.1'),
    ).rejects.toBeInstanceOf(ForbiddenException);

    h.db.query.mockResolvedValueOnce({
      rows: [{ email: 'member@example.org', password_hash: validHash }],
    });
    await expect(
      h.service.setPassword(
        makeOwner(),
        { password: 'new-garden-path', currentPassword: 'wrong-password-1' },
        '127.0.0.1',
      ),
    ).rejects.toBeInstanceOf(ForbiddenException);
    expect(h.redis.eval).toHaveBeenCalledTimes(1);
    expect(h.redis.del).not.toHaveBeenCalled();

    // 11th attempt hits 429 on the same throttle counter
    const throttled = createHarness({ fresh: false, redisCount: 11, redisTtl: 300 });
    throttled.db.query.mockResolvedValueOnce({
      rows: [{ email: 'member@example.org', password_hash: validHash }],
    });
    await expect(
      throttled.service.setPassword(
        makeOwner(),
        { password: 'new-garden-path', currentPassword: 'courtyard-lamp-9' },
        '127.0.0.1',
      ),
    ).rejects.toMatchObject({ status: 429, retryAfterSeconds: 300 });
  }, 30000);

  it('counts password changes apart from sign-in attempts, so strangers cannot block them', async () => {
    const h = createHarness({ fresh: false });
    h.db.query.mockResolvedValueOnce({ rows: [] });
    await h.service.login({ email: 'member@example.org', password: 'wrong-password-1' }, '127.0.0.1', 'agent').catch(() => undefined);
    h.db.query.mockResolvedValueOnce({ rows: [{ email: 'member@example.org', password_hash: validHash }] });
    await h.service.setPassword(makeOwner(), { password: 'new-garden-path', currentPassword: 'wrong-password-1' }, '127.0.0.1').catch(() => undefined);
    const keys = h.redis.eval.mock.calls.map((call) => call[2]);
    expect(keys).toHaveLength(2);
    expect(keys[1]).not.toBe(keys[0]);
  }, 30000);

  it('sets password in a transaction for fresh session and revokes other families when changing', async () => {
    const h = createHarness({ fresh: true });
    const queries: Array<{ sql: string; params?: unknown[] }> = [];
    const tx = {
      query: jest.fn(async (sql: string, params?: unknown[]) => {
        queries.push({ sql, params });
        if (sql.includes('FROM user_accounts')) {
          return { rows: [{ id: makeOwner().id, is_active: true, is_suspended: false, deleted_at: null }] };
        }
        if (sql.includes('FROM account_email_identities')) {
          return { rows: [{ email: 'member@example.org', password_hash: validHash }] };
        }
        if (sql.includes('SELECT id, session_family_id')) {
          return {
            rows: [
              { id: makeOwner().sessionId, session_family_id: 'fam-b' },
              { id: 'other-sess', session_family_id: 'fam-a' },
            ],
          };
        }
        if (sql.includes('SELECT id, session_family_id, revoked_at')) {
          return {
            rows: [
              {
                id: makeOwner().sessionId,
                session_family_id: 'fam-b',
                revoked_at: null,
                expires_at: new Date(Date.now() + 60000),
              },
            ],
          };
        }
        if (sql.includes('CURRENT_TIMESTAMP AS now')) {
          return { rows: [{ now: new Date() }] };
        }
        return { rows: [], rowCount: 1 };
      }),
    };
    h.db.query.mockResolvedValueOnce({
      rows: [{ email: 'member@example.org', password_hash: validHash }],
    });
    h.db.transaction.mockImplementationOnce(async (fn: (client: typeof tx) => Promise<void>) => fn(tx));

    const res = await h.service.setPassword(
      makeOwner(),
      { password: 'new-garden-path' },
      '127.0.0.1',
    );
    expect(res).toEqual({ set: true });

    // Lock order: user_accounts -> account_email_identities -> sorted advisory locks -> sessions ORDER BY id
    const advisoryCalls = queries.filter((q) => q.sql.includes('pg_advisory_xact_lock'));
    expect(advisoryCalls.map((q) => q.params?.[0])).toEqual(['session-family:fam-a', 'session-family:fam-b']);
    const revokeCall = queries.find((q) => q.sql.includes('UPDATE user_sessions'));
    expect(revokeCall?.params).toEqual([makeOwner().id, 'fam-b']);

    const auditCall = h.audit.recordAuditIntent.mock.calls[0][0];
    expect(auditCall.action).toBe('PASSWORD_CHANGED');
    expect(JSON.stringify(auditCall)).not.toContain('new-garden-path');
    expect(JSON.stringify(auditCall)).not.toContain('scrypt$');
  }, 30000);

  it('rejects weak passwords with 400 after authorization', async () => {
    const h = createHarness({ fresh: true });
    h.db.query.mockResolvedValueOnce({
      rows: [{ email: 'member@example.org', password_hash: null }],
    });
    await expect(
      h.service.setPassword(makeOwner(), { password: 'password1' }, '127.0.0.1'),
    ).rejects.toBeInstanceOf(BadRequestException);
    expect(h.db.transaction).not.toHaveBeenCalled();
  });

  it('validates DTOs with forbidNonWhitelisted and never echoes password values', async () => {
    const pipe = new ValidationPipe({ whitelist: true, transform: true, forbidNonWhitelisted: true });
    const secret = 'super-secret-too-long-'.repeat(10);

    let loginError = '';
    try {
      await pipe.transform(
        { email: 'member@example.org', password: secret },
        { type: 'body', metatype: PasswordLoginDto },
      );
    } catch (err) {
      loginError = JSON.stringify(err instanceof BadRequestException ? err.getResponse() : err);
    }
    expect(loginError).toContain('Password must be at most 128 characters');
    expect(loginError).not.toContain('super-secret-too-long');

    await expect(
      pipe.transform(
        { password: 'new-garden-path', extraField: true },
        { type: 'body', metatype: SetEmailPasswordDto },
      ),
    ).rejects.toBeInstanceOf(BadRequestException);
  });

  it('controller rejects browser Origin/Referer on login and sets Retry-After on 429', async () => {
    const passwordService = {
      login: jest.fn().mockRejectedValue(new PasswordRateLimitException(777)),
      status: jest.fn(),
      setPassword: jest.fn().mockRejectedValue(new PasswordRateLimitException(555)),
    };
    const controller = new EmailAuthController(
      {} as unknown as ConstructorParameters<typeof EmailAuthController>[0],
      passwordService as unknown as ConstructorParameters<typeof EmailAuthController>[1],
    );
    const setHeader = jest.fn();
    const res = { setHeader } as unknown as Response;

    await expect(
      controller.passwordLogin(
        { email: 'member@example.org', password: 'courtyard-lamp-9' },
        { headers: { origin: 'https://example.org' }, ip: '127.0.0.1', socket: {} } as unknown as Request,
        res,
      ),
    ).rejects.toBeInstanceOf(ForbiddenException);

    await expect(
      controller.passwordLogin(
        { email: 'member@example.org', password: 'courtyard-lamp-9' },
        { headers: { referer: 'https://example.org/' }, ip: '127.0.0.1', socket: {} } as unknown as Request,
        res,
      ),
    ).rejects.toBeInstanceOf(ForbiddenException);

    await expect(
      controller.passwordLogin(
        { email: 'member@example.org', password: 'courtyard-lamp-9' },
        { headers: {}, ip: '127.0.0.1', socket: {} } as unknown as Request,
        res,
      ),
    ).rejects.toBeInstanceOf(PasswordRateLimitException);
    expect(setHeader).toHaveBeenCalledWith('Retry-After', '777');

    setHeader.mockClear();
    await expect(
      controller.setPassword(
        { password: 'new-garden-path', currentPassword: 'old-password-1' },
        { headers: {}, ip: '127.0.0.1', socket: {} } as unknown as Request,
        res,
        makeOwner(),
      ),
    ).rejects.toBeInstanceOf(PasswordRateLimitException);
    expect(setHeader).toHaveBeenCalledWith('Retry-After', '555');
  });
});
