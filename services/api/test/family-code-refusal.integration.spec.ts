import { INestApplication, ValidationPipe } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import { Test } from '@nestjs/testing';
import { Gender, LivingStatus, PrivacyVisibility, Role } from '@kashyap/contracts';
import { randomUUID } from 'crypto';
import * as request from 'supertest';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { PersonRepository } from '../src/database/repositories/person.repository';
import { SessionRepository } from '../src/database/repositories/session.repository';
import { UserRepository } from '../src/database/repositories/user.repository';
import { getJwtSecret, JWT_ALGORITHM, JWT_AUDIENCE, JWT_ISSUER } from '../src/modules/auth/auth.constants';
import { RedisService } from '../src/redis/redis.service';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

/** SAFE-GAPS #3: a refused newcomer loses family-code name search immediately; a new valid code restores it. */
describe('family code search revoked on newcomer refusal (SAFE-GAPS #3)', () => {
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

  interface Account { id: string; token: string; personId?: string }
  const http = () => request(app.getHttpServer());
  const auth = (a: Account) => `Bearer ${a.token}`;

  const clearTries = async () => {
    const client = redis.getClient();
    if (!client) return;
    const keys = await client.keys('family-code:tries:*');
    if (keys.length) await client.del(...keys);
  };

  async function makeAccount(opts: { role?: Role; dobAd?: string } = {}): Promise<Account> {
    const a = await users.findOrCreateByPhone(`+97798451${String(++phone).padStart(5, '0')}`);
    await users.setPhoneVerified(a.id, true);
    await users.assignRole(a.id, opts.role ?? Role.REGISTERED_USER, opts.role === Role.SUPER_ADMIN ? null : opts.role ? branchId : null);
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
  }

  async function makeLinked(en: string, role: Role = Role.VERIFIED_MEMBER): Promise<Account> {
    const a = await makeAccount({ role, dobAd: '1970-01-01' });
    const p = await persons.createPerson(
      {
        branch_id: branchId, generation: 2, gender: Gender.MALE, living_status: LivingStatus.LIVING,
        birth_date_ad: '1970-01-01', profile_visibility: PrivacyVisibility.VERIFIED_COMMUNITY,
        is_archived: false, is_minor_protected: false, is_claimed: true, claimed_user_id: a.id,
      },
      [{ language: 'en', first_name: en.split(' ')[0], last_name: en.split(' ').slice(1).join(' '), full_name: en, is_primary: true }],
    );
    await db.query('UPDATE user_accounts SET person_id = $1 WHERE id = $2', [p.id, a.id]);
    a.personId = p.id;
    return a;
  }

  const newCode = async (issuer: Account): Promise<{ id: string; code: string }> =>
    (await http().post('/genealogy/family-codes').set('Authorization', auth(issuer)).expect(201)).body;
  const redeem = (a: Account, code: string) =>
    http().post('/genealogy/family-codes/redeem').set('Authorization', auth(a)).set('X-Forwarded-For', '203.0.113.42').send({ code });
  const searchIds = async (a: Account, query: string) =>
    ((await http().get('/genealogy/search').query({ query, limit: 50 }).set('Authorization', auth(a)).expect(200)).body.items as Array<{ id: string }>).map((i) => i.id);

  beforeAll(async () => {
    process.env.NODE_ENV = 'test';
    process.env.MIN_AGE_ENFORCEMENT_ENABLED = 'false';
    process.env.ACCESS_INVITE_HASH_KEY = 'isolated-join-code-refusal-key-0032';
    isoDb = await createDisposableDatabase('family_code_refusal');
    await assertDatabaseIsolation(isoDb.client, isoDb.dbName);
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
    branchId = (await db.query<{ id: string }>(
      "INSERT INTO branches (name_nepali, name_english, code) VALUES ('काल्पनिक', 'Fictional Refusal', $1) RETURNING id",
      ['REF-' + randomUUID().slice(0, 8)],
    )).rows[0].id;
  }, 120_000);

  beforeEach(clearTries);
  afterAll(async () => {
    if (redis?.isReady()) await clearTries();
    if (app) await app.close();
    if (isoDb) await isoDb.drop();
  });

  it('ends family-code search immediately when a newcomer link request is declined; new valid code restores it', async () => {
    const parent = await makeLinked('RefusalTest Parent');
    const newcomer = await makeAccount();
    const oldCode = await newCode(parent);
    await redeem(newcomer, oldCode.code).expect(200);
    expect(await searchIds(newcomer, 'RefusalTest')).toEqual([parent.personId]);

    const req = (await http().post('/genealogy/link-requests')
      .set('Authorization', auth(newcomer)).set('Idempotency-Key', randomUUID())
      .send({ targetPersonId: parent.personId, relation: 'PARENT_OF_ME', parentRole: 'BIOLOGICAL' })
      .expect(201)).body;

    await http().post(`/genealogy/link-requests/${req.id}/decline`)
      .set('Authorization', auth(parent)).set('Idempotency-Key', randomUUID())
      .expect((r) => expect([200, 201]).toContain(r.status));

    // Immediately loses search even though the 14-day code window is untouched.
    expect(await searchIds(newcomer, 'RefusalTest')).toEqual([]);
    // Re-entering the old ended code must not restore access.
    await redeem(newcomer, oldCode.code).expect(404);
    expect(await searchIds(newcomer, 'RefusalTest')).toEqual([]);
    // A new valid code restores search immediately.
    const freshCode = await newCode(parent);
    await redeem(newcomer, freshCode.code).expect(200);
    expect(await searchIds(newcomer, 'RefusalTest')).toEqual([parent.personId]);
  });

  it('ends family-code search immediately when a newcomer claim is rejected at tier 1 or tier 2', async () => {
    const parent = await makeLinked('ClaimRefusal Parent');
    const branchAdmin = await makeLinked('ClaimRefusal Admin', Role.BRANCH_ADMIN);
    const superAdmin = await makeLinked('ClaimRefusal Super', Role.SUPER_ADMIN);

    const candidate1 = await persons.createPerson(
      {
        branch_id: branchId, generation: 3, gender: Gender.FEMALE, living_status: LivingStatus.LIVING,
        birth_date_ad: '1998-01-01', profile_visibility: PrivacyVisibility.VERIFIED_COMMUNITY,
      },
      [{ language: 'en', first_name: 'CandidateOne', last_name: 'Refusal', full_name: 'CandidateOne Refusal', is_primary: true }],
    );
    const newcomer1 = await makeAccount();
    await redeem(newcomer1, (await newCode(parent)).code).expect(200);
    expect(await searchIds(newcomer1, 'ClaimRefusal')).toContain(parent.personId);
    const claim1 = (await db.query<{ id: string }>(
      `INSERT INTO profile_claims (target_person_id, claimant_user_id, relationship_description, status)
       VALUES ($1, $2, 'Fictional claim', 'PENDING_TIER1') RETURNING id`,
      [candidate1.id, newcomer1.id],
    )).rows[0].id;
    await http().post(`/claims/${claim1}/tier1-review`)
      .set('Authorization', auth(branchAdmin))
      .send({ decision: 'REJECTED', notes: 'Fictional tier 1 refusal' })
      .expect((r) => expect([200, 201]).toContain(r.status));
    expect(await searchIds(newcomer1, 'ClaimRefusal')).toEqual([]);

    const newcomer2 = await makeAccount();
    await redeem(newcomer2, (await newCode(parent)).code).expect(200);
    expect(await searchIds(newcomer2, 'ClaimRefusal')).toContain(parent.personId);
    const claim2 = (await db.query<{ id: string }>(
      `INSERT INTO profile_claims (target_person_id, claimant_user_id, relationship_description, status)
       VALUES ($1, $2, 'Fictional claim', 'PENDING_TIER2') RETURNING id`,
      [candidate1.id, newcomer2.id],
    )).rows[0].id;
    await http().post(`/claims/${claim2}/tier2-review`)
      .set('Authorization', auth(superAdmin))
      .send({ decision: 'REJECTED', notes: 'Fictional tier 2 refusal' })
      .expect((r) => expect([200, 201]).toContain(r.status));
    expect(await searchIds(newcomer2, 'ClaimRefusal')).toEqual([]);
  });
});
