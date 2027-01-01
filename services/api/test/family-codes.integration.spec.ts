import { INestApplication, ValidationPipe } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import { Test } from '@nestjs/testing';
import { Gender, LivingStatus, PrivacyVisibility, Role } from '@kashyap/contracts';
import { randomUUID } from 'crypto';
import { readFileSync, readdirSync } from 'fs';
import * as path from 'path';
import * as request from 'supertest';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { PersonRepository } from '../src/database/repositories/person.repository';
import { SessionRepository } from '../src/database/repositories/session.repository';
import { UserRepository } from '../src/database/repositories/user.repository';
import { getJwtSecret, JWT_ALGORITHM, JWT_AUDIENCE, JWT_ISSUER } from '../src/modules/auth/auth.constants';
import { RedisService } from '../src/redis/redis.service';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

/** JOIN-CODE: a relative's family code lets a new member find and ask about the family. Fictional data only. */
describe('family codes (integration)', () => {
  let isoDb: DisposableDatabase;
  let app: INestApplication;
  let db: DatabaseService;
  let jwt: JwtService;
  let sessions: SessionRepository;
  let users: UserRepository;
  let persons: PersonRepository;
  let redis: RedisService;
  let branchId: string;
  let phone = 0;

  const http = () => request(app.getHttpServer());

  interface Account { id: string; token: string; personId?: string }

  const account = async (opts: { dobAd?: string; role?: Role } = {}): Promise<Account> => {
    const a = await users.findOrCreateByPhone(`+97798450${String(++phone).padStart(5, '0')}`);
    await users.setPhoneVerified(a.id, true);
    await users.assignRole(a.id, opts.role ?? Role.REGISTERED_USER, opts.role ? branchId : null);
    await db.query('UPDATE user_accounts SET unlinked_profile = $1 WHERE id = $2', [
      JSON.stringify({ personalProfile: { fullName: 'Fictional Newcomer', nameLanguage: 'en', birthDate: { calendar: 'AD', value: opts.dobAd ?? '2000-01-01' } } }),
      a.id,
    ]);
    const session = await sessions.createSession({
      userId: a.id, refreshTokenHash: randomUUID(), devicePlatform: 'web', ipAddress: '127.0.0.1',
      expiresAt: new Date(Date.now() + 3600_000),
    });
    const token = jwt.sign({ sub: a.id, sid: session.id, tokenType: 'access' },
      { secret: getJwtSecret(), issuer: JWT_ISSUER, audience: JWT_AUDIENCE, algorithm: JWT_ALGORITHM, expiresIn: '15m' });
    return { id: a.id, token };
  };

  interface PersonOpts {
    visibility?: PrivacyVisibility; birthDateAd?: string; birthYearBs?: number; living?: LivingStatus;
    archived?: boolean; minorProtected?: boolean; claimedBy?: string; parent?: string; ne?: string; englishPrimary?: boolean;
  }

  const person = async (en: string, opts: PersonOpts = {}): Promise<string> => {
    const name = (language: 'en' | 'ne', full: string, primary: boolean) =>
      ({ language, first_name: full.split(' ')[0], last_name: full.split(' ').slice(1).join(' '), full_name: full, is_primary: primary });
    const p = await persons.createPerson(
      {
        branch_id: branchId, generation: 3, gender: Gender.MALE, living_status: opts.living ?? LivingStatus.LIVING,
        birth_date_ad: opts.birthDateAd, birth_year_bs: opts.birthYearBs,
        profile_visibility: opts.visibility ?? PrivacyVisibility.VERIFIED_COMMUNITY,
        is_archived: opts.archived ?? false, is_minor_protected: opts.minorProtected ?? false,
        is_claimed: Boolean(opts.claimedBy), claimed_user_id: opts.claimedBy,
      },
      [name('ne', opts.ne ?? `${en} नेपाली`, true), name('en', en, opts.englishPrimary ?? true)],
    );
    if (opts.claimedBy) await db.query('UPDATE user_accounts SET person_id = $1 WHERE id = $2', [p.id, opts.claimedBy]);
    if (opts.parent) {
      await db.query(`INSERT INTO parent_links (parent_id, child_id, confidence) VALUES ($1, $2, 'VERIFIED')`, [opts.parent, p.id]);
    }
    return p.id;
  };

  const linkedMember = async (en: string, opts: PersonOpts & { dobAd?: string } = {}): Promise<Account> => {
    const a = await account({ role: Role.VERIFIED_MEMBER, dobAd: opts.dobAd ?? '1970-01-01' });
    a.personId = await person(en, { birthDateAd: opts.dobAd ?? '1970-01-01', ...opts, claimedBy: a.id });
    return a;
  };

  const auth = (a: Account) => `Bearer ${a.token}`;
  const create = (a: Account) => http().post('/genealogy/family-codes').set('Authorization', auth(a));
  const redeem = (a: Account, code: string, ip = '203.0.113.1') =>
    http().post('/genealogy/family-codes/redeem').set('Authorization', auth(a)).set('X-Forwarded-For', ip).send({ code });
  const search = async (a: Account, query: string, extra: Record<string, unknown> = {}) =>
    (await http().get('/genealogy/search').query({ query, ...extra }).set('Authorization', auth(a)).expect(200)).body as {
      total: number; hasMore: boolean;
      items: Array<{ id: string; primaryNameEnglish: string; primaryNameNepali: string; birthYearBs?: number }>;
    };
  const found = async (a: Account, query: string) => (await search(a, query, { limit: 100 })).items.map((i) => i.id);
  const propose = (a: Account, targetPersonId: string) =>
    http().post('/genealogy/link-requests').set('Authorization', auth(a)).set('Idempotency-Key', randomUUID())
      .send({ targetPersonId, relation: 'PARENT_OF_ME', parentRole: 'BIOLOGICAL' });
  const newCode = async (a: Account): Promise<{ id: string; code: string }> => (await create(a).expect(201)).body;
  const clearTries = async () => {
    const client = redis.getClient()!;
    const keys = await client.keys('family-code:tries:*');
    if (keys.length) await client.del(...keys);
  };

  let father: Account;

  beforeAll(async () => {
    process.env.NODE_ENV = 'test';
    process.env.MIN_AGE_ENFORCEMENT_ENABLED = 'false';
    process.env.ACCESS_INVITE_HASH_KEY = 'isolated-join-code-invite-key-0032';
    isoDb = await createDisposableDatabase('family_codes');
    await assertDatabaseIsolation(isoDb.client, isoDb.dbName);
    // Roll back the empty schema before jobs/fixtures create retained evidence.
    const dir = path.resolve(__dirname, '../../../database/migrations');
    const later = readdirSync(dir).filter(name => /^\d+.*\.sql$/.test(name)
      && !name.endsWith('.down.sql') && Number(name.slice(0, 3)) >= 116).sort();
    const apply = (name: string) => isoDb.client.query(readFileSync(path.join(dir, name), 'utf8'));
    for (const name of [...later].reverse()) await apply(name.replace(/\.sql$/, '.down.sql'));
    for (const name of later) await apply(name);

    const moduleRef = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = moduleRef.createNestApplication();
    app.useGlobalPipes(new ValidationPipe({ whitelist: true, transform: true }));
    app.getHttpAdapter().getInstance().set('trust proxy', 1);
    await app.listen(0);
    db = moduleRef.get(DatabaseService);
    jwt = moduleRef.get(JwtService);
    sessions = moduleRef.get(SessionRepository);
    users = moduleRef.get(UserRepository);
    persons = moduleRef.get(PersonRepository);
    redis = moduleRef.get(RedisService);
    await assertDatabaseIsolation(db, isoDb.dbName);
    branchId = (await db.query<{ id: string }>(
      `INSERT INTO branches (name_nepali, name_english, code) VALUES ('कास्की (काल्पनिक)', 'Kaski (Fictional)', $1) RETURNING id`,
      ['KSK-' + randomUUID().slice(0, 8)],
    )).rows[0].id;
    // The English name is not the primary one here: search must still show it.
    father = await linkedMember('Devendra Testbahadur', { ne: 'देवेन्द्र परीक्षण', birthYearBs: 2027, englishPrimary: false });
  }, 120_000);

  beforeEach(clearTries);

  afterAll(async () => {
    try {
      try { if (redis?.isReady()) await clearTries(); }
      finally { if (app) await app.close(); }
    } finally { if (isoDb) await isoDb.drop(); }
  });

  it('lets a new member with a code find the father by either name and ask to be linked', async () => {
    const child = await account();
    expect(await found(child, 'Devendra')).toEqual([]);

    const made = await newCode(father);
    expect(made.code).toMatch(/^[2-9A-HJ-NP-Z]{4}-[2-9A-HJ-NP-Z]{4}$/);
    await redeem(child, ` ${made.code.toLowerCase().replace('-', ' ')} `).expect(200, { redeemed: true });
    await redeem(child, made.code).expect(200);

    const english = await search(child, 'Devendra');
    expect(english.total).toBe(1);
    expect(english.items[0]).toMatchObject({ id: father.personId, primaryNameEnglish: 'Devendra Testbahadur', primaryNameNepali: 'देवेन्द्र परीक्षण' });
    expect(english.items[0].birthYearBs).toBeUndefined();
    expect(await found(child, 'देवेन्द्र')).toEqual([father.personId]);
    await propose(child, father.personId!).expect(201);

    // The code is nowhere in the database, only its digest, and audit rows do not carry it.
    const bare = made.code.replace('-', '');
    const stored = await db.query<{ dump: string }>(
      `SELECT concat((SELECT json_agg(c) FROM family_codes c), (SELECT json_agg(u) FROM family_code_uses u),
                     (SELECT json_agg(a) FROM audit_outbox a)) AS dump`);
    expect(stored.rows[0].dump).not.toContain(bare);
    expect(stored.rows[0].dump).not.toContain(made.code);
    for (const action of ['FAMILY_CODE_CREATED', 'FAMILY_CODE_REDEEMED']) expect(stored.rows[0].dump).toContain(action);
    const mine = (await http().get('/genealogy/family-codes/mine').set('Authorization', auth(father)).expect(200)).body;
    expect(mine.items[0]).toEqual({ id: made.id, createdAt: expect.any(String), expiresAt: expect.any(String), useCount: 1, maxUses: 20 });
    expect(Date.parse(mine.items[0].expiresAt) - Date.parse(mine.items[0].createdAt)).toBe(14 * 86_400_000);
  });

  it('shows a stranger without a code nobody, even with a code on another account', async () => {
    const stranger = await account();
    expect(await found(stranger, 'Devendra')).toEqual([]);
    expect(await found(stranger, 'देवेन्द्र')).toEqual([]);
    const res = await propose(stranger, father.personId!);
    expect(res.status).toBe(404);
  });

  it('never lists hidden, minor, dead, archived or distant records, in items or counts', async () => {
    const root = await linkedMember('Zuniga Root');
    const rel = (label: string, opts: PersonOpts) => person(`Zuniga ${label}`, { parent: root.personId, birthDateAd: '1980-01-01', ...opts });
    const shown = [root.personId!, await rel('Community', {}), await rel('Public', { visibility: PrivacyVisibility.PUBLIC }),
      await rel('ElderNoDate', { birthDateAd: undefined }), await rel('ElderYear', { birthDateAd: undefined, birthYearBs: 2030 })];
    const minorAccount = await account({ dobAd: new Date(Date.now() - 10 * 365 * 86_400_000).toISOString().slice(0, 10) });
    const hidden = [
      await rel('Private', { visibility: PrivacyVisibility.PRIVATE }),
      await rel('Immediate', { visibility: PrivacyVisibility.IMMEDIATE_FAMILY }),
      await rel('Relatives', { visibility: PrivacyVisibility.RELATIVES }),
      await rel('Protected', { minorProtected: true }),
      await rel('ChildByDate', { birthDateAd: new Date(Date.now() - 17 * 365 * 86_400_000).toISOString().slice(0, 10) }),
      await rel('ChildByYear', { birthDateAd: undefined, birthYearBs: new Date().getFullYear() + 56 - 10 }),
      await rel('ChildAccount', { birthDateAd: undefined, claimedBy: minorAccount.id }),
      await rel('Dead', { living: LivingStatus.DECEASED }),
      await rel('Archived', { archived: true }),
    ];
    let prev = root.personId!;
    for (let hop = 1; hop <= 7; hop++) prev = await person(`Zuniga Hop${hop}`, { parent: prev, birthDateAd: '1970-01-01' });
    hidden.push(prev);
    const unrelated = await person('Zuniga Unrelated', { birthDateAd: '1970-01-01' });
    hidden.push(unrelated);

    const child = await account();
    await redeem(child, (await newCode(root)).code).expect(200);
    const all = await search(child, 'Zuniga', { limit: 100 });
    const ids = all.items.map((i) => i.id);
    expect(ids).toEqual(expect.arrayContaining(shown));
    expect(ids.filter((id) => hidden.includes(id))).toEqual([]);
    expect(all.total).toBe(shown.length + 6); // and hops 1 to 6
    expect(all.items.filter((i) => i.birthYearBs !== undefined)).toEqual([]);
    const paged: string[] = [];
    for (let page = 1; ; page++) {
      const res = await search(child, 'Zuniga', { limit: 4, page });
      paged.push(...res.items.map((i) => i.id));
      expect(res.total).toBe(all.total);
      if (!res.hasMore) break;
    }
    expect(paged.sort()).toEqual([...ids].sort());
    // Village and birth place are not names: they cannot be used to pick these people out.
    await db.query(`UPDATE persons SET mool_ghar = 'Quillvillage', birth_place = 'Quillhospital' WHERE id = ANY($1)`, [shown]);
    for (const query of ['Quillvillage', 'Quillhospital']) {
      expect((await found(child, query)).filter((id) => id !== shown[2] && shown.includes(id))).toEqual([]);
    }
    // Without a real name the family cannot be listed.
    for (const query of ['', 'Z', ' z ', 'z%', '__']) {
      // shown[2] is PUBLIC: anyone signed in sees it anyway.
      expect((await found(child, query)).filter((id) => ids.includes(id) && id !== shown[2])).toEqual([]);
    }
    // A linked member's own search is unchanged.
    expect((await search(root, 'Zuniga', { limit: 100 })).total).toBeGreaterThan(all.total);
  });

  it('answers wrong, unknown, expired, cancelled, used-up and dead-issuer codes identically', async () => {
    const seeker = await account();
    const bodies: unknown[] = [];
    const fail = async (code: string) => {
      const res = await redeem(seeker, code).expect(404);
      bodies.push(res.body.message ?? res.body);
      expect(res.body.errorCode ?? res.body.code).toBe('FAMILY_CODE_INVALID');
    };
    await fail('nonsense');
    await fail('2222-2222');
    const issuer = await linkedMember('Qadira Issuer');
    const expired = await newCode(issuer);
    await db.query(`UPDATE family_codes SET created_at = now() - interval '15 days', expires_at = now() - interval '1 day' WHERE id = $1`, [expired.id]);
    await fail(expired.code);
    const revoked = await newCode(issuer);
    await http().post(`/genealogy/family-codes/${revoked.id}/revoke`).set('Authorization', auth(father)).expect(404);
    await http().post(`/genealogy/family-codes/${revoked.id}/revoke`).set('Authorization', auth(issuer)).expect(200);
    await fail(revoked.code);
    const full = await newCode(issuer);
    await db.query('UPDATE family_codes SET use_count = max_uses WHERE id = $1', [full.id]);
    await fail(full.code);
    const suspendedCode = await newCode(issuer);
    await db.query('UPDATE user_accounts SET is_suspended = TRUE WHERE id = $1', [issuer.id]);
    await fail(suspendedCode.code);
    await db.query('UPDATE user_accounts SET is_suspended = FALSE, person_id = NULL WHERE id = $1', [issuer.id]);
    await fail(suspendedCode.code);
    expect(new Set(bodies.map((b) => JSON.stringify(b))).size).toBe(1);
  });

  it('stops a redeemed code working when it is cancelled, the issuer is suspended or gone, or 14 days pass', async () => {
    const issuer = await linkedMember('Wenona Issuer');
    const made = await newCode(issuer);
    const child = await account();
    await redeem(child, made.code).expect(200);
    const sees = async () => (await found(child, 'Wenona')).length === 1;
    const gone = async () => {
      expect(await sees()).toBe(false);
      await propose(child, issuer.personId!).expect(404);
    };
    expect(await sees()).toBe(true);
    await db.query('UPDATE user_accounts SET is_suspended = TRUE WHERE id = $1', [issuer.id]);
    await gone();
    await db.query('UPDATE user_accounts SET is_suspended = FALSE, deleted_at = now() WHERE id = $1', [issuer.id]);
    await gone();
    await db.query('UPDATE user_accounts SET deleted_at = NULL, person_id = NULL WHERE id = $1', [issuer.id]);
    await gone();
    await db.query('UPDATE user_accounts SET person_id = $2 WHERE id = $1', [issuer.id, issuer.personId]);
    expect(await sees()).toBe(true);
    await db.query(`UPDATE family_code_uses SET used_at = now() - interval '15 days' WHERE account_id = $1`, [child.id]);
    await gone();
    await db.query(`UPDATE family_code_uses SET used_at = now() WHERE account_id = $1`, [child.id]);
    await http().post(`/genealogy/family-codes/${made.id}/revoke`).set('Authorization', auth(issuer)).expect(200);
    await gone();
  });

  it('takes the newest inviter, and keeps an access invite working as before', async () => {
    const first = await linkedMember('Ysolde First');
    const second = await linkedMember('Ysolde Second');
    const child = await account();
    await db.query(
      `INSERT INTO access_invites (destination_hash, destination_hint, channel, issuer_kind, issuer_account_id, issuer_person_id, status, expires_at, used_by, used_at)
       VALUES ($1, '+977****', 'sms', 'member', $2, $3, 'used', now() + interval '10 days', $4, now() - interval '1 hour')`,
      ['b'.repeat(64), first.id, first.personId, child.id]);
    await propose(child, first.personId!).expect(201);
    await redeem(child, (await newCode(second)).code).expect(200);
    expect(await found(child, 'Ysolde')).toEqual([second.personId]);
  });

  it('lets exactly 20 accounts use one code, even all at once', async () => {
    const made = await newCode(father);
    const many: Account[] = [];
    for (let i = 0; i < 24; i++) many.push(await account());
    const results = await Promise.all(many.map((a, i) => redeem(a, made.code, `198.51.100.${i + 1}`)));
    expect(results.filter((r) => r.status === 200)).toHaveLength(20);
    expect(results.filter((r) => r.status === 404)).toHaveLength(4);
    const row = await db.query<{ use_count: number; n: number }>(
      `SELECT use_count, (SELECT count(*)::int FROM family_code_uses WHERE code_id = c.id) AS n FROM family_codes c WHERE id = $1`, [made.id]);
    expect(row.rows[0]).toEqual({ use_count: 20, n: 20 });
    // The issuer is told the limit, so a full code can be seen as full.
    expect(made).toMatchObject({ useCount: 0, maxUses: 20 });
    const mine = (await http().get('/genealogy/family-codes/mine').set('Authorization', auth(father)).expect(200)).body;
    expect(mine.items.find((item: { id: string }) => item.id === made.id)).toMatchObject({ useCount: 20, maxUses: 20 });
  });

  it('allows 10 wrong tries an hour per account and per address, also in parallel', async () => {
    const made = await newCode(father);
    const guesser = await account();
    const results = await Promise.all(Array.from({ length: 25 }, (_, i) => redeem(guesser, '3333-3333', `192.0.2.${i + 1}`)));
    expect(results.filter((r) => r.status === 404)).toHaveLength(10);
    expect(results.filter((r) => r.status === 429)).toHaveLength(15);
    const blocked = await redeem(guesser, made.code, '192.0.2.200').expect(429);
    expect(Number(blocked.headers['retry-after'])).toBeGreaterThan(0);

    for (let i = 0; i < 10; i++) await redeem(await account(), '4444-4444', '192.0.2.250').expect(404);
    await redeem(await account(), made.code, '192.0.2.250').expect(429);

    // Right codes are not counted.
    const child = await account();
    for (let i = 0; i < 12; i++) await redeem(child, made.code, '192.0.2.251').expect(200);
  });

  it('opens to a member of another tree exactly what a newcomer sees, and a link request both must accept', async () => {
    const granny = await linkedMember('Yonder Granny');
    const mum = await linkedMember('Yonder Mum', { parent: granny.personId });
    const hidden = [
      await person('Yonder Closed', { parent: granny.personId, visibility: PrivacyVisibility.IMMEDIATE_FAMILY }),
      await person('Yonder Kid', { parent: mum.personId, birthDateAd: '2020-01-01' }),
      await person('Yonder Gone', { parent: granny.personId, living: LivingStatus.DECEASED }),
    ];
    const shown = [granny.personId!, mum.personId!].sort();
    const own = await linkedMember('Quarry Uncle');
    const me = await linkedMember('Quarry Member', { dobAd: '1995-01-01', parent: await person('Quarry Elder', { parent: own.personId }) });

    // Without a code: nobody by name, and the same refusal as for an id nobody has.
    const plain = (body: object) => JSON.stringify(body).replace(/"(requestId|timestamp|path)":"[^"]*"/g, '');
    expect(await found(me, 'Yonder')).toEqual([]);
    const refused = await propose(me, mum.personId!).expect(404);
    expect(plain(refused.body)).toBe(plain((await propose(me, randomUUID()).expect(404)).body));
    // An access invite used long ago opens nothing for a member.
    await db.query(
      `INSERT INTO access_invites (destination_hash, destination_hint, channel, issuer_kind, issuer_account_id, issuer_person_id, status, expires_at, used_by, used_at)
       VALUES ('fictional-hash-of-a-member', 'f***@example.org', 'email', 'member', $1, $2, 'used', now() + interval '1 day', $3, now())`,
      [mum.id, mum.personId, me.id]);
    expect(await found(me, 'Yonder')).toEqual([]);

    const made = await newCode(mum);
    const newcomer = await account();
    await redeem(newcomer, made.code).expect(200);
    await redeem(me, made.code).expect(200);
    const mine = await search(me, 'Yonder', { limit: 100 });
    expect(mine).toEqual(await search(newcomer, 'Yonder', { limit: 100 }));
    expect(mine.items.map((i) => i.id).sort()).toEqual(shown);
    expect(mine.items.every((i) => i.birthYearBs === undefined && (i as { askOnly?: boolean }).askOnly)).toBe(true);
    for (const id of [...shown, ...hidden]) await http().get(`/genealogy/people/${id}`).set('Authorization', auth(me)).expect(404);
    for (const id of hidden) await propose(me, id).expect(404);
    for (const query of ['', 'Y', 'z%']) expect((await found(me, query)).filter((id) => shown.includes(id))).toEqual([]);

    // Asking is not enough: nothing is joined before the other side agrees.
    const asked = await propose(me, mum.personId!).expect(201);
    expect((await db.query('SELECT 1 FROM parent_links WHERE parent_id = $1 AND child_id = $2', [mum.personId, me.personId])).rows).toEqual([]);
    expect(asked.body.status).not.toBe('committed');

    // Cancelled: closed again at once.
    await http().post(`/genealogy/family-codes/${made.id}/revoke`).set('Authorization', auth(mum)).expect((r) => expect([200, 201]).toContain(r.status));
    expect(await found(me, 'Yonder')).toEqual([]);
  });

  it('a code used before joining the tree ends on joining, one\'s own code opens nothing, and wrong tries count alike', async () => {
    const issuer = await linkedMember('Wander Issuer');
    const made = await newCode(issuer);
    const child = await account();
    await redeem(child, made.code).expect(200);
    expect(await found(child, 'Wander')).toEqual([issuer.personId]);
    child.personId = await person('Quarry Joined', { claimedBy: child.id });
    expect(await found(child, 'Wander')).toEqual([]);
    await redeem(child, made.code).expect(200);
    expect(await found(child, 'Wander')).toEqual([issuer.personId]);
    expect((await db.query('SELECT use_count FROM family_codes WHERE id = $1', [made.id])).rows[0].use_count).toBe(1);

    expect((await redeem(issuer, made.code).expect(404)).body.errorCode).toBe('FAMILY_CODE_INVALID');
    const guesser = await linkedMember('Quarry Guesser');
    for (let i = 0; i < 10; i++) await redeem(guesser, '5555-5555', `198.51.100.${i + 1}`).expect(404);
    await redeem(guesser, made.code, '198.51.100.99').expect(429);
  });

  it('refuses creating by anyone not a linked adult member, and everything without signing in', async () => {
    const made = await newCode(father);
    await create(await account()).expect(403);
    await create(await account({ role: Role.VERIFIED_MEMBER })).expect(403);
    const young = await linkedMember('Xeno Young', { dobAd: new Date(Date.now() - 15 * 365 * 86_400_000).toISOString().slice(0, 10) });
    await create(young).expect(403);
    await http().post('/genealogy/family-codes').expect(401);
    await http().post('/genealogy/family-codes/redeem').send({ code: made.code }).expect(401);
  });

  it('keeps at most 10 live codes and 20 new codes a day for one person', async () => {
    const issuer = await linkedMember('Vesta Issuer');
    const made = await Promise.all(Array.from({ length: 14 }, () => create(issuer)));
    expect(made.filter((r) => r.status === 201)).toHaveLength(10);
    expect(made.filter((r) => r.status === 409)).toHaveLength(4);
    await db.query('UPDATE family_codes SET revoked_at = now() WHERE issuer_person_id = $1', [issuer.personId]);
    for (let i = 0; i < 10; i++) await create(issuer).expect(201);
    await db.query('UPDATE family_codes SET revoked_at = now() WHERE issuer_person_id = $1', [issuer.personId]);
    await create(issuer).expect(429);
  });

  it('rolls back and applies again', async () => {
    // beforeAll replayed all later migrations in order; exercise current sign-in too.
    await create(father).expect(201);
  });
});
