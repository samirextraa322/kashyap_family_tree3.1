import { Role } from '@kashyap/contracts';
import { twoFamilies, type TwoFamilies } from './helpers/two-families';
import { readSurface } from './helpers/read-surface';
import { RedisService } from '../src/redis/redis.service';

const DB_NAME = process.env.TEST_DB_NAME || 'kashyap_test';
const UNKNOWN = '00000000-0000-4000-8000-000000000999';

function makeInMemoryRedis() {
  const counts = new Map<string, number>();
  return {
    isReady: () => true,
    eval: jest.fn(async (_script: string, numKeys: number, ...args: (string | number)[]) => {
      const keys = args.slice(0, numKeys).map(String);
      if (args.length === numKeys) {
        for (const k of keys) {
          const cur = counts.get(k) ?? 0;
          if (cur > 0) counts.set(k, cur - 1);
        }
        return 1;
      }
      const maxTries = Number(args[numKeys + 1]);
      let worst = 0;
      let wait = 0;
      for (const k of keys) {
        const next = (counts.get(k) ?? 0) + 1;
        counts.set(k, next);
        if (next > worst) worst = next;
        if (next > maxTries) wait = 60;
      }
      return [worst, wait];
    }),
  };
}

describe('CODE-50 read-surface sweep: Stage 0, Stage 1, after NO, after YES, and connected family', () => {
  let tf: TwoFamilies;
  let prevJoinFlag: string | undefined;

  beforeAll(async () => {
    prevJoinFlag = process.env.FAMILY_CODE_JOIN_ENABLED;
    process.env.FAMILY_CODE_JOIN_ENABLED = 'true';
    tf = await twoFamilies(DB_NAME);
    const redis = tf.f.moduleRef.get(RedisService, { strict: false });
    const fake = makeInMemoryRedis();
    jest.spyOn(redis, 'isReady').mockImplementation(fake.isReady);
    jest.spyOn(redis, 'eval').mockImplementation(fake.eval as unknown as typeof redis.eval);
  });

  afterAll(async () => {
    await tf?.close();
    if (prevJoinFlag === undefined) delete process.env.FAMILY_CODE_JOIN_ENABLED;
    else process.env.FAMILY_CODE_JOIN_ENABLED = prevJoinFlag;
  });

  it('sweeps every GET route at Stage 0, Stage 1, after NO, and after YES with zero Family A leaks', async () => {
    const surface = readSurface(() => tf, UNKNOWN);
    const routes = surface.readRoutes();

    const makeCode = async () => {
      const res = await tf.call(tf.B.owner, 'post', '/genealogy/family-codes');
      expect(res.status).toBe(201);
      return res.body.code as string;
    };

    const newAccount = async (label: string) => {
      const userId = await tf.f.account(
        { personalProfile: { fullName: `${label} Madeup`, nameLanguage: 'en', birthDate: { calendar: 'AD', value: '1990-01-01' } } },
        Role.REGISTERED_USER,
      );
      return { userId, token: await tf.f.token(userId) };
    };

    const sweepNoFamilyALeak = async (who: { token: string }, label: string) => {
      const leaks: string[] = [];
      for (const route of routes) {
        if (route.startsWith('/auth/test-')) continue;
        for (const params of surface.targets(route)) {
          let i = 0;
          const concrete = route.replace(/:\w+/g, () => params[i++] ?? UNKNOWN);
          const q = surface.queries(route);
          const url = q ? `${concrete}?${q}` : concrete;
          const res = await tf.call(who, 'get', url);
          const text = JSON.stringify(res.body ?? '');
          if (text.includes('Zal') || text.includes(tf.A.father) || text.includes(tf.A.asha.personId)) {
            leaks.push(`${label} ${url} (${res.status})`);
          }
        }
      }
      expect(leaks).toEqual([]);
    };

    // --- Stage 0: code entered for Family B, nothing chosen ---
    const code = await makeCode();
    const user1 = await newAccount('SweepUserOne');
    const prev1 = await tf.call(user1, 'post', '/family-code-join/preview', { code });
    expect(prev1.status).toBe(200);
    await sweepNoFamilyALeak(user1, 'STAGE_0');

    // Before a request exists, retain legacy route responses and family filtering.
    const s0Posts = await tf.call(user1, 'get', '/community/posts');
    expect(s0Posts.status).toBeGreaterThanOrEqual(400);
    const s0Cal = await tf.call(user1, 'get', '/calendar/events');
    expect(s0Cal.status).toBe(200);
    expect(s0Cal.body).toEqual([]);

    // --- Stage 1: half-approved in Family B ---
    const req1 = await tf.call(user1, 'post', '/family-code-join/requests', {
      kind: 'ADD_SELF',
      relativePersonId: tf.B.owner.personId,
      relationToRelative: 'CHILD',
      proposedName: 'Sweep Child',
    });
    expect(req1.status).toBe(201);
    await sweepNoFamilyALeak(user1, 'STAGE_1');

    // Stage 1 is fail-closed on normal member routes
    expect((await tf.call(user1, 'get', '/community/posts')).status).toBe(403);
    expect((await tf.call(user1, 'get', '/calendar/events')).status).toBe(403);
    expect((await tf.call(user1, 'get', '/chat/conversations')).status).toBe(403);

    // --- After NO (declined): open session revoked immediately ---
    const decNo = await tf.call(tf.B.owner, 'post', `/family-code-join/admin/requests/${req1.body.id}/decide`, {
      decision: 'DECLINE',
      reason: 'Not right',
    });
    expect(decNo.status).toBe(200);
    expect((await tf.call(user1, 'get', '/family-code-join/me')).status).toBe(401);
    expect((await tf.call(user1, 'get', `/family-code-join/requests/${req1.body.id}/feed`)).status).toBe(401);

    const freshEnded = { token: await tf.f.token(user1.userId) };
    await sweepNoFamilyALeak(freshEnded, 'ENDED_FRESH_LOGIN');
    const endedSearch = await tf.call(freshEnded, 'get', '/genealogy/search?query=Madeup');
    expect(endedSearch.status).toBe(200);
    expect(endedSearch.body.items).toEqual([]);

    // --- After YES (approved): full member of Family B, still zero Family A leaks ---
    const user2 = await newAccount('SweepUserTwo');
    await tf.call(user2, 'post', '/family-code-join/preview', { code });
    const req2 = await tf.call(user2, 'post', '/family-code-join/requests', {
      kind: 'ADD_SELF',
      relativePersonId: tf.B.owner.personId,
      relationToRelative: 'CHILD',
      proposedName: 'Sweep Approved',
    });
    expect(req2.status).toBe(201);
    const decYes = await tf.call(tf.B.owner, 'post', `/family-code-join/admin/requests/${req2.body.id}/decide`, {
      decision: 'APPROVE',
    });
    expect(decYes.status).toBe(200);
    expect((await tf.call(user2, 'get', '/community/posts')).status).toBe(200);
    await sweepNoFamilyALeak(user2, 'AFTER_YES');
  });
});
