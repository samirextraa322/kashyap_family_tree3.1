import { Test } from '@nestjs/testing';
import { Gender, LivingStatus, Role } from '@kashyap/contracts';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { GenealogyService } from '../src/modules/genealogy/genealogy.service';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

describe('Clearing a date on a person record (PostgreSQL)', () => {
  let iso: DisposableDatabase, db: DatabaseService, genealogy: GenealogyService, close: () => Promise<void>;

  beforeAll(async () => {
    iso = await createDisposableDatabase('cleardate');
    process.env.DB_NAME = iso.dbName;
    const module = await Test.createTestingModule({ imports: [AppModule] }).compile();
    const app = module.createNestApplication();
    await app.init();
    close = () => app.close();
    db = module.get(DatabaseService);
    genealogy = module.get(GenealogyService);
    await assertDatabaseIsolation(db, iso.dbName);
  });
  afterAll(async () => { await close?.(); await iso?.drop(); });

  it('null removes the stored date in every form; leaving a field out keeps it', async () => {
    const one = async (sql: string, params: unknown[]) => (await db.query(sql, params)).rows[0].id as string;
    const branch = await one('INSERT INTO branches (code, name_nepali, name_english) VALUES ($1, $1, $1) RETURNING id', ['FICTIONAL-D']);
    const id = await one(
      `INSERT INTO persons (gender, living_status, branch_id, generation, version, birth_year_bs, birth_date_bs, birth_date_ad)
       VALUES ('FEMALE', 'LIVING', $1, 4, 1, 2040, '2040-01-05', '1983-04-18') RETURNING id`, [branch]);
    const admin = await one('INSERT INTO user_accounts (phone_number) VALUES ($1) RETURNING id', ['+9779800000042']);
    const actor = { id: admin, roles: [Role.SUPER_ADMIN], branchIds: [] };
    const stored = async () => (await db.query(
      'SELECT birth_year_bs, birth_date_bs, birth_date_ad FROM persons WHERE id = $1', [id])).rows[0];
    const update = (version: number, change: object) => genealogy.updatePerson(
      id, { justificationReason: 'Fictional correction for the test', version, ...change }, actor as never);

    await update(1, { gender: Gender.FEMALE, livingStatus: LivingStatus.LIVING });
    expect((await stored()).birth_date_bs).toBe('2040-01-05');

    await update(2, { birthDateBs: null, birthDateAd: null, birthYearBs: null });
    expect(await stored()).toEqual({ birth_year_bs: null, birth_date_bs: null, birth_date_ad: null });
  });
});
