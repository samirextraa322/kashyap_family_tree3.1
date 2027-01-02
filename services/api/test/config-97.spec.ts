import { Logger } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import { generateKeyPairSync } from 'crypto';
import { APP_CONFIG, ConfigValidationError, loadAppConfig } from '../src/platform/config/app-config';
import { AppConfigModule } from '../src/platform/config/app-config.module';

// Everything here is made up. The key is generated for this run and never leaves it.
const S = 'q'.repeat(32);
const privateKey = generateKeyPairSync('rsa', { modulusLength: 2048 }).privateKey.export({ type: 'pkcs8', format: 'pem' }).toString();
const pushKey = JSON.stringify({ type: 'service_account', project_id: 'fiction-project',
  client_email: 'push@fiction-project.iam.gserviceaccount.com', private_key: privateKey });

// The settings the live test server is known to have; the rest are made-up stand-ins.
const testServer: NodeJS.ProcessEnv = {
  NODE_ENV: 'production', EMAIL_PROVIDER: 'resend', PUSH_PROVIDER: 'fcm', PUSH_MAX_PARALLEL_BATCHES: '1', DB_POOL_MAX: '4',
  AUTH_ADMIN_MFA_ENFORCED: 'false', FAMILIES_START_ENABLED: 'true', FAMILIES_CONNECT_ENABLED: 'true',
  FAMILY_BRANCHES_ENABLED: 'true', FAMILY_DISTANT_JOIN_ENABLED: 'true', FAMILY_CODE_JOIN_ENABLED: 'true',
  DATABASE_URL: 'postgresql://fiction:fiction@db.invalid:5432/app', REDIS_URL: 'rediss://fiction:fiction@redis.invalid:6379',
  JWT_SECRET: S, EMAIL_OTP_HASH_KEY: S, ACCESS_INVITE_HASH_KEY: S, MEDIA_HMAC_SECRET: S,
  MFA_ENCRYPTION_KEY: Buffer.alloc(32, 7).toString('base64'), RESEND_API_KEY: 'fiction-key', EMAIL_SENDER: 'onboarding@resend.dev',
  AUTH_EMAIL_PILOT_ENABLED: 'true', FCM_SERVICE_ACCOUNT_JSON: pushKey, PUSH_TOKEN_ACTIVE_KEY_ID: 'k1',
  PUSH_TOKEN_KEYS_JSON: JSON.stringify({ k1: Buffer.alloc(32, 3).toString('base64') }),
};
const realFamily: NodeJS.ProcessEnv = {
  ...testServer, REAL_PRODUCTION: 'true', DB_SSL_CA_FILE: __filename + '.absent', AUTH_ADMIN_MFA_ENFORCED: 'true',
};

const problems = (env: NodeJS.ProcessEnv): string[] => {
  try { loadAppConfig(env); return []; } catch (e) { return (e as ConfigValidationError).problems; }
};

/** Starts the config module the way the server does, and returns what it wrote to the log. */
async function start(env: NodeJS.ProcessEnv): Promise<{ warned: string[]; logged: string[] }> {
  const saved = process.env;
  const warned: string[] = [], logged: string[] = [];
  const spies = [
    jest.spyOn(Logger.prototype, 'warn').mockImplementation((m: unknown) => { warned.push(String(m)); }),
    jest.spyOn(Logger.prototype, 'log').mockImplementation((m: unknown) => { logged.push(String(m)); }),
  ];
  try {
    process.env = { ...env };
    const module = await Test.createTestingModule({ imports: [AppConfigModule] }).compile();
    module.get(APP_CONFIG);
    await module.close();
    return { warned: warned.filter(l => l.startsWith('SETTING_CHECK')), logged: logged.filter(l => l.startsWith('SETTINGS ')) };
  } finally {
    process.env = saved;
    spies.forEach(s => s.mockRestore());
  }
}
const named = (lines: string[]) => lines.map(l => l.split(' ')[1].replace(':', '')).sort();

describe('CONFIG-97 a wrong setting is found at start', () => {
  it('starts the test server with nothing to look at, and says what is on and off by name only', async () => {
    const { warned, logged } = await start(testServer);
    expect(problems(testServer)).toEqual([]);
    expect(warned).toEqual([]);
    expect(logged).toHaveLength(1);
    const [, on, off] = /^SETTINGS on: (.*) \| off: (.*) \| to look at: 0$/.exec(logged[0])!;
    expect(on.split(', ')).toEqual(expect.arrayContaining(['FAMILIES_START_ENABLED', 'FAMILY_CODE_JOIN_ENABLED', 'PUSH_PROVIDER']));
    expect(off.split(', ')).toEqual(expect.arrayContaining(['AUTH_ADMIN_MFA_ENFORCED', 'FAMILY_SEVERAL_ENABLED', 'QR_JOIN_ENABLED']));
  });

  it.each(['REPORT_QUOTA_PER_HOUR', 'CHAT_SOCKET_MAX_CONNECTIONS', 'CHAT_CALL_PARTICIPANT_LIMIT'])(
    'warns about a useless %s on the test server and refuses it for real families', async name => {
      for (const value of ['fictional-words', '-5', '1.5', '99999999']) {
        const env = { ...testServer, [name]: value };
        expect(problems(env)).toEqual([]);
        const { warned, logged } = await start(env);
        expect(named(warned)).toEqual([name]);
        expect(warned[0]).not.toContain(value);
        expect(logged[0]).toContain(`to look at: 1 (${name})`);
        expect(problems({ ...realFamily, [name]: value }).filter(p => p.startsWith(name))).toHaveLength(1);
      }
    });

  it('refuses the letter-keeping email option on any production server', () => {
    expect(problems({ ...testServer, EMAIL_PROVIDER: 'capture' })).toEqual([expect.stringContaining('EMAIL_PROVIDER')]);
    expect(problems({ ...realFamily, EMAIL_PROVIDER: 'capture' }).filter(p => p.startsWith('EMAIL_PROVIDER'))).toHaveLength(1);
    expect(problems({ NODE_ENV: 'development', EMAIL_PROVIDER: 'capture' })).toEqual([]);
    expect(problems({ NODE_ENV: 'test', EMAIL_PROVIDER: 'capture' })).toEqual([]);
  });

  it.each([
    ['not there', undefined],
    ['not JSON', '{fictional'],
    ['missing its fields', '{"type":"service_account"}'],
    ['holding a key that cannot be read', pushKey.replace(/BEGIN PRIVATE KEY-----.{20}/, 'BEGIN PRIVATE KEY-----\\nfictionfictionfict')],
  ])('says once that a push key %s is unusable, prints none of it, and still starts', async (_what, value) => {
    const env = { ...testServer, FCM_SERVICE_ACCOUNT_JSON: value };
    const { warned, logged } = await start(env);
    expect(named(warned)).toEqual(['FCM_SERVICE_ACCOUNT_JSON']);
    expect(warned.join() + logged.join()).not.toMatch(/fiction-project|BEGIN|service_account|fictionfiction|iam\.gserviceaccount/);
    expect(problems(env)).toEqual([]);
    expect(problems({ ...realFamily, FCM_SERVICE_ACCOUNT_JSON: value }).join()).not.toContain('FCM_SERVICE_ACCOUNT_JSON');
  });

  it.each([
    ['PUSH_TOKEN_KEYS_JSON', { PUSH_TOKEN_KEYS_JSON: undefined }, false],
    ['PUSH_TOKEN_KEYS_JSON', { PUSH_TOKEN_ACTIVE_KEY_ID: 'other' }, false],
    ['PUSH_PROVIDER', { PUSH_PROVIDER: 'gateway', PUSH_TOKEN_KEYS_JSON: undefined, PUSH_TOKEN_ACTIVE_KEY_ID: undefined }, false],
    ['IMPORT_CONTACTS_ENCRYPTION_KEY', { IMPORT_CONTACTS_ENCRYPTION_KEYS_JSON: '[]' }, true],
    ['MFA_ENCRYPTION_KEY', { MFA_ENCRYPTION_KEY: 'm'.repeat(44) }, true],
    ['RESEND_API_KEY', { RESEND_API_KEY: undefined }, true],
    ['EMAIL_SENDER', { EMAIL_SENDER: '' }, true],
    ['EMAIL_OTP_HASH_KEY', { EMAIL_OTP_HASH_KEY: undefined }, true],
    ['QR_JOIN_ENABLED', { QR_JOIN_ENABLED: 'true' }, true],
    ['ACCESS_INVITE_HASH_KEY', { ACCESS_INVITE_HASH_KEY: undefined }, true],
    ['CHAT_MEDIA_ENABLED', { CHAT_CALLS_ENABLED: 'true' }, true],
  ] as Array<[string, Record<string, string | undefined>, boolean]>)('names the half-set pair behind %s (%j)', async (name, change, stops) => {
    const env = { ...testServer, ...change };
    expect(problems(env)).toEqual([]);
    expect(named((await start(env)).warned)).toContain(name);
    const real = problems({ ...realFamily, ...change }).join('\n');
    if (stops) expect(real).toContain(name);
    else expect(real).not.toContain(name);
  });

  it('names each call-media setting that is missing or wrong', async () => {
    const { warned } = await start({ ...testServer, CHAT_MEDIA_ENABLED: 'true', CHAT_LIVEKIT_URL: 'https://fiction.invalid' });
    expect(named(warned)).toEqual(['CHAT_LIVEKIT_API_KEY', 'CHAT_LIVEKIT_API_SECRET', 'CHAT_LIVEKIT_URL']);
    expect(warned.join()).not.toContain('fiction.invalid');
  });

  it('keeps refusing a switch that is not exactly true or false', () => {
    for (const value of ['True', ' true', '1', 'yes']) {
      expect(problems({ ...testServer, FAMILIES_START_ENABLED: value })).toEqual(['FAMILIES_START_ENABLED must be true or false']);
    }
  });
});
