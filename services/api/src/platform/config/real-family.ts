/**
 * GUARD-70: the settings that must be in place before real relatives use a server. Checked only when
 * REAL_PRODUCTION=true (and by check-real-family.command.ts). Every message names settings, never values.
 * NODE_ENV, DB_SSL_CA_FILE and the rules every deployed server already has stay in app-config.ts.
 * See docs/redesign/GUARD-70.md.
 */
import { getMediaHmacSecret } from '../../common/utils/media-hmac.config';
import { DEFAULT_JOIN_LINK_HOST, JOIN_LINK_HOST_PATTERN } from './relative-invites';

/** Every setting the real-family check looks at, for the ready / missing list. */
export const REAL_FAMILY_SETTINGS = [
  'REAL_PRODUCTION', 'NODE_ENV', 'DB_SSL_CA_FILE', 'DATABASE_URL', 'JWT_SECRET', 'EMAIL_OTP_HASH_KEY',
  'ACCESS_INVITE_HASH_KEY', 'MEDIA_HMAC_SECRET', 'MFA_ENCRYPTION_KEY', 'AUTH_ADMIN_MFA_ENFORCED',
  'AUTH_ACCESS_INVITES_ENFORCED', 'AUTH_EMAIL_PILOT_ENABLED', 'AUTH_EMAIL_PILOT_OPEN', 'FAMILY_CODE_TREE_HIDE_MINORS',
  'MALWARE_SCAN_DEV_HEURISTIC_ONLY', 'CLAMAV_HOST', 'CLAMAV_PORT', 'EMAIL_PROVIDER', 'EMAIL_API_KEY', 'RESEND_API_KEY',
  'EMAIL_SENDER', 'JOIN_LINK_HOST', 'CORS_ORIGINS', 'MIN_APP_VERSION', 'REDIS_URL', 'REDIS_KEY_PREFIX',
  'MEDIA_STORAGE_BACKEND', 'MEDIA_S3_BUCKET', 'MEDIA_S3_ENDPOINT', 'MEDIA_REQUIRE_BUCKET_VERSIONING',
  'AUTH_DEV_LOGIN_ENABLED', 'SEED_ADMINS', 'API_DOCS_ENABLED', 'USE_PG_MEM', 'ALLOW_IN_MEMORY_AUTH_FALLBACK',
  'SIMULATE_SCANNER_FAILURE',
] as const;

const TEST_REDIS_PREFIX = 'kashyap-staging';
const LOOPBACK = ['127.0.0.1', 'localhost', '::1', '[::1]'];
/** Names that can never be a public address: reserved for examples, tests and home networks. */
const RESERVED_HOST = /(^|\.)(localhost|local|test|invalid|example|internal)$|(^|\.)example\.(com|net|org)$/i;

const realHost = (host: string): boolean =>
  JOIN_LINK_HOST_PATTERN.test(host) && !RESERVED_HOST.test(host) && host.toLowerCase() !== DEFAULT_JOIN_LINK_HOST;

function realOrigin(origin: string): boolean {
  if (!/^https:\/\/[^/\s?#@]+$/i.test(origin)) return false;
  try { return realHost(new URL(origin).hostname); } catch { return false; }
}

/** The same shape mfa.crypto.ts accepts: canonical base64 of exactly 32 bytes. */
function canonicalKey(value: string): boolean {
  return /^[A-Za-z0-9+/]{43}=$/.test(value) && Buffer.from(value, 'base64').toString('base64') === value;
}

export function realFamilyProblems(env: NodeJS.ProcessEnv): string[] {
  const problems: string[] = [];
  const need = (ok: boolean, message: string) => { if (!ok) problems.push(message); };
  const text = (name: string) => (env[name] ?? '').trim();

  need(env.AUTH_ADMIN_MFA_ENFORCED !== 'false', 'AUTH_ADMIN_MFA_ENFORCED must not be false: admins need the second sign-in step');
  need(env.AUTH_ACCESS_INVITES_ENFORCED === 'true', 'AUTH_ACCESS_INVITES_ENFORCED must be true: only invited people may join');
  // Phone codes create accounts without looking at invitations; this switch is what closes phone sign-in.
  need(env.AUTH_EMAIL_PILOT_ENABLED === 'true', 'AUTH_EMAIL_PILOT_ENABLED must be true: phone sign-in does not check invitations');
  need(env.AUTH_EMAIL_PILOT_OPEN !== 'true', 'AUTH_EMAIL_PILOT_OPEN must not be true: it is the open test sign-up');
  need(env.FAMILY_CODE_TREE_HIDE_MINORS === 'true', 'FAMILY_CODE_TREE_HIDE_MINORS must be true: family-code holders must not see children');

  // With enforcement on, app-config.ts already reports a missing or short key.
  if (env.AUTH_ACCESS_INVITES_ENFORCED !== 'true') {
    need(text('ACCESS_INVITE_HASH_KEY').length >= 32, 'ACCESS_INVITE_HASH_KEY is required and must be at least 32 characters');
  }
  need(text('EMAIL_OTP_HASH_KEY').length >= 32, 'EMAIL_OTP_HASH_KEY is required and must be at least 32 characters');
  try { getMediaHmacSecret({ ...env, NODE_ENV: 'production' }); }
  catch { problems.push('MEDIA_HMAC_SECRET must be your own secret of at least 32 characters, without outer spaces'); }
  need(canonicalKey(env.MFA_ENCRYPTION_KEY ?? ''), 'MFA_ENCRYPTION_KEY is required: 32 random bytes written in base64');

  need(env.MALWARE_SCAN_DEV_HEURISTIC_ONLY !== 'true', 'MALWARE_SCAN_DEV_HEURISTIC_ONLY must not be true: uploads need a real virus scanner');
  need(!!text('CLAMAV_HOST'), 'CLAMAV_HOST is required: the address of the virus scanner');
  const clamPort = env.CLAMAV_PORT ?? '';
  need(clamPort === '' || (/^\d+$/.test(clamPort) && +clamPort >= 1 && +clamPort <= 65535), 'CLAMAV_PORT must be a port number');

  const provider = env.EMAIL_PROVIDER || 'brevo';
  need(provider === 'brevo' || provider === 'resend', 'EMAIL_PROVIDER must be brevo or resend, a service that really sends email');
  const emailKey = provider === 'resend' ? 'RESEND_API_KEY' : 'EMAIL_API_KEY';
  need(!!text(emailKey), `${emailKey} is required to send sign-in codes`);
  const sender = text('EMAIL_SENDER');
  need(/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(sender) && !/@resend\.dev$/i.test(sender),
    'EMAIL_SENDER must be an address on your own verified domain');

  need(realHost(text('JOIN_LINK_HOST')), 'JOIN_LINK_HOST must be the real website for invitation links, not the test site');
  const origins = text('CORS_ORIGINS').split(',').map(s => s.trim()).filter(Boolean);
  need(origins.length > 0 && origins.every(realOrigin), 'CORS_ORIGINS must list only real https:// portal addresses, not test or local ones');
  const version = /^(\d+\.\d+\.\d+)/.exec(text('MIN_APP_VERSION'))?.[1];
  need(!!version && version !== '0.0.0', 'MIN_APP_VERSION must name the oldest app version allowed, above 0.0.0');

  // Without a URL the Redis connection has no TLS, which is only safe on the same machine.
  need(!!text('REDIS_URL') || !env.REDIS_HOST || LOOPBACK.includes(env.REDIS_HOST),
    'REDIS_URL (rediss://) is required for a Redis on another machine; REDIS_HOST has no encryption');
  const prefix = text('REDIS_KEY_PREFIX');
  need(!!prefix && prefix !== TEST_REDIS_PREFIX, 'REDIS_KEY_PREFIX must be set to a name used by this server only');

  need(env.MEDIA_STORAGE_BACKEND === 's3', 'MEDIA_STORAGE_BACKEND must be s3: private storage for photos');
  need(/^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$/.test(env.MEDIA_S3_BUCKET ?? ''), 'MEDIA_S3_BUCKET must name the private bucket');
  need(!env.MEDIA_S3_ENDPOINT || /^https:\/\//i.test(env.MEDIA_S3_ENDPOINT), 'MEDIA_S3_ENDPOINT must start with https://');
  need(env.MEDIA_REQUIRE_BUCKET_VERSIONING === 'true', 'MEDIA_REQUIRE_BUCKET_VERSIONING must be true: old copies of photos are kept');

  need(env.SEED_ADMINS !== 'true', 'SEED_ADMINS must not be true: it creates made-up administrators');
  need(env.API_DOCS_ENABLED !== 'true', 'API_DOCS_ENABLED must not be true: it shows the API to anyone');
  return problems;
}
