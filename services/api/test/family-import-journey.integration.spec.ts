import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import * as request from 'supertest';
import { randomUUID } from 'crypto';
import { Role } from '@kashyap/contracts';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { UserRepository } from '../src/database/repositories/user.repository';
import { SessionRepository } from '../src/database/repositories/session.repository';
import { GenealogyImportService } from '../src/modules/genealogy-import/genealogy-import.service';
import { APP_CONFIG, AppConfig, loadAppConfig } from '../src/platform/config/app-config';
import { getJwtSecret, JWT_ALGORITHM, JWT_AUDIENCE, JWT_ISSUER } from '../src/modules/auth/auth.constants';
import { createDisposableDatabase, DisposableDatabase, assertDatabaseIsolation } from './helpers/disposable-db';

describe('FAMILY-IMPORT journey, email-verified admins, wrong branch, and 200/2000 timing (real PostgreSQL/HTTP)', () => {
  let iso: DisposableDatabase;
  let app: INestApplication;
  let db: DatabaseService;
  let imports: GenealogyImportService;
  let config: AppConfig;
  let branchA: string;
  let branchB: string;
  interface Fixture { id: string; token: string }
  let emailStewardA: Fixture;
  let emailStewardB: Fixture;
  let emailAdmin: Fixture;
  let unverifiedSteward: Fixture;
  let samePersonDual: Fixture;
  const base = '/admin/genealogy-imports';
  const auth = (u: Fixture) => ({ Authorization: `Bearer ${u.token}` });

  const makeFamilyPayload = (datasetKey: string, branchId: string, count: number, offset = 0) => {
    const persons = [];
    const parentLinks = [];
    for (let i = 1; i <= count; i++) {
      const idx = offset + i;
      const gen = i <= 10 ? 1 : i <= 40 ? 2 : i <= 100 ? 3 : 4;
      persons.push({
        sourceId: `R-${idx}`,
        nameNepali: `काल्पनिक परिवार सदस्य ${idx}`,
        nameEnglish: `Fictional Member ${idx}`,
        gender: i % 2 === 0 ? 'FEMALE' : 'MALE',
        livingStatus: gen === 1 ? 'DECEASED' : 'LIVING',
        generation: gen,
        sourceRef: 'SHEET-1',
        consent: gen === 1 ? 'NOT_REQUIRED' : 'GRANTED',
        verification: 'VERIFIED',
        visibility: 'PRIVATE',
      });
      if (i > 10) {
        const parentIdx = offset + ((i - 11) % 10) + 1;
        parentLinks.push({
          sourceId: `PL-${idx}-F`,
          parentSourceId: `R-${parentIdx}`,
          childSourceId: `R-${idx}`,
          type: 'BIOLOGICAL',
          sourceRef: 'SHEET-1',
          verification: 'VERIFIED',
        });
      }
    }
    return {
      schemaVersion: 1,
      datasetKey,
      branchId,
      sourceDescription: 'Fictional family spreadsheet benchmark batch',
      persons,
      parentLinks,
    };
  };

  beforeAll(async () => {
    iso = await createDisposableDatabase('family_import_journey');
    await assertDatabaseIsolation(iso.client, iso.dbName);
    config = { ...loadAppConfig({ NODE_ENV: 'test' } as NodeJS.ProcessEnv), importPromotion: { enabled: true } };
    const module = await Test.createTestingModule({ imports: [AppModule] })
      .overrideProvider(APP_CONFIG)
      .useValue(config)
      .compile();
    app = module.createNestApplication();
    await app.init();
    db = module.get(DatabaseService);
    imports = module.get(GenealogyImportService);
    await assertDatabaseIsolation(db, iso.dbName);

    const users = module.get(UserRepository);
    const sessions = module.get(SessionRepository);
    const jwt = module.get(JwtService);

    branchA = (await db.query("INSERT INTO branches(code,name_nepali,name_english) VALUES('FI_BRANCH_A','काल्पनिक शाखा क','Fictional Branch A') RETURNING id")).rows[0].id;
    branchB = (await db.query("INSERT INTO branches(code,name_nepali,name_english) VALUES('FI_BRANCH_B','काल्पनिक शाखा ख','Fictional Branch B') RETURNING id")).rows[0].id;

    const emailFixture = async (
      email: string,
      verified: boolean,
      roles: Array<[Role, string | null]>,
    ): Promise<Fixture> => {
      const u = (await db.query<{ id: string }>(
        `INSERT INTO user_accounts(is_active,is_phone_verified,is_suspended) VALUES(TRUE,FALSE,FALSE) RETURNING id`,
      )).rows[0];
      if (verified) {
        await db.query(
          `INSERT INTO account_email_identities(user_id,email,verified_at)
           VALUES($1,$2,CURRENT_TIMESTAMP)`,
          [u.id, email.toLowerCase()],
        );
      }
      for (const [role, branch] of roles) await users.assignRole(u.id, role, branch);
      const session = await sessions.createSession({
        userId: u.id,
        refreshTokenHash: randomUUID(),
        devicePlatform: 'WEB',
        ipAddress: '127.0.0.1',
        userAgent: 'family-import-journey',
        expiresAt: new Date(Date.now() + 3600000),
      });
      const token = jwt.sign(
        { sub: u.id, sid: session.id, tokenType: 'access' },
        { secret: getJwtSecret(), issuer: JWT_ISSUER, audience: JWT_AUDIENCE, algorithm: JWT_ALGORITHM },
      );
      return { id: u.id, token };
    };

    emailStewardA = await emailFixture('steward-a@example.test', true, [[Role.BRANCH_ADMIN, branchA]]);
    emailStewardB = await emailFixture('steward-b@example.test', true, [[Role.BRANCH_ADMIN, branchB]]);
    emailAdmin = await emailFixture('admin@example.test', true, [[Role.SUPER_ADMIN, null]]);
    unverifiedSteward = await emailFixture('unverified@example.test', false, [[Role.BRANCH_ADMIN, branchA]]);
    samePersonDual = await emailFixture('dual@example.test', true, [
      [Role.BRANCH_ADMIN, branchA],
      [Role.SUPER_ADMIN, null],
    ]);
  }, 90000);

  afterAll(async () => {
    if (app) await app.close();
    if (iso) await iso.drop();
  });

  it('allows email-verified admins, refuses unverified and wrong-branch actors, refuses self-approval, sends zero notifications, and completes undo', async () => {
    const staged = await imports.stage(emailAdmin.id, makeFamilyPayload('FI_JOURNEY_1', branchA, 5));
    await imports.dryRun(emailAdmin.id, staged.id, {
      sourceHash: staged.sourceHash,
      requestKey: randomUUID(),
      reason: 'Check fictional family before review',
    });

    // Unverified steward (no verified phone or email) is refused.
    await request(app.getHttpServer())
      .post(`${base}/${staged.id}/promotion/review`)
      .set(auth(unverifiedSteward))
      .send({ sourceHash: staged.sourceHash })
      .expect(403);

    // Wrong branch steward (Branch B) is refused for Branch A batch.
    await request(app.getHttpServer())
      .get(`${base}/${staged.id}/promotion`)
      .set(auth(emailStewardB))
      .expect(403);
    await request(app.getHttpServer())
      .post(`${base}/${staged.id}/promotion/review`)
      .set(auth(emailStewardB))
      .send({ sourceHash: staged.sourceHash })
      .expect(403);

    // Email-verified dual-role person sends for approval, then cannot self-approve.
    const selfReview = await request(app.getHttpServer())
      .post(`${base}/${staged.id}/promotion/review`)
      .set(auth(samePersonDual))
      .send({ sourceHash: staged.sourceHash })
      .expect(201);
    expect(selfReview.body.state).toBe('STEWARD_REVIEWED');
    await request(app.getHttpServer())
      .post(`${base}/${staged.id}/promotion/approve`)
      .set(auth(samePersonDual))
      .send({ sourceHash: staged.sourceHash })
      .expect(403);

    // Email-verified Branch A steward re-sends for approval.
    const reviewed = await request(app.getHttpServer())
      .post(`${base}/${staged.id}/promotion/review`)
      .set(auth(emailStewardA))
      .send({ sourceHash: staged.sourceHash })
      .expect(201);
    expect(reviewed.body).toMatchObject({ state: 'STEWARD_REVIEWED', stewardId: emailStewardA.id });

    // A different email-verified Super Admin approves and promotes.
    const approved = await request(app.getHttpServer())
      .post(`${base}/${staged.id}/promotion/approve`)
      .set(auth(emailAdmin))
      .send({ sourceHash: staged.sourceHash })
      .expect(201);
    expect(approved.body).toMatchObject({ state: 'APPROVED', approverId: emailAdmin.id, promotionAllowed: true });

    const notifCounts = async () => ({
      inbox: Number((await db.query('SELECT count(*) FROM notification_inbox')).rows[0].count),
      dispatches: Number((await db.query('SELECT count(*) FROM notification_dispatches')).rows[0].count),
    });
    const notificationsBefore = await notifCounts();
    const promoted = await request(app.getHttpServer())
      .post(`${base}/${staged.id}/promote`)
      .set(auth(emailAdmin))
      .send({ sourceHash: staged.sourceHash })
      .expect(201);
    expect(promoted.body).toMatchObject({ state: 'PROMOTED', createdPersons: 5, createdParentLinks: 0 });
    expect(await notifCounts()).toEqual(notificationsBefore);

    // Audit records never contain names.
    const audits = (await db.query("SELECT new_value FROM audit_outbox WHERE entity_id=$1", [staged.id])).rows;
    expect(JSON.stringify(audits)).not.toContain('काल्पनिक परिवार सदस्य');

    // Undo (rollback) within the 30-day window.
    const undone = await request(app.getHttpServer())
      .post(`${base}/${staged.id}/rollback`)
      .set(auth(emailAdmin))
      .send({ sourceHash: staged.sourceHash, reason: 'Fictional undo after full check' })
      .expect(201);
    expect(undone.body).toMatchObject({ state: 'ROLLED_BACK', archivedPersons: 5, removedParentLinks: 0 });
  });

  it('measures local timing to add 200 and 2,000 made-up people through the full pipeline', async () => {
    const runBatch = async (datasetKey: string, count: number, offset: number) => {
      const staged = await imports.stage(emailAdmin.id, makeFamilyPayload(datasetKey, branchA, count, offset));
      await imports.dryRun(emailAdmin.id, staged.id, {
        sourceHash: staged.sourceHash,
        requestKey: randomUUID(),
        reason: 'Benchmark check before promotion',
      });
      await request(app.getHttpServer())
        .post(`${base}/${staged.id}/promotion/review`)
        .set(auth(emailStewardA))
        .send({ sourceHash: staged.sourceHash })
        .expect(201);
      await request(app.getHttpServer())
        .post(`${base}/${staged.id}/promotion/approve`)
        .set(auth(emailAdmin))
        .send({ sourceHash: staged.sourceHash })
        .expect(201);
      const promoted = await request(app.getHttpServer())
        .post(`${base}/${staged.id}/promote`)
        .set(auth(emailAdmin))
        .send({ sourceHash: staged.sourceHash })
        .expect(201);
      return { staged, promoted: promoted.body };
    };

    const t200Start = Date.now();
    const res200 = await runBatch('BENCH_200', 200, 1000);
    const t200Ms = Date.now() - t200Start;
    expect(res200.promoted).toMatchObject({ state: 'PROMOTED', createdPersons: 200, createdParentLinks: 190 });

    const t2000Start = Date.now();
    let totalCreated = 0;
    let totalLinks = 0;
    for (let i = 0; i < 10; i++) {
      const r = await runBatch(`BENCH_2000_P${i + 1}`, 200, 2000 + i * 200);
      totalCreated += r.promoted.createdPersons;
      totalLinks += r.promoted.createdParentLinks;
    }
    const t2000Ms = Date.now() - t2000Start;
    expect(totalCreated).toBe(2000);
    expect(totalLinks).toBe(1900);

    // eslint-disable-next-line no-console
    console.log(
      `[FAMILY-IMPORT BENCH] 200 people (1 batch, 190 links): ${t200Ms} ms | 2,000 people (10 batches, 1,900 links): ${t2000Ms} ms`,
    );
  }, 180000);
});
