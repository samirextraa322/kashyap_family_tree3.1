import { INestApplication, ValidationPipe } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import { createHmac, randomUUID } from 'crypto';
import { AppModule } from '../src/app.module';
import { CaptureEmailProvider, EmailProvider } from '../src/modules/auth/email/email-provider';
import { AccountDeletionService } from '../src/modules/profile/account-deletion.service';
import { RedisService } from '../src/redis/redis.service';
import { createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

describe('AUTH-1 email + password with PostgreSQL and Redis', () => {
  let app: INestApplication;
  let db: DisposableDatabase;
  let base: string;
  let redis: RedisService;
  const capture = new CaptureEmailProvider();
  const uniqueEmail = () => 'pw-' + randomUUID() + '@example.org';

  const req = async (
    method: 'GET' | 'POST',
    path: string,
    body?: unknown,
    token?: string,
    extraHeaders?: Record<string, string>,
  ) => {
    const response = await fetch(base + path, {
      method,
      headers: {
        ...(body !== undefined ? { 'content-type': 'application/json' } : {}),
        ...(token ? { authorization: 'Bearer ' + token } : {}),
        ...extraHeaders,
      },
      body: body !== undefined ? JSON.stringify(body) : undefined,
    });
    return {
      status: response.status,
      body: (await response.json()) as Record<string, unknown>,
      headers: response.headers,
    };
  };

  const signUpByCode = async (email = uniqueEmail()) => {
    const r = await req('POST', '/auth/email/request', { email });
    expect(r.status).toBe(200);
    const code = capture.takeCode(email)!;
    expect(code).toMatch(/^\d{6}$/);
    const v = await req('POST', '/auth/email/native/verify', {
      otpSessionId: r.body.otpSessionId,
      code,
    });
    expect(v.status).toBe(200);
    return {
      email,
      accessToken: v.body.accessToken as string,
      refreshToken: v.body.refreshToken as string,
      user: v.body.user as Record<string, unknown>,
    };
  };

  beforeAll(async () => {
    process.env.NODE_ENV = 'test';
    process.env.EMAIL_OTP_HASH_KEY = 'isolated-email-test-key-at-least-32-characters';
    db = await createDisposableDatabase('password_auth');
    const module = await Test.createTestingModule({ imports: [AppModule] })
      .overrideProvider(EmailProvider)
      .useValue(capture)
      .compile();
    app = module.createNestApplication();
    app.useGlobalPipes(
      new ValidationPipe({ whitelist: true, transform: true, forbidNonWhitelisted: true }),
    );
    await app.init();
    await app.listen(0);
    base = 'http://127.0.0.1:' + app.getHttpServer().address().port;
    redis = app.get(RedisService);
  }, 60000);

  afterAll(async () => {
    await app?.close();
    await db?.cleanup();
  });

  it('signs up by code, sets a password, signs in with password, and keeps hash out of exports and audit', async () => {
    const member = await signUpByCode();
    const initial = await req('GET', '/auth/email/password', undefined, member.accessToken);
    expect(initial.status).toBe(200);
    expect(initial.body).toEqual({ available: true, set: false });
    expect(initial.headers.get('cache-control')).toContain('no-store');

    const secret = 'courtyard-lantern-42';
    const setRes = await req('POST', '/auth/email/password', { password: secret }, member.accessToken);
    expect(setRes.status).toBe(200);
    expect(setRes.body).toEqual({ set: true });
    expect(setRes.headers.get('cache-control')).toContain('no-store');

    const afterSet = await req('GET', '/auth/email/password', undefined, member.accessToken);
    expect(afterSet.body).toEqual({ available: true, set: true });

    const login = await req('POST', '/auth/email/password/login', {
      email: member.email,
      password: secret,
      deviceInfo: { deviceId: 'synthetic-device', platform: 'android', appVersion: '1.0.0' },
    });
    expect(login.status).toBe(200);
    expect(login.headers.get('cache-control')).toContain('no-store');
    expect(typeof login.body.accessToken).toBe('string');
    expect(typeof login.body.refreshToken).toBe('string');
    expect(login.body.user).toEqual(member.user);

    const dbRow = await db.client.query(
      'SELECT password_hash, password_set_at FROM account_email_identities WHERE user_id=$1',
      [member.user.id],
    );
    expect(dbRow.rows[0].password_hash).toMatch(/^scrypt\$15\$8\$3\$/);
    expect(dbRow.rows[0].password_set_at).not.toBeNull();

    // DB check rejects null/non-null mismatch.
    await expect(
      db.client.query(
        'UPDATE account_email_identities SET password_set_at=NULL WHERE user_id=$1',
        [member.user.id],
      ),
    ).rejects.toThrow();

    // Audit entries must never contain password, hash, or email.
    const audits = await db.client.query(
      `SELECT action, new_value, old_value FROM audit_outbox
        WHERE action IN ('PASSWORD_SET', 'PASSWORD_LOGIN_SUCCEEDED')`,
    );
    const serialized = JSON.stringify(audits.rows);
    expect(serialized).not.toContain(secret);
    expect(serialized).not.toContain('scrypt$');
    expect(serialized).not.toContain(member.email);

    // Data export must never contain password hash or timestamp.
    const exportRes = await req('GET', '/profile/export', undefined, login.body.accessToken as string);
    if (exportRes.status === 200) {
      const exportStr = JSON.stringify(exportRes.body);
      expect(exportStr).not.toContain('passwordHash');
      expect(exportStr).not.toContain('password_hash');
      expect(exportStr).not.toContain('scrypt$');
      expect(exportStr).not.toContain(secret);
    }
  }, 60000);

  it('returns identical body for wrong password and unknown email, and rejects browser origins', async () => {
    const member = await signUpByCode();
    await req('POST', '/auth/email/password', { password: 'garden-lantern-9' }, member.accessToken);

    const wrong = await req('POST', '/auth/email/password/login', {
      email: member.email,
      password: 'wrong-password-99',
    });
    const unknown = await req('POST', '/auth/email/password/login', {
      email: uniqueEmail(),
      password: 'wrong-password-99',
    });
    expect(wrong.status).toBe(401);
    expect(unknown.status).toBe(401);
    expect(wrong.body).toEqual(unknown.body);
    expect(wrong.body.message).toBe('Email or password is incorrect');

    const withOrigin = await req(
      'POST',
      '/auth/email/password/login',
      { email: member.email, password: 'garden-lantern-9' },
      undefined,
      { origin: 'https://example.org' },
    );
    expect(withOrigin.status).toBe(403);
  }, 60000);

  it('signs the portal in with the long-lived token in the cookie only, under the same limit', async () => {
    const member = await signUpByCode();
    await req('POST', '/auth/email/password', { password: 'garden-lantern-9' }, member.accessToken);
    const web = (password: string) => req('POST', '/auth/email/password/web-login', { email: member.email, password },
      undefined, { origin: 'http://localhost:3002' });

    const good = await web('garden-lantern-9');
    expect(good.status).toBe(200);
    expect(good.headers.get('cache-control')).toContain('no-store');
    expect(typeof good.body.accessToken).toBe('string');
    expect(good.body.user).toEqual(member.user);
    expect(JSON.stringify(good.body)).not.toContain('refreshToken');
    const cookie = good.headers.get('set-cookie') ?? '';
    expect(cookie).toMatch(/^refreshToken=[^;]+;/);
    expect(cookie).toContain('HttpOnly');

    const wrong = await web('wrong-password-99');
    expect(wrong.status).toBe(401);
    expect(wrong.headers.get('set-cookie')).toBeNull();
    // Tries in the portal and in the app count together.
    for (let i = 0; i < 9; i++) await req('POST', '/auth/email/password/login', { email: member.email, password: 'wrong-password-99' });
    expect((await web('garden-lantern-9')).status).toBe(429);
  }, 60000);

  it('throttles above 10 attempts identically for existing and unknown addresses without storing plain email', async () => {
    const unknown = uniqueEmail();
    for (let i = 0; i < 10; i++) {
      const res = await req('POST', '/auth/email/password/login', {
        email: unknown,
        password: 'wrong-password-99',
      });
      expect(res.status).toBe(401);
    }
    const eleventh = await req('POST', '/auth/email/password/login', {
      email: unknown,
      password: 'wrong-password-99',
    });
    expect(eleventh.status).toBe(429);
    expect(Number(eleventh.headers.get('retry-after'))).toBeGreaterThan(0);

    const expectedKey =
      'email:pw:attempts:' +
      createHmac('sha256', process.env.EMAIL_OTP_HASH_KEY!)
        .update('password:' + unknown)
        .digest('hex');
    expect(expectedKey).not.toContain(unknown);
    expect(Number(await redis.get(expectedKey))).toBeGreaterThan(10);
  }, 90000);

  it('revokes other devices on password change while keeping the current session, and requires currentPassword when stale', async () => {
    const member = await signUpByCode();
    await req('POST', '/auth/email/password', { password: 'first-lantern-11' }, member.accessToken);

    // Second device signs in with the password.
    const otherDevice = await req('POST', '/auth/email/password/login', {
      email: member.email,
      password: 'first-lantern-11',
    });
    expect(otherDevice.status).toBe(200);

    // Backdate member's current session so it is older than 5 minutes.
    await db.client.query(
      `UPDATE user_sessions SET authenticated_at = NOW() - INTERVAL '10 minutes'
        WHERE user_id = $1 AND refresh_token_hash = $2`,
      [
        member.user.id,
        require('crypto').createHash('sha256').update(member.refreshToken).digest('hex'),
      ],
    );

    // Stale session without currentPassword -> 403.
    const missingCurrent = await req(
      'POST',
      '/auth/email/password',
      { password: 'second-lantern-22' },
      member.accessToken,
    );
    expect(missingCurrent.status).toBe(403);

    // Stale session with valid currentPassword -> 200 and revokes other device.
    const changed = await req(
      'POST',
      '/auth/email/password',
      { password: 'second-lantern-22', currentPassword: 'first-lantern-11' },
      member.accessToken,
    );
    expect(changed.status).toBe(200);

    // Current session still works.
    const currentStatus = await req('GET', '/auth/email/password', undefined, member.accessToken);
    expect(currentStatus.status).toBe(200);

    // Other device session is revoked.
    const otherStatus = await req(
      'GET',
      '/auth/email/password',
      undefined,
      otherDevice.body.accessToken as string,
    );
    expect(otherStatus.status).toBe(401);
  }, 60000);

  it('removes the password hash when an account is deleted', async () => {
    const member = await signUpByCode();
    await req('POST', '/auth/email/password', { password: 'delete-lantern-33' }, member.accessToken);

    const deletion = await req('POST', '/profile/delete-challenge', {}, member.accessToken);
    const code = capture.takeCode(member.email)!;
    await req(
      'POST',
      '/profile/delete',
      { challengeId: deletion.body.challengeId, otp: code },
      member.accessToken,
    );
    await app.get(AccountDeletionService).runDue(new Date(Date.now() + 31 * 86400000));

    const remaining = await db.client.query(
      'SELECT * FROM account_email_identities WHERE user_id=$1',
      [member.user.id],
    );
    expect(remaining.rows).toHaveLength(0);
  }, 60000);
});
