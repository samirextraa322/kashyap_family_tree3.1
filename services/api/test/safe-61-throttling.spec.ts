import { AppModule } from '../src/app.module';
import { Test } from '@nestjs/testing';
import { ExecutionContext } from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import { ThrottlerStorage, ThrottlerStorageService } from '@nestjs/throttler';
import { GuessThrottlerStorage } from '../src/redis/guess-throttler.storage';
import { RedisService } from '../src/redis/redis.service';
import { AppThrottlerGuard } from '../src/platform/security/app-throttler.guard';
class Probe extends AppThrottlerGuard {
 key(controller: string, method: string) {
  return this.generateKey({ getClass: () => ({ name: controller }), getHandler: () => ({ name: method }) } as unknown as ExecutionContext, 'fictional-ip', 'default');
 }
}
describe('SAFE-61 distributed guessing limits', () => {
 const redis = { isReady: jest.fn(), eval: jest.fn() };
 const storage = () => new GuessThrottlerStorage(redis as unknown as RedisService);
 beforeEach(() => { jest.resetAllMocks(); redis.isReady.mockReturnValue(true); });
 it('wires the Redis-backed storage into the real application module', async () => {
  const moduleRef = await Test.createTestingModule({imports:[AppModule]}).compile();
  try { expect(moduleRef.get(ThrottlerStorage)).toBeInstanceOf(GuessThrottlerStorage); }
  finally { await moduleRef.close(); }
 });
 it('selects family-code preview and every signed-out QR endpoint, preserving other keys', () => {
  const local = new ThrottlerStorageService();
  const guard = new Probe([], local, new Reflector());
  expect(guard.key('FamilyCodeJoinController', 'preview')).toMatch(/^guess:[a-f0-9]+$/);
  for (const method of ['on','open','ask','finish','stop']) expect(guard.key('QrJoinController', method)).toMatch(/^guess:/);
  expect(guard.key('FamilyCodeJoinController', 'tree')).not.toMatch(/^guess:/);
  expect(guard.key('HealthController', 'ready')).not.toMatch(/^guess:/);
 });
 it('shares the counter between two API processes and uses atomic expiry without raw IPs or codes', async () => {
  let count = 0; redis.eval.mockImplementation(async () => [++count, 59000]);
  const one = storage(), two = storage();
  expect((await one.increment('guess:fictional-digest',60000,1,60000,'default')).isBlocked).toBe(false);
  expect(await two.increment('guess:fictional-digest',60000,1,60000,'default')).toEqual({totalHits:2,timeToExpire:59,isBlocked:true,timeToBlockExpire:59});
  expect(redis.eval).toHaveBeenCalledWith(expect.stringContaining('PEXPIRE'),1,'guess:fictional-digest',60000);
 });
 it.each(['disconnected','rejected','malformed'])('fails safely with a generic 503 when Redis is %s', async mode => {
  redis.isReady.mockReturnValue(mode !== 'disconnected');
  if (mode === 'rejected') redis.eval.mockRejectedValue(new Error('fictional-secret'));
  else redis.eval.mockResolvedValue(null);
  await expect(storage().increment('guess:fictional',60000,1,60000,'default')).rejects.toMatchObject({status:503,message:'Please try again later'});
 });
 it('bounds a stalled Redis call instead of queuing guesses indefinitely', async () => {
  jest.useFakeTimers(); redis.eval.mockReturnValue(new Promise(() => undefined));
  try {
   const checked = expect(storage().increment('guess:fictional',60000,1,60000,'default')).rejects.toMatchObject({status:503});
   await jest.advanceTimersByTimeAsync(1000); await checked;
  } finally { jest.useRealTimers(); }
 });
 it('reports at least a 1 second Retry-After when blocked right on the window boundary', async () => {
  redis.eval.mockResolvedValue([2, 0]);
  expect(await storage().increment('guess:fictional',60000,1,60000,'default')).toEqual({
   totalHits:2,timeToExpire:1,isBlocked:true,timeToBlockExpire:1,
  });
 });
 it('keeps unrelated routes working while Redis is away', async () => {
  redis.isReady.mockReturnValue(false); const s = storage();
  try {
   expect((await s.increment('ordinary',60000,1,60000,'default')).isBlocked).toBe(false);
   expect((await s.increment('ordinary',60000,1,60000,'default')).isBlocked).toBe(true);
   expect(redis.eval).not.toHaveBeenCalled();
  } finally { s.onApplicationShutdown(); }
 });
});
