import { mkdtempSync, rmSync, writeFileSync } from 'fs';
import { tmpdir } from 'os';
import { join } from 'path';
import { spawnSync } from 'child_process';
import { ConfigValidationError, loadAppConfig } from '../src/platform/config/app-config';
import { realFamilyReport } from '../src/platform/config/check-real-family.command';
import { REAL_FAMILY_SETTINGS } from '../src/platform/config/real-family';

// Everything here is made up.
const dir = mkdtempSync(join(tmpdir(), 'guard-70-'));
const CA = join(dir, 'ca.pem');
writeFileSync(CA, '-----BEGIN CERTIFICATE-----\nfiction\n-----END CERTIFICATE-----\n');
afterAll(() => rmSync(dir, { recursive: true, force: true }));

const S = 'q'.repeat(32);
const ready: Record<string, string> = {
  NODE_ENV: 'production', REAL_PRODUCTION: 'true', DB_SSL_CA_FILE: CA,
  DATABASE_URL: 'postgresql://fiction:fiction@db.fictional-bansawali.org:5432/app',
  REDIS_URL: 'rediss://fiction:fiction@redis.fictional-bansawali.org:6379', REDIS_KEY_PREFIX: 'bansawali-family',
  JWT_SECRET: S, EMAIL_OTP_HASH_KEY: S, ACCESS_INVITE_HASH_KEY: S, MEDIA_HMAC_SECRET: S,
  MFA_ENCRYPTION_KEY: Buffer.alloc(32, 7).toString('base64'),
  AUTH_ADMIN_MFA_ENFORCED: 'true', AUTH_ACCESS_INVITES_ENFORCED: 'true', AUTH_EMAIL_PILOT_ENABLED: 'true',
  AUTH_EMAIL_PILOT_OPEN: 'false', FAMILY_CODE_TREE_HIDE_MINORS: 'true', CLAMAV_HOST: 'clamav', CLAMAV_PORT: '3310',
  EMAIL_PROVIDER: 'resend', RESEND_API_KEY: 'fiction-key', EMAIL_SENDER: 'family@fictional-bansawali.org',
  JOIN_LINK_HOST: 'family.fictional-bansawali.org', CORS_ORIGINS: 'https://admin.fictional-bansawali.org',
  MIN_APP_VERSION: '1.4.0', MEDIA_STORAGE_BACKEND: 's3', MEDIA_S3_BUCKET: 'fiction-media',
  MEDIA_S3_ENDPOINT: 'https://s3.fictional-bansawali.org', MEDIA_REQUIRE_BUCKET_VERSIONING: 'true',
};
const problems = (env: NodeJS.ProcessEnv): string[] => {
  try { loadAppConfig(env); return []; } catch (e) { return (e as ConfigValidationError).problems; }
};
const without = (...names: string[]) => Object.fromEntries(Object.entries(ready).filter(([k]) => !names.includes(k)));

describe('GUARD-70 real-family settings', () => {
  it('accepts a complete made-up real-family server, by URL and by separate database fields', () => {
    expect(problems(ready)).toEqual([]);
    expect(problems({ ...ready, EMAIL_PROVIDER: '', EMAIL_API_KEY: 'fiction-key' })).toEqual([]);
    expect(problems({ ...without('REDIS_URL'), REDIS_HOST: '127.0.0.1' })).toEqual([]);
    expect(problems(without('AUTH_ADMIN_MFA_ENFORCED', 'AUTH_EMAIL_PILOT_OPEN', 'CLAMAV_PORT', 'MEDIA_S3_ENDPOINT'))).toEqual([]);
  });

  // [setting named in the message, change to a ready server; undefined removes the setting]
  const rules: Array<[string, Record<string, string | undefined>]> = [
    ['AUTH_ADMIN_MFA_ENFORCED', { AUTH_ADMIN_MFA_ENFORCED: 'false' }],
    ['AUTH_ACCESS_INVITES_ENFORCED', { AUTH_ACCESS_INVITES_ENFORCED: undefined }],
    ['AUTH_ACCESS_INVITES_ENFORCED', { AUTH_ACCESS_INVITES_ENFORCED: 'false' }],
    ['AUTH_EMAIL_PILOT_ENABLED', { AUTH_EMAIL_PILOT_ENABLED: undefined }],
    ['FAMILY_CODE_TREE_HIDE_MINORS', { FAMILY_CODE_TREE_HIDE_MINORS: undefined }],
    ['FAMILY_CODE_TREE_HIDE_MINORS', { FAMILY_CODE_TREE_HIDE_MINORS: 'false' }],
    ['EMAIL_OTP_HASH_KEY', { EMAIL_OTP_HASH_KEY: undefined }],
    ['MEDIA_HMAC_SECRET', { MEDIA_HMAC_SECRET: undefined }],
    ['MEDIA_HMAC_SECRET', { MEDIA_HMAC_SECRET: 'kashyap_secure_media_hmac_secret_key_minimum_32_chars' }],
    ['MFA_ENCRYPTION_KEY', { MFA_ENCRYPTION_KEY: undefined }],
    ['MFA_ENCRYPTION_KEY', { MFA_ENCRYPTION_KEY: 'm'.repeat(44) }],
    ['CLAMAV_HOST', { CLAMAV_HOST: undefined }],
    ['CLAMAV_HOST', { CLAMAV_HOST: '  ' }],
    ['CLAMAV_PORT', { CLAMAV_PORT: '3310oops' }],
    ['CLAMAV_PORT', { CLAMAV_PORT: '70000' }],
    ['EMAIL_PROVIDER', { EMAIL_PROVIDER: 'capture', EMAIL_API_KEY: 'fiction-key' }],
    ['RESEND_API_KEY', { RESEND_API_KEY: undefined }],
    ['EMAIL_API_KEY', { EMAIL_PROVIDER: 'brevo' }],
    ['EMAIL_SENDER', { EMAIL_SENDER: undefined }],
    ['EMAIL_SENDER', { EMAIL_SENDER: 'onboarding@resend.dev' }],
    ['EMAIL_SENDER', { EMAIL_SENDER: 'not-an-address' }],
    ['JOIN_LINK_HOST', { JOIN_LINK_HOST: undefined }],
    ['JOIN_LINK_HOST', { JOIN_LINK_HOST: 'kashyap-staging-admin.vercel.app' }],
    ['JOIN_LINK_HOST', { JOIN_LINK_HOST: 'family.invalid' }],
    ['CORS_ORIGINS', { CORS_ORIGINS: undefined }],
    ['CORS_ORIGINS', { CORS_ORIGINS: '' }],
    ['CORS_ORIGINS', { CORS_ORIGINS: 'http://admin.fictional-bansawali.org' }],
    ['CORS_ORIGINS', { CORS_ORIGINS: 'https://admin.fictional-bansawali.org,https://localhost:3000' }],
    ['CORS_ORIGINS', { CORS_ORIGINS: 'https://10.0.0.5' }],
    ['CORS_ORIGINS', { CORS_ORIGINS: 'https://*' }],
    ['CORS_ORIGINS', { CORS_ORIGINS: 'https://kashyap-staging-admin.vercel.app' }],
    ['MIN_APP_VERSION', { MIN_APP_VERSION: undefined }],
    ['MIN_APP_VERSION', { MIN_APP_VERSION: '0.0.0' }],
    ['MIN_APP_VERSION', { MIN_APP_VERSION: 'latest' }],
    ['REDIS_URL', { REDIS_URL: undefined, REDIS_HOST: 'redis.fictional-bansawali.org' }],
    ['REDIS_KEY_PREFIX', { REDIS_KEY_PREFIX: undefined }],
    ['REDIS_KEY_PREFIX', { REDIS_KEY_PREFIX: 'kashyap-staging' }],
    ['MEDIA_STORAGE_BACKEND', { MEDIA_STORAGE_BACKEND: undefined }],
    ['MEDIA_S3_BUCKET', { MEDIA_S3_BUCKET: 'Not A Bucket' }],
    ['MEDIA_S3_ENDPOINT', { MEDIA_S3_ENDPOINT: 'http://s3.fictional-bansawali.org' }],
    ['MEDIA_REQUIRE_BUCKET_VERSIONING', { MEDIA_REQUIRE_BUCKET_VERSIONING: undefined }],
    ['SEED_ADMINS', { SEED_ADMINS: 'true' }],
    ['API_DOCS_ENABLED', { API_DOCS_ENABLED: 'true' }],
    ['DB_SSL_CA_FILE', { DB_SSL_CA_FILE: join(dir, 'absent.pem') }],
    ['DATABASE_URL', { DATABASE_URL: ready.DATABASE_URL + '?sslmode=disable' }],
  ];
  const changed = (change: Record<string, string | undefined>) =>
    Object.fromEntries(Object.entries({ ...ready, ...change }).filter(([, v]) => v !== undefined)) as NodeJS.ProcessEnv;

  it.each(rules)('refuses to start on a bad %s (%j)', (name, change) => {
    const env = changed(change);
    expect(problems(env).join('\n')).toContain(name);
    // CONFIG-90 validates supplied scanner ports even while the real-family gate is off, and CONFIG-97
    // refuses the letter-keeping email option on every production server.
    const pilotProblems = problems({ ...env, REAL_PRODUCTION: 'false' });
    if (name === 'CLAMAV_PORT' || change.EMAIL_PROVIDER === 'capture') expect(pilotProblems.join('\n')).toContain(name);
    else if (name !== 'MIN_APP_VERSION') expect(pilotProblems).toEqual([]);
  });

  it('refuses the open test sign-up and the scanner that accepts without checking', () => {
    expect(problems({ ...ready, AUTH_EMAIL_PILOT_OPEN: 'true' }).join('\n')).toContain('AUTH_EMAIL_PILOT_OPEN must not be true');
    expect(problems({ ...ready, MALWARE_SCAN_DEV_HEURISTIC_ONLY: 'true', RENDER_SERVICE_NAME: 'kashyap-api-staging' }))
      .toEqual([expect.stringContaining('MALWARE_SCAN_DEV_HEURISTIC_ONLY')]);
  });

  it('lists every problem at once, once each, and never repeats a value', () => {
    const bad: NodeJS.ProcessEnv = {
      NODE_ENV: 'production', REAL_PRODUCTION: 'true', JWT_SECRET: 'zzsecret1', DATABASE_URL: 'zzsecret2://u:zzsecret3@zzsecret4/db',
      AUTH_ADMIN_MFA_ENFORCED: 'false', AUTH_EMAIL_PILOT_OPEN: 'zzsecret5', EMAIL_PROVIDER: 'zzsecret6', EMAIL_SENDER: 'zzsecret7',
      JOIN_LINK_HOST: 'zzsecret8.invalid', CORS_ORIGINS: 'http://zzsecret9.org', MIN_APP_VERSION: 'zzsecret10', CLAMAV_PORT: 'zzsecret11',
      REDIS_HOST: 'zzsecret12', MEDIA_HMAC_SECRET: 'zzsecret13', MFA_ENCRYPTION_KEY: 'zzsecret14', MEDIA_S3_BUCKET: 'ZZsecret15',
      MEDIA_S3_ENDPOINT: 'zzsecret16', DB_SSL_CA_FILE: '/zzsecret17', EMAIL_OTP_HASH_KEY: 'zzsecret18', ACCESS_INVITE_HASH_KEY: 'zzsecret19',
    };
    const found = problems(bad);
    for (const name of ['AUTH_ADMIN_MFA_ENFORCED', 'AUTH_ACCESS_INVITES_ENFORCED', 'AUTH_EMAIL_PILOT_ENABLED', 'AUTH_EMAIL_PILOT_OPEN',
      'FAMILY_CODE_TREE_HIDE_MINORS', 'CLAMAV_HOST', 'CLAMAV_PORT', 'EMAIL_PROVIDER', 'EMAIL_API_KEY', 'EMAIL_SENDER', 'JOIN_LINK_HOST',
      'CORS_ORIGINS', 'MIN_APP_VERSION', 'REDIS_URL', 'REDIS_KEY_PREFIX', 'MEDIA_STORAGE_BACKEND', 'MEDIA_S3_BUCKET', 'MEDIA_S3_ENDPOINT',
      'MEDIA_REQUIRE_BUCKET_VERSIONING', 'DB_SSL_CA_FILE', 'DATABASE_URL', 'JWT_SECRET', 'MEDIA_HMAC_SECRET', 'MFA_ENCRYPTION_KEY',
      'EMAIL_OTP_HASH_KEY', 'ACCESS_INVITE_HASH_KEY']) {
      expect(found.join('\n')).toContain(name);
    }
    expect(new Set(found).size).toBe(found.length);
    expect(found.join('\n')).not.toMatch(/zzsecret/i);
    expect(realFamilyReport(bad).lines.join('\n')).not.toMatch(/zzsecret/i);
    expect(() => loadAppConfig(bad)).toThrow(ConfigValidationError);
  });

  // The test server runs NODE_ENV=production without REAL_PRODUCTION. Shape of render.yaml, made-up secrets.
  const testServer: NodeJS.ProcessEnv = {
    NODE_ENV: 'production', TRUST_PROXY: '1', CORS_ORIGINS: 'https://kashyap-staging-admin.vercel.app',
    DATABASE_URL: 'postgresql://fiction:fiction@pooler.invalid:5432/postgres', DB_POOL_MAX: '4', DB_NAME: 'kashyap-staging',
    REDIS_URL: 'rediss://fiction:fiction@redis.invalid:6379', REDIS_KEY_PREFIX: 'kashyap-staging', PUSH_MAX_PARALLEL_BATCHES: '1',
    SEED_ADMINS: 'false', SEED_REFERENCE_BRANCHES: 'true', JWT_SECRET: S, EMAIL_OTP_HASH_KEY: S, ACCESS_INVITE_HASH_KEY: S,
    MEDIA_HMAC_SECRET: S, MFA_ENCRYPTION_KEY: Buffer.alloc(32, 7).toString('base64'), AUTH_EMAIL_PILOT_ENABLED: 'true',
    AUTH_EMAIL_PILOT_ALLOWLIST: '', AUTH_EMAIL_PILOT_OPEN: 'true', AUTH_ACCESS_INVITES_ENFORCED: 'false',
    AUTH_ADMIN_MFA_ENFORCED: 'false', AUTH_DEV_LOGIN_ENABLED: 'false', EMAIL_PROVIDER: 'resend', RESEND_API_KEY: 'fiction-key',
    EMAIL_SENDER: 'onboarding@resend.dev', MALWARE_SCAN_DEV_HEURISTIC_ONLY: 'true', RENDER_SERVICE_NAME: 'kashyap-api-staging',
    MEDIA_STORAGE_BACKEND: 's3', MEDIA_S3_BUCKET: 'fiction-staging', MEDIA_S3_FORCE_PATH_STYLE: 'true',
    JOIN_LINK_HOST: 'kashyap-staging-admin.vercel.app',
  };

  it.each([undefined, '', 'false'])('starts today\'s test server exactly as before (REAL_PRODUCTION=%j)', value => {
    const env = { ...testServer, ...(value === undefined ? {} : { REAL_PRODUCTION: value }) };
    expect(loadAppConfig(env)).toMatchObject({ realProduction: false, deployed: true, devHeuristicOnlyScan: true,
      corsOrigins: ['https://kashyap-staging-admin.vercel.app'], redisKeyPrefix: 'kashyap-staging', minAppVersion: '0.0.0' });
    // A certificate path that cannot be read is still only the database connection's business.
    expect(problems({ ...env, DB_SSL_CA_FILE: join(dir, 'absent.pem') })).toEqual([]);
  });

  it('the command lists ready and missing settings without values', () => {
    expect(realFamilyReport(ready)).toEqual({ ready: true,
      lines: [...REAL_FAMILY_SETTINGS.map(name => `ready    ${name}`), 'READY'] });
    const report = realFamilyReport(testServer);
    expect(report.ready).toBe(false);
    expect(report.lines).toEqual(expect.arrayContaining(['ready    JWT_SECRET', 'ready    NODE_ENV',
      expect.stringMatching(/^missing {2}REAL_PRODUCTION/), expect.stringMatching(/^missing {2}CLAMAV_HOST/)]));
    expect(report.lines).not.toContain('ready    CLAMAV_HOST');
    expect(report.lines.join('\n')).not.toMatch(/fiction|vercel|qqqq|resend\.dev/);
    expect(realFamilyReport({ ...ready, REAL_PRODUCTION: 'false' }).ready).toBe(false);
    expect(realFamilyReport({ ...ready, NODE_ENV: 'staging' }).lines)
      .toEqual(expect.arrayContaining([expect.stringMatching(/^missing {2}NODE_ENV/)]));
  });

  it('the command exits 0 only when everything is ready', () => {
    const run = (env: Record<string, string>) => spawnSync(process.execPath,
      ['-r', 'ts-node/register/transpile-only', join(__dirname, '../src/platform/config/check-real-family.command.ts')],
      { env: { PATH: process.env.PATH, ...env } as NodeJS.ProcessEnv, encoding: 'utf8', cwd: join(__dirname, '..') });
    const good = run(ready);
    expect([good.status, good.stdout.trim().split('\n').pop()]).toEqual([0, 'READY']);
    const bad = run({ ...ready, CLAMAV_HOST: '' });
    expect(bad.status).toBe(1);
    expect(bad.stdout).toContain('missing  CLAMAV_HOST');
  }, 120_000);
});
