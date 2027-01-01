import { ForbiddenException, Logger } from '@nestjs/common';
import { HttpAdapterHost } from '@nestjs/core';
import { readFileSync } from 'fs';
import { join } from 'path';
import {
  AccountRateLimiterService,
  AccountRateLimitException,
  AccountRateLimitBucket,
} from '../src/redis/account-rate-limiter.service';
import { GuessThrottlerStorage } from '../src/redis/guess-throttler.storage';
import { RedisService } from '../src/redis/redis.service';
import {
  ConfigValidationError,
  DEFAULT_ACCOUNT_RATE_LIMITS,
  loadAppConfig,
  redisKeyPrefix,
} from '../src/platform/config/app-config';
import { AnalyticsExceptionFilter } from '../src/modules/analytics/analytics-exception.filter';
import { ChatService } from '../src/modules/chat/chat.service';
import { ChatAttachmentUploadsService } from '../src/modules/chat/chat-attachment-uploads.service';
import { CommunityService } from '../src/modules/community/community.service';

const makeConfig = (prefix = 'env-a', overrides: Partial<typeof DEFAULT_ACCOUNT_RATE_LIMITS> = {}) => ({
  redisKeyPrefix: prefix,
  rateLimits: { ...DEFAULT_ACCOUNT_RATE_LIMITS, ...overrides },
});

function createFakeRedis() {
  const counters = new Map<string, { count: number; expiresAt: number }>();
  const zsets = new Map<string, Map<string, number>>();
  const state = { ready: true, fail: false };

  const evalFn = jest.fn(async (script: string, _numKeys: number, ...args: (string | number)[]) => {
    if (state.fail) throw new Error('secret-redis-password-leak');
    const key = String(args[0]);
    if (script.includes('ZREMRANGEBYSCORE') && script.includes('ZADD') && script.includes('ZCARD')) {
      const now = Number(args[1]);
      const limit = Number(args[2]);
      const exp = Number(args[3]);
      const member = String(args[4]);
      const set = zsets.get(key) ?? new Map<string, number>();
      for (const [m, score] of set) if (score <= now) set.delete(m);
      if (set.size >= limit) {
        zsets.set(key, set);
        return [0, set.size];
      }
      set.set(member, exp);
      zsets.set(key, set);
      return [1, set.size];
    }
    if (script.includes('ZSCORE')) {
      const now = Number(args[1]);
      const member = String(args[2]);
      const exp = Number(args[3]);
      const set = zsets.get(key);
      if (!set) return 0;
      for (const [m, score] of set) if (score <= now) set.delete(m);
      if (!set.has(member)) return 0;
      set.set(member, exp);
      return 1;
    }
    // Fixed window INCR + PTTL + PEXPIRE
    const ttlMs = Number(args[1]);
    const now = Date.now();
    const existing = counters.get(key);
    if (!existing || existing.expiresAt <= now) {
      counters.set(key, { count: 1, expiresAt: now + ttlMs });
      return script.includes("redis.call('TIME')") ? [1, ttlMs, now + ttlMs] : [1, ttlMs];
    }
    existing.count += 1;
    const result = [existing.count, Math.max(0, existing.expiresAt - now)];
    return script.includes("redis.call('TIME')") ? [...result, existing.expiresAt] : result;
  });

  const client = {
    zrem: jest.fn(async (key: string, member: string) => {
      if (state.fail) throw new Error('secret-redis-error');
      return zsets.get(key)?.delete(member) ? 1 : 0;
    }),
  };

  const redis = {
    isReady: jest.fn(() => state.ready),
    eval: evalFn,
    getClient: jest.fn(() => (state.ready ? client : null)),
  };

  return { redis: redis as unknown as RedisService, evalFn, client, state, counters, zsets };
}

describe('SAFE-62 calm per-account rate limits', () => {
  afterEach(() => {
    jest.restoreAllMocks();
    jest.useRealTimers();
  });

  it('defaults redisKeyPrefix from DB_NAME, DATABASE_URL, or NODE_ENV and validates RL_* settings', () => {
    expect(redisKeyPrefix({ REDIS_KEY_PREFIX: 'custom-env', DB_NAME: 'other' })).toBe('custom-env');
    expect(redisKeyPrefix({ DB_NAME: 'kashyap-staging' })).toBe('kashyap-staging');
    expect(redisKeyPrefix({ DATABASE_URL: 'postgresql://u:p@db.invalid:5432/pilot_db' })).toBe('pilot_db');
    expect(redisKeyPrefix({ NODE_ENV: 'production' })).toBe('kashyap-production');

    const cfg = loadAppConfig({ RL_CHAT_MESSAGES_LIMIT: '90', RL_CHAT_SOCKETS_LIMIT: '12', REDIS_KEY_PREFIX: 'staging-1' });
    expect(cfg.redisKeyPrefix).toBe('staging-1');
    expect(cfg.rateLimits.chatMessages.limit).toBe(90);
    expect(cfg.rateLimits.chatSockets.limit).toBe(12);
    expect(cfg.rateLimits.uploads).toEqual({ limit: 600, windowSeconds: 3600 });

    expect(() => loadAppConfig({ REDIS_KEY_PREFIX: 'bad prefix *' })).toThrow(ConfigValidationError);
    expect(() => loadAppConfig({ RL_POSTS_LIMIT: '0' })).toThrow(ConfigValidationError);
    expect(() => loadAppConfig({ RL_CHAT_SOCKETS_LIMIT: '999' })).toThrow(ConfigValidationError);
  });

  it('shares counters across two server instances and hashes account IDs under the environment prefix', async () => {
    const fake = createFakeRedis();
    const cfg = makeConfig('kashyap-staging', { chatMessages: { limit: 2, windowSeconds: 60 } });
    const serverOne = new AccountRateLimiterService(fake.redis, cfg);
    const serverTwo = new AccountRateLimiterService(fake.redis, cfg);
    const accountId = '11111111-1111-4111-8111-111111111111';

    await serverOne.consume('chatMessages', accountId);
    await serverTwo.consume('chatMessages', accountId);

    const err = await serverOne.consume('chatMessages', accountId).catch((e: unknown) => e);
    expect(err).toBeInstanceOf(AccountRateLimitException);
    const ex = err as AccountRateLimitException;
    expect(ex.getStatus()).toBe(429);
    const body = ex.getResponse() as Record<string, unknown>;
    expect(body.errorCode).toBe('RATE_LIMIT_CHAT_MESSAGES');
    expect(Number(body.retryAfterSeconds)).toBeGreaterThanOrEqual(1);
    expect(typeof body.message).toBe('string');
    expect(typeof body.messageNepali).toBe('string');
    expect(String(body.messageNepali)).toMatch(/[\u0900-\u097F]/);

    // Key includes prefix, never raw account ID.
    const usedKey = String(fake.evalFn.mock.calls[0][2]);
    expect(usedKey.startsWith('kashyap-staging:rl:chatMessages:')).toBe(true);
    expect(usedKey).not.toContain(accountId);
  });

  it('keeps one person from using up another person’s budget', async () => {
    const fake = createFakeRedis();
    const limiter = new AccountRateLimiterService(fake.redis, makeConfig('env-a', { posts: { limit: 1, windowSeconds: 60 } }));
    const a = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
    const b = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';

    await limiter.consume('posts', a);
    await expect(limiter.consume('posts', a)).rejects.toBeInstanceOf(AccountRateLimitException);
    await expect(limiter.consume('posts', b)).resolves.toBeUndefined();
  });

  it('isolates environments sharing one Redis instance via key prefix (including GuessThrottlerStorage)', async () => {
    const fake = createFakeRedis();
    const stagingLimiter = new AccountRateLimiterService(fake.redis, makeConfig('staging', { comments: { limit: 1, windowSeconds: 60 } }));
    const prodLimiter = new AccountRateLimiterService(fake.redis, makeConfig('prod', { comments: { limit: 1, windowSeconds: 60 } }));
    const accountId = '22222222-2222-4222-8222-222222222222';

    await stagingLimiter.consume('comments', accountId);
    await expect(stagingLimiter.consume('comments', accountId)).rejects.toBeInstanceOf(AccountRateLimitException);
    await expect(prodLimiter.consume('comments', accountId)).resolves.toBeUndefined();

    const gStaging = new GuessThrottlerStorage(fake.redis, 'staging');
    const gProd = new GuessThrottlerStorage(fake.redis, 'prod');
    try {
      expect((await gStaging.increment('guess:digest', 60000, 1, 60000, 'default')).isBlocked).toBe(false);
      expect((await gStaging.increment('guess:digest', 60000, 1, 60000, 'default')).isBlocked).toBe(true);
      expect((await gProd.increment('guess:digest', 60000, 1, 60000, 'default')).isBlocked).toBe(false);
    } finally {
      gStaging.onApplicationShutdown();
      gProd.onApplicationShutdown();
    }
  });

  it('falls back to in-memory limits when Redis is away or errors, with at most one static warning per minute', async () => {
    jest.useFakeTimers();
    const warnSpy = jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
    const fake = createFakeRedis();
    fake.state.ready = false;

    const limiter = new AccountRateLimiterService(fake.redis, makeConfig('env-a', { uploads: { limit: 2, windowSeconds: 60 } }));
    const accountId = '33333333-3333-4333-8333-333333333333';

    await limiter.consume('uploads', accountId);
    fake.state.ready = true;
    fake.state.fail = true;
    await limiter.consume('uploads', accountId);
    await expect(limiter.consume('uploads', accountId)).rejects.toBeInstanceOf(AccountRateLimitException);

    // Three fallback events inside 1 second emit exactly one static warning with no secret or account ID.
    expect(warnSpy).toHaveBeenCalledTimes(1);
    expect(warnSpy).toHaveBeenCalledWith('ACCOUNT_RATE_LIMIT_REDIS_FALLBACK');

    // After 61 s, a new fallback event may warn once again.
    jest.advanceTimersByTime(61_000);
    await limiter.consume('uploads', accountId);
    expect(warnSpy).toHaveBeenCalledTimes(2);
    expect(warnSpy).toHaveBeenLastCalledWith('ACCOUNT_RATE_LIMIT_REDIS_FALLBACK');
  });

  it('shares simultaneous chat socket caps across two server instances and releases slots on close', async () => {
    const fake = createFakeRedis();
    const cfg = makeConfig('env-a', { chatSockets: { limit: 2 } });
    const serverOne = new AccountRateLimiterService(fake.redis, cfg);
    const serverTwo = new AccountRateLimiterService(fake.redis, cfg);
    const accountId = '44444444-4444-4444-8444-444444444444';

    const s1 = await serverOne.acquireSocket(accountId);
    const s2 = await serverTwo.acquireSocket(accountId);
    const s3 = await serverOne.acquireSocket(accountId);
    expect(s1.allowed).toBe(true);
    expect(s2.allowed).toBe(true);
    expect(s3.allowed).toBe(false);
    expect(s3.retryAfterSeconds).toBeGreaterThanOrEqual(1);

    await s1.release();
    const s4 = await serverTwo.acquireSocket(accountId);
    expect(s4.allowed).toBe(true);
  });

  it('shares the chatSignals count between HTTP ChatService.delivered/read and WebSocket typing', async () => {
    const fake = createFakeRedis();
    const limiter = new AccountRateLimiterService(fake.redis, makeConfig('env-a', { chatSignals: { limit: 2, windowSeconds: 60 } }));
    const accountId = '55555555-5555-4555-8555-555555555555';
    const user = { id: accountId, roles: ['VERIFIED_MEMBER'], roleAssignments: [], branchIds: [], personId: null } as never;

    const db = {
      query: jest.fn(async () => ({ rows: [] })),
      transaction: jest.fn(async (fn: (client: unknown) => Promise<unknown>) =>
        fn({ query: jest.fn(async () => ({ rows: [{ id: '66666666-6666-4666-8666-666666666666' }] })) })),
    };
    const chat = new ChatService(
      db as never,
      {} as never,
      {} as never,
      {} as never,
      undefined,
      undefined,
      undefined,
      undefined,
      limiter,
    );

    jest.spyOn(chat, 'access').mockResolvedValue({} as never);

    // 1) HTTP read uses slot 1
    await chat.read('66666666-6666-4666-8666-666666666666', user, 0).catch(() => undefined);
    // 2) WebSocket typing uses slot 2
    await limiter.consume('chatSignals', accountId);
    // 3) Next HTTP read hits 429
    await expect(chat.read('66666666-6666-4666-8666-666666666666', user, 0)).rejects.toMatchObject({
      status: 429,
      errorCode: 'RATE_LIMIT_CHAT_SIGNALS',
    });
  });

  it('SAFE-62 counts before replay reads and allows a stored own retry at quota', async () => {
    const fake = createFakeRedis();
    const limiter = new AccountRateLimiterService(fake.redis, makeConfig('env-a', { chatMessages: { limit: 1, windowSeconds: 60 } }));
    const accountId = '77777777-7777-4777-8777-777777777777';
    const convId = '88888888-8888-4888-8888-888888888888';
    const clientMessageId = '99999999-9999-4999-8999-999999999999';
    const user = { id: accountId, roles: ['VERIFIED_MEMBER'], roleAssignments: [], branchIds: [], personId: null } as never;

    const sent = new Map<string, { id: string; message_text: string; event_id: null; reply_to_message_id: null; question_id: null }>();
    const handleSql = async (sql: string, params: unknown[] = []) => {
      if (sql.includes('FROM chat_conversations c')) return { rows: [{ id: convId, conversation_type: 'GROUP', branch_id: null }] };
      if (sql.includes('INSERT INTO chat_messages')) {
        const msgId = `msg-${sent.size + 1}`;
        sent.set(String(params[3]), { id: msgId, message_text: String(params[2]), event_id: null, reply_to_message_id: null, question_id: null });
        return { rows: [{ id: msgId, sequence: sent.size }] };
      }
      if (sql.includes('FROM chat_messages WHERE conversation_id=$1')) {
        const found = sent.get(String(params[2]));
        return { rows: found ? [found] : [] };
      }
      return { rows: [] };
    };
    const db = {
      query: jest.fn(handleSql),
      transaction: jest.fn(async (fn: (client: unknown) => Promise<unknown>) =>
        fn({ query: jest.fn(handleSql) })),
    };
    const chat = new ChatService(
      db as never,
      { recordAuditIntent: jest.fn(async () => undefined) } as never,
      {} as never,
      {} as never,
      undefined,
      undefined,
      undefined,
      undefined,
      limiter,
    );

    const first = await chat.send(convId, user, { content: 'Namaste', clientMessageId });
    expect(first.alreadySent).toBe(false);
    expect(db.query.mock.calls.filter(call => call.length < 3)).toHaveLength(0);

    // Retry with the same clientMessageId succeeds even though the limit of 1 is already used.
    const retry = await chat.send(convId, user, { content: 'Namaste', clientMessageId });
    expect(retry.alreadySent).toBe(true);

    // A genuinely new message hits 429.
    await expect(
      chat.send(convId, user, { content: 'Second', clientMessageId: 'aaaaaaaa-1111-4111-8111-111111111111' }),
    ).rejects.toMatchObject({ status: 429, errorCode: 'RATE_LIMIT_CHAT_MESSAGES' });
  });

  it.each([['posts', 100], ['uploads', 200], ['invitesAndJoins', 200], ['chatSignals', 600]] as const)(
    'SAFE-62 wedding week permits %s activity (%i requests)', async (bucket, count) => {
      const fake = createFakeRedis();
      const limiter = new AccountRateLimiterService(fake.redis, makeConfig());
      for (let i = 0; i < count; i++) await limiter.consume(bucket, 'fictional-family-editor');
    },
  );

  it('SAFE-62 reconnect leases leave room for an unreliable phone', async () => {
    const fake = createFakeRedis();
    const limiter = new AccountRateLimiterService(fake.redis, makeConfig());
    const leases = [];
    for (let i = 0; i < 20; i++) leases.push(await limiter.acquireSocket('fictional-reconnecting-phone'));
    expect(leases.every(lease => lease.allowed)).toBe(true);
    await Promise.all(leases.map(lease => lease.release()));
  });

  it('SAFE-62 slow Redis has a short deadline and a cooldown before another probe', async () => {
    jest.useFakeTimers();
    try {
      const evalFn = jest.fn(() => new Promise<unknown>(() => undefined));
      const limiter = new AccountRateLimiterService({ isReady: () => true, eval: evalFn } as never, makeConfig());
      const first = limiter.consume('posts', 'fictional-first');
      await jest.advanceTimersByTimeAsync(200);
      expect(jest.getTimerCount()).toBe(0);
      await first;
      await limiter.consume('posts', 'fictional-second');
      expect(evalFn).toHaveBeenCalledTimes(1);
      await jest.advanceTimersByTimeAsync(5000);
      evalFn.mockImplementation(async () => [1, 1000, Date.now() + 1000]);
      await limiter.consume('posts', 'fictional-third');
      expect(evalFn).toHaveBeenCalledTimes(2);
    } finally { jest.useRealTimers(); }
  });

  it('SAFE-62 bounds local socket accounts while Redis is absent', async () => {
    const limiter = new AccountRateLimiterService({ isReady: () => false } as never, makeConfig());
    jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
    const leases = [];
    for (let i = 0; i < 10002; i++) leases.push(await limiter.acquireSocket(`fictional-${i}`));
    expect(leases.every(lease => lease.allowed)).toBe(true);
    expect((limiter as unknown as { localSockets: Map<string, Set<string>> }).localSockets.size).toBeLessThanOrEqual(10000);
    await Promise.all(leases.map(lease => lease.release()));
  });

  it('SAFE-62 retains existing local limits when the counter map fills', async () => {
    const limiter = new AccountRateLimiterService({ isReady: () => false } as never, makeConfig('env-a', { posts: { limit: 1, windowSeconds: 60 } }));
    jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
    await limiter.consume('posts', 'fictional-first');
    for (let i = 0; i < 9999; i++) await limiter.consume('posts', `fictional-${i}`);
    await expect(limiter.consume('posts', 'fictional-first')).rejects.toBeInstanceOf(AccountRateLimitException);
  });

  it('SAFE-62 attachment counts first and checks authorization before reporting quota', async () => {
    const query = jest.fn().mockResolvedValue({ rows: [] });
    const consumeMessageLimit = jest.fn().mockRejectedValue(new AccountRateLimitException('chatMessages', 1));
    const assertCanPost = jest.fn().mockRejectedValue(new ForbiddenException());
    const db = { query, transaction: async (work: (client: unknown) => Promise<unknown>) => work({ query }) };
    const service = new ChatAttachmentUploadsService(db as never, { consumeMessageLimit, assertCanPost } as never, {} as never, {} as never);
    await expect(service.attach('88888888-8888-4888-8888-888888888888', { id: 'fictional' } as never, {
      content: 'Hello', clientMessageId: '99999999-9999-4999-8999-999999999999', intentId: 'aaaaaaaa-1111-4111-8111-111111111111',
    })).rejects.toBeInstanceOf(ForbiddenException);
    expect(consumeMessageLimit).toHaveBeenCalledTimes(1);
    expect(query).not.toHaveBeenCalled();
  });

  it('SAFE-62 reload recovery accepts only known navigation races and still requires login', () => {
    const source = readFileSync(join(__dirname, '../../../e2e/login-flow.spec.ts'), 'utf8');
    const fragment = source.slice(source.indexOf("await page.reload({ waitUntil: 'commit' })"), source.indexOf("test('5. Missing"));
    const pattern = fragment.match(/!\/(.+)\/\.test\(error.message\)/)?.[1];
    expect(pattern).toBeDefined();
    const recoverable = new RegExp(pattern!);
    expect(recoverable.test('page.reload: Not attached to an active page')).toBe(true);
    expect(recoverable.test('page.reload: Target page, context or browser has been closed')).toBe(false);
    expect(fragment.match(/toHaveURL\(url => url.pathname === '\/login'\)/g)).toHaveLength(2);
  });

  it('SAFE-62 comment replay uses the existing transaction without an extra read', async () => {
    const query = jest.fn(async () => ({ rows: [] }));
    const db = { query, transaction: async (work: (client: unknown) => Promise<unknown>) => work({ query: jest.fn(async (sql: string) => ({ rows: sql.includes('FROM community_comments') ? [{ id: 'comment-1', content: 'Hello' }] : [] })) }) };
    const community = new CommunityService(db as never, {} as never, undefined, undefined, undefined, undefined, undefined,
      { consume: jest.fn().mockRejectedValue(new AccountRateLimitException('comments', 1)) } as never);
    jest.spyOn(community, 'visiblePost').mockResolvedValue({ status: 'PUBLISHED' } as never);
    await expect(community.addComment('11111111-1111-4111-8111-111111111111', { id: 'fictional' } as never, {
      content: 'Hello', clientCommentId: '22222222-2222-4222-8222-222222222222',
    })).resolves.toMatchObject({ id: 'comment-1', alreadyCreated: true });
    expect(query.mock.calls.filter(call => call.length < 3)).toHaveLength(0);
  });

  it('sets Retry-After >= 1 header for AccountRateLimitException through AnalyticsExceptionFilter', () => {
    const reply = jest.fn();
    const setHeader = jest.fn();
    const isHeadersSent = jest.fn(() => false);
    const adapterHost = { httpAdapter: { reply, isHeadersSent } } as unknown as HttpAdapterHost;
    const filter = new AnalyticsExceptionFilter(adapterHost);
    const res = { setHeader, headersSent: false };
    const req = { originalUrl: '/chat/conversations/x/messages' };
    const host = {
      getType: () => 'http',
      getArgByIndex: (idx: number) => (idx === 0 ? req : res),
      getArgs: () => [req, res],
      switchToHttp: () => ({
        getRequest: () => req,
        getResponse: () => res,
      }),
    };

    filter.catch(new AccountRateLimitException('chatMessages', 0), host as never);
    expect(setHeader).toHaveBeenCalledWith('Retry-After', '1');
    expect(reply).toHaveBeenCalledWith(res, expect.objectContaining({ statusCode: 429, errorCode: 'RATE_LIMIT_CHAT_MESSAGES', retryAfterSeconds: 1 }), 429);
  });

  it('provides non-empty plain English and Nepali text for every bucket', () => {
    const buckets: (AccountRateLimitBucket | 'chatSockets')[] = [
      'uploads',
      'posts',
      'comments',
      'chatMessages',
      'chatSignals',
      'chatGroups',
      'invitesAndJoins',
      'chatSockets',
    ];
    for (const bucket of buckets) {
      const ex = new AccountRateLimitException(bucket, 0);
      const body = ex.getResponse() as { statusCode: number; errorCode: string; retryAfterSeconds: number; message: string; messageNepali: string };
      expect(body.statusCode).toBe(429);
      expect(body.errorCode).toMatch(/^RATE_LIMIT_/);
      expect(body.retryAfterSeconds).toBe(1);
      expect(body.message.length).toBeGreaterThan(5);
      expect(body.messageNepali).toMatch(/[\u0900-\u097F]/);
    }
  });

  it('does not leak raw error messages or stack traces in sanitized Redis, bootstrap, migration and CORS paths', () => {
    const checks: [string, RegExp][] = [
      ['src/redis/redis.service.ts', /err\.message|err\.stack/],
      ['src/database/bootstrap.service.ts', /err\.message|err\.stack/],
      ['src/database/migration.service.ts', /err\.message|err\.stack|unlockErr\.message/],
      ['src/database/name-key-backfill.service.ts', /err\.message/],
      ['src/database/repositories/genealogy-link.repository.ts', /Cycle check failed: \$\{/],
      ['src/database/backfill-name-keys.command.ts', /err\.message/],
      ['src/main.ts', /Origin \$\{origin\}/],
    ];
    for (const [rel, forbidden] of checks) {
      const source = readFileSync(join(__dirname, '..', rel), 'utf8');
      expect(source).not.toMatch(forbidden);
    }
  });

  it('SAFE-62 checks post replay in the existing transaction after counting', async () => {
    const fake = createFakeRedis();
    const limiter = new AccountRateLimiterService(fake.redis, makeConfig('env-a', { posts: { limit: 1, windowSeconds: 60 } }));
    const user = { id: 'bbbbbbbb-1111-4111-8111-111111111111', roles: ['VERIFIED_MEMBER'], roleAssignments: [], branchIds: [], personId: null } as never;
    const db = {
      query: jest.fn(async () => ({ rows: [{ id: 'post-1' }] })),
      transaction: jest.fn(async (fn: (client: unknown) => Promise<unknown>) =>
        fn({
          query: jest.fn(async (sql: string) => {
            if (sql.includes('FROM community_posts WHERE author_user_id=$1')) {
              return { rows: [{ id: 'post-1', author_user_id: 'bbbbbbbb-1111-4111-8111-111111111111', title: 'Hi', content: 'Hello', category: 'MEMORY', status: 'PUBLISHED', version: 1, branch_id: null, created_at: new Date(), updated_at: new Date() }] };
            }
            return { rows: [] };
          }),
        })),
    };
    const community = new CommunityService(db as never, {} as never, undefined, undefined, undefined, undefined, undefined, limiter);
    await limiter.consume('posts', 'bbbbbbbb-1111-4111-8111-111111111111');
    const replayed = await community.createPost(user, {
      title: 'Hi',
      content: 'Hello',
      category: 'MEMORY',
      clientPostId: 'cccccccc-1111-4111-8111-111111111111',
    });
    expect(replayed).toMatchObject({ id: 'post-1', alreadyCreated: true });
    expect(db.query.mock.calls.filter(call => call.length < 3)).toHaveLength(0);
  });
});
