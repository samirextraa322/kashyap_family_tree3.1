import { BootstrapService } from '../src/database/bootstrap.service';
import { DatabaseService } from '../src/database/database.service';
import { BranchRepository } from '../src/database/repositories/branch.repository';
import { UserRepository } from '../src/database/repositories/user.repository';
import { familyFixture, FamilyFixture } from './helpers/family-fixture';

// CLOSED-DOORS 6: a server does not make one family's branches unless it was told to.
describe('reference branches at startup (PostgreSQL)', () => {
  let f: FamilyFixture;
  let start: () => Promise<void>;
  const saved = { node: process.env.NODE_ENV, seed: process.env.SEED_REFERENCE_BRANCHES, admins: process.env.SEED_ADMINS };

  beforeAll(async () => {
    f = await familyFixture('reference_branches');
    const db = f.moduleRef.get(DatabaseService);
    start = () => new BootstrapService(new UserRepository(db), new BranchRepository(db), undefined, db).onModuleInit();
  }, 120000);
  afterAll(async () => { if (f) await f.close(); });

  beforeEach(async () => {
    delete process.env.SEED_REFERENCE_BRANCHES;
    delete process.env.SEED_ADMINS;
    // Only the fictional branch of the fixture, and no people.
    await f.db.query("DELETE FROM branches WHERE code IN ('KASKI','LAMJUNG','TANAHUN','SYANGJA','KATHMANDU')");
  });
  afterEach(() => {
    for (const [key, value] of [['NODE_ENV', saved.node], ['SEED_REFERENCE_BRANCHES', saved.seed], ['SEED_ADMINS', saved.admins]] as const) {
      if (value === undefined) delete process.env[key]; else process.env[key] = value;
    }
  });

  const codes = async () => (await f.db.query('SELECT code FROM branches ORDER BY code')).rows.map((r) => r.code as string);
  const five = ['KASKI', 'KATHMANDU', 'LAMJUNG', 'SYANGJA', 'TANAHUN'];

  it.each(['production', 'staging', 'development', 'test'])('%s with branches already there makes none', async (nodeEnv) => {
    process.env.NODE_ENV = nodeEnv;
    const before = await codes();
    expect(before.length).toBeGreaterThan(0);
    await start();
    expect(await codes()).toEqual(before);
  });

  it('an empty production database stays empty, an empty development or test one gets them', async () => {
    await f.db.query('DELETE FROM branches');
    process.env.NODE_ENV = 'production';
    await start();
    expect(await codes()).toEqual([]);
    process.env.NODE_ENV = 'test';
    await start();
    expect(await codes()).toEqual(five);
  });

  it('the setting makes them in production, beside what is there', async () => {
    process.env.NODE_ENV = 'production';
    process.env.SEED_REFERENCE_BRANCHES = 'true';
    const before = await codes();
    await start();
    expect(await codes()).toEqual([...before, ...five].sort());
  });
});
