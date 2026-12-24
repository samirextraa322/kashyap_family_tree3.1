import { Test } from '@nestjs/testing';
import { Role } from '@kashyap/contracts';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { AuditService } from '../src/modules/audit/audit.service';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

describe('Admin dashboard: what needs attention (PostgreSQL)', () => {
  let iso: DisposableDatabase, db: DatabaseService, audit: AuditService, close: () => Promise<void>;

  beforeAll(async () => {
    iso = await createDisposableDatabase('attention');
    process.env.DB_NAME = iso.dbName;
    const module = await Test.createTestingModule({ imports: [AppModule] }).compile();
    const app = module.createNestApplication();
    await app.init();
    close = () => app.close();
    db = module.get(DatabaseService);
    audit = module.get(AuditService);
    await assertDatabaseIsolation(db, iso.dbName);
  });
  afterAll(async () => { await close?.(); await iso?.drop(); });

  const actor = (role: Role, branchId: string | null = null) =>
    ({ id: '00000000-0000-4000-8000-000000000001', roles: [role], roleAssignments: [{ role, branchId }], branchIds: branchId ? [branchId] : [] }) as never;
  const counts = async (user: never) =>
    Object.fromEntries((await audit.attention(user)).items.map((item) => [item.key, item.count]));

  it('counts only the queues each role may open, within its branches', async () => {
    const one = async (sql: string, params: unknown[] = []) => (await db.query(sql, params)).rows[0].id as string;
    const branch = (code: string) => one('INSERT INTO branches (code, name_nepali, name_english) VALUES ($1, $1, $1) RETURNING id', [code]);
    const mine = await branch('FICTIONAL-A');
    const other = await branch('FICTIONAL-B');
    const person = (branchId: string) => one(
      "INSERT INTO persons (gender, living_status, branch_id, generation, version) VALUES ('MALE', 'LIVING', $1, 4, 1) RETURNING id", [branchId]);
    const a = await person(mine);
    const b = await person(other);
    for (const target of [a, b]) {
      const claimant = await one('INSERT INTO user_accounts (phone_number) VALUES ($1) RETURNING id',
        [`+97798${Math.floor(10000000 + Math.random() * 90000000)}`]);
      await db.query(
        `INSERT INTO profile_claims (target_person_id, claimant_user_id, status, relationship_description, statement_of_truth, version)
         VALUES ($1, $2, 'PENDING_TIER1', 'Fictional', TRUE, 1)`, [target, claimant]);
    }
    await db.query(
      `INSERT INTO person_removal_requests (requester_relationship, requester_name, requester_contact, subject_description)
       VALUES ('self', 'Fictional Person', 'fictional@example.test', 'A fictional description')`);

    const all = await counts(actor(Role.SUPER_ADMIN));
    expect(Object.keys(all).sort()).toEqual(
      ['changes', 'claims', 'comments', 'disputes', 'duplicates', 'locations', 'marriages', 'messages', 'posts', 'removals']);
    expect(all).toMatchObject({ claims: 2, removals: 1, disputes: 0 });

    const verifier = await counts(actor(Role.BRANCH_VERIFIER, mine));
    expect(Object.keys(verifier).sort()).toEqual(['changes', 'claims', 'duplicates', 'marriages']);
    expect(verifier.claims).toBe(1);

    const central = await counts(actor(Role.CENTRAL_ADMIN));
    expect(central.removals).toBe(1);
    expect(central).not.toHaveProperty('claims');
    expect(central).not.toHaveProperty('disputes');

    const moderator = await counts(actor(Role.COMMUNITY_MODERATOR));
    expect(Object.keys(moderator).sort()).toEqual(['comments', 'messages', 'posts']);
  });
});
