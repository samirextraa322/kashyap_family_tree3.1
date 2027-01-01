import { HttpException, HttpStatus, Inject, Injectable, Logger, Optional } from '@nestjs/common';
import { createHash, randomUUID } from 'crypto';
import {
  APP_CONFIG,
  AccountRateLimitsConfig,
  AppConfig,
  DEFAULT_ACCOUNT_RATE_LIMITS,
  redisKeyPrefix,
} from '../platform/config/app-config';
import { RedisService } from './redis.service';

export type AccountRateLimitBucket =
  | 'uploads'
  | 'posts'
  | 'comments'
  | 'chatMessages'
  | 'chatSignals'
  | 'chatGroups'
  | 'invitesAndJoins';

interface BucketCopy {
  errorCode: string;
  en: string;
  ne: string;
}

const BUCKET_COPY: Readonly<Record<AccountRateLimitBucket | 'chatSockets', BucketCopy>> = {
  uploads: {
    errorCode: 'RATE_LIMIT_UPLOADS',
    en: 'You uploaded many files. Please wait a little and try again.',
    ne: 'तपाईंले धेरै फाइल पठाउनुभयो। केही समयपछि फेरि प्रयास गर्नुहोस्।',
  },
  posts: {
    errorCode: 'RATE_LIMIT_POSTS',
    en: 'You shared many posts. Please wait a little and try again.',
    ne: 'तपाईंले धेरै पोस्ट राख्नुभयो। केही समयपछि फेरि प्रयास गर्नुहोस्।',
  },
  comments: {
    errorCode: 'RATE_LIMIT_COMMENTS',
    en: 'You wrote many comments. Please wait a little and try again.',
    ne: 'तपाईंले धेरै टिप्पणी लेख्नुभयो। केही समयपछि फेरि प्रयास गर्नुहोस्।',
  },
  chatMessages: {
    errorCode: 'RATE_LIMIT_CHAT_MESSAGES',
    en: 'You sent many messages. Please wait a moment and try again.',
    ne: 'तपाईंले धेरै सन्देश पठाउनुभयो। एकछिन पर्खेर फेरि प्रयास गर्नुहोस्।',
  },
  chatSignals: {
    errorCode: 'RATE_LIMIT_CHAT_SIGNALS',
    en: 'Too many chat updates right now. Please wait a moment.',
    ne: 'अहिले धेरै च्याट सूचना आए। एकछिन पर्खनुहोस्।',
  },
  chatGroups: {
    errorCode: 'RATE_LIMIT_CHAT_GROUPS',
    en: 'You created many groups. Please wait a little and try again.',
    ne: 'तपाईंले धेरै समूह बनाउनुभयो। केही समयपछि फेरि प्रयास गर्नुहोस्।',
  },
  invitesAndJoins: {
    errorCode: 'RATE_LIMIT_INVITES',
    en: 'You sent many invitations or requests. Please wait a little and try again.',
    ne: 'तपाईंले धेरै निम्ता वा अनुरोध पठाउनुभयो। केही समयपछि फेरि प्रयास गर्नुहोस्।',
  },
  chatSockets: {
    errorCode: 'RATE_LIMIT_CHAT_SOCKETS',
    en: 'Too many chat connections open for your account. Close another device or tab and try again.',
    ne: 'तपाईंको खाताबाट धेरै च्याट जडान खुलेका छन्। अर्को यन्त्र वा ट्याब बन्द गरेर फेरि प्रयास गर्नुहोस्।',
  },
};

export interface AccountRateLimitPayload {
  statusCode: 429;
  errorCode: string;
  retryAfterSeconds: number;
  message: string;
  messageNepali: string;
}

export class AccountRateLimitException extends HttpException {
  readonly retryAfterSeconds: number;
  readonly errorCode: string;

  constructor(bucket: AccountRateLimitBucket | 'chatSockets', retryAfterSeconds: number) {
    const wait = Math.max(1, Math.ceil(retryAfterSeconds));
    const copy = BUCKET_COPY[bucket];
    const body: AccountRateLimitPayload = {
      statusCode: HttpStatus.TOO_MANY_REQUESTS,
      errorCode: copy.errorCode,
      retryAfterSeconds: wait,
      message: copy.en,
      messageNepali: copy.ne,
    };
    super(body, HttpStatus.TOO_MANY_REQUESTS);
    this.retryAfterSeconds = wait;
    this.errorCode = copy.errorCode;
  }
}

export interface SocketLease {
  allowed: boolean;
  retryAfterSeconds: number;
  refresh: () => Promise<void>;
  release: () => Promise<void>;
}

const REDIS_TIMEOUT_MS = 150;
const REDIS_RETRY_MS = 5000;
const FALLBACK_WARN_INTERVAL_MS = 60_000;
const SOCKET_LEASE_TTL_MS = 90_000;
const MAX_LOCAL_COUNTERS = 10_000;

const FIXED_WINDOW_LUA = `
local count = redis.call('INCR', KEYS[1])
local remaining = redis.call('PTTL', KEYS[1])
if remaining < 0 then
  redis.call('PEXPIRE', KEYS[1], ARGV[1])
  remaining = tonumber(ARGV[1])
end
local now = redis.call('TIME')
local expiresAt = tonumber(now[1]) * 1000 + math.floor(tonumber(now[2]) / 1000) + remaining
return {count, remaining, expiresAt}
`;

// Compare the original absolute expiry using Redis's clock, across API servers. PTTL and TIME can
// each round by a millisecond or so; windows last a minute or more, so 250 ms cannot mix two up.
// DECR preserves TTL; missing, expired, replaced, and zero counters are untouched.
const REFUND_LUA = `
local remaining = redis.call('PTTL', KEYS[1])
if remaining < 0 then return 0 end
local now = redis.call('TIME')
local expiresAt = tonumber(now[1]) * 1000 + math.floor(tonumber(now[2]) / 1000) + remaining
if math.abs(expiresAt - tonumber(ARGV[1])) > 250 then return 0 end
local count = tonumber(redis.call('GET', KEYS[1]))
if count and count > 0 then return redis.call('DECR', KEYS[1]) end
return 0
`;

interface CountedAttempt {
  count: number;
  retryAfterSeconds: number;
  refund?: () => Promise<void>;
}

const SOCKET_ACQUIRE_LUA = `
redis.call('ZREMRANGEBYSCORE', KEYS[1], '-inf', ARGV[1])
local count = redis.call('ZCARD', KEYS[1])
if count >= tonumber(ARGV[2]) then
  return {0, count}
end
redis.call('ZADD', KEYS[1], ARGV[3], ARGV[4])
redis.call('PEXPIRE', KEYS[1], ARGV[5])
return {1, count + 1}
`;

const SOCKET_REFRESH_LUA = `
redis.call('ZREMRANGEBYSCORE', KEYS[1], '-inf', ARGV[1])
local exists = redis.call('ZSCORE', KEYS[1], ARGV[2])
if not exists then return 0 end
redis.call('ZADD', KEYS[1], ARGV[3], ARGV[2])
redis.call('PEXPIRE', KEYS[1], ARGV[4])
return 1
`;

interface LocalEntry {
  count: number;
  expiresAt: number;
}

/**
 * Shared calm per-account rate limits (SAFE-62).
 *
 * Uses Redis across API processes with an environment prefix and hashed account keys.
 * Unlike secret-guessing limits, when Redis is unavailable these limits fall back to
 * bounded process-local memory and emit one static warning at most once per minute so
 * honest family members are never locked out.
 */
@Injectable()
export class AccountRateLimiterService {
  private readonly logger = new Logger(AccountRateLimiterService.name);
  private readonly localCounters = new Map<string, LocalEntry>();
  private readonly localSockets = new Map<string, Set<string>>();
  private lastFallbackWarnAt = -Infinity;
  private redisRetryAt = 0;

  constructor(
    private readonly redis: RedisService,
    @Optional() @Inject(APP_CONFIG) private readonly config?: Pick<AppConfig, 'redisKeyPrefix' | 'rateLimits'>,
  ) {}

  getPrefix(): string {
    return this.config?.redisKeyPrefix ?? redisKeyPrefix();
  }

  getLimits(): AccountRateLimitsConfig {
    return this.config?.rateLimits ?? DEFAULT_ACCOUNT_RATE_LIMITS;
  }

  /** Throws AccountRateLimitException (429) if the account exceeded the bucket window. */
  async consume(bucket: AccountRateLimitBucket, accountId: string): Promise<void> {
    await this.charge(bucket, accountId);
  }

  /** Count before work; return only refused (4xx) attempts to their original window. */
  async run<T>(bucket: AccountRateLimitBucket, accountId: string, work: () => Promise<T>): Promise<T> {
    const attempt = await this.charge(bucket, accountId);
    try {
      return await work();
    } catch (error: unknown) {
      if (error instanceof HttpException && error.getStatus() >= 400 && error.getStatus() <= 499) {
        // Refund failures must never replace the service's original refusal.
        try { await attempt.refund?.(); } catch { this.warnFallback(); }
      }
      throw error;
    }
  }

  private async charge(bucket: AccountRateLimitBucket, accountId: string): Promise<CountedAttempt> {
    const rule = this.getLimits()[bucket];
    const windowMs = Math.max(1000, rule.windowSeconds * 1000);
    const key = `${this.getPrefix()}:rl:${bucket}:${this.digest(accountId)}`;
    const result = await this.incrementShared(key, windowMs);
    if (result.count > rule.limit) {
      throw new AccountRateLimitException(bucket, result.retryAfterSeconds);
    }
    return result;
  }

  /** Acquires one simultaneous chat socket slot for an account across servers. */
  async acquireSocket(accountId: string): Promise<SocketLease> {
    const limit = this.getLimits().chatSockets.limit;
    const key = `${this.getPrefix()}:ws:${this.digest(accountId)}`;
    const socketId = randomUUID();
    const now = Date.now();
    const expiresAt = now + SOCKET_LEASE_TTL_MS;

    const shared = await this.tryEval(
      SOCKET_ACQUIRE_LUA,
      1,
      key,
      now,
      limit,
      expiresAt,
      socketId,
      SOCKET_LEASE_TTL_MS,
    );

    if (Array.isArray(shared) && shared.length === 2 && typeof shared[0] === 'number' && Number.isFinite(shared[0])) {
      if (shared[0] !== 1) {
        return {
          allowed: false,
          retryAfterSeconds: Math.max(1, Math.ceil(SOCKET_LEASE_TTL_MS / 1000)),
          refresh: async () => undefined,
          release: async () => undefined,
        };
      }
      let released = false;
      return {
        allowed: true,
        retryAfterSeconds: 0,
        refresh: async () => {
          if (released) return;
          const refreshNow = Date.now();
          await this.tryEval(
            SOCKET_REFRESH_LUA,
            1,
            key,
            refreshNow,
            socketId,
            refreshNow + SOCKET_LEASE_TTL_MS,
            SOCKET_LEASE_TTL_MS,
          );
        },
        release: async () => {
          if (released) return;
          released = true;
          const client = this.redis.isReady() ? this.redis.getClient() : null;
          if (!client) return;
          try {
            await this.withTimeout(client.zrem(key, socketId));
          } catch {
            this.warnFallback();
          }
        },
      };
    }

    // Fallback: process-local socket count. Never lock out honest users during Redis outage.
    this.warnFallback();
    let set = this.localSockets.get(key);
    if (!set) {
      if (this.localSockets.size >= MAX_LOCAL_COUNTERS) {
        // Keep fallback memory bounded; availability takes priority for newcomers.
        return { allowed: true, retryAfterSeconds: 0, refresh: async () => undefined, release: async () => undefined };
      }
      set = new Set<string>();
      this.localSockets.set(key, set);
    }
    if (set.size >= limit) {
      return {
        allowed: false,
        retryAfterSeconds: 5,
        refresh: async () => undefined,
        release: async () => undefined,
      };
    }
    set.add(socketId);
    let released = false;
    return {
      allowed: true,
      retryAfterSeconds: 0,
      refresh: async () => undefined,
      release: async () => {
        if (released) return;
        released = true;
        const current = this.localSockets.get(key);
        current?.delete(socketId);
        if (current && current.size === 0) this.localSockets.delete(key);
      },
    };
  }

  private async incrementShared(key: string, windowMs: number): Promise<CountedAttempt> {
    const raw = await this.tryEval(FIXED_WINDOW_LUA, 1, key, windowMs);
    if (
      Array.isArray(raw) &&
      raw.length === 3 &&
      typeof raw[0] === 'number' &&
      typeof raw[1] === 'number' &&
      Number.isFinite(raw[0]) &&
      Number.isFinite(raw[1]) &&
      raw[0] >= 1 &&
      raw[1] >= 0 &&
      typeof raw[2] === 'number' &&
      Number.isSafeInteger(raw[2]) &&
      raw[2] > 0
    ) {
      return {
        refund: async () => { await this.tryEval(REFUND_LUA, 1, key, raw[2]); },
        count: raw[0],
        retryAfterSeconds: Math.max(1, Math.ceil(raw[1] / 1000)),
      };
    }
    this.warnFallback();
    return this.incrementLocal(key, windowMs);
  }

  private incrementLocal(key: string, windowMs: number): CountedAttempt {
    const now = Date.now();
    if (!this.localCounters.has(key) && this.localCounters.size >= MAX_LOCAL_COUNTERS) {
      for (const [k, entry] of this.localCounters) {
        if (entry.expiresAt <= now) this.localCounters.delete(k);
      }
      if (this.localCounters.size >= MAX_LOCAL_COUNTERS) {
        // Bound memory under abuse while Redis is down; fail open for the newcomer.
        return { count: 1, retryAfterSeconds: 1 };
      }
    }
    const existing = this.localCounters.get(key);
    if (!existing || existing.expiresAt <= now) {
      const entry = { count: 1, expiresAt: now + windowMs };
      this.localCounters.set(key, entry);
      return { count: 1, retryAfterSeconds: Math.max(1, Math.ceil(windowMs / 1000)), refund: this.localRefund(key, entry) };
    }
    existing.count += 1;
    const remainingMs = Math.max(0, existing.expiresAt - now);
    return { count: existing.count, retryAfterSeconds: Math.max(1, Math.ceil(remainingMs / 1000)), refund: this.localRefund(key, existing) };
  }

  private localRefund(key: string, entry: LocalEntry): () => Promise<void> {
    return async () => {
      if (this.localCounters.get(key) === entry && entry.expiresAt > Date.now()) {
        entry.count = Math.max(0, entry.count - 1);
      }
    };
  }

  private async tryEval(script: string, numKeys: number, ...args: (string | number)[]): Promise<unknown> {
    if (!this.redis?.isReady() || Date.now() < this.redisRetryAt) return undefined;
    try {
      return await this.withTimeout(this.redis.eval(script, numKeys, ...args));
    } catch {
      this.redisRetryAt = Date.now() + REDIS_RETRY_MS;
      return undefined;
    }
  }

  private async withTimeout<T>(work: Promise<T>): Promise<T> {
    let timer: ReturnType<typeof setTimeout> | undefined;
    try {
      return await Promise.race([
        work,
        new Promise<never>((_, reject) => {
          timer = setTimeout(() => reject(new Error('timeout')), REDIS_TIMEOUT_MS);
        }),
      ]);
    } finally {
      if (timer) clearTimeout(timer);
    }
  }

  private digest(subject: string): string {
    return createHash('sha256').update(subject).digest('hex');
  }

  private warnFallback(): void {
    const now = Date.now();
    if (now - this.lastFallbackWarnAt >= FALLBACK_WARN_INTERVAL_MS) {
      this.lastFallbackWarnAt = now;
      this.logger.warn('ACCOUNT_RATE_LIMIT_REDIS_FALLBACK');
    }
  }
}
