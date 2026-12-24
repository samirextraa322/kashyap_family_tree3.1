import { INestApplication } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import { Test } from '@nestjs/testing';
import { Role } from '@kashyap/contracts';
import { randomUUID } from 'crypto';
import * as request from 'supertest';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { SessionRepository } from '../src/database/repositories/session.repository';
import { UserRepository } from '../src/database/repositories/user.repository';
import { getJwtSecret, JWT_ALGORITHM, JWT_AUDIENCE, JWT_ISSUER } from '../src/modules/auth/auth.constants';
import { GenealogyImportService } from '../src/modules/genealogy-import/genealogy-import.service';
import { APP_CONFIG, AppConfig, loadAppConfig } from '../src/platform/config/app-config';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

/** SAFE-GAPS #4: an undone import can be re-imported as a new batch; undone batch stays in history; concurrent uploads yield one batch. */
describe('Re-importing an undone import batch (SAFE-GAPS #4)', () => {
  let iso: DisposableDatabase;
  let app: INestApplication;
  let db: DatabaseService;
  let imports: GenealogyImportService;
  let config: AppConfig;
  let branchId: string;
  let admin: { id: string; token: string };
  let steward: { id: string; token: string };
  const base = '/admin/genealogy-imports';
  const auth = (u: { token: string }) => ({ Authorization: `Bearer ${u.token}` });

  const makePayload = () => ({
    schemaVersion: 1,
    datasetKey: 'REIMPORT_TEST',
    branchId,
    sourceDescription: 'Fictional re-import test batch payload',
    persons: [
      { sourceId: 'P1', nameNepali: 'काल्पनिक पुनः आयात', gender: 'MALE', livingStatus: 'LIVING', generation: 1, sourceRef: 'SRC-1', consent: 'GRANTED', verification: 'VERIFIED', visibility: 'PRIVATE' },
    ],
    parentLinks: [],
  });

  beforeAll(async () => {
    iso = await createDisposableDatabase('import_reimport_undone');
    await assertDatabaseIsolation(iso.client, iso.dbName);
    config = { ...loadAppConfig({ NODE_ENV: 'test' } as NodeJS.ProcessEnv), importPromotion: { enabled: true } };
    const mod = await Test.createTestingModule({ imports: [AppModule] }).overrideProvider(APP_CONFIG).useValue(config).compile();
    app = mod.createNestApplication();
    await app.init();
    db = mod.get(DatabaseService);
    imports = mod.get(GenealogyImportService);
    const users = mod.get(UserRepository);
    const fixture = async (phone: string, roles: Array<[Role, string | null]>) => {
      const u = await users.findOrCreateByPhone(phone);
      await users.setPhoneVerified(u.id, true);
      for (const [role, branch] of roles) await users.assignRole(u.id, role, branch);
      const session = await mod.get(SessionRepository).createSession({
        userId: u.id, refreshTokenHash: randomUUID(), devicePlatform: 'WEB', ipAddress: '127.0.0.1',
        userAgent: 'reimport-fixture', expiresAt: new Date(Date.now() + 3600_000),
      });
      const token = mod.get(JwtService).sign(
        { sub: u.id, sid: session.id, tokenType: 'access' },
        { secret: getJwtSecret(), issuer: JWT_ISSUER, audience: JWT_AUDIENCE, algorithm: JWT_ALGORITHM },
      );
      return { id: u.id, token };
    };
    branchId = (await db.query("INSERT INTO branches(code, name_nepali, name_english) VALUES('REIMP', 'परीक्षण', 'Fictional reimport') RETURNING id")).rows[0].id;
    admin = await fixture('+9779847999101', [[Role.SUPER_ADMIN, null]]);
    steward = await fixture('+9779847999102', [[Role.BRANCH_ADMIN, branchId]]);
  }, 90000);

  afterAll(async () => {
    if (app) await app.close();
    if (iso) await iso.drop();
  });

  it('creates a new batch after rollback, leaves the undone batch in history, and deduplicates concurrent uploads', async () => {
    const payload = makePayload();
    const first = (await Promise.all([
      request(app.getHttpServer()).post(base).set(auth(admin)).send(payload).expect(201),
      request(app.getHttpServer()).post(base).set(auth(admin)).send(payload).expect(201),
    ])).map((r) => r.body);
    expect(first[0].id).toBe(first[1].id);
    const batch1 = first[0];

    await imports.dryRun(admin.id, batch1.id, { sourceHash: batch1.sourceHash, requestKey: randomUUID(), reason: 'Fictional dry run before promotion' });
    await request(app.getHttpServer()).post(`${base}/${batch1.id}/promotion/review`).set(auth(steward)).send({ sourceHash: batch1.sourceHash }).expect(201);
    await request(app.getHttpServer()).post(`${base}/${batch1.id}/promotion/approve`).set(auth(admin)).send({ sourceHash: batch1.sourceHash }).expect(201);
    await request(app.getHttpServer()).post(`${base}/${batch1.id}/promote`).set(auth(admin)).send({ sourceHash: batch1.sourceHash }).expect(201);
    await request(app.getHttpServer()).post(`${base}/${batch1.id}/rollback`).set(auth(admin)).send({ sourceHash: batch1.sourceHash, reason: 'Fictional rollback to re-import' }).expect(201);

    // Upload the exact same file concurrently again: must create EXACTLY ONE new batch distinct from batch1.
    const second = (await Promise.all([
      request(app.getHttpServer()).post(base).set(auth(admin)).send(payload).expect(201),
      request(app.getHttpServer()).post(base).set(auth(admin)).send(payload).expect(201),
    ])).map((r) => r.body);
    expect(second[0].id).toBe(second[1].id);
    const batch2 = second[0];
    expect(batch2.id).not.toBe(batch1.id);
    expect(batch2.sourceHash).toBe(batch1.sourceHash);

    // The undone batch remains in history as ROLLED_BACK.
    const total = Number((await db.query('SELECT count(*) FROM genealogy_import_batches WHERE dataset_key = $1', [payload.datasetKey])).rows[0].count);
    expect(total).toBe(2);
    const promo1 = (await db.query('SELECT state FROM genealogy_import_promotions WHERE batch_id = $1', [batch1.id])).rows[0];
    expect(promo1.state).toBe('ROLLED_BACK');

    // Dry run on batch2 passes cleanly (undone batch1 does not raise peer conflict issues).
    const run2 = await imports.dryRun(admin.id, batch2.id, { sourceHash: batch2.sourceHash, requestKey: randomUUID(), reason: 'Fictional dry run after re-import' });
    expect(run2.report.issues.filter((i) => i.code.startsWith('CROSS_BATCH_'))).toEqual([]);
  });
});
