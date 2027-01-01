import { ServiceUnavailableException } from '@nestjs/common';
import { ThrottlerStorage, ThrottlerStorageService } from '@nestjs/throttler';
import { RedisService } from './redis.service';

/** Only secret-guessing endpoints opt in; ordinary HTTP and health probes keep their existing storage. */
export class GuessThrottlerStorage implements ThrottlerStorage {
  private readonly local = new ThrottlerStorageService();
  constructor(private readonly redis: RedisService, private readonly keyPrefix = '') {}

  async increment(key: string, ttl: number, limit: number, blockDuration: number, name: string) {
    if (!key.startsWith('guess:')) return this.local.increment(key, ttl, limit, blockDuration, name);
    const redisKey = this.keyPrefix ? `${this.keyPrefix}:${key}` : key;
    let deadline: ReturnType<typeof setTimeout> | undefined;
    try {
      if (!this.redis.isReady()) throw new Error('unavailable');
      // Fixed window, including the rejected attempts. Set expiry atomically, never store an IP or code.
      const raw: unknown = await Promise.race([this.redis.eval(`
        local count = redis.call('INCR', KEYS[1])
        local remaining = redis.call('PTTL', KEYS[1])
        if remaining < 0 then
          redis.call('PEXPIRE', KEYS[1], ARGV[1])
          remaining = tonumber(ARGV[1])
        end
        return {count, remaining}
      `, 1, redisKey, ttl), new Promise<never>((_, reject) => {
        deadline = setTimeout(() => reject(new Error('unavailable')), 1000);
      })]);
      if (!Array.isArray(raw) || raw.length !== 2 || !raw.every(value => typeof value === 'number' && Number.isFinite(value)) || raw[0] < 1 || raw[1] < 0) throw new Error('unavailable');
      const [totalHits, remaining] = raw as [number, number];
      const isBlocked = totalHits > limit;
      const timeToExpire = Math.max(1, Math.ceil(remaining / 1000));
      return { totalHits, timeToExpire, isBlocked, timeToBlockExpire: isBlocked ? timeToExpire : 0 };
    } catch {
      // No unbounded local fallback: each extra API process must not grant a fresh guessing budget.
      throw new ServiceUnavailableException('Please try again later');
    } finally { if (deadline) clearTimeout(deadline); }
  }

  onApplicationShutdown(): void { this.local.onApplicationShutdown(); }
}
