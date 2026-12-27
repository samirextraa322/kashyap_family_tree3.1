import * as fs from 'fs';
import * as path from 'path';
import { FIRST_FAMILY_ID } from '../src/database/repositories/families';
import { createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

/** Migration 156: repairs the generation numbers of families started in the app, and nothing else. */
describe('Migration 156 (generation numbers)', () => {
  let iso: DisposableDatabase;
  const file = (name: string) => fs.readFileSync(path.resolve(__dirname, '../../../database/migrations', name), 'utf8');
  const run = async (name: string) => {
    await iso.client.query('BEGIN');
    try { await iso.client.query(file(name)); await iso.client.query('COMMIT'); } catch (error) { await iso.client.query('ROLLBACK'); throw error; }
  };
  const rows = async (sql: string, params: unknown[] = []) => (await iso.client.query(sql, params)).rows;
  const id = async (sql: string, params: unknown[] = []) => (await rows(sql, params))[0].id as string;
  const tree = async (family: string, branch: string, generations: number[]) => {
    const made: string[] = [];
    for (const generation of generations) {
      made.push(await id(`INSERT INTO persons (gender, living_status, branch_id, family_id, generation, version)
        VALUES ('MALE', 'LIVING', $1, $2, $3, 1) RETURNING id`, [branch, family, generation]));
    }
    // A line: each is the parent of the next.
    for (let i = 1; i < made.length; i++) {
      await rows('INSERT INTO parent_links (parent_id, child_id, family_id) VALUES ($1, $2, $3)', [made[i - 1], made[i], family]);
    }
    return made;
  };
  const numbers = async (ids: string[]) => {
    const found = await rows('SELECT id, generation, version FROM persons WHERE id = ANY($1::uuid[])', [ids]);
    return ids.map((x) => found.find((r) => r.id === x).generation);
  };

  beforeAll(async () => { iso = await createDisposableDatabase('mig156', '155'); }, 180000);
  afterAll(async () => { await iso?.drop(); });

  it('repairs wrong trees, leaves right and first-family trees, runs twice and comes down', async () => {
    const family = await id("INSERT INTO families (name_english) VALUES ('Madeup family') RETURNING id");
    const branchOf = (of: string, code: string) => id('INSERT INTO branches (code, name_nepali, name_english, family_id) VALUES ($1, $1, $1, $2) RETURNING id', [code, of]);
    const branch = await branchOf(family, 'MIG156A');
    const first = await branchOf(FIRST_FAMILY_ID, 'MIG156B');
    const user = await id("INSERT INTO user_accounts(phone_number) VALUES('+9779814900156') RETURNING id");
    // The old fault: the grandparent and the parent added above all got 1.
    const wrong = await tree(family, branch, [1, 1, 1, 2]);
    const right = await tree(family, branch, [3, 4]);
    const entered = await tree(FIRST_FAMILY_ID, first, [4, 9]);
    const circle = await tree(family, branch, [1, 1, 1]);
    await rows("INSERT INTO spouse_links (person_id, spouse_id, family_id) VALUES ($1, $2, $3)", [circle[0], circle[2], family]);
    await rows(`INSERT INTO notification_follows (user_id, target_type, target_key, branch_id, generation)
      VALUES ($1, 'GENERATION', $2 || ':2', $2::uuid, 2)`, [user, branch]);
    // Read only: how many links of the first family disagree with their two numbers.
    expect(await rows(
      `SELECT count(*)::int AS n FROM (
         SELECT 1 FROM parent_links l JOIN persons p ON p.id = l.parent_id JOIN persons c ON c.id = l.child_id
          WHERE p.family_id = $1 AND c.family_id = $1 AND c.generation <> p.generation + 1
         UNION ALL
         SELECT 1 FROM spouse_links s JOIN persons a ON a.id = s.person_id JOIN persons b ON b.id = s.spouse_id
          WHERE a.family_id = $1 AND b.family_id = $1 AND s.status <> 'CANCELLED' AND a.generation <> b.generation AND a.id < b.id) x`,
      [FIRST_FAMILY_ID])).toEqual([{ n: 1 }]);
    const stamps = () => rows('SELECT id, updated_at::text FROM persons WHERE id = ANY($1::uuid[]) ORDER BY id', [[...right, ...entered]]);
    const before = await stamps();

    await run('156_generation_numbers.sql');
    expect(await numbers(wrong)).toEqual([1, 2, 3, 4]);
    expect(await numbers(right)).toEqual([3, 4]);
    expect(await numbers(entered)).toEqual([4, 9]);
    expect(await numbers(circle)).toEqual([1, 1, 1]);
    expect(await stamps()).toEqual(before);
    // Generation 2 meant the child of the founder (and nobody who moved elsewhere); it is 4 now.
    expect(await rows('SELECT generation FROM notification_follows WHERE user_id = $1', [user])).toEqual([{ generation: 4 }]);
    const skipped = () => rows("SELECT count(*)::int AS n FROM audit_outbox WHERE action = 'GENERATION_REPAIR_SKIPPED'");
    expect(await skipped()).toEqual([{ n: 1 }]);
    expect(await rows('SELECT DISTINCT version FROM persons WHERE id = ANY($1::uuid[])', [wrong])).toEqual([{ version: 1 }]);

    const after = await rows('SELECT id, generation, updated_at::text FROM persons ORDER BY id');
    await run('156_generation_numbers.sql');
    expect(await rows('SELECT id, generation, updated_at::text FROM persons ORDER BY id')).toEqual(after);
    expect(await skipped()).toEqual([{ n: 1 }]);

    await run('156_generation_numbers.down.sql');
    expect(await numbers(wrong)).toEqual([1, 1, 1, 2]);
    expect(await rows("SELECT to_regproc('kft_move_generation_numbers') AS f, to_regclass('generation_repair_156') AS t"))
      .toEqual([{ f: null, t: null }]);
    await run('156_generation_numbers.sql');
    expect(await numbers(wrong)).toEqual([1, 2, 3, 4]);
  });

  it('never loses a name a branch gave to a generation when several names would get one number', async () => {
    await run('156_generation_numbers.down.sql');
    const family = await id("INSERT INTO families (name_english) VALUES ('Second madeup family') RETURNING id");
    const branch = await id("INSERT INTO branches (code, name_nepali, name_english, family_id) VALUES ('MIG156C', 'c', 'c', $1) RETURNING id", [family]);
    for (const n of [1, 2, 3]) {
      await rows('INSERT INTO branch_generation_catalogue (branch_id, generation, name_nepali, name_english) VALUES ($1, $2, $3, $3)', [branch, n, `N${n}`]);
    }
    // Most of 1 stay, most of 2 go to 1, and 3 goes to 2.
    for (let i = 0; i < 3; i++) await tree(family, branch, [1]);
    for (let i = 0; i < 2; i++) await tree(family, branch, [2, 1]);
    await tree(family, branch, [3, 2]);
    await run('156_generation_numbers.sql');
    const names = await rows('SELECT generation, name_english FROM branch_generation_catalogue WHERE branch_id = $1 ORDER BY generation', [branch]);
    expect(names.map((x) => x.name_english).sort()).toEqual(['N1', 'N2', 'N3']);
    expect(names[0]).toEqual({ generation: 1, name_english: 'N1' });
  });
});
