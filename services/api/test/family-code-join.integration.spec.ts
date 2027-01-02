import { NotificationDispatcherService } from '../src/modules/notifications/notification-dispatcher.service';
import { readFileSync } from 'fs';
import { join } from 'path';
import { randomUUID } from 'crypto';
import * as request from 'supertest';
import { Role } from '@kashyap/contracts';
import { branchFamily, type BranchFamily, type Who } from './helpers/branch-family';
import { HALF_APPROVED_ALLOWLIST, isHalfApprovedRouteAllowed } from '../src/modules/auth';
import { joinAccountToPerson, lockAccountAndPerson } from '../src/modules/claims';
import { UserRepository } from '../src/database/repositories/user.repository';
import { FamilyCodeJoinService } from '../src/modules/family-code-join';
import { RETENTION_CATEGORIES } from '../src/modules/retention/retention.categories';
import { accountFamiliesSql } from '../src/database/repositories/families';
import { moveRecordsForMerge } from '../src/database/repositories/person-merge';
import { RedisService } from '../src/redis/redis.service';
import { duringTreeChange } from './helpers/tree-change';

const DB_NAME = process.env.TEST_DB_NAME || 'kashyap_test';

function makeInMemoryRedis() {
  const counts = new Map<string, number>();
  return {
    isReady: () => true,
    eval: jest.fn(async (_script: string, numKeys: number, ...args: (string | number)[]) => {
      const keys = args.slice(0, numKeys).map(String);
      if (args.length === numKeys) {
        // releaseTry
        for (const k of keys) {
          const cur = counts.get(k) ?? 0;
          if (cur > 0) counts.set(k, cur - 1);
        }
        return 1;
      }
      // reserveTry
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

describe('CODE-50 family code join + half-approved stage (integration)', () => {
  let bf: BranchFamily;
  let svc: FamilyCodeJoinService;
  let users: UserRepository;
  let prevJoinFlag: string | undefined;
  let prevHideMinors: string | undefined;
  let prevHashKey: string | undefined;

  const newUnlinkedAccount = async (label: string): Promise<{ userId: string; token: string }> => {
    const userId = await bf.f.account(
      { personalProfile: { fullName: `${label} Madeup`, nameLanguage: 'en', birthDate: { calendar: 'AD', value: '1990-01-01' } } },
      Role.REGISTERED_USER,
    );
    return { userId, token: await bf.f.token(userId) };
  };

  const makeCode = async (issuer: Who): Promise<{ id: string; code: string }> => {
    const res = await bf.call(issuer, 'post', '/genealogy/family-codes');
    expect(res.status).toBe(201);
    return { id: res.body.id as string, code: res.body.code as string };
  };

  const createFamilyPost = async (
    author: Who,
    opts: { title: string; content: string; audience?: 'EVERYONE' | 'RELATIVES'; fullMembersOnly?: boolean; branchId?: string },
  ) => {
    const res = await bf.call(author, 'post', '/community/posts', {
      title: opts.title,
      content: opts.content,
      category: 'DISCUSSION',
      familyId: bf.family,
      ...(opts.branchId ? { branchId: opts.branchId } : {}),
      ...(opts.audience ? { audience: opts.audience } : {}),
      ...(opts.fullMembersOnly !== undefined ? { fullMembersOnly: opts.fullMembersOnly } : {}),
    });
    expect(res.status).toBeLessThan(300);
    await bf.db.query("UPDATE community_posts SET status = 'PUBLISHED' WHERE id = $1", [res.body.id]);
    return res.body;
  };

  const createFamilyEvent = async (
    host: Who,
    opts: { title: string; location: string; audienceScope: 'PUBLIC' | 'COMMUNITY' | 'INVITED_ONLY' },
  ) => {
    const startsAt = new Date(Date.now() + 7 * 86_400_000).toISOString();
    const res = await bf.db.query<{ id: string }>(
      `INSERT INTO calendar_events (host_user_id, family_id, branch_id, event_type, title, description, starts_at, location, audience_scope, lifecycle_state)
       VALUES ($1, $2, $3, 'GENERAL_EVENT', $4, 'Fictional event desc', $5, $6, $7, 'ACTIVE')
       RETURNING id`,
      [host.userId, bf.family, bf.branch, opts.title, startsAt, opts.location, opts.audienceScope],
    );
    return res.rows[0].id;
  };

  beforeAll(async () => {
    prevJoinFlag = process.env.FAMILY_CODE_JOIN_ENABLED;
    prevHideMinors = process.env.FAMILY_CODE_TREE_HIDE_MINORS;
    prevHashKey = process.env.ACCESS_INVITE_HASH_KEY;
    process.env.ACCESS_INVITE_HASH_KEY = 'x'.repeat(40);
    process.env.FAMILY_CODE_JOIN_ENABLED = 'true';
    delete process.env.FAMILY_CODE_TREE_HIDE_MINORS;

    bf = await branchFamily(DB_NAME);
    svc = bf.f.moduleRef.get(FamilyCodeJoinService, { strict: false });
    users = bf.f.moduleRef.get(UserRepository, { strict: false });

    const redis = bf.f.moduleRef.get(RedisService, { strict: false });
    const fakeRedis = makeInMemoryRedis();
    jest.spyOn(redis, 'isReady').mockImplementation(fakeRedis.isReady);
    jest.spyOn(redis, 'eval').mockImplementation(fakeRedis.eval as unknown as typeof redis.eval);
  });

  afterAll(async () => {
    await bf?.close();
    if (prevJoinFlag === undefined) delete process.env.FAMILY_CODE_JOIN_ENABLED;
    else process.env.FAMILY_CODE_JOIN_ENABLED = prevJoinFlag;
    if (prevHideMinors === undefined) delete process.env.FAMILY_CODE_TREE_HIDE_MINORS;
    else process.env.FAMILY_CODE_TREE_HIDE_MINORS = prevHideMinors;
    if (prevHashKey === undefined) delete process.env.ACCESS_INVITE_HASH_KEY;
    else process.env.ACCESS_INVITE_HASH_KEY = prevHashKey;
  });

  it('switch off: every new route returns 404 and capability familyCodeJoin is false', async () => {
    process.env.FAMILY_CODE_JOIN_ENABLED = 'false';
    try {
      const cap = await bf.call(bf.who.Pokowner, 'get', '/capabilities');
      expect(cap.status).toBe(200);
      expect(cap.body.familyCodeJoin).toBe(false);

      const routes: Array<['get' | 'post', string]> = [
        ['post', '/family-code-join/preview'],
        ['get', '/family-code-join/tree'],
        ['post', '/family-code-join/requests'],
        ['get', '/family-code-join/me'],
        ['get', `/family-code-join/admin/families/${bf.family}/requests`],
      ];
      for (const [m, url] of routes) {
        const res = await bf.call(bf.who.Pokowner, m, url, m === 'post' ? {} : undefined);
        expect(res.status).toBe(404);
      }
    } finally {
      process.env.FAMILY_CODE_JOIN_ENABLED = 'true';
    }
    const capOn = await bf.call(bf.who.Pokowner, 'get', '/capabilities');
    expect(capOn.status).toBe(200);
    expect(capOn.body.familyCodeJoin).toBe(true);
  });

  it('migration 162 down and up runs cleanly without errors', async () => {
    const downSql = readFileSync(join(__dirname, '../../../database/migrations/162_family_code_join.down.sql'), 'utf8');
    const upSql = readFileSync(join(__dirname, '../../../database/migrations/162_family_code_join.sql'), 'utf8');
    await bf.db.transaction(async (tx) => {
      await tx.query(readFileSync(join(__dirname, '../../../database/migrations/163_family_code_child_review.down.sql'), 'utf8'));
      await tx.query(downSql);
      await tx.query(upSql);
      await tx.query(readFileSync(join(__dirname, '../../../database/migrations/163_family_code_child_review.sql'), 'utf8'));
      // Verify table and columns exist after re-applying.
      const col = await tx.query(
        `SELECT column_name FROM information_schema.columns
          WHERE table_name = 'community_posts' AND column_name = 'full_members_only'`,
      );
      expect(col.rows).toHaveLength(1);
    });
  });

  it('Stage 0 preview + names-only tree: minimal fields, same error on invalid/revoked/own code, minors toggle', async () => {
    const { code, id: codeId } = await makeCode(bf.who.Poksis);
    const newcomer = await newUnlinkedAccount('StageZero');

    // Invalid code errors are identical
    const bad = await bf.call(newcomer, 'post', '/family-code-join/preview', { code: '2222-2222' });
    expect(bad.status).toBe(404);
    expect(bad.body.errorCode).toBe('FAMILY_CODE_INVALID');

    const own = await bf.call(bf.who.Poksis, 'post', '/family-code-join/preview', { code });
    expect(own.status).toBe(404);
    expect(own.body.errorCode).toBe('FAMILY_CODE_INVALID');

    // Valid code -> Stage 0 preview
    const preview = await bf.call(newcomer, 'post', '/family-code-join/preview', { code });
    expect(preview.status).toBe(200);
    expect(Object.keys(preview.body).sort()).toEqual([
      'familyId',
      'familyNameEnglish',
      'familyNameNepali',
      'inviterFirstName',
      'peopleCount',
      'stage',
    ]);
    expect(preview.body.familyId).toBe(bf.family);
    expect(preview.body.inviterFirstName).toBe('Poksis');
    expect(preview.body.stage).toBe('STAGE_0');

    // Names-only tree contains NO photos, dates, gender, places, contacts, notes, posts
    const treeRes = await bf.call(newcomer, 'get', '/family-code-join/tree');
    expect(treeRes.status).toBe(200);
    const nodes = treeRes.body.nodes as Array<Record<string, unknown>>;
    expect(nodes.length).toBeGreaterThan(0);
    const allowedKeys = new Set(['id', 'name', 'state', 'generation', 'parentIds', 'spouseIds']);
    for (const node of nodes) {
      for (const k of Object.keys(node)) {
        expect(allowedKeys.has(k)).toBe(true);
      }
      expect(node).not.toHaveProperty('gender');
      expect(node).not.toHaveProperty('birthDateAd');
      expect(node).not.toHaveProperty('birthDateBs');
      expect(node).not.toHaveProperty('avatarAssetId');
      expect(node).not.toHaveProperty('phone');
    }

    // Add a living minor and verify BOTH values of FAMILY_CODE_TREE_HIDE_MINORS
    const minorId = await bf.person('TinyKid', 'FEMALE', 'LIVING', '2020-05-05');
    await bf.db.query('UPDATE persons SET is_minor_protected = TRUE WHERE id = $1', [minorId]);

    const treeWithMinors = await bf.call(newcomer, 'get', '/family-code-join/tree');
    expect(treeWithMinors.status).toBe(200);
    expect((treeWithMinors.body.nodes as Array<{ id: string }>).some((n) => n.id === minorId)).toBe(true);

    process.env.FAMILY_CODE_TREE_HIDE_MINORS = 'true';
    try {
      const treeNoMinors = await bf.call(newcomer, 'get', '/family-code-join/tree');
      expect(treeNoMinors.status).toBe(200);
      expect((treeNoMinors.body.nodes as Array<{ id: string }>).some((n) => n.id === minorId)).toBe(false);
    } finally {
      delete process.env.FAMILY_CODE_TREE_HIDE_MINORS;
    }

    // Revoking code immediately kills Stage 0 lookup
    const rev = await bf.call(bf.who.Poksis, 'post', `/genealogy/family-codes/${codeId}/revoke`, {});
    expect(rev.status).toBe(200);
    const afterRev = await bf.call(newcomer, 'get', '/family-code-join/tree');
    expect(afterRev.status).toBe(404);
    expect(afterRev.body.errorCode).toBe('FAMILY_CODE_INVALID');
    const badRetry = await bf.call(newcomer, 'post', '/family-code-join/preview', { code });
    expect(badRetry.status).toBe(404);
    expect(badRetry.body.errorCode).toBe('FAMILY_CODE_INVALID');

    // Audit entries never contain raw code text
    const rawCodePlain = code.replace(/-/g, '');
    const auditCheck = await bf.db.query(
      `SELECT 1 FROM audit_outbox WHERE new_value::text LIKE $1 OR new_value::text LIKE $2 LIMIT 1`,
      [`%${code}%`, `%${rawCodePlain}%`],
    );
    expect(auditCheck.rows).toHaveLength(0);
  });

  it('private branch stays closed box (no member names, no count, same 404 error)', async () => {
    const dharan = await bf.make('Dharan branch', 'Dambar', ['Prvadmin', 'Prvtwo']);
    const prv = await bf.call(bf.who.Prvadmin, 'post', `/family-branches/${dharan.branchId}/privacy`, { private: true });
    expect(prv.status).toBe(200);
    const made = { dharan: dharan.branchId as string };

    const { code } = await makeCode(bf.who.Pokowner);
    const newcomer = await newUnlinkedAccount('BranchProbe');
    const prev = await bf.call(newcomer, 'post', '/family-code-join/preview', { code });
    expect(prev.status).toBe(200);

    const tree = await bf.call(newcomer, 'get', '/family-code-join/tree');
    expect(tree.status).toBe(200);
    const serialized = JSON.stringify(tree.body);
    // Private branch members must NEVER appear by name
    expect(serialized).not.toContain('Prvadmin');
    expect(serialized).not.toContain('Prvtwo');
    expect(serialized).not.toContain('Prvasha');
    expect(serialized).not.toContain('Prvcousin');
    // Closed branch box IS shown without any member count
    const box = (tree.body.nodes as Array<{ state: string; branchId?: string; count?: unknown }>).find(
      (n) => n.state === 'CLOSED_BRANCH' && n.branchId === made.dharan,
    );
    expect(box).toBeDefined();
    expect(box?.count).toBeUndefined();

    // Probing a hidden private branch person gives exact same 404 as random UUID
    const probeHidden = await bf.call(newcomer, 'post', '/family-code-join/requests', {
      kind: 'CLAIM_EXISTING',
      targetPersonId: bf.p.Prvtwo,
    });
    const probeMissing = await bf.call(newcomer, 'post', '/family-code-join/requests', {
      kind: 'CLAIM_EXISTING',
      targetPersonId: randomUUID(),
    });
    expect(probeHidden.status).toBe(404);
    expect(probeMissing.status).toBe(404);
    expect(probeHidden.body.errorCode).toBe(probeMissing.body.errorCode);
  });

  it('full path Way 1 (CLAIM_EXISTING) + Stage 1 access limits + all-routes fail-closed test + admin chat + approve', async () => {
    const { code } = await makeCode(bf.who.Pokowner);
    const freePersonId = await bf.person('FreeClaimTarget', 'MALE', 'LIVING', '1992-03-04');
    const normalPost = await createFamilyPost(bf.who.Pokowner, {
      title: 'Ordinary Family News',
      content: 'Visible to Stage 1',
      audience: 'EVERYONE',
      fullMembersOnly: false,
    });
    const fullOnlyPost = await createFamilyPost(bf.who.Pokowner, {
      title: 'Full Members Secret Post',
      content: 'NEVER visible to Stage 1',
      audience: 'EVERYONE',
      fullMembersOnly: true,
    });
    const pubEventId = await createFamilyEvent(bf.who.Pokowner, {
      title: 'Open Family Gathering',
      location: 'Kathmandu Hall',
      audienceScope: 'COMMUNITY',
    });
    const privEventId = await createFamilyEvent(bf.who.Pokowner, {
      title: 'Invited Only Event',
      location: 'Secret Place',
      audienceScope: 'INVITED_ONLY',
    });

    const newcomer = await newUnlinkedAccount('ClaimantOne');
    await bf.call(newcomer, 'post', '/family-code-join/preview', { code });

    // Submit CLAIM_EXISTING -> Stage 1 (half-approved)
    const reqRes = await bf.call(newcomer, 'post', '/family-code-join/requests', {
      kind: 'CLAIM_EXISTING',
      targetPersonId: freePersonId,
      note: 'This is me!',
    });
    expect(reqRes.status).toBe(201);
    const reqId = reqRes.body.id as string;

    // Account MUST NOT have a person_id, membership, or elevated role yet!
    const accRow = (await bf.db.query<{ person_id: string | null }>('SELECT person_id FROM user_accounts WHERE id = $1', [newcomer.userId])).rows[0];
    expect(accRow.person_id).toBeNull();
    const memRow = await bf.db.query('SELECT 1 FROM family_memberships WHERE account_id = $1 AND status = $2', [newcomer.userId, 'ACTIVE']);
    expect(memRow.rows).toHaveLength(0);

    // Stage 1 feed: ordinary post visible, fullMembersOnly post invisible (including count!)
    const feed = await bf.call(newcomer, 'get', `/family-code-join/requests/${reqId}/feed`);
    expect(feed.status).toBe(200);
    const titles = (feed.body.items as Array<{ title: string }>).map((p) => p.title);
    expect(titles).toContain(normalPost.title);
    expect(titles).not.toContain(fullOnlyPost.title);
    expect(feed.body.total).toBe((feed.body.items as unknown[]).length);

    const secretDetail = await bf.call(newcomer, 'get', `/family-code-join/requests/${reqId}/posts/${fullOnlyPost.id}`);
    expect(secretDetail.status).toBe(404);

    // Stage 1 events: dates & location only, no guest list, invited-only hidden
    const events = await bf.call(newcomer, 'get', `/family-code-join/requests/${reqId}/events`);
    expect(events.status).toBe(200);
    const evIds = (events.body.items as Array<{ id: string }>).map((e) => e.id);
    expect(evIds).toContain(pubEventId);
    expect(evIds).not.toContain(privEventId);
    const openEv = (events.body.items as Array<Record<string, unknown>>).find((e) => e.id === pubEventId)!;
    expect(openEv).not.toHaveProperty('rsvpCounts');
    expect(openEv).not.toHaveProperty('invitedUserIds');

    // Stage 1 chat: can write to active family admin, CANNOT write to non-admin member (Poksis)
    const chatBad = await bf.call(newcomer, 'post', `/family-code-join/requests/${reqId}/chat`, {
      text: 'Hi non-admin',
      withUserId: bf.who.Poksis.userId,
    });
    expect(chatBad.status).toBe(403);

    const chatOk = await bf.call(newcomer, 'post', `/family-code-join/requests/${reqId}/chat`, {
      text: 'Hello admin!',
      withUserId: bf.who.Pokowner.userId,
    });
    expect(chatOk.status).toBe(200);

    const adminChat = await bf.call(bf.who.Pokowner, 'get', `/family-code-join/admin/requests/${reqId}/chat`);
    expect(adminChat.status).toBe(200);
    expect(adminChat.body.messages.some((m: { text: string }) => m.text === 'Hello admin!')).toBe(true);

    // Report message + block/unblock works
    const rep = await bf.call(bf.who.Pokowner, 'post', `/family-code-join/admin/requests/${reqId}/chat/messages/${chatOk.body.id}/report`, {
      reason: 'Testing report',
    });
    expect(rep.status).toBe(200);

    // Signing in again while waiting: the first things the app asks for must answer, or the person is locked out.
    const check = await bf.call(newcomer, 'get', '/auth/mfa/status');
    expect(check.status).toBe(200);
    expect(check.body).toMatchObject({ required: false, enrolled: false });
    for (const own of ['/auth/me', '/capabilities', '/profile/me', '/family-code-join/me', '/auth/email/password']) {
      const answer = await bf.call(newcomer, 'get', own);
      expect([own, answer.body?.errorCode]).not.toEqual([own, 'HALF_APPROVED_ACCESS_RESTRICTED']);
      expect([own, answer.status]).toEqual([own, 200]);
    }

    // ALL-ROUTES FAIL-CLOSED TEST: walk every registered HTTP route on the live Express app!
    const stack = bf.app.getHttpAdapter().getInstance().router.stack as Array<{
      route?: { path: string; methods: Record<string, boolean> };
    }>;
    const tested: string[] = [];
    const publicOk = new Set(['/health', '/health/ready', '/auth/otp/request', '/auth/otp/verify', '/auth/native/verify',
      '/auth/refresh', '/auth/native/refresh', '/auth/logout', '/auth/email/request', '/auth/email/verify',
      '/auth/email/native/verify', '/auth/email/password/login', '/auth/email/password/web-login',
      '/qr-join', '/qr-join/open', '/qr-join/ask', '/qr-join/finish', '/qr-join/stop',
      '/auth/dev/login', '/auth/test-otp', '/auth/test-clear-cooldown', '/auth/test-ensure-linked-person',
      '/privacy/removal-requests']);
    for (const layer of stack) {
      if (!layer.route) continue;
      const routePath = layer.route.path;
      for (const method of Object.keys(layer.route.methods)) {
        const upper = method.toUpperCase();
        if (!['GET', 'POST', 'PUT', 'PATCH', 'DELETE'].includes(upper)) continue;
        if (isHalfApprovedRouteAllowed(upper, routePath)) continue;
        // Skip open public routes (especially POST /auth/logout which would end the test session!)
        if (publicOk.has(routePath)) continue;
        const concrete = routePath.replace(/:[A-Za-z0-9_]+/g, randomUUID());
        const res = await request(bf.app.getHttpServer())[method as 'get' | 'post' | 'put' | 'patch' | 'delete'](concrete)
          .set('Authorization', `Bearer ${newcomer.token}`)
          .send(upper === 'GET' ? undefined : {});
        // Several-only routes must match the absent-route response of 85c854a9 while disabled.
        // Check their exact refusal rather than broadening the wall's allowance for other routes.
        if (['/families/:id/leave', '/families/:id/unlink', '/families/:id/members/:accountId'].includes(routePath)) {
          expect(res.status).toBe(404);
          expect(res.body).toEqual({ message: `Cannot ${upper} ${concrete}`, error: 'Not Found', statusCode: 404 });
          tested.push(`${upper} ${routePath}`);
          continue;
        }
        const featureOff404 = res.status === 404 && res.body?.message === 'Not Found' && !res.body?.errorCode;
        if (res.status !== 403 && !featureOff404) {
          throw new Error(`FAIL-CLOSED VIOLATION: ${upper} ${routePath} returned ${res.status} (${JSON.stringify(res.body)})`);
        }
        if (res.status === 403) {
          expect(res.body.errorCode).toBe('HALF_APPROVED_ACCESS_RESTRICTED');
        }
        tested.push(`${upper} ${routePath}`);
      }
    }
    expect(tested.length).toBeGreaterThan(100);
    // Sanity check allowlist size didn't accidentally balloon
    expect(HALF_APPROVED_ALLOWLIST.length).toBeLessThan(80);

    // Non-admin (Poksis) CANNOT view/decide admin queue
    const nonAdminList = await bf.call(bf.who.Poksis, 'get', `/family-code-join/admin/families/${bf.family}/requests`);
    expect(nonAdminList.status).toBe(404);
    const nonAdminDecide = await bf.call(bf.who.Poksis, 'post', `/family-code-join/admin/requests/${reqId}/decide`, {
      decision: 'APPROVE',
    });
    expect(nonAdminDecide.status).toBe(404);

    // The admin reads who is asking, not only whom they say they are. Nobody else does.
    const adminList = await bf.call(bf.who.Pokowner, 'get', `/family-code-join/admin/families/${bf.family}/requests`);
    const asked = adminList.body.items.find((r: { id: string }) => r.id === reqId);
    const signUpName = (await bf.db.query<{ n: string }>(
      `SELECT unlinked_profile->'personalProfile'->>'fullName' AS n FROM user_accounts WHERE id = $1`, [newcomer.userId])).rows[0].n;
    expect(signUpName).toBeTruthy();
    expect(asked.applicantName).toBe(signUpName);
    // The bell notice leads the admin to My family, where the request is answered.
    const asking = (await bf.db.query(
      `SELECT * FROM audit_outbox WHERE action = 'FAMILY_CODE_JOIN_WAITING' AND entity_id = $1`, [reqId])).rows[0];
    await bf.f.moduleRef.get(NotificationDispatcherService, { strict: false }).processRecord(asking as never);
    const bell = await bf.call(bf.who.Pokowner, 'get', '/notifications');
    expect(bell.body.items.find((n: { action?: string }) => n.action === 'FAMILY_CODE_JOIN_WAITING')).toMatchObject({ destination: '/family' });
    const own = (await bf.call(newcomer, 'get', '/family-code-join/me')).body.items;
    expect(own.every((r: object) => !('applicantName' in r))).toBe(true);

    // Admin APPROVES -> full member via existing joinAccountToPerson()
    const approve = await bf.call(bf.who.Pokowner, 'post', `/family-code-join/admin/requests/${reqId}/decide`, {
      decision: 'APPROVE',
    });
    expect(approve.status).toBe(200);
    expect(approve.body.status).toBe('APPROVED');
    expect(approve.body.placedPersonId).toBe(freePersonId);
    expect(approve.body.undoUntil).toBeTruthy();

    // Now account is a full member!
    const accAfter = (await bf.db.query<{ person_id: string | null }>('SELECT person_id FROM user_accounts WHERE id = $1', [newcomer.userId])).rows[0];
    expect(accAfter.person_id).toBe(freePersonId);
    const postApproveFeed = await bf.call(newcomer, 'get', '/community/posts');
    expect(postApproveFeed.status).toBe(200);
  });

  it('Way 2 (ADD_SELF): no person row before approval, dotted WAITING node, sibling never invents parent/gender', async () => {
    const { code } = await makeCode(bf.who.Pokowner);
    const newcomer = await newUnlinkedAccount('AddSelfChild');
    await bf.call(newcomer, 'post', '/family-code-join/preview', { code });

    const beforeCount = (await bf.db.query<{ c: number }>('SELECT count(*)::int AS c FROM persons WHERE family_id = $1', [bf.family])).rows[0].c;

    const reqRes = await bf.call(newcomer, 'post', '/family-code-join/requests', {
      kind: 'ADD_SELF',
      relativePersonId: bf.p.Pokowner,
      relationToRelative: 'CHILD',
      proposedName: 'Kiran Madeup',
      proposedNameLanguage: 'en',
    });
    expect(reqRes.status).toBe(201);
    const reqId = reqRes.body.id as string;

    // ZERO new person rows created while waiting!
    const duringCount = (await bf.db.query<{ c: number }>('SELECT count(*)::int AS c FROM persons WHERE family_id = $1', [bf.family])).rows[0].c;
    expect(duringCount).toBe(beforeCount);

    // Whole family sees dotted WAITING node in the names-only tree
    const memberTree = await bf.call(bf.who.Poksis, 'get', `/family-code-join/tree?familyId=${bf.family}`);
    expect(memberTree.status).toBe(200);
    const waitingNode = (memberTree.body.nodes as Array<{ id: string; state: string; name: string; parentIds: string[] }>).find(
      (n) => n.id === `waiting:${reqId}`,
    );
    expect(waitingNode).toBeDefined();
    expect(waitingNode?.state).toBe('WAITING');
    expect(waitingNode?.name).toBe('Kiran Madeup');
    expect(waitingNode?.parentIds).toEqual([bf.p.Pokowner]);

    // Admin APPROVES -> real person created with gender UNKNOWN, linked ONLY to Pokowner (never invented second parent!)
    const approve = await bf.call(bf.who.Pokowner, 'post', `/family-code-join/admin/requests/${reqId}/decide`, {
      decision: 'APPROVE',
    });
    expect(approve.status).toBe(200);
    const placedId = approve.body.placedPersonId as string;
    const pRow = (await bf.db.query<{ gender: string }>('SELECT gender FROM persons WHERE id = $1', [placedId])).rows[0];
    expect(pRow.gender).toBe('UNKNOWN');
    const parents = (await bf.db.query<{ parent_id: string }>('SELECT parent_id FROM parent_links WHERE child_id = $1', [placedId])).rows;
    expect(parents.map((r) => r.parent_id)).toEqual([bf.p.Pokowner]);

    // SIBLING with 0 verified parents must REFUSE (never invent parent!)
    const rootPersonId = await bf.person('OrphanRoot', 'UNKNOWN', 'LIVING', '1970-01-01');
    const sibNewcomer = await newUnlinkedAccount('SiblingNoParent');
    await bf.call(sibNewcomer, 'post', '/family-code-join/preview', { code });
    const sibReq = await bf.call(sibNewcomer, 'post', '/family-code-join/requests', {
      kind: 'ADD_SELF',
      relativePersonId: rootPersonId,
      relationToRelative: 'SIBLING',
      proposedName: 'Sib Waiting',
    });
    expect(sibReq.status).toBe(201);
    const sibApprove = await bf.call(bf.who.Pokowner, 'post', `/family-code-join/admin/requests/${sibReq.body.id}/decide`, {
      decision: 'APPROVE',
    });
    expect(sibApprove.status).toBe(409);
    expect(sibApprove.body.errorCode).toBe('NO_VERIFIED_PARENT_FOR_SIBLING');
  });

  it('an admin’s yes that adds somebody holds the tree before the family, so merging at that moment makes no circle', async () => {
    const { code } = await makeCode(bf.who.Pokowner);
    const newcomer = await newUnlinkedAccount('QueuedChild');
    await bf.call(newcomer, 'post', '/family-code-join/preview', { code });
    const asked = await bf.call(newcomer, 'post', '/family-code-join/requests', {
      kind: 'ADD_SELF', relativePersonId: bf.p.Pokowner, relationToRelative: 'CHILD', proposedName: 'Queued Fictional', proposedNameLanguage: 'en',
    });
    expect(asked.status).toBe(201);
    const done = await duringTreeChange(bf.db, 'SELECT 1 FROM families WHERE id = $1 FOR UPDATE', [bf.family],
      () => bf.call(bf.who.Pokowner, 'post', `/family-code-join/admin/requests/${asked.body.id}/decide`, { decision: 'APPROVE' }));
    expect(done.status).toBe(200);
  });

  it('DECLINE revokes open sessions/push tokens at once and leaves nothing in tree', async () => {
    const { code } = await makeCode(bf.who.Pokowner);
    const newcomer = await newUnlinkedAccount('DeclinedOne');
    await bf.call(newcomer, 'post', '/family-code-join/preview', { code });
    const reqRes = await bf.call(newcomer, 'post', '/family-code-join/requests', {
      kind: 'ADD_SELF',
      relativePersonId: bf.p.Pokowner,
      relationToRelative: 'CHILD',
      proposedName: 'Temp Ghost',
    });
    expect(reqRes.status).toBe(201);
    const reqId = reqRes.body.id as string;

    const dec = await bf.call(bf.who.Pokowner, 'post', `/family-code-join/admin/requests/${reqId}/decide`, {
      decision: 'DECLINE',
      reason: 'Wrong family',
    });
    expect(dec.status).toBe(200);
    expect(dec.body.status).toBe('DECLINED');

    // Open session immediately fails!
    const afterNo = await bf.call(newcomer, 'get', '/family-code-join/me');
    expect(afterNo.status).toBe(401);

    // Nothing left in tree
    const memberTree = await bf.call(bf.who.Pokowner, 'get', `/family-code-join/tree?familyId=${bf.family}`);
    expect(JSON.stringify(memberTree.body)).not.toContain('Temp Ghost');
  });

  it('concurrency: two people claiming same free person; two admins answering; approve vs withdraw', async () => {
    const { code } = await makeCode(bf.who.Pokowner);
    const freeOne = await bf.person('RaceFreeOne', 'MALE', 'LIVING', '1991-01-01');
    const a = await newUnlinkedAccount('RaceA');
    const b = await newUnlinkedAccount('RaceB');
    await bf.call(a, 'post', '/family-code-join/preview', { code });
    await bf.call(b, 'post', '/family-code-join/preview', { code });

    const [ra, rb] = await Promise.all([
      bf.call(a, 'post', '/family-code-join/requests', { kind: 'CLAIM_EXISTING', targetPersonId: freeOne }),
      bf.call(b, 'post', '/family-code-join/requests', { kind: 'CLAIM_EXISTING', targetPersonId: freeOne }),
    ]);
    const statuses = [ra.status, rb.status].sort();
    expect(statuses).toEqual([201, 409]);

    const winnerReqId = (ra.status === 201 ? ra.body.id : rb.body.id) as string;
    const winnerUser = ra.status === 201 ? a : b;

    // Approve vs withdraw race
    const [decRes, wRes] = await Promise.all([
      bf.call(bf.who.Pokowner, 'post', `/family-code-join/admin/requests/${winnerReqId}/decide`, { decision: 'APPROVE' }),
      bf.call(winnerUser, 'post', `/family-code-join/requests/${winnerReqId}/withdraw`, {}),
    ]);
    expect([decRes.status, wRes.status].sort()).toEqual([200, 409]);

    // Two concurrent decisions on same request
    const freeTwo = await bf.person('RaceFreeTwo', 'FEMALE', 'LIVING', '1993-02-02');
    const c = await newUnlinkedAccount('RaceC');
    await bf.call(c, 'post', '/family-code-join/preview', { code });
    const rc = await bf.call(c, 'post', '/family-code-join/requests', { kind: 'CLAIM_EXISTING', targetPersonId: freeTwo });
    expect(rc.status).toBe(201);
    const [d1, d2] = await Promise.all([
      bf.call(bf.who.Pokowner, 'post', `/family-code-join/admin/requests/${rc.body.id}/decide`, { decision: 'DECLINE' }),
      bf.call(bf.who.Pokowner, 'post', `/family-code-join/admin/requests/${rc.body.id}/decide`, { decision: 'APPROVE' }),
    ]);
    expect([d1.status, d2.status].sort()).toEqual([200, 409]);
  });

  it('code revoked with removeWaiting=true kills Stage 1 sessions immediately; place taken via joinAccountToPerson ends waiting claim', async () => {
    const { code, id: codeId } = await makeCode(bf.who.Poksis);
    const victim = await newUnlinkedAccount('StolenVictim');
    await bf.call(victim, 'post', '/family-code-join/preview', { code });
    const vr = await bf.call(victim, 'post', '/family-code-join/requests', {
      kind: 'ADD_SELF',
      relativePersonId: bf.p.Pokowner,
      relationToRelative: 'CHILD',
      proposedName: 'Revoked Waiting',
    });
    expect(vr.status).toBe(201);

    // Family admin (NOT the maker!) revokes stolen code with removeWaiting: true
    const rev = await bf.call(bf.who.Pokowner, 'post', `/genealogy/family-codes/${codeId}/revoke`, { removeWaiting: true });
    expect(rev.status).toBe(200);
    expect(rev.body.removedWaitingCount).toBe(1);

    // Victim's open session is immediately revoked!
    const afterRev = await bf.call(victim, 'get', `/family-code-join/requests/${vr.body.id}/feed`);
    expect(afterRev.status).toBe(401);

    // Place taken by someone else via joinAccountToPerson
    const { code: code2 } = await makeCode(bf.who.Pokowner);
    const freeTaken = await bf.person('TakenPerson', 'MALE', 'LIVING', '1994-04-04');
    const waiter = await newUnlinkedAccount('WaiterTaken');
    const taker = await newUnlinkedAccount('Taker');
    await bf.call(waiter, 'post', '/family-code-join/preview', { code: code2 });
    const wr = await bf.call(waiter, 'post', '/family-code-join/requests', { kind: 'CLAIM_EXISTING', targetPersonId: freeTaken });
    expect(wr.status).toBe(201);

    await bf.db.transaction(async (tx) => {
      const { person } = await lockAccountAndPerson(tx, taker.userId, freeTaken);
      await joinAccountToPerson(tx, users, taker.userId, person!, bf.who.Pokowner.userId);
    });

    const row = (await bf.db.query<{ status: string }>('SELECT status FROM family_code_join_requests WHERE id = $1', [wr.body.id])).rows[0];
    expect(row.status).toBe('ENDED_PLACE_TAKEN');
    const afterTaken = await bf.call(waiter, 'get', `/family-code-join/requests/${wr.body.id}/feed`);
    expect(afterTaken.status).toBe(401);
  });

  it('second family: being half-approved in Family A changes nothing for Family B where account is already a member', async () => {
    // outsider is already a full member of the first family!
    const { code } = await makeCode(bf.who.Pokowner);
    const prev = await bf.call(bf.who.outsider, 'post', '/family-code-join/preview', { code });
    expect(prev.status).toBe(200);
    const freeInB = await bf.person('SecondFamPlace', 'FEMALE', 'LIVING', '1995-05-05');
    const req = await bf.call(bf.who.outsider, 'post', '/family-code-join/requests', {
      kind: 'CLAIM_EXISTING',
      targetPersonId: freeInB,
    });
    expect(req.status).toBe(201);

    // outsider's normal member routes in their own family STILL work!
    const ownPosts = await bf.call(bf.who.outsider, 'get', '/community/posts');
    expect(ownPosts.status).toBe(200);
    const ownEvents = await bf.call(bf.who.outsider, 'get', '/calendar/events');
    expect(ownEvents.status).toBe(200);
    const ownPerson = await bf.call(bf.who.outsider, 'get', `/genealogy/people/${bf.who.outsider.personId}`);
    expect(ownPerson.status).toBe(200);
    // And outsider STILL cannot read Family B's private/normal records via normal member routes
    const bPerson = await bf.call(bf.who.outsider, 'get', `/genealogy/people/${bf.p.Pokowner}`);
    expect(bPerson.status).toBe(404);
  });

  it('limits (3 tries per 30 days), reminders (day 3 & 7), export, retention, and merge work cleanly', async () => {
    const { code } = await makeCode(bf.who.Pokowner);
    const limited = await newUnlinkedAccount('ThreeTries');
    for (let i = 0; i < 3; i++) {
      await bf.call(limited, 'post', '/family-code-join/preview', { code });
      const r = await bf.call(limited, 'post', '/family-code-join/requests', {
        kind: 'ADD_SELF',
        relativePersonId: bf.p.Pokowner,
        relationToRelative: 'CHILD',
        proposedName: `Try ${i}`,
      });
      expect(r.status).toBe(201);
      // Admin declines so user can try again
      await bf.db.query(
        `UPDATE family_code_join_requests SET status = 'DECLINED', ended_at = NOW(), updated_at = NOW() WHERE id = $1`,
        [r.body.id],
      );
      await bf.db.query('UPDATE family_code_uses SET ended_at = NULL WHERE account_id = $1', [limited.userId]);
    }
    const fourth = await bf.call(limited, 'post', '/family-code-join/requests', {
      kind: 'ADD_SELF',
      relativePersonId: bf.p.Pokowner,
      relationToRelative: 'CHILD',
      proposedName: 'Try 4',
    });
    expect(fourth.status).toBe(429);

    // Reminders at day 3 and day 7
    const rAccount = await newUnlinkedAccount('RemindTarget');
    await bf.call(rAccount, 'post', '/family-code-join/preview', { code });
    const rr = await bf.call(rAccount, 'post', '/family-code-join/requests', {
      kind: 'ADD_SELF',
      relativePersonId: bf.p.Pokowner,
      relationToRelative: 'CHILD',
      proposedName: 'Waiting Remind',
    });
    expect(rr.status).toBe(201);
    await bf.db.query(
      `UPDATE family_code_join_requests SET created_at = NOW() - INTERVAL '4 days' WHERE id = $1`,
      [rr.body.id],
    );
    const run3 = await svc.runReminders();
    expect(run3.day3).toBeGreaterThanOrEqual(1);
    const run3Again = await svc.runReminders();
    expect(run3Again.day3).toBe(0);

    await bf.db.query(
      `UPDATE family_code_join_requests SET created_at = NOW() - INTERVAL '8 days' WHERE id = $1`,
      [rr.body.id],
    );
    const run7 = await svc.runReminders();
    expect(run7.day7).toBeGreaterThanOrEqual(1);

    // Export includes familyCodeJoinRequests
    const exp = await bf.call(rAccount, 'get', '/profile/export');
    expect(exp.status).toBe(200);
    expect(Array.isArray(exp.body.familyCodeJoinRequests)).toBe(true);
    expect(exp.body.familyCodeJoinRequests.some((x: { id: string }) => x.id === rr.body.id)).toBe(true);

    // Retention category exists
    const retCat = RETENTION_CATEGORIES.find((c) => c.key === 'closed_family_code_join_requests');
    expect(retCat).toBeDefined();

    // Person merge moves family_code_join_requests references cleanly
    const dupA = await bf.person('DupMergeA', 'MALE', 'LIVING', '1988-01-01');
    const dupB = await bf.person('DupMergeB', 'MALE', 'LIVING', '1988-01-01');
    await bf.db.query(
      'UPDATE family_code_join_requests SET relative_person_id = $1 WHERE id = $2',
      [dupA, rr.body.id],
    );
    await bf.db.transaction(async (tx) => {
      await moveRecordsForMerge(tx, {
        from: dupA,
        to: dupB,
        actorId: bf.who.Pokowner.userId,
        accountMoved: false,
      });
    });
    const moved = (await bf.db.query<{ relative_person_id: string }>(
      'SELECT relative_person_id FROM family_code_join_requests WHERE id = $1',
      [rr.body.id],
    )).rows[0];
    expect(moved.relative_person_id).toBe(dupB);
  });

  it('admin OTHER_PLACE (existing free person AND beside another relative) + ADD_SELF PARENT and SPOUSE', async () => {
    const { code } = await makeCode(bf.who.Pokowner);

    // OTHER_PLACE to an existing free person
    const wrongTarget = await bf.person('WrongFreePlace', 'MALE', 'LIVING', '1991-01-01');
    const rightTarget = await bf.person('RightFreePlace', 'MALE', 'LIVING', '1992-01-01');
    const u1 = await newUnlinkedAccount('OtherExisting');
    await bf.call(u1, 'post', '/family-code-join/preview', { code });
    const r1 = await bf.call(u1, 'post', '/family-code-join/requests', {
      kind: 'CLAIM_EXISTING',
      targetPersonId: wrongTarget,
    });
    expect(r1.status).toBe(201);
    const d1 = await bf.call(bf.who.Pokowner, 'post', `/family-code-join/admin/requests/${r1.body.id}/decide`, {
      decision: 'OTHER_PLACE',
      existingPersonId: rightTarget,
    });
    expect(d1.status).toBe(200);
    expect(d1.body.placedPersonId).toBe(rightTarget);
    expect(d1.body.placedByOtherPlace).toBe(true);
    const acc1 = (await bf.db.query<{ person_id: string | null }>('SELECT person_id FROM user_accounts WHERE id = $1', [u1.userId])).rows[0];
    expect(acc1.person_id).toBe(rightTarget);

    // OTHER_PLACE beside another relative
    const u2 = await newUnlinkedAccount('OtherRelative');
    await bf.call(u2, 'post', '/family-code-join/preview', { code });
    const r2 = await bf.call(u2, 'post', '/family-code-join/requests', {
      kind: 'ADD_SELF',
      relativePersonId: bf.p.Pokowner,
      relationToRelative: 'CHILD',
      proposedName: 'Moved Self',
    });
    expect(r2.status).toBe(201);
    const d2 = await bf.call(bf.who.Pokowner, 'post', `/family-code-join/admin/requests/${r2.body.id}/decide`, {
      decision: 'OTHER_PLACE',
      relativePersonId: bf.p.Maina,
      relationToRelative: 'SPOUSE',
      proposedName: 'Moved Spouse',
    });
    expect(d2.status).toBe(200);
    expect(d2.body.placedByOtherPlace).toBe(true);
    const sp = await bf.db.query(
      'SELECT 1 FROM spouse_links WHERE (person_id = $1 AND spouse_id = $2) OR (person_id = $2 AND spouse_id = $1)',
      [bf.p.Maina, d2.body.placedPersonId],
    );
    expect(sp.rows.length).toBeGreaterThanOrEqual(1);

    // ADD_SELF as PARENT
    const childAnchor = await bf.person('ChildForParent', 'FEMALE', 'LIVING', '2000-01-01');
    const u3 = await newUnlinkedAccount('SelfParent');
    await bf.call(u3, 'post', '/family-code-join/preview', { code });
    const r3 = await bf.call(u3, 'post', '/family-code-join/requests', {
      kind: 'ADD_SELF',
      relativePersonId: childAnchor,
      relationToRelative: 'PARENT',
      proposedName: 'New Parent',
    });
    expect(r3.status).toBe(201);
    const d3 = await bf.call(bf.who.Pokowner, 'post', `/family-code-join/admin/requests/${r3.body.id}/decide`, {
      decision: 'APPROVE',
    });
    expect(d3.status).toBe(200);
    const pl = await bf.db.query('SELECT 1 FROM parent_links WHERE parent_id = $1 AND child_id = $2', [
      d3.body.placedPersonId,
      childAnchor,
    ]);
    expect(pl.rows).toHaveLength(1);
    const pGender = (await bf.db.query<{ gender: string }>('SELECT gender FROM persons WHERE id = $1', [d3.body.placedPersonId])).rows[0];
    expect(pGender.gender).toBe('UNKNOWN');
  });
  const makeReviewCode = async () => {
    const name = `Reviewissuer${randomUUID().replace(/-/g, '')}`;
    await bf.person(name);
    return makeCode(await bf.signIn(name));
  };

  it.each(['false', 'true'])('CODE-50 legacy code use preserves ordinary entry with join switch %s', async (flag) => {
    const newcomer = await newUnlinkedAccount('LegacyReview');
    const code = await makeReviewCode();
    process.env.FAMILY_CODE_JOIN_ENABLED = flag;
    try {
      await bf.call(newcomer, 'post', '/genealogy/family-codes/redeem', { code: code.code }).expect(200);
      expect((await bf.db.query('SELECT 1 FROM family_code_join_requests WHERE account_id=$1', [newcomer.userId])).rows).toHaveLength(0);
      const search = await bf.call(newcomer, 'get', '/genealogy/search?query=Poksis').expect(200);
      expect(Array.isArray(search.body.items)).toBe(true);
      expect((await bf.db.query<{ family_id: string }>(accountFamiliesSql('$1::uuid'), [newcomer.userId])).rows.map((row) => row.family_id)).toContain(bf.family);
      await bf.call(newcomer, 'get', '/genealogy/family-codes/mine').expect(200);
    } finally {
      process.env.FAMILY_CODE_JOIN_ENABLED = 'true';
    }
  });

  it('CODE-50-REVIEW ended users stay restricted after a fresh login', async () => {
    const newcomer = await newUnlinkedAccount('EndedReview');
    const code = await makeReviewCode();
    await bf.call(newcomer, 'post', '/family-code-join/preview', { code: code.code }).expect(200);
    const joined = await bf.call(newcomer, 'post', '/family-code-join/requests', {
      kind: 'ADD_SELF', relativePersonId: bf.p.Poksis, relationToRelative: 'CHILD', proposedName: 'Ended Fictional',
    }).expect(201);
    await bf.call(newcomer, 'post', `/family-code-join/requests/${joined.body.id}/withdraw`, {}).expect(200);
    newcomer.token = await bf.f.token(newcomer.userId);
    const res = await bf.call(newcomer, 'get', '/genealogy/search?q=Madeup');
    expect(res.status).toBe(200);
    expect(res.body.items).toEqual([]);
  });

  it('CODE-50-REVIEW revoked code cannot be approved even without removeWaiting', async () => {
    const newcomer = await newUnlinkedAccount('RevokedReview');
    const code = await makeReviewCode();
    await bf.call(newcomer, 'post', '/family-code-join/preview', { code: code.code }).expect(200);
    const joined = await bf.call(newcomer, 'post', '/family-code-join/requests', {
      kind: 'ADD_SELF', relativePersonId: bf.p.Poksis, relationToRelative: 'CHILD', proposedName: 'Revoked Fictional',
    }).expect(201);
    await bf.call(bf.who.Pokowner, 'post', `/genealogy/family-codes/${code.id}/revoke`, {}).expect(200);
    const res = await bf.call(bf.who.Pokowner, 'post', `/family-code-join/admin/requests/${joined.body.id}/decide`, { decision: 'APPROVE' });
    expect(res.status).toBe(404);
    expect((await bf.db.query('SELECT person_id FROM user_accounts WHERE id=$1', [newcomer.userId])).rows[0].person_id).toBeNull();
    await bf.call(newcomer, 'post', `/family-code-join/requests/${joined.body.id}/withdraw`, {}).expect(200);
  });

  it('CODE-50-REVIEW branch admin cannot review a different public branch', async () => {
    const familyId = (await bf.db.query("INSERT INTO families(name_english) VALUES('Review isolated family') RETURNING id")).rows[0].id as string;
    const branchId = (await bf.db.query("INSERT INTO branches(code,name_nepali,name_english,family_id) VALUES('B-REVIEW-ISOLATED','काल्पनिक','Review records',$1) RETURNING id", [familyId])).rows[0].id as string;
    const members: Who[] = [];
    for (const name of ['Reviewowner', 'Reviewanchor', 'Reviewancestor', 'Reviewadmin']) {
      const member = await bf.f.member(`${name} Fictional`);
      await bf.db.query('UPDATE persons SET family_id=$2,branch_id=$3 WHERE id=$1', [member.personId, familyId, branchId]);
      await bf.db.query('UPDATE user_roles SET branch_id=$2 WHERE user_id=$1', [member.userId, branchId]);
      await bf.db.query("INSERT INTO family_memberships(account_id,person_id,family_id,role,status) VALUES($1,$2,$3,$4,'ACTIVE')", [member.userId, member.personId, familyId, members.length === 0 ? 'OWNER' : 'MEMBER']);
      members.push({ ...member, token: await bf.f.token(member.userId) });
    }
    const [owner, anchor, ancestor, admin] = members;
    await bf.db.query("INSERT INTO parent_links(parent_id,child_id,parent_type,confidence,family_id) VALUES($1,$2,'BIOLOGICAL','VERIFIED',$3)", [ancestor.personId, admin.personId, familyId]);
    const branch = await bf.call(owner, 'post', `/families/${familyId}/branches`, {
      personId: ancestor.personId, nameEnglish: 'Review public branch', adminPersonIds: [admin.personId],
    }).expect(201);
    const newcomer = await newUnlinkedAccount('BranchReview');
    const code = await makeCode(anchor);
    await bf.call(newcomer, 'post', '/family-code-join/preview', { code: code.code }).expect(200);
    const joined = await bf.call(newcomer, 'post', '/family-code-join/requests', {
      kind: 'ADD_SELF', relativePersonId: anchor.personId, relationToRelative: 'CHILD', proposedName: 'Branch Fictional',
    }).expect(201);
    await bf.call(admin, 'get', `/family-code-join/admin/requests/${joined.body.id}`).expect(404);
    await bf.call(admin, 'post', `/family-code-join/admin/requests/${joined.body.id}/decide`, { decision: 'APPROVE' }).expect(404);
    await bf.call(newcomer, 'post', `/family-code-join/requests/${joined.body.id}/withdraw`, {}).expect(200);
    expect(branch.body.branchId).toBeTruthy();
  });

  it.each(['account', 'target'])('CODE-50-REVIEW %s minor cannot use one-person approval', async (minorKind) => {
    const newcomer = await newUnlinkedAccount('MinorReview');
    const target = await bf.person(`ReviewChild${minorKind}`, 'MALE', 'LIVING', minorKind === 'target' ? '2020-01-01' : '1990-01-01');
    if (minorKind === 'account') {
      await bf.db.query(`UPDATE user_accounts SET unlinked_profile = jsonb_set(unlinked_profile, '{personalProfile,birthDate,value}', '"2020-01-01"'::jsonb) WHERE id=$1`, [newcomer.userId]);
    }
    const code = await makeReviewCode();
    await bf.call(newcomer, 'post', '/family-code-join/preview', { code: code.code }).expect(200);
    const joined = await bf.call(newcomer, 'post', '/family-code-join/requests', { kind: 'CLAIM_EXISTING', targetPersonId: target }).expect(201);
    const res = await bf.call(bf.who.Pokowner, 'post', `/family-code-join/admin/requests/${joined.body.id}/decide`, { decision: 'APPROVE' });
    expect(res.status).toBe(409);
    expect(res.body.errorCode).toBe('CHILD_REVIEW_REQUIRED');
    expect((await bf.db.query('SELECT person_id FROM user_accounts WHERE id=$1', [newcomer.userId])).rows[0].person_id).toBeNull();
    await bf.call(newcomer, 'post', `/family-code-join/requests/${joined.body.id}/withdraw`, {}).expect(200);
  });

  it('CODE-50-REVIEW pending account cannot join by an older invitation path', async () => {
    const newcomer = await newUnlinkedAccount('AlternateReview');
    const target = await bf.person('AlternateFictional');
    const code = await makeReviewCode();
    await bf.call(newcomer, 'post', '/family-code-join/preview', { code: code.code }).expect(200);
    const joined = await bf.call(newcomer, 'post', '/family-code-join/requests', {
      kind: 'ADD_SELF', relativePersonId: bf.p.Poksis, relationToRelative: 'CHILD', proposedName: 'Alternate Fictional',
    }).expect(201);
    await expect(bf.db.transaction(async (tx) => {
      const { person } = await lockAccountAndPerson(tx, newcomer.userId, target);
      await joinAccountToPerson(tx, users, newcomer.userId, person!, bf.who.Poksis.userId);
    })).rejects.toMatchObject({ response: expect.objectContaining({ errorCode: 'FAMILY_CODE_REVIEW_REQUIRED' }) });
    expect((await bf.db.query('SELECT person_id FROM user_accounts WHERE id=$1', [newcomer.userId])).rows[0].person_id).toBeNull();
    await bf.call(newcomer, 'post', `/family-code-join/requests/${joined.body.id}/withdraw`, {}).expect(200);
  });

  it('CODE-50-REVIEW private issuer is not named by preview or request DTO', async () => {
    const newcomer = await newUnlinkedAccount('PrivateIssuerReview');
    const code = await makeCode(bf.who.Prvadmin);
    const preview = await bf.call(newcomer, 'post', '/family-code-join/preview', { code: code.code }).expect(200);
    expect(preview.body.inviterFirstName).toBeNull();
    const joined = await bf.call(newcomer, 'post', '/family-code-join/requests', {
      kind: 'ADD_SELF', relativePersonId: bf.p.Poksis, relationToRelative: 'CHILD', proposedName: 'Privateissuer Fictional',
    }).expect(201);
    expect(joined.body.issuerFirstName).toBeNull();
    expect(joined.body.issuerPersonId).toBeNull();
    await bf.call(newcomer, 'post', `/family-code-join/requests/${joined.body.id}/withdraw`, {}).expect(200);
  });

  it('CODE-50-REVIEW blocked authors are absent from feed, total and detail', async () => {
    const newcomer = await newUnlinkedAccount('BlockedReview');
    const post = await createFamilyPost(bf.who.Poksis, { title: 'Blocked fictional post', content: 'Fictional blocked content' });
    const code = await makeReviewCode();
    await bf.call(newcomer, 'post', '/family-code-join/preview', { code: code.code }).expect(200);
    const joined = await bf.call(newcomer, 'post', '/family-code-join/requests', {
      kind: 'ADD_SELF', relativePersonId: bf.p.Poksis, relationToRelative: 'CHILD', proposedName: 'Blocked Fictional',
    }).expect(201);
    const feed = `/family-code-join/requests/${joined.body.id}/feed`;
    const before = await bf.call(newcomer, 'get', feed).expect(200);
    await bf.db.query('INSERT INTO chat_blocks(blocker_id,blocked_id) VALUES($1,$2)', [bf.who.Poksis.userId, newcomer.userId]);
    const after = await bf.call(newcomer, 'get', feed).expect(200);
    expect(before.body.items.some((p: { id: string }) => p.id === post.id)).toBe(true);
    expect(after.body.items.some((p: { id: string }) => p.id === post.id)).toBe(false);
    expect(after.body.total).toBeLessThan(before.body.total);
    await bf.call(newcomer, 'get', `/family-code-join/requests/${joined.body.id}/posts/${post.id}`).expect(404);
    await bf.call(newcomer, 'post', `/family-code-join/requests/${joined.body.id}/withdraw`, {}).expect(200);
  });

  it('CODE-50-REVIEW mixed unplaced membership cannot reopen access after withdrawal', async () => {
    const newcomer = await newUnlinkedAccount('MixedReview');
    await bf.db.query(`INSERT INTO unplaced_memberships(family_id,account_id,inviter_user_id,inviter_person_id,status)
      VALUES($1,$2,$3,$4,'WAITING')`, [bf.family, newcomer.userId, bf.who.Poksis.userId, bf.p.Poksis]);
    const code = await makeReviewCode();
    await bf.call(newcomer, 'post', '/family-code-join/preview', { code: code.code }).expect(200);
    const joined = await bf.call(newcomer, 'post', '/family-code-join/requests', {
      kind: 'ADD_SELF', relativePersonId: bf.p.Poksis, relationToRelative: 'CHILD', proposedName: 'Mixed Fictional',
    }).expect(201);
    await bf.call(newcomer, 'get', `/family-code-join/requests/${joined.body.id}/feed`).expect(200);
    await bf.call(newcomer, 'post', `/family-code-join/requests/${joined.body.id}/withdraw`, {}).expect(200);
    const ended = await bf.call(newcomer, 'get', '/distant-join/unplaced/me').expect(404);
    expect(ended.body).toEqual({ statusCode: 404, message: 'Not Found' });
  });

  it('CODE-50-REVIEW deceased target immediately loses waiting read access', async () => {
    const newcomer = await newUnlinkedAccount('DeceasedReview');
    const target = await bf.person('ReviewDeceasedFictional');
    const code = await makeReviewCode();
    await bf.call(newcomer, 'post', '/family-code-join/preview', { code: code.code }).expect(200);
    const joined = await bf.call(newcomer, 'post', '/family-code-join/requests', { kind: 'CLAIM_EXISTING', targetPersonId: target }).expect(201);
    await bf.db.query("UPDATE persons SET living_status='DECEASED' WHERE id=$1", [target]);
    await bf.call(newcomer, 'get', `/family-code-join/requests/${joined.body.id}/feed`).expect(404);
    await bf.call(newcomer, 'post', `/family-code-join/requests/${joined.body.id}/withdraw`, {}).expect(200);
  });

  it('CODE-50-REVIEW summaries redact a target moved behind a private branch', async () => {
    const newcomer = await newUnlinkedAccount('MovedReview');
    const target = await bf.person('ReviewMovedFictional');
    const code = await makeReviewCode();
    await bf.call(newcomer, 'post', '/family-code-join/preview', { code: code.code }).expect(200);
    const joined = await bf.call(newcomer, 'post', '/family-code-join/requests', { kind: 'CLAIM_EXISTING', targetPersonId: target }).expect(201);
    await bf.parent('Prvadmin', 'ReviewMovedFictional');
    const summary = await bf.call(newcomer, 'get', '/family-code-join/me').expect(200);
    const item = summary.body.items.find((r: { id: string }) => r.id === joined.body.id);
    expect(item.targetPersonId).toBeNull();
    expect(item.targetPersonName).toBeNull();
    await bf.call(newcomer, 'post', `/family-code-join/requests/${joined.body.id}/withdraw`, {}).expect(200);
  });

  it.each(['DECLINED', 'WITHDRAWN', 'EXPIRED', 'REVOKED'])('CODE-50 recovery: %s restores entry routes across login and switch changes without former-family reads', async (ended) => {
    const newcomer = await newUnlinkedAccount(`Recovery${ended}`);
    const { code, id: codeId } = await makeReviewCode();
    await bf.call(newcomer, 'post', '/family-code-join/preview', { code });
    const target = await bf.person(`RecoveryTarget${ended}`);
    const waiting = await bf.call(newcomer, 'post', '/family-code-join/requests', { kind: 'CLAIM_EXISTING', targetPersonId: target });
    expect(waiting.status).toBe(201);
    const oldStart = process.env.FAMILIES_START_ENABLED;
    process.env.FAMILIES_START_ENABLED = 'true';
    try {
      const startBody = { clientRequestId: randomUUID(), nameEnglish: 'Fictional Recovery Family' };
      const blocked = await bf.call(newcomer, 'post', '/families', startBody);
      expect(blocked.body.errorCode).toBe('WITHDRAW_FAMILY_CODE_REQUEST_FIRST');
      if (ended === 'EXPIRED') await bf.db.query("UPDATE family_codes SET expires_at = NOW() - INTERVAL '1 minute' WHERE id = $1", [codeId]);
      else if (ended === 'REVOKED') await bf.db.query('UPDATE family_codes SET revoked_at = NOW() WHERE id = $1', [codeId]);
      else await bf.db.query('UPDATE family_code_join_requests SET status = $2, ended_at = NOW() WHERE id = $1', [waiting.body.id, ended]);
      for (const flag of ['true', 'false']) {
        process.env.FAMILY_CODE_JOIN_ENABLED = flag;
        const fresh = { userId: newcomer.userId, token: await bf.f.token(newcomer.userId) };
        expect((await bf.call(fresh, 'get', '/families/mine')).status).toBe(200);
        expect((await bf.call(fresh, 'get', '/person-invitations/mine')).status).toBe(200);
        const forbidden = await bf.call(fresh, 'get', `/community/posts?familyId=${bf.family}`);
        expect(forbidden.status).toBe(403);
        expect(forbidden.body.errorCode).toBe('HALF_APPROVED_ACCESS_RESTRICTED');
        if (flag === 'true') {
          const summary = await bf.call(fresh, 'get', '/family-code-join/me');
          expect(summary.body.items[0]).toMatchObject({ targetPersonName: null, issuerFirstName: null, familyNameEnglish: null });
          expect((await bf.call(fresh, 'get', `/family-code-join/requests/${waiting.body.id}/feed`)).status).toBe(404);
        }
      }
      const fresh = { token: await bf.f.token(newcomer.userId) };
      expect((await bf.call(fresh, 'post', '/families', startBody)).status).toBe(201);
    } finally {
      process.env.FAMILY_CODE_JOIN_ENABLED = 'true';
      if (oldStart === undefined) delete process.env.FAMILIES_START_ENABLED; else process.env.FAMILIES_START_ENABLED = oldStart;
    }
  });

  it('CODE-50 adult ADD_SELF approval uses shared undo, archives its unused record and restores the waiting wall', async () => {
    const newcomer = await newUnlinkedAccount('UndoFamilyCode');
    const { code } = await makeReviewCode();
    await bf.call(newcomer, 'post', '/family-code-join/preview', { code });
    const waiting = await bf.call(newcomer, 'post', '/family-code-join/requests', {
      kind: 'ADD_SELF', relativePersonId: bf.p.Pokowner, relationToRelative: 'CHILD', proposedName: 'Fictional Undo Child', proposedNameLanguage: 'en',
    });
    expect(waiting.status).toBe(201);
    const approved = await bf.call(bf.who.Pokowner, 'post', `/family-code-join/admin/requests/${waiting.body.id}/decide`, { decision: 'APPROVE' });
    expect(approved.status).toBe(200);
    const seam = (await bf.db.query('SELECT * FROM family_code_join_requests WHERE id = $1', [waiting.body.id])).rows[0];
    expect(seam.claim_id).toBeTruthy(); expect(seam.change_request_id).toBeTruthy(); expect(seam.undo_until).toBeTruthy();
    const list = await bf.call(bf.who.Pokowner, 'get', `/claims/alone-decisions?familyId=${bf.family}`);
    expect(list.status).toBe(200);
    const decision = list.body.find((d: { personId: string }) => d.personId === approved.body.placedPersonId);
    expect(decision).toBeTruthy();
    const undone = await bf.call(bf.who.Pokowner, 'post', `/claims/alone-decisions/${decision.id}/undo`);
    expect(undone.status).toBe(201);
    expect((await bf.db.query('SELECT status, first_approval_by FROM family_code_join_requests WHERE id = $1', [waiting.body.id])).rows[0])
      .toMatchObject({ status: 'WAITING', first_approval_by: null });
    expect((await bf.db.query('SELECT is_archived FROM persons WHERE id = $1', [approved.body.placedPersonId])).rows[0].is_archived).toBe(true);
    expect((await bf.call(newcomer, 'get', '/me')).status).toBe(401);
    const fresh = { token: await bf.f.token(newcomer.userId) };
    expect((await bf.call(fresh, 'get', '/community/posts')).status).toBe(403);
    expect((await bf.call(fresh, 'get', `/family-code-join/requests/${waiting.body.id}/feed`)).status).toBe(200);
    expect((await bf.db.query("SELECT 1 FROM audit_outbox WHERE action = 'FAMILY_CODE_JOIN_UNDONE' AND entity_id = $1", [waiting.body.id])).rows).toHaveLength(1);
  });

  it('CODE-50 child: saves first admin yes, rejects repetition, and lets an active recorded parent finish', async () => {
    const newcomer = await newUnlinkedAccount('TwoYesChild');
    const target = await bf.person('TwoYesTarget', 'MALE', 'LIVING', '2020-01-01');
    await bf.db.query("INSERT INTO parent_links(parent_id,child_id,parent_type,confidence,family_id) VALUES($1,$2,'BIOLOGICAL','VERIFIED',$3)",
      [bf.who.Poksis.personId, target, bf.family]);
    const { code } = await makeReviewCode();
    await bf.call(newcomer, 'post', '/family-code-join/preview', { code });
    const waiting = await bf.call(newcomer, 'post', '/family-code-join/requests', { kind: 'CLAIM_EXISTING', targetPersonId: target });
    expect(waiting.status).toBe(201);
    const url = `/family-code-join/admin/requests/${waiting.body.id}/decide`;
    const first = await bf.call(bf.who.Pokowner, 'post', url, { decision: 'APPROVE' });
    expect(first.status).toBe(200);
    expect(first.body).toMatchObject({ status: 'WAITING', reviewState: 'ONE_MORE_ADMIN_NEEDED' });
    expect((await bf.db.query('SELECT person_id FROM user_accounts WHERE id = $1', [newcomer.userId])).rows[0].person_id).toBeNull();
    const repeat = await bf.call(bf.who.Pokowner, 'post', url, { decision: 'APPROVE' });
    expect(repeat.body.errorCode).toBe('SECOND_REVIEWER_MUST_DIFFER');
    const second = await bf.call(bf.who.Poksis, 'post', url, { decision: 'APPROVE' });
    expect(second.status).toBe(200); expect(second.body.status).toBe('APPROVED');
  });

  it('CODE-50 expired request can be replaced with a new code in the same family', async () => {
    const newcomer = await newUnlinkedAccount('ExpiredRetry');
    const target = await bf.person('ExpiredRetryTarget');
    const oldCode = await makeReviewCode();
    await bf.call(newcomer, 'post', '/family-code-join/preview', { code: oldCode.code }).expect(200);
    const old = await bf.call(newcomer, 'post', '/family-code-join/requests', { kind: 'CLAIM_EXISTING', targetPersonId: target }).expect(201);
    await bf.db.query("UPDATE family_codes SET expires_at = NOW() - INTERVAL '1 minute' WHERE id = $1", [oldCode.id]);
    const freshCode = await makeReviewCode();
    await bf.call(newcomer, 'post', '/family-code-join/preview', { code: freshCode.code }).expect(200);
    const retry = await bf.call(newcomer, 'post', '/family-code-join/requests', { kind: 'CLAIM_EXISTING', targetPersonId: target });
    expect(retry.status).toBe(201);
    expect(retry.body.id).not.toBe(old.body.id);
    expect((await bf.db.query('SELECT status FROM family_code_join_requests WHERE id = $1', [old.body.id])).rows[0].status).toBe('ENDED_CODE_REVOKED');
  });

  it('migration 163 down and up is reversible', async () => {
    await bf.db.transaction(async (tx) => {
      await tx.query(readFileSync(join(__dirname, '../../../database/migrations/163_family_code_child_review.down.sql'), 'utf8'));
      await tx.query(readFileSync(join(__dirname, '../../../database/migrations/163_family_code_child_review.sql'), 'utf8'));
    });
  });

  describe('REFUSE-73 undo refusal', () => {
    const refused = async (kind = 'CLAIM_EXISTING', child = false) => {
      const applicant = await newUnlinkedAccount('UndoMadeup');
      const target = await bf.person(`Undo${randomUUID().replace(/-/g, '')}`, 'MALE', 'LIVING', child ? '2020-01-01' : '1990-01-01');
      const code = await makeReviewCode();
      expect((await bf.call(applicant, 'post', '/family-code-join/preview', { code: code.code })).status).toBe(200);
      const sent = await bf.call(applicant, 'post', '/family-code-join/requests', kind === 'CLAIM_EXISTING'
        ? { kind, targetPersonId: target }
        : { kind, relativePersonId: bf.who.Poksis.personId, relationToRelative: 'SIBLING', proposedName: 'Undo Madeup', proposedNameLanguage: 'en' });
      expect(sent.status).toBe(201);
      const id = sent.body.id as string;
      const decide = `/family-code-join/admin/requests/${id}/decide`;
      if (child) {
        await bf.db.query("INSERT INTO parent_links(parent_id,child_id,parent_type,confidence,family_id) VALUES($1,$2,'BIOLOGICAL','VERIFIED',$3)", [bf.who.Poksis.personId, target, bf.family]);
        const first = await bf.call(bf.who.Pokowner, 'post', decide, { decision: 'APPROVE' });
        expect(first.body.reviewState).toBe('ONE_MORE_ADMIN_NEEDED');
      }
      expect((await bf.call(bf.who.Pokowner, 'post', decide, { decision: 'DECLINE', reason: 'Fictional private refusal' })).status).toBe(200);
      return { applicant, target, code, id, decide, undo: `/family-code-join/admin/requests/${id}/undo-decline` };
    };

    it.each(['CLAIM_EXISTING', 'ADD_SELF'])('returns %s to waiting, reopens use, clears decision and audits without reason text', async (kind) => {
      const r = await refused(kind);
      const before = (await bf.db.query('SELECT * FROM family_code_uses WHERE code_id=$1 AND account_id=$2', [r.code.id, r.applicant.userId])).rows[0];
      expect(before.ended_at).not.toBeNull();
      const response = await bf.call(bf.who.Pokowner, 'post', r.undo);
      expect(response.status).toBe(200);
      expect(response.body).toMatchObject({ status: 'WAITING', decisionReason: null, undoUntil: null });
      const saved = (await bf.db.query('SELECT * FROM family_code_join_requests WHERE id=$1', [r.id])).rows[0];
      for (const field of ['decided_by', 'decided_at', 'ended_at', 'undo_until', 'decision_reason', 'first_approval_by', 'first_approval_details']) expect(saved[field]).toBeNull();
      expect((await bf.db.query('SELECT ended_at FROM family_code_uses WHERE code_id=$1 AND account_id=$2', [r.code.id, r.applicant.userId])).rows[0].ended_at).toBeNull();
      expect((await bf.db.query("SELECT 1 FROM family_memberships WHERE account_id=$1 AND family_id=$2 AND status='ACTIVE'", [r.applicant.userId, bf.family])).rows).toHaveLength(0);
      const audits = (await bf.db.query("SELECT * FROM audit_outbox WHERE entity_id=$1 AND action='FAMILY_CODE_JOIN_DECLINE_UNDO_AUDIT'", [r.id])).rows;
      expect(audits).toHaveLength(1);
      expect(audits[0].new_value).toMatchObject({ undoneBy: bf.who.Pokowner.userId, hadReason: true });
      expect(JSON.stringify(audits)).not.toContain('Fictional private refusal');
      expect((await bf.db.query("SELECT 1 FROM audit_outbox WHERE entity_id=$1 AND action='FAMILY_CODE_JOIN_DECLINE_UNDONE'", [r.id])).rows).toHaveLength(1);
      // Ended sessions remain ended; a fresh sign-in can read waiting again.
      expect((await bf.call(r.applicant, 'get', '/family-code-join/me')).status).toBe(401);
      const fresh = { token: await bf.f.token(r.applicant.userId) };
      expect((await bf.call(fresh, 'get', '/family-code-join/me')).body.items.some((item: { id: string; status: string }) => item.id === r.id && item.status === 'WAITING')).toBe(true);
    });

    it.each(['UNDO_EXPIRED', 'REQUEST_NOT_DECLINED', 'CODE_CLOSED', 'PLACE_TAKEN', 'HAS_OTHER_REQUEST'])('refuses %s without reopening use', async (errorCode) => {
      const r = await refused();
      if (errorCode === 'UNDO_EXPIRED') await bf.db.query("UPDATE family_code_join_requests SET undo_until=NOW()-INTERVAL '1 second' WHERE id=$1", [r.id]);
      if (errorCode === 'REQUEST_NOT_DECLINED') await bf.db.query("UPDATE family_code_join_requests SET status='WITHDRAWN' WHERE id=$1", [r.id]);
      if (errorCode === 'CODE_CLOSED') await bf.db.query('UPDATE family_codes SET revoked_at=NOW() WHERE id=$1', [r.code.id]);
      if (errorCode === 'PLACE_TAKEN') {
        const other = await newUnlinkedAccount('OtherMadeup');
        await bf.db.transaction(async (tx) => {
          await lockAccountAndPerson(tx, other.userId, r.target);
          await joinAccountToPerson(tx, users, other.userId, { id: r.target, branch_id: bf.branch }, bf.who.Pokowner.userId);
        });
      }
      if (errorCode === 'HAS_OTHER_REQUEST') await bf.db.query(
        `INSERT INTO family_code_join_requests(family_id,code_id,account_id,kind,status,relative_person_id,relation_to_relative,proposed_name,proposed_name_language)
         VALUES($1,$2,$3,'ADD_SELF','WAITING',$4,'SIBLING','Other Madeup','en')`,
        [bf.family, r.code.id, r.applicant.userId, bf.who.Poksis.personId]);
      const response = await bf.call(bf.who.Pokowner, 'post', r.undo);
      expect(response.status).toBe(409); expect(response.body.errorCode).toBe(errorCode);
      expect((await bf.db.query('SELECT ended_at FROM family_code_uses WHERE code_id=$1 AND account_id=$2', [r.code.id, r.applicant.userId])).rows[0].ended_at).not.toBeNull();
    });

    it('lists a refusal for the admin only while it can be undone', async () => {
      const r = await refused();
      const list = async (who: { token: string }, query = '') =>
        (await bf.call(who, 'get', `/family-code-join/admin/families/${bf.family}/requests${query}`)).body.items.map((item: { id: string }) => item.id);
      expect(await list(bf.who.Pokowner)).not.toContain(r.id);
      expect(await list(bf.who.Pokowner, '?refused=true')).toContain(r.id);
      await bf.db.query("UPDATE family_code_join_requests SET undo_until=NOW()-INTERVAL '1 second' WHERE id=$1", [r.id]);
      expect(await list(bf.who.Pokowner, '?refused=true')).not.toContain(r.id);
    });

    it('a code that others filled meanwhile is no obstacle: this use was counted already', async () => {
      const r = await refused();
      await bf.db.query('UPDATE family_codes SET use_count=max_uses WHERE id=$1', [r.code.id]);
      expect((await bf.call(bf.who.Pokowner, 'post', r.undo)).status).toBe(200);
    });

    it('refuses an expired code', async () => {
      const r = await refused();
      await bf.db.query("UPDATE family_codes SET expires_at=NOW()-INTERVAL '1 second' WHERE id=$1", [r.code.id]);
      expect((await bf.call(bf.who.Pokowner, 'post', r.undo)).body.errorCode).toBe('CODE_CLOSED');
    });

    it('another family admin gets not found', async () => {
      const r = await refused();
      const outsiderId = await bf.f.account({}, Role.CENTRAL_ADMIN);
      const outsider = { token: await bf.f.token(outsiderId) };
      expect((await bf.call(outsider, 'post', r.undo)).status).toBe(404);
    });

    it('refuses an account that joined the family meanwhile', async () => {
      const r = await refused('ADD_SELF');
      const place = await bf.person(`Other${randomUUID().replace(/-/g, '')}`);
      await bf.db.transaction(async (tx) => {
        await lockAccountAndPerson(tx, r.applicant.userId, place);
        await joinAccountToPerson(tx, users, r.applicant.userId, { id: place, branch_id: bf.branch }, bf.who.Pokowner.userId);
      });
      expect((await bf.call(bf.who.Pokowner, 'post', r.undo)).body.errorCode).toBe('HAS_OTHER_REQUEST');
    });

    it('two undos: one wins and the other is no longer declined', async () => {
      const r = await refused();
      const results = await Promise.all([bf.call(bf.who.Pokowner, 'post', r.undo), bf.call(bf.who.Pokowner, 'post', r.undo)]);
      expect(results.map((result) => result.status).sort()).toEqual([200, 409]);
      expect(results.find((result) => result.status === 409)?.body.errorCode).toBe('REQUEST_NOT_DECLINED');
    });

    it('a child needs both yeses again', async () => {
      const r = await refused('CLAIM_EXISTING', true);
      expect((await bf.call(bf.who.Pokowner, 'post', r.undo)).status).toBe(200);
      // The admin's earlier yes is forgotten: it counts as a first yes once more.
      const first = await bf.call(bf.who.Pokowner, 'post', r.decide, { decision: 'APPROVE' });
      expect(first.body).toMatchObject({ status: 'WAITING', reviewState: 'ONE_MORE_ADMIN_NEEDED' });
      expect((await bf.call(bf.who.Poksis, 'post', r.decide, { decision: 'APPROVE' })).body.status).toBe('APPROVED');
    });
  });

});
