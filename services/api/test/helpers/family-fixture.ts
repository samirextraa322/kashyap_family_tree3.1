import { APP_CONFIG, AppConfig } from '../../src/platform/config/app-config';
import { SeveralBackfillService } from '../../src/database/several-backfill.service';
import { Test, TestingModule } from '@nestjs/testing';
import { JwtService } from '@nestjs/jwt';
import { Role } from '@kashyap/contracts';
import { randomUUID } from 'crypto';
import { AppModule } from '../../src/app.module';
import { DatabaseService } from '../../src/database/database.service';
import { SessionRepository } from '../../src/database/repositories/session.repository';
import { getJwtSecret, JWT_ALGORITHM, JWT_AUDIENCE, JWT_ISSUER } from '../../src/modules/auth/auth.constants';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './disposable-db';

/** Fictional members and relatives for the family tree tests. */
export interface Member {
  userId: string;
  personId: string;
}

/** Runs the real backfill runner to completion on a disposable test database without bypassing product code. */
export async function completeSeveralBackfills(
  db: DatabaseService,
  config: AppConfig,
  appBackfills: SeveralBackfillService,
): Promise<void> {
  const worker = new SeveralBackfillService(db, {
    ...config,
    role: 'worker',
    severalFamilies: { ...config.severalFamilies },
  });
  try {
    for (let step = 0; step < 60; step++) {
      if (await worker.tick()) {
        if (await appBackfills.tick()) return;
        throw new Error('Several-family backfill ledger is not complete');
      }
    }
    throw new Error('Several-family backfills did not complete within 60 turns');
  } finally {
    await worker.onModuleDestroy();
  }
}

export async function familyFixture(dbName: string) {
  process.env.NODE_ENV = 'test';
  const iso: DisposableDatabase = await createDisposableDatabase(dbName);
  await assertDatabaseIsolation(iso.client, iso.dbName);
  process.env.DB_NAME = iso.dbName;
  const moduleRef: TestingModule = await Test.createTestingModule({ imports: [AppModule] }).compile();
  const app = moduleRef.createNestApplication();
  await app.init();
  const db = moduleRef.get(DatabaseService);
  await assertDatabaseIsolation(db, iso.dbName);
  // Exercise the real readiness path before tests explicitly enable several families.
  await completeSeveralBackfills(db, moduleRef.get<AppConfig>(APP_CONFIG), moduleRef.get(SeveralBackfillService));
  const branchId: string = (
    await db.query(
      "INSERT INTO branches (code, name_nepali, name_english) VALUES ('B-FAM1','परीक्षण','Fictional Branch') RETURNING id",
    )
  ).rows[0].id;
  let phone = 0;

  const person = async (
    name: string,
    opts: { gender?: string; birth?: string | null; birthYearBs?: number; living?: string; visibility?: string } = {},
  ): Promise<string> => {
    const id: string = (
      await db.query(
        `INSERT INTO persons (gender, living_status, branch_id, generation, birth_date_ad, birth_year_bs, profile_visibility, version)
         VALUES ($1, $2, $3, 3, $4, $5, $6, 1) RETURNING id`,
        [opts.gender ?? 'MALE', opts.living ?? 'LIVING', branchId, opts.birth === undefined ? '1980-01-01' : opts.birth,
          opts.birthYearBs ?? null, opts.visibility ?? 'VERIFIED_COMMUNITY'],
      )
    ).rows[0].id;
    await db.query(
      `INSERT INTO person_names (person_id, language, first_name, last_name, full_name, is_primary)
       VALUES ($1, 'en', $2, 'Fictional', $3, TRUE)`,
      [id, name.split(' ')[0], name],
    );
    return id;
  };

  /** An account; `link` names the person it is in the tree. */
  const account = async (profile: unknown = null, role: Role = Role.VERIFIED_MEMBER): Promise<string> => {
    const id: string = (
      await db.query(
        'INSERT INTO user_accounts (phone_number, is_phone_verified, unlinked_profile) VALUES ($1, TRUE, $2) RETURNING id',
        [`+97798000${String(++phone).padStart(5, '0')}`, profile ? JSON.stringify(profile) : '{}'],
      )
    ).rows[0].id;
    await db.query('INSERT INTO user_roles (user_id, role, branch_id) VALUES ($1, $2, $3)', [
      id, role, role === Role.REGISTERED_USER ? null : branchId,
    ]);
    return id;
  };

  const link = async (userId: string, personId: string) => {
    await db.query('UPDATE user_accounts SET person_id = $2 WHERE id = $1', [userId, personId]);
    await db.query('UPDATE persons SET is_claimed = TRUE, claimed_user_id = $1 WHERE id = $2', [userId, personId]);
  };

  const member = async (name: string, opts: Parameters<typeof person>[1] = {}): Promise<Member> => {
    const userId = await account();
    const personId = await person(name, opts);
    await link(userId, personId);
    return { userId, personId };
  };

  const parent = (parentId: string, childId: string) =>
    db.query(
      "INSERT INTO parent_links (parent_id, child_id, parent_type, confidence) VALUES ($1, $2, 'BIOLOGICAL', 'VERIFIED')",
      [parentId, childId],
    );
  const spouses = (a: string, b: string) =>
    db.query(
      "INSERT INTO spouse_links (person_id, spouse_id, status, confidence) VALUES ($1, $2, 'CURRENT', 'VERIFIED')",
      [a, b],
    );

  /** A signed-in session for requests over HTTP. */
  // Longer than the app's own 15 minutes: the files that read every address can take more than that.
  const token = async (userId: string): Promise<string> => {
    const session = await moduleRef.get(SessionRepository).createSession({
      userId, refreshTokenHash: randomUUID(), devicePlatform: 'WEB', ipAddress: '127.0.0.1', userAgent: 'family-fixture', expiresAt: new Date(Date.now() + 2 * 3600000),
    });
    return moduleRef.get(JwtService).sign({ sub: userId, sid: session.id, tokenType: 'access' },
      { secret: getJwtSecret(), issuer: JWT_ISSUER, audience: JWT_AUDIENCE, algorithm: JWT_ALGORITHM, expiresIn: '2h' });
  };

  const close = async () => {
    await app.close();
    await iso.cleanup();
  };

  return { app, moduleRef, db, branchId, person, account, link, member, parent, spouses, token, close };
}

export type FamilyFixture = Awaited<ReturnType<typeof familyFixture>>;
