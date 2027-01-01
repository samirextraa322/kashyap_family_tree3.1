import { randomUUID } from 'crypto';
import { RedisService } from '../src/redis/redis.service';
import { GuessThrottlerStorage } from '../src/redis/guess-throttler.storage';

/** Manager runner: executes the actual Lua, without touching existing keys or flushing Redis. */
describe('SAFE-61 real Redis guessing counters', () => {
 const redis = new RedisService();
 const keys: string[] = [];
 const one = new GuessThrottlerStorage(redis), two = new GuessThrottlerStorage(redis);
 beforeAll(async () => { await redis.onModuleInit(); expect(redis.isReady()).toBe(true); });
 afterAll(async () => {
  try { if (keys.length) await redis.del(...keys); }
  finally { one.onApplicationShutdown(); two.onApplicationShutdown(); await redis.onModuleDestroy(); }
 });
 it('atomically shares a budget across two server instances under concurrent requests', async () => {
  const key = `guess:safe61-test:${randomUUID()}`; keys.push(key);
  const results = await Promise.all(Array.from({length:12},(_,i) => (i % 2 ? one : two).increment(key,60000,5,60000,'default')));
  expect(results.map(result=>result.totalHits).sort((a,b)=>a-b)).toEqual(Array.from({length:12},(_,i)=>i+1));
  expect(results.filter(result=>result.isBlocked)).toHaveLength(7);
  const remaining = await redis.getClient()!.pttl(key);
  expect(remaining).toBeGreaterThan(0); expect(remaining).toBeLessThanOrEqual(60000);
 });
 it('repairs an existing counter missing its expiry atomically', async () => {
  const key = `guess:safe61-test:${randomUUID()}`; keys.push(key);
  await redis.set(key,'1');
  expect((await one.increment(key,60000,5,60000,'default')).totalHits).toBe(2);
  expect(await redis.getClient()!.pttl(key)).toBeGreaterThan(0);
 });
});
