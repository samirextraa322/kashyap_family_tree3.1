import { ForbiddenException, HttpException, Logger } from '@nestjs/common';
import { readFileSync } from 'fs';
import { join } from 'path';
import { AccountRateLimiterService } from '../src/redis/account-rate-limiter.service';
import { DEFAULT_ACCOUNT_RATE_LIMITS } from '../src/platform/config/app-config';
import { PersonInvitationsController } from '../src/modules/claims/person-invitations.controller';
import { FamilyPictureController } from '../src/modules/families/family-picture.controller';
import { ChatController } from '../src/modules/chat/chat.controller';
import { GuessThrottlerStorage } from '../src/redis/guess-throttler.storage';
import { ChatService } from '../src/modules/chat/chat.service';

function setup(ready = true) {
  const counters = new Map<string, { count: number; expiry: number }>();
  const state = { ready, failRefund: false, stallRefund: false };
  const evalFn = jest.fn(async (script: string, _keys: number, key: string, arg: number) => {
    const now = Date.now();
    let entry = counters.get(key);
    if (entry && entry.expiry <= now) { counters.delete(key); entry = undefined; }
    if (script.includes("redis.call('DECR'")) {
      if (state.failRefund) throw new Error('offline');
      if (state.stallRefund) return new Promise<never>(() => undefined);
      expect(script).not.toMatch(/redis.call\('(SET|INCR|PEXPIRE|EXPIRE)'/);
      if (entry && entry.expiry === arg) entry.count = Math.max(0, entry.count - 1);
      return entry?.count ?? 0;
    }
    if (!entry) { entry = { count: 0, expiry: now + arg }; counters.set(key, entry); }
    entry.count++;
    const result = [entry.count, entry.expiry - now];
    return script.includes("redis.call('TIME')") ? [...result, entry.expiry] : result;
  });
  const config = { redisKeyPrefix: 'fictional-test', rateLimits: {
    ...DEFAULT_ACCOUNT_RATE_LIMITS,
    invitesAndJoins: { limit: 1, windowSeconds: 1 }, uploads: { limit: 1, windowSeconds: 1 },
    chatGroups: { limit: 1, windowSeconds: 1 }, chatSignals: { limit: 1, windowSeconds: 1 },
  } };
  const redis = { isReady: () => state.ready, eval: evalFn };
  const make = () => new AccountRateLimiterService(redis as never, config);
  return { limiter: make(), make, state, counters, evalFn, redis };
}
const account = 'fictional-account';
const user = { id: account, roles: ['VERIFIED_MEMBER'], roleAssignments: [], branchIds: [], personId: null } as never;
const id = '11111111-1111-4111-8111-111111111111';

describe('SAFE-62 refused quota refunds', () => {
  beforeEach(() => { jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined); });
  afterEach(() => { jest.restoreAllMocks(); jest.useRealTimers(); });

  it.each([400, 401, 403, 404, 409, 429, 499])('returns a %i refusal and refunds across two servers', async status => {
    const { limiter, make, counters } = setup();
    const error = new HttpException('Refused', status);
    await expect(limiter.run('uploads', account, async () => { throw error; })).rejects.toBe(error);
    expect([...counters.values()][0].count).toBe(0);
    await expect(make().run('uploads', account, async () => 'ok')).resolves.toBe('ok');
    await expect(limiter.consume('uploads', account)).rejects.toMatchObject({ status: 429 });
  });

  it.each([500, 503, 'timeout'])('keeps %s errors counted', async status => {
    const { limiter } = setup();
    const error = typeof status === 'number' ? new HttpException('Failed', status) : new Error('timeout');
    await expect(limiter.run('uploads', account, async () => { throw error; })).rejects.toBe(error);
    await expect(limiter.consume('uploads', account)).rejects.toMatchObject({ status: 429 });
  });

  it('keeps success counted without attempting or waiting for a refund', async () => {
    const { limiter, evalFn, state } = setup(); state.stallRefund = true;
    await expect(limiter.run('uploads', account, async () => 'ok')).resolves.toBe('ok');
    expect(evalFn).toHaveBeenCalledTimes(1);
    await expect(limiter.consume('uploads', account)).rejects.toMatchObject({ status: 429 });
  });

  it.each([true, false])('never refunds a replacement window (Redis ready: %s)', async ready => {
    jest.useFakeTimers();
    const { limiter, make } = setup(ready);
    const error = new ForbiddenException();
    let refuse: () => void = () => undefined;
    const waiting = new Promise<never>((_resolve, reject) => { refuse = () => reject(error); });
    const request = limiter.run('uploads', account, () => waiting);
    const assertion = expect(request).rejects.toBe(error);
    await jest.advanceTimersByTimeAsync(1100);
    const other = ready ? make() : limiter;
    await other.consume('uploads', account);
    refuse(); await assertion;
    await expect(other.consume('uploads', account)).rejects.toMatchObject({ status: 429 });
  });

  it('refunds the memory counter even if Redis recovers during work', async () => {
    const { limiter, state } = setup(false);
    const error = new ForbiddenException();
    await expect(limiter.run('uploads', account, async () => { state.ready = true; throw error; })).rejects.toBe(error);
    state.ready = false;
    await expect(limiter.consume('uploads', account)).resolves.toBeUndefined();
  });

  it.each([false, true])('preserves the original refusal when refund fails or stalls (%s)', async stall => {
    jest.useFakeTimers();
    const { limiter, state } = setup();
    state.failRefund = !stall; state.stallRefund = stall;
    const error = new ForbiddenException();
    const assertion = expect(limiter.run('uploads', account, async () => { throw error; })).rejects.toBe(error);
    await jest.advanceTimersByTimeAsync(150);
    await assertion;
    expect(jest.getTimerCount()).toBe(0);
  });

  it('preserves expiry and does not recreate a missing counter on refund', async () => {
    const { limiter, counters } = setup();
    const error = new ForbiddenException();
    let expiry = 0;
    await expect(limiter.run('uploads', account, async () => {
      expiry = [...counters.values()][0].expiry;
      throw error;
    })).rejects.toBe(error);
    expect([...counters.values()][0]).toEqual({ count: 0, expiry });
    await expect(limiter.run('uploads', account, async () => {
      counters.clear();
      throw error;
    })).rejects.toBe(error);
    expect(counters.size).toBe(0);
  });

  it.each(['family-code-preview', 'QR-open', 'sign-in'])('keeps refused %s guesses counted while refunding calm quota', async route => {
    const { limiter, redis } = setup();
    const guessing = new GuessThrottlerStorage(redis as never, 'fictional-test');
    try {
      const key = `guess:${route}`;
      expect((await guessing.increment(key, 60000, 1, 60000, 'default')).isBlocked).toBe(false);
      await expect(limiter.run('uploads', account, async () => { throw new ForbiddenException(); })).rejects.toMatchObject({ status: 403 });
      expect((await guessing.increment(key, 60000, 1, 60000, 'default')).isBlocked).toBe(true);
      await expect(limiter.consume('uploads', account)).resolves.toBeUndefined();
    } finally { guessing.onApplicationShutdown(); }
  });

  it('invitation controller refunds a refused service call', async () => {
    const { limiter } = setup(false);
    const issue = jest.fn().mockRejectedValueOnce(new ForbiddenException()).mockResolvedValueOnce('ok');
    const controller = new PersonInvitationsController({ issue } as never, limiter);
    await expect(controller.issue(user, {} as never)).rejects.toMatchObject({ status: 403 });
    await expect(controller.issue(user, {} as never)).resolves.toBe('ok');
    expect(issue).toHaveBeenCalledTimes(2);
  });

  it('upload controller refunds a refused service call', async () => {
    const { limiter } = setup(false);
    const uploadFamilyPicture = jest.fn().mockRejectedValueOnce(new ForbiddenException()).mockResolvedValueOnce('ok');
    const controller = new FamilyPictureController({ uploadFamilyPicture } as never, limiter);
    await expect(controller.upload(user, id, {})).rejects.toMatchObject({ status: 403 });
    await expect(controller.upload(user, id, {})).resolves.toBe('ok');
  });

  function chat(limiter: AccountRateLimiterService) {
    const query = jest.fn().mockResolvedValue({ rows: [] });
    const db = { query, transaction: async (work: (client: unknown) => Promise<unknown>) => work({ query }) };
    return new ChatService(db as never, {} as never, {} as never, {} as never, undefined, undefined, undefined, undefined, limiter);
  }

  it('group controller/service refunds an unavailable event inside the transaction', async () => {
    const { limiter } = setup(false);
    const service = chat(limiter);
    const controller = new ChatController(service, {} as never, {} as never, {} as never);
    await expect(controller.eventGroup(id, user, {})).rejects.toMatchObject({ status: 404 });
    await expect(controller.eventGroup(id, user, {})).rejects.toMatchObject({ status: 404 });
  });

  it.each(['read', 'delivered'] as const)('receipt controller/service refunds refused %s', async kind => {
    const { limiter } = setup(false);
    const service = chat(limiter);
    jest.spyOn(service, 'access').mockRejectedValue(new ForbiddenException());
    const controller = new ChatController(service, {} as never, {} as never, {} as never);
    const call = () => kind === 'read' ? controller.read(id, user, { sequence: 0 }) : controller.delivered(id, user, { messageIds: [id] });
    await expect(call()).rejects.toMatchObject({ status: 403 });
    await expect(call()).rejects.toMatchObject({ status: 403 });
  });

  it('leaves family-code preview, QR and sign-in guessing protections outside refund handling', () => {
    for (const file of ['modules/family-code-join/family-code-join.service.ts', 'modules/genealogy/family-codes.service.ts', 'modules/claims/qr-join.service.ts', 'modules/auth/email/password-auth.service.ts', 'modules/auth/email/email-auth.service.ts']) {
      const source = readFileSync(join(__dirname, '../src', file), 'utf8');
      expect(source).not.toMatch(/rateLimiter\??\.run\(/);
    }
  });
});
