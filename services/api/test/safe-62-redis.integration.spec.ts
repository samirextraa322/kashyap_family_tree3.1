import { ForbiddenException } from '@nestjs/common';
import { randomUUID } from 'crypto';
import { RedisService } from '../src/redis/redis.service';
import { AccountRateLimiterService, AccountRateLimitException } from '../src/redis/account-rate-limiter.service';
import { DEFAULT_ACCOUNT_RATE_LIMITS } from '../src/platform/config/app-config';

/** Manager runner: verifies real Redis Lua counters and socket leases across two servers. */
describe('SAFE-62 real Redis per-account limits', () => {
  const redis = new RedisService();
  const prefix = `safe62-test-${randomUUID()}`;
  const cfg = {
    redisKeyPrefix: prefix,
    rateLimits: {
      ...DEFAULT_ACCOUNT_RATE_LIMITS,
      chatMessages: { limit: 3, windowSeconds: 60 },
      chatSockets: { limit: 2 },
    },
  };
  const one = new AccountRateLimiterService(redis, cfg);
  const two = new AccountRateLimiterService(redis, cfg);

  beforeAll(async () => {
    await redis.onModuleInit();
    expect(redis.isReady()).toBe(true);
  });

  afterAll(async () => {
    const client = redis.getClient();
    if (client && redis.isReady()) {
      const keys = await client.keys(`${prefix}:*`);
      if (keys.length) await redis.del(...keys);
    }
    await redis.onModuleDestroy();
  });

  it('shares per-account message counters atomically across two server instances', async () => {
    const accountId = randomUUID();
    const outcomes = await Promise.allSettled(
      Array.from({ length: 6 }, (_, i) => (i % 2 === 0 ? one : two).consume('chatMessages', accountId)),
    );
    expect(outcomes.filter((r) => r.status === 'fulfilled')).toHaveLength(3);
    const rejected = outcomes.filter((r): r is PromiseRejectedResult => r.status === 'rejected');
    expect(rejected).toHaveLength(3);
    for (const r of rejected) {
      expect(r.reason).toBeInstanceOf(AccountRateLimitException);
      expect((r.reason as AccountRateLimitException).retryAfterSeconds).toBeGreaterThanOrEqual(1);
    }
  });

  it('shares simultaneous chat socket leases across two server instances and frees on release', async () => {
    const accountId = randomUUID();
    const s1 = await one.acquireSocket(accountId);
    const s2 = await two.acquireSocket(accountId);
    const s3 = await one.acquireSocket(accountId);
    expect(s1.allowed).toBe(true);
    expect(s2.allowed).toBe(true);
    expect(s3.allowed).toBe(false);

    await s1.release();
    const s4 = await two.acquireSocket(accountId);
    expect(s4.allowed).toBe(true);
    await s2.release();
    await s4.release();
  });

  it('gives every refused attempt back on a real clock, and keeps counting the successful ones', async () => {
    const accountId = randomUUID();
    for (let i = 0; i < 30; i += 1) {
      await expect((i % 2 ? one : two).run('chatMessages', accountId, async () => {
        await new Promise((done) => setTimeout(done, i % 7));
        throw new ForbiddenException('refused');
      })).rejects.toBeInstanceOf(ForbiddenException);
    }
    for (let i = 0; i < 3; i += 1) await one.run('chatMessages', accountId, async () => 'sent');
    await expect(two.run('chatMessages', accountId, async () => 'sent')).rejects.toBeInstanceOf(AccountRateLimitException);
  });
});
