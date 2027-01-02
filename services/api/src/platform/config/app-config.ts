import { envOn } from './env-read';
import { z } from 'zod';
import { resolveRedisTarget } from '../../redis/redis-connection';
import { databasePoolMax, databaseSsl } from '../../database/pool-config';
import { devLoginEnabled } from '../../modules/auth/dev/dev-login.policy';
import { devHeuristicOnlyScan } from '../../modules/profile/malware-scan.policy';
import { communityReactionConfig, COMMUNITY_REACTION_TYPES, CommunityReactionConfig } from './community-reactions';
import { JOIN_LINK_HOST_PATTERN } from './relative-invites';
import { ProcessRole, processRole } from '../runtime/process-role';
import { realFamilyProblems } from './real-family';
import { reviewSettings } from './settings-review';

/**
 * Typed, validated application config (backlog E0-2, review A-6).
 *
 * - Validated once at boot; any problem stops startup with a list of variable names.
 * - Error messages never echo values, so secrets cannot leak into logs.
 * - New code reads config through `loadAppConfig()` / the APP_CONFIG provider.
 *   Existing `process.env` readers migrate gradually; their variables are still
 *   validated here so typos and unsafe combinations fail at boot.
 */

export const BOOLEAN_FLAGS = [
  'AUTH_DEV_LOGIN_ENABLED', 'MALWARE_SCAN_DEV_HEURISTIC_ONLY', 'USE_PG_MEM', 'USE_REAL_POSTGRES',
  'SEED_ADMINS', 'RUN_ORPHAN_WORKER', 'RUN_LEGACY_MEDIA_WORKER', 'RUN_IMAGE_WORKER', 'CHAT_MEDIA_ENABLED',
  'COMMUNITY_REELS_ENABLED', 'CHAT_CALLS_ENABLED', 'AUTH_EMAIL_PILOT_ENABLED', 'AUTH_EMAIL_PILOT_OPEN', 'AUTH_ADMIN_MFA_ENFORCED', 'ALLOW_SIMULATED_NOTIFICATIONS',
  'ALLOW_IN_MEMORY_AUTH_FALLBACK', 'MEDIA_S3_FORCE_PATH_STYLE', 'MEDIA_REQUIRE_BUCKET_VERSIONING',
  'SIMULATE_SCANNER_FAILURE', 'USE_SPARROW_SMS', 'MIN_AGE_ENFORCEMENT_ENABLED',
  'AUTH_ACCESS_INVITES_ENFORCED', 'ANALYTICS_ENABLED', 'CALENDAR_REMINDER_EDGES_ENABLED', 'RETENTION_PURGE_ENABLED',
  'IMPORT_PROMOTION_ENABLED', 'BIRTHDAY_NOTIFICATIONS_ENABLED', 'CHAT_INLINE_ATTACHMENTS_ENABLED',
  'COMMUNITY_REACTION_COUNTS_PUBLIC', 'CHAT_BREAK_GLASS_ENABLED',
  'COMMUNITY_POSTS_AUTO_PUBLISH', 'SHRADDHA_REMINDERS_ENABLED', 'RELATIVE_INVITES_ENABLED', 'QR_JOIN_ENABLED', 'FAMILIES_START_ENABLED',
  'FAMILIES_CONNECT_ENABLED', 'FAMILY_SEVERAL_ENABLED', 'FAMILY_COMMON_ANCESTOR_ENABLED',
  'REAL_PRODUCTION', 'FAMILY_BRANCHES_ENABLED', 'FAMILY_CODE_JOIN_ENABLED', 'FAMILY_CODE_TREE_HIDE_MINORS',
  'FAMILY_DISTANT_JOIN_ENABLED', 'API_DOCS_ENABLED', 'SEED_REFERENCE_BRANCHES',
] as const;

/** Flags that must never be on in a deployed environment. */
const FORBIDDEN_WHEN_DEPLOYED = ['USE_PG_MEM', 'ALLOW_IN_MEMORY_AUTH_FALLBACK', 'SIMULATE_SCANNER_FAILURE'] as const;

const SECRET_MIN = 32;
const NODE_ENVS = ['development', 'test', 'staging', 'production'] as const;
/** Semantic version (major.minor.patch with optional pre-release/build metadata). */
const SEMVER = /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$/;
export type NodeEnv = (typeof NODE_ENVS)[number];

const int = (min: number, max: number) =>
  z.string().trim().regex(/^\d+$/, 'must be a whole number').transform(Number)
    .refine(n => n >= min && n <= max, `must be between ${min} and ${max}`);

const schema = z.object({
  NODE_ENV: z.string().optional().refine(v => v === undefined || (NODE_ENVS as readonly string[]).includes(v),
    `must be one of ${NODE_ENVS.join(', ')}`),
  PORT: int(1, 65535).optional(),
  // Legacy readers use their existing defaults for an absent or empty port.
  DB_PORT: z.union([z.literal(''), int(1, 65535)]).optional(),
  REDIS_PORT: z.union([z.literal(''), int(1, 65535)]).optional(),
  CLAMAV_PORT: z.union([z.literal(''), int(1, 65535)]).optional(),
  EMAIL_PROVIDER: z.enum(['', 'brevo', 'resend', 'capture']).optional(),
  // Unset/empty and gateway retain the legacy development delivery path.
  PUSH_PROVIDER: z.enum(['', 'fcm', 'gateway']).optional(),
  TRUST_PROXY: z.string().optional().refine(v => v === undefined || v === 'false' || /^[0-5]$/.test(v),
    'must be false or a hop count from 0 to 5'),
  CORS_ORIGINS: z.string().optional().refine(v => v === undefined || v.split(',').map(s => s.trim()).filter(Boolean)
    .every(o => /^https?:\/\/[^/\s]+$/.test(o)), 'must be a comma-separated list of http(s) origins without paths'),
  MIN_APP_VERSION: z.string().trim().optional().refine(v => v === undefined || SEMVER.test(v),
    'must be a semantic version such as 1.4.0'),
  MIN_AGE_YEARS: int(13, 21).optional(),
  JOIN_LINK_HOST: z.string().trim().optional().refine(v => !v || JOIN_LINK_HOST_PATTERN.test(v),
    'must be a host name such as family.example.com, without https:// or a path'),
  CHAT_RESYNC_SECONDS: int(15, 600).optional(),
  CHAT_DEGRADED_POLL_SECONDS: int(2, 30).optional(),
  CHAT_AUTH_RECHECK_SECONDS: int(5, 60).optional(),
  PUSH_BATCH_SIZE: int(1, 500).optional(),
  PUSH_MAX_PARALLEL_BATCHES: int(1, 16).optional(),
  NOTIFICATION_IDLE_INTERVAL_MS: int(1_000, 60_000).optional(),
  NOTIFICATION_BACKLOG_INTERVAL_MS: int(0, 5_000).optional(),
  THROTTLE_LIMIT: int(1, 1_000_000).optional(),
  THROTTLE_TTL_MS: int(1_000, 3_600_000).optional(),
  REDIS_KEY_PREFIX: z.string().trim().optional().refine(v => v === undefined || v === '' || /^[A-Za-z0-9][A-Za-z0-9._:-]{0,63}$/.test(v),
    'must be 1-64 characters using letters, numbers, dot, underscore, colon or hyphen'),
  RL_UPLOADS_LIMIT: int(1, 100_000).optional(),
  RL_UPLOADS_WINDOW_SECONDS: int(10, 86_400).optional(),
  RL_POSTS_LIMIT: int(1, 100_000).optional(),
  RL_POSTS_WINDOW_SECONDS: int(10, 86_400).optional(),
  RL_COMMENTS_LIMIT: int(1, 100_000).optional(),
  RL_COMMENTS_WINDOW_SECONDS: int(10, 86_400).optional(),
  RL_CHAT_MESSAGES_LIMIT: int(1, 100_000).optional(),
  RL_CHAT_MESSAGES_WINDOW_SECONDS: int(10, 86_400).optional(),
  RL_CHAT_SIGNALS_LIMIT: int(1, 100_000).optional(),
  RL_CHAT_SIGNALS_WINDOW_SECONDS: int(10, 86_400).optional(),
  RL_CHAT_GROUPS_LIMIT: int(1, 100_000).optional(),
  RL_CHAT_GROUPS_WINDOW_SECONDS: int(10, 86_400).optional(),
  RL_INVITES_LIMIT: int(1, 100_000).optional(),
  RL_INVITES_WINDOW_SECONDS: int(10, 86_400).optional(),
  RL_CHAT_SOCKETS_LIMIT: int(1, 500).optional(),
  DATABASE_URL: z.string().optional().refine(v => v === undefined || /^postgres(ql)?:\/\//.test(v),
    'must start with postgres:// or postgresql://'),
  JWT_SECRET: z.string().optional(),
  EMAIL_OTP_HASH_KEY: z.string().optional(),
  ACCESS_INVITE_HASH_KEY: z.string().optional(),
  MEDIA_HMAC_SECRET: z.string().optional(),
  MFA_ENCRYPTION_KEY: z.string().optional(),
  ANALYTICS_HASH_KEY: z.string().optional(),
  ANALYTICS_RETENTION_DAYS: int(1, 3650).optional(),
  COMMUNITY_REACTION_TYPE: z.string().optional().refine(v => v === undefined || v === '' || (COMMUNITY_REACTION_TYPES as readonly string[]).includes(v),
    `must be one of ${COMMUNITY_REACTION_TYPES.join(', ')}`),
  PUBLIC_HELP_EMAIL: z.string().trim().optional().refine(v => v === undefined || v === '' || /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(v),
    'must be empty or a valid email address'),
}).passthrough();

export interface RateLimitRule { limit: number; windowSeconds: number }

export interface AccountRateLimitsConfig {
  uploads: RateLimitRule;
  posts: RateLimitRule;
  comments: RateLimitRule;
  chatMessages: RateLimitRule;
  chatSignals: RateLimitRule;
  chatGroups: RateLimitRule;
  invitesAndJoins: RateLimitRule;
  chatSockets: { limit: number };
}

export const DEFAULT_ACCOUNT_RATE_LIMITS: Readonly<AccountRateLimitsConfig> = Object.freeze({
  uploads: { limit: 600, windowSeconds: 3600 },
  posts: { limit: 120, windowSeconds: 3600 },
  comments: { limit: 120, windowSeconds: 3600 },
  chatMessages: { limit: 60, windowSeconds: 60 },
  chatSignals: { limit: 3600, windowSeconds: 60 },
  chatGroups: { limit: 20, windowSeconds: 3600 },
  invitesAndJoins: { limit: 400, windowSeconds: 3600 },
  chatSockets: { limit: 50 },
});

/** Resolves the Redis namespace prefix so environments sharing one Redis do not collide. */
export function redisKeyPrefix(env: NodeJS.ProcessEnv = process.env): string {
  const explicit = env.REDIS_KEY_PREFIX?.trim();
  if (explicit) return explicit;
  if (env.DB_NAME?.trim() && env.DB_NAME.trim() !== 'undefined') return env.DB_NAME.trim();
  if (env.DATABASE_URL) {
    try {
      const name = decodeURIComponent(new URL(env.DATABASE_URL).pathname.slice(1)).trim();
      if (name && name !== 'undefined') return name;
    } catch { /* Boot validation reports invalid database configuration. */ }
  }
  const nodeEnv = (NODE_ENVS as readonly string[]).includes(env.NODE_ENV || '') ? env.NODE_ENV! : 'development';
  return `kashyap-${nodeEnv}`;
}

export interface AppConfig {
  realProduction?: boolean;
  severalFamilies: { enabled: boolean; backfillsReady?: boolean };
  nodeEnv: NodeEnv;
  /** staging or production: real users or real-like data; strictest rules apply. */
  deployed: boolean;
  port: number;
  trustProxy: false | number;
  corsOrigins: string[] | undefined;
  /** Lowest supported app version (ADR-0010); "0.0.0" means no forced upgrade. */
  minAppVersion: string;
  throttle: { limit: number; ttlMs: number };
  /** SAFE-62: environment prefix for new shared Redis keys (defaults to DB_NAME, URL db name, or kashyap-<env>). */
  redisKeyPrefix: string;
  /** SAFE-62: generous per-account calm write limits shared across API servers via Redis. */
  rateLimits: AccountRateLimitsConfig;
  /** IAM-08 / D-07 (pending sign-off): reject profile saves below the minimum age. Default off. */
  minAge: { enforcementEnabled: boolean; years: number };
  /** IAM-09 (story E1-3): gate new sign-ups behind access_invites. Default off. */
  auth: { accessInvites: { enforced: boolean; hashKey: string } };
  /** E0-5: chat sockets are pushed by Redis signals; these are the safety nets. */
  chat: { resyncSeconds: number; degradedPollSeconds: number; authRecheckSeconds: number };
  /** E0-6: batched push sends. batchSize is the FCM tokens per call (max 500); the dispatcher polls faster while a backlog exists. */
  push: { batchSize: number; maxParallelBatches: number; idleIntervalMs: number; backlogIntervalMs: number };
  /** E5-5 / A-14: first-party pseudonymous pilot analytics (default off). */
  analytics: { enabled: boolean; hashKey: string; retentionDays: number };
  /** E4-7 / D-12 (pending sign-off): early-event, late-publish coalescing, and opt-in device-tz quiet hours. Default off. */
  calendar: { reminderEdgesEnabled: boolean };
  /** R1-2 / doc 19 section 2: worker retention purge. Default off = dry run (counts only, nothing deleted). */
  retention: { purgeEnabled: boolean };
  /** R1-3 / GEN-14: kill switch for the genealogy import promotion workflow. Default off. */
  importPromotion: { enabled: boolean };
  /** MSG-08 (pending owner sign-off): dual-approved admin break-glass reading of chat content. Default off (endpoints 404). */
  chatBreakGlass: { enabled: boolean };
  /** R1-8 / LIFE-01: kill switch for birthday notifications (AD dates only while D-04 is off). Default off. */
  birthdays: { enabled: boolean };
  /** COM-03 / D-09 (pending sign-off): reaction type (default like) and whether counts are shown to every viewer (default author only). */
  communityReactions: CommunityReactionConfig;
  /** COM-04: verified members' posts publish at once; property/room, assistance, missing-person posts and reels still wait for review. Default off. */
  communityPosts: { autoPublish: boolean };
  /** PLAY-READY: optional public help contact email; null while unset so nothing is invented. */
  publicHelpEmail: string | null;
  devLoginEnabled: boolean;
  devHeuristicOnlyScan: boolean;
  /** api | worker | all (default). See platform/runtime/process-role.ts. */
  role: ProcessRole;
}

export class ConfigValidationError extends Error {
  constructor(readonly problems: string[]) {
    super(`Invalid configuration:\n  - ${problems.join('\n  - ')}`);
    this.name = 'ConfigValidationError';
  }
}

export function loadAppConfig(env: NodeJS.ProcessEnv = process.env): AppConfig {
  const problems: string[] = [];
  const parsed = schema.safeParse(env);
  if (!parsed.success) {
    for (const issue of parsed.error.issues) problems.push(`${issue.path.join('.')} ${issue.message}`);
  }
  const nodeEnv = ((NODE_ENVS as readonly string[]).includes(env.NODE_ENV || '') ? env.NODE_ENV : 'development') as NodeEnv;
  const deployed = nodeEnv === 'staging' || nodeEnv === 'production';

  for (const flag of BOOLEAN_FLAGS) {
    const v = env[flag];
    if (v !== undefined && v !== '' && v !== 'true' && v !== 'false') problems.push(`${flag} must be true or false`);
  }

  const accessInvitesEnforced = envOn('AUTH_ACCESS_INVITES_ENFORCED', env);
  const accessInviteHashKey = (env.ACCESS_INVITE_HASH_KEY || '').trim();
  if (accessInvitesEnforced && accessInviteHashKey.length < SECRET_MIN) {
    problems.push(`ACCESS_INVITE_HASH_KEY is required when AUTH_ACCESS_INVITES_ENFORCED=true and must be at least ${SECRET_MIN} characters`);
  }

  // Enforced invites silently win over open sign-up, so refuse the contradiction instead of blocking testers.
  if (accessInvitesEnforced && envOn('AUTH_EMAIL_PILOT_OPEN', env)) {
    problems.push('AUTH_EMAIL_PILOT_OPEN=true needs AUTH_ACCESS_INVITES_ENFORCED=false');
  }

  const analyticsEnabled = envOn('ANALYTICS_ENABLED', env);
  const analyticsHashKey = (env.ANALYTICS_HASH_KEY || '').trim();
  if (analyticsEnabled && analyticsHashKey.length < SECRET_MIN) {
    problems.push(`ANALYTICS_HASH_KEY is required when ANALYTICS_ENABLED=true and must be at least ${SECRET_MIN} characters`);
  }

  if (deployed) {
    if ((env.JWT_SECRET || '').trim().length < SECRET_MIN) problems.push(`JWT_SECRET is required in ${nodeEnv} and must be at least ${SECRET_MIN} characters`);
    for (const key of ['EMAIL_OTP_HASH_KEY', 'ACCESS_INVITE_HASH_KEY', 'MEDIA_HMAC_SECRET', 'MFA_ENCRYPTION_KEY', 'ANALYTICS_HASH_KEY'] as const) {
      if (env[key] !== undefined && env[key]!.trim().length < SECRET_MIN) problems.push(`${key} must be at least ${SECRET_MIN} characters in ${nodeEnv}`);
    }
    for (const flag of FORBIDDEN_WHEN_DEPLOYED) if (env[flag] === 'true') problems.push(`${flag} is not allowed in ${nodeEnv}`);
    if (!env.DATABASE_URL && !(env.DB_HOST && env.DB_USER && env.DB_PASSWORD && env.DB_NAME)) {
      problems.push(`DATABASE_URL (or DB_HOST, DB_USER, DB_PASSWORD, DB_NAME) is required in ${nodeEnv}`);
    }
  }

  if (envOn('REAL_PRODUCTION', env)) {
    if (nodeEnv !== 'production') problems.push('REAL_PRODUCTION=true requires NODE_ENV=production');
    if (!env.DB_SSL_CA_FILE?.trim()) problems.push('REAL_PRODUCTION=true requires DB_SSL_CA_FILE');
    // The same certificate check the database connection makes, so its problems are listed with the rest.
    else try { databaseSsl(env); } catch (e) { problems.push((e as Error).message); }
    problems.push(...realFamilyProblems(env));
  }

  // Reuse the existing single-purpose validators so the rules live in one place.
  const check = <T>(fn: () => T, fallback: T): T => { try { return fn(); } catch (e) { problems.push((e as Error).message); return fallback; } };
  check(() => resolveRedisTarget(env), undefined);
  check(() => databasePoolMax(env), 20);
  const devLogin = check(() => devLoginEnabled(env), false);
  const devScan = check(() => devHeuristicOnlyScan(env), false);
  const role = check(() => processRole(env), 'all' as ProcessRole);

  // CONFIG-97: one line per setting name, so nothing already listed above is said twice.
  const alsoList = (name: string, line: string) => { if (!problems.some(p => new RegExp(`\\b${name}\\b`).test(p))) problems.push(line); };
  if (nodeEnv === 'production' && env.EMAIL_PROVIDER === 'capture') {
    alsoList('EMAIL_PROVIDER', 'EMAIL_PROVIDER must be brevo or resend when NODE_ENV=production: the test option keeps letters instead of sending them');
  }
  if (envOn('REAL_PRODUCTION', env)) {
    for (const found of reviewSettings(env)) if (found.stop) alsoList(found.name, `${found.name} ${found.problem}`);
  }

  if (problems.length) throw new ConfigValidationError(problems);

  const data = parsed.success ? parsed.data : ({} as z.infer<typeof schema>);
  return Object.freeze({
    realProduction: envOn('REAL_PRODUCTION', env),
    severalFamilies: { enabled: envOn('FAMILY_SEVERAL_ENABLED', env), backfillsReady: false },
    nodeEnv,
    deployed,
    port: data.PORT ?? 3000,
    trustProxy: data.TRUST_PROXY === undefined || data.TRUST_PROXY === 'false' ? false : Number(data.TRUST_PROXY),
    corsOrigins: data.CORS_ORIGINS?.split(',').map(s => s.trim()).filter(Boolean),
    minAppVersion: data.MIN_APP_VERSION ?? '0.0.0',
    throttle: {
      // Tests drive many requests from one IP; keep them unthrottled unless a limit is set explicitly.
      limit: data.THROTTLE_LIMIT ?? (nodeEnv === 'test' ? 1_000_000 : 300),
      ttlMs: data.THROTTLE_TTL_MS ?? 60_000,
    },
    redisKeyPrefix: redisKeyPrefix(env),
    rateLimits: {
      uploads: {
        limit: data.RL_UPLOADS_LIMIT ?? DEFAULT_ACCOUNT_RATE_LIMITS.uploads.limit,
        windowSeconds: data.RL_UPLOADS_WINDOW_SECONDS ?? DEFAULT_ACCOUNT_RATE_LIMITS.uploads.windowSeconds,
      },
      posts: {
        limit: data.RL_POSTS_LIMIT ?? DEFAULT_ACCOUNT_RATE_LIMITS.posts.limit,
        windowSeconds: data.RL_POSTS_WINDOW_SECONDS ?? DEFAULT_ACCOUNT_RATE_LIMITS.posts.windowSeconds,
      },
      comments: {
        limit: data.RL_COMMENTS_LIMIT ?? DEFAULT_ACCOUNT_RATE_LIMITS.comments.limit,
        windowSeconds: data.RL_COMMENTS_WINDOW_SECONDS ?? DEFAULT_ACCOUNT_RATE_LIMITS.comments.windowSeconds,
      },
      chatMessages: {
        limit: data.RL_CHAT_MESSAGES_LIMIT ?? DEFAULT_ACCOUNT_RATE_LIMITS.chatMessages.limit,
        windowSeconds: data.RL_CHAT_MESSAGES_WINDOW_SECONDS ?? DEFAULT_ACCOUNT_RATE_LIMITS.chatMessages.windowSeconds,
      },
      chatSignals: {
        limit: data.RL_CHAT_SIGNALS_LIMIT ?? DEFAULT_ACCOUNT_RATE_LIMITS.chatSignals.limit,
        windowSeconds: data.RL_CHAT_SIGNALS_WINDOW_SECONDS ?? DEFAULT_ACCOUNT_RATE_LIMITS.chatSignals.windowSeconds,
      },
      chatGroups: {
        limit: data.RL_CHAT_GROUPS_LIMIT ?? DEFAULT_ACCOUNT_RATE_LIMITS.chatGroups.limit,
        windowSeconds: data.RL_CHAT_GROUPS_WINDOW_SECONDS ?? DEFAULT_ACCOUNT_RATE_LIMITS.chatGroups.windowSeconds,
      },
      invitesAndJoins: {
        limit: data.RL_INVITES_LIMIT ?? DEFAULT_ACCOUNT_RATE_LIMITS.invitesAndJoins.limit,
        windowSeconds: data.RL_INVITES_WINDOW_SECONDS ?? DEFAULT_ACCOUNT_RATE_LIMITS.invitesAndJoins.windowSeconds,
      },
      chatSockets: {
        limit: data.RL_CHAT_SOCKETS_LIMIT ?? DEFAULT_ACCOUNT_RATE_LIMITS.chatSockets.limit,
      },
    },
    minAge: { enforcementEnabled: envOn('MIN_AGE_ENFORCEMENT_ENABLED', env), years: data.MIN_AGE_YEARS ?? 16 },
    auth: { accessInvites: { enforced: accessInvitesEnforced, hashKey: accessInviteHashKey } },
    chat: { resyncSeconds: data.CHAT_RESYNC_SECONDS ?? 60, degradedPollSeconds: data.CHAT_DEGRADED_POLL_SECONDS ?? 5, authRecheckSeconds: data.CHAT_AUTH_RECHECK_SECONDS ?? 10 },
    push: { batchSize: data.PUSH_BATCH_SIZE ?? 500, maxParallelBatches: data.PUSH_MAX_PARALLEL_BATCHES ?? (databasePoolMax(env) <= 4 ? 1 : 4),
      idleIntervalMs: data.NOTIFICATION_IDLE_INTERVAL_MS ?? 5000, backlogIntervalMs: data.NOTIFICATION_BACKLOG_INTERVAL_MS ?? 250 },
    analytics: { enabled: analyticsEnabled, hashKey: analyticsHashKey, retentionDays: data.ANALYTICS_RETENTION_DAYS ?? 395 },
    calendar: { reminderEdgesEnabled: envOn('CALENDAR_REMINDER_EDGES_ENABLED', env) },
    retention: { purgeEnabled: envOn('RETENTION_PURGE_ENABLED', env) },
    importPromotion: { enabled: envOn('IMPORT_PROMOTION_ENABLED', env) },
    chatBreakGlass: { enabled: envOn('CHAT_BREAK_GLASS_ENABLED', env) },
    birthdays: { enabled: envOn('BIRTHDAY_NOTIFICATIONS_ENABLED', env) },
    communityReactions: communityReactionConfig(env),
    communityPosts: { autoPublish: envOn('COMMUNITY_POSTS_AUTO_PUBLISH', env) },
    publicHelpEmail: data.PUBLIC_HELP_EMAIL ? data.PUBLIC_HELP_EMAIL.trim() : null,
    devLoginEnabled: devLogin,
    devHeuristicOnlyScan: devScan,
    role,
  });
}

/** ConfigModule `validate` hook: fail boot on invalid config, keep raw values for legacy readers. */
export function validateEnvironment(env: Record<string, unknown>): Record<string, unknown> {
  loadAppConfig(env as NodeJS.ProcessEnv);
  return env;
}

export const APP_CONFIG = Symbol('APP_CONFIG');

/** Missing configuration keeps the several-family rollout switched off. */
export function severalFamiliesEnabled(config: Pick<Partial<AppConfig>, 'severalFamilies'> | undefined): boolean {
  return config?.severalFamilies?.enabled === true && config.severalFamilies.backfillsReady === true;
}
