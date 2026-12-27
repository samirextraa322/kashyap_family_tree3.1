import * as fs from 'fs';
import * as path from 'path';
import { createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

/** Migrations 157-159 (family branches): down on filled data and up again, and never while a branch is private. */
describe('Migrations 157-159 (family branches)', () => {
  let iso: DisposableDatabase;
  const file = (name: string) => fs.readFileSync(path.resolve(__dirname, '../../../database/migrations', name), 'utf8');
  const run = async (name: string) => {
    await iso.client.query('BEGIN');
    try { await iso.client.query(file(name)); await iso.client.query('COMMIT'); } catch (error) { await iso.client.query('ROLLBACK'); throw error; }
  };
  const rows = async (sql: string, params: unknown[] = []) => (await iso.client.query(sql, params)).rows;
  const id = async (sql: string, params: unknown[] = []) => (await rows(sql, params))[0].id as string;
  const NAMES = ['157_family_branches', '158_family_branch_changes', '159_family_branch_admin_offers'];
  const down = async () => { for (const name of [...NAMES].reverse()) await run(`${name}.down.sql`); };
  const tables = async () => (await rows("SELECT count(*)::int AS n FROM information_schema.tables WHERE table_name LIKE 'family\\_branch%'"))[0].n as number;

  beforeAll(async () => { iso = await createDisposableDatabase('mig157'); }, 180000);
  afterAll(async () => { await iso?.drop(); });

  it('refuses to go down while a branch is private, and otherwise comes down and up', async () => {
    const family = await id("INSERT INTO families (name_english) VALUES ('Madeup family') RETURNING id");
    const account = await id("INSERT INTO user_accounts(phone_number) VALUES('+9779814900157') RETURNING id");
    const person = await id("INSERT INTO persons (gender, living_status, family_id, generation, version) VALUES ('MALE', 'LIVING', $1, 1, 1) RETURNING id", [family]);
    const branch = await id('INSERT INTO family_branches (family_id, name_english, is_private) VALUES ($1, $2, TRUE) RETURNING id', [family, 'Madeup branch']);
    await rows('INSERT INTO family_branch_roots (person_id, branch_id, family_id, is_first) VALUES ($1, $2, $3, TRUE)', [person, branch, family]);
    await rows('INSERT INTO family_branch_admins (branch_id, account_id) VALUES ($1, $2)', [branch, account]);
    await rows("INSERT INTO family_branch_changes (family_id, kind, branch_id, moved, before, after) VALUES ($1, 'CREATE', $2, 1, '{}', '{}')", [family, branch]);
    await rows('INSERT INTO family_branch_admin_offers (branch_id, account_id) VALUES ($1, $2)', [branch, account]);

    for (const name of NAMES) await expect(run(`${name}.down.sql`)).rejects.toThrow(/private family branch exists/);
    expect(await tables()).toBe(5);
    expect(await rows('SELECT 1 FROM family_branch_roots')).toHaveLength(1);

    await rows('UPDATE family_branches SET is_private = FALSE');
    await down();
    expect(await tables()).toBe(0);
    // The family's people are untouched.
    expect(await rows('SELECT 1 FROM persons WHERE id = $1', [person])).toHaveLength(1);
    for (const name of NAMES) await run(`${name}.sql`);
    expect(await tables()).toBe(5);
    await down();
    for (const name of NAMES) await run(`${name}.sql`);
  });
});
