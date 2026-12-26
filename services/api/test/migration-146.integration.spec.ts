import * as fs from 'fs';
import * as path from 'path';
import { Client } from 'pg';
import { FIRST_FAMILY_ID } from '../src/database/repositories/families';
import { createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

/** Migration 146: everything of today is in the first family, and the database keeps families apart by itself. */
describe('Migration 146 (families)', () => {
  let iso: DisposableDatabase;
  const file = (name: string) => fs.readFileSync(path.resolve(__dirname, '../../../database/migrations', name), 'utf8');
  /** As the server applies it: one transaction. */
  const run = async (name: string) => {
    await iso.client.query('BEGIN');
    try { await iso.client.query(file(name)); await iso.client.query('COMMIT'); } catch (error) { await iso.client.query('ROLLBACK'); throw error; }
  };
  const id = async (sql: string, params: unknown[] = [], client: Client = iso.client) => (await client.query(sql, params)).rows[0].id as string;
  const rows = async (sql: string, params: unknown[] = []) => (await iso.client.query(sql, params)).rows;
  const shape = async () => rows(
    `SELECT conrelid::regclass::text AS t, conname AS name, pg_get_constraintdef(oid) AS def FROM pg_constraint
     UNION ALL SELECT tablename, indexname, indexdef FROM pg_indexes WHERE schemaname = 'public'
     UNION ALL SELECT table_name, column_name, data_type || is_nullable || COALESCE(column_default, '') FROM information_schema.columns WHERE table_schema = 'public'
     UNION ALL SELECT tgrelid::regclass::text, tgname, pg_get_triggerdef(oid) FROM pg_trigger WHERE NOT tgisinternal
     ORDER BY 1, 2, 3`);
  /** Rows as they are on disk: the same place means the row was not rewritten. */
  const places = async () => rows(
    `SELECT 'p' AS t, ctid::text, xmin::text, id FROM persons UNION ALL SELECT 'b', ctid::text, xmin::text, id FROM branches
     UNION ALL SELECT 'l', ctid::text, xmin::text, id FROM parent_links UNION ALL SELECT 's', ctid::text, xmin::text, id FROM spouse_links ORDER BY 1, 4`);

  // Written the way the previous version writes: it never names a family.
  const branchBefore = (code: string) => id('INSERT INTO branches(code,name_nepali,name_english) VALUES($1,$1,$1) RETURNING id', [code]);
  const personBefore = (branch: string | null) => id('INSERT INTO persons(branch_id,generation) VALUES($1,3) RETURNING id', [branch]);
  let phone = 0;
  const account = async (person: string | null, roles: string[] = [], branch: string | null = null) => {
    const user = await id('INSERT INTO user_accounts(phone_number,person_id) VALUES($1,$2) RETURNING id', [`+97798146${String(++phone).padStart(5, '0')}`, person]);
    if (person) await iso.client.query('UPDATE persons SET claimed_user_id=$1, is_claimed=TRUE WHERE id=$2', [user, person]);
    for (const role of roles) await iso.client.query('INSERT INTO user_roles(user_id,role,branch_id) VALUES($1,$2,$3)', [user, role, branch]);
    return user;
  };
  const memberships = () => rows('SELECT account_id, family_id, person_id, role, status FROM family_memberships ORDER BY account_id');

  let expected: Array<Record<string, unknown>>;
  beforeAll(async () => {
    iso = await createDisposableDatabase('mig146', '145');
    const branch = await branchBefore('M146');
    const [a, b, c, d, e] = [await personBefore(branch), await personBefore(branch), await personBefore(null), await personBefore(branch), await personBefore(branch)];
    await iso.client.query('INSERT INTO parent_links(parent_id,child_id) VALUES($1,$2)', [a, c]);
    await iso.client.query("INSERT INTO spouse_links(person_id,spouse_id,status) VALUES($1,$2,'CURRENT')", [a, b]);
    const member = (account_id: string, person_id: string, role: string) => ({ account_id, family_id: FIRST_FAMILY_ID, person_id, role, status: 'ACTIVE' });
    expected = [
      member(await account(a, ['SUPER_ADMIN', 'VERIFIED_MEMBER']), a, 'OWNER'),
      member(await account(b, ['CENTRAL_ADMIN']), b, 'ADMIN'),
      member(await account(c, ['BRANCH_ADMIN', 'BRANCH_VERIFIER'], branch), c, 'MEMBER'),
      member(await account(d, ['VERIFIED_MEMBER'], branch), d, 'MEMBER'),
    ].sort((x, y) => (x.account_id < y.account_id ? -1 : 1));
    // Without a person in the tree nobody is a member yet, whatever their role.
    await account(null, ['SUPER_ADMIN']);
    await account(null, ['REGISTERED_USER']);
    // Left over from a person that was deleted by hand.
    await iso.client.query('UPDATE user_accounts SET person_id=NULL WHERE id=$1', [await account(e)]);
  }, 180000);
  afterAll(async () => { await iso?.drop(); });

  it('goes up without touching a row, down to exactly the schema before, and up again', async () => {
    const [before, rowsBefore] = [await shape(), await places()];
    const roles = await rows('SELECT * FROM user_roles ORDER BY id');
    await run('146_families.sql');
    expect(await places()).toEqual(rowsBefore);
    expect(await memberships()).toEqual(expected);
    expect(await rows('SELECT * FROM user_roles ORDER BY id')).toEqual(roles);
    for (const table of ['persons', 'branches', 'parent_links', 'spouse_links']) {
      expect(await rows(`SELECT DISTINCT family_id FROM ${table}`)).toEqual([{ family_id: FIRST_FAMILY_ID }]);
    }
    expect(await rows('SELECT id, status FROM families')).toEqual([{ id: FIRST_FAMILY_ID, status: 'ACTIVE' }]);

    await run('146_families.down.sql');
    expect(await shape()).toEqual(before);
    expect(await places()).toEqual(rowsBefore);

    // What was written between the two is not lost.
    const branch = await branchBefore('M146-LATER');
    const person = await personBefore(branch);
    const user = await account(person, ['VERIFIED_MEMBER'], branch);
    await run('146_families.sql');
    expect(await memberships()).toEqual([...expected, { account_id: user, family_id: FIRST_FAMILY_ID, person_id: person, role: 'MEMBER', status: 'ACTIVE' }]
      .sort((x, y) => (x.account_id! < y.account_id! ? -1 : 1)));
  }, 60000);

  it('the previous server version goes on writing into the first family', async () => {
    const branch = await branchBefore('M146-OLD');
    const [a, b] = [await personBefore(branch), await personBefore(null)];
    await iso.client.query('INSERT INTO parent_links(parent_id,child_id) VALUES($1,$2)', [a, b]);
    expect(await rows('SELECT family_id FROM persons WHERE id=ANY($1)', [[a, b]])).toEqual([{ family_id: FIRST_FAMILY_ID }, { family_id: FIRST_FAMILY_ID }]);
  });

  describe('with a second, made-up family', () => {
    let second: string, branchA: string, branchB: string, a: string, a2: string, b: string, b2: string, other: Client;
    const branchOf = (family: string, code: string) => id('INSERT INTO branches(code,name_nepali,name_english,family_id) VALUES($1,$1,$1,$2) RETURNING id', [code, family]);
    const personOf = (family: string, branch: string | null = null) => id('INSERT INTO persons(branch_id,family_id) VALUES($1,$2) RETURNING id', [branch, family]);
    const parentLink = (parent: string, child: string, family: string, client: Client = iso.client) =>
      client.query('INSERT INTO parent_links(parent_id,child_id,family_id) VALUES($1,$2,$3)', [parent, child, family]);
    const spouseLink = (one: string, two: string, family: string, client: Client = iso.client) =>
      client.query("INSERT INTO spouse_links(person_id,spouse_id,status,family_id) VALUES($1,$2,'CURRENT',$3)", [one, two, family]);

    beforeAll(async () => {
      second = await id("INSERT INTO families(name_english) VALUES('Madeup Rai family') RETURNING id");
      [branchA, branchB] = [await branchOf(FIRST_FAMILY_ID, 'M146-A'), await branchOf(second, 'M146-B')];
      [a, a2] = [await personOf(FIRST_FAMILY_ID, branchA), await personOf(FIRST_FAMILY_ID)];
      [b, b2] = [await personOf(second, branchB), await personOf(second)];
      other = new Client({ connectionString: iso.databaseUrl });
      await other.connect();
    });
    afterAll(async () => { await other?.end(); });

    it('takes a link or a branch inside each family', async () => {
      await parentLink(a, a2, FIRST_FAMILY_ID);
      await parentLink(b, b2, second);
      await iso.client.query('DELETE FROM parent_links WHERE parent_id=ANY($1)', [[a, b]]);
    });

    it('refuses a parent or a spouse in the other family, whichever family the link names', async () => {
      for (const family of [FIRST_FAMILY_ID, second]) {
        await expect(parentLink(a, b, family)).rejects.toThrow(/same_family/);
        await expect(parentLink(b, a, family)).rejects.toThrow(/same_family/);
        await expect(spouseLink(a, b, family)).rejects.toThrow(/same_family/);
        await expect(spouseLink(b, a, family)).rejects.toThrow(/same_family/);
      }
      // A link inside one family cannot be written down as the other's either.
      await expect(parentLink(a, a2, second)).rejects.toThrow(/same_family/);
    });

    it('refuses a branch of the other family, for a new person and for one who moves', async () => {
      await expect(personOf(second, branchA)).rejects.toThrow(/persons_branch_same_family/);
      await expect(iso.client.query('UPDATE persons SET branch_id=$1 WHERE id=$2', [branchB, a])).rejects.toThrow(/persons_branch_same_family/);
    });

    it('refuses the same by an update of the link, the person or the branch', async () => {
      await parentLink(a, a2, FIRST_FAMILY_ID);
      await spouseLink(b, b2, second);
      await expect(iso.client.query('UPDATE parent_links SET child_id=$1 WHERE parent_id=$2', [b, a])).rejects.toThrow(/same_family/);
      await expect(iso.client.query('UPDATE parent_links SET parent_id=$1 WHERE parent_id=$2', [b, a])).rejects.toThrow(/same_family/);
      await expect(iso.client.query('UPDATE parent_links SET family_id=$1 WHERE parent_id=$2', [second, a])).rejects.toThrow(/same_family/);
      await expect(iso.client.query('UPDATE spouse_links SET spouse_id=$1 WHERE person_id=$2', [a, b])).rejects.toThrow(/same_family/);
      await expect(iso.client.query('UPDATE persons SET family_id=$1 WHERE id=$2', [second, a2])).rejects.toThrow(/same_family/);
      await expect(iso.client.query('UPDATE persons SET family_id=$1 WHERE id=$2', [FIRST_FAMILY_ID, b2])).rejects.toThrow(/same_family/);
      await expect(iso.client.query('UPDATE branches SET family_id=$1 WHERE id=$2', [second, branchA])).rejects.toThrow(/persons_branch_same_family/);
      await iso.client.query('DELETE FROM parent_links WHERE parent_id=$1', [a]);
      await iso.client.query('DELETE FROM spouse_links WHERE person_id=$1', [b]);
    });

    it('an account is a member as a person of that same family, at most once in each, and one person is one member', async () => {
      const [one, two] = [await account(null), await account(null)];
      const join = (user: string, family: string, person: string | null) =>
        iso.client.query('INSERT INTO family_memberships(account_id,family_id,person_id) VALUES($1,$2,$3)', [user, family, person]);
      await expect(join(one, second, a)).rejects.toThrow(/person_same_family/);
      await join(one, second, b);
      await expect(join(one, second, b2)).rejects.toThrow(/account_family_key/);
      await expect(join(two, second, b)).rejects.toThrow(/person_key/);
      await join(one, FIRST_FAMILY_ID, a);
      await expect(iso.client.query("UPDATE family_memberships SET status='ENDED', ended_at=NOW() WHERE account_id=$1", [one])).rejects.toThrow(/ended_check/);
      await iso.client.query('DELETE FROM family_memberships WHERE account_id=$1', [one]);
    });

    /** `first` is written but not yet saved when `then` starts; `then` has to wait for it, and is refused after. */
    async function atOnce(first: (client: Client) => Promise<unknown>, then: (client: Client) => Promise<unknown>): Promise<void> {
      await iso.client.query('BEGIN');
      await first(iso.client);
      const pid = (await other.query('SELECT pg_backend_pid() AS pid')).rows[0].pid;
      const second = then(other).then(() => 'written', (error: Error) => error.message);
      for (let i = 0; ; i++) {
        const { rows: waiting } = await iso.client.query("SELECT 1 FROM pg_locks WHERE pid=$1 AND NOT granted", [pid]);
        if (waiting.length) break;
        if (i > 100) throw new Error('The second write did not wait for the first');
        await new Promise((resolve) => setTimeout(resolve, 20));
      }
      await iso.client.query('COMMIT');
      expect(await second).toMatch(/same_family/);
    }

    it('two at once: a new link, and the person moving to the other family', async () => {
      const [parent, child, wife] = [await personOf(FIRST_FAMILY_ID), await personOf(FIRST_FAMILY_ID), await personOf(FIRST_FAMILY_ID)];
      const move = (person: string) => (client: Client) => client.query('UPDATE persons SET family_id=$1 WHERE id=$2', [second, person]);
      await atOnce((client) => parentLink(parent, child, FIRST_FAMILY_ID, client), move(child));
      await atOnce((client) => spouseLink(parent, wife, FIRST_FAMILY_ID, client), move(wife));
      const [leaving, stays] = [await personOf(FIRST_FAMILY_ID), await personOf(FIRST_FAMILY_ID)];
      await atOnce(move(leaving), (client) => parentLink(stays, leaving, FIRST_FAMILY_ID, client));
      await atOnce(move(stays), (client) => spouseLink(parent, stays, FIRST_FAMILY_ID, client));
    });

    it('two at once: a person put in a branch, and that branch moving to the other family', async () => {
      const [taken, moving] = [await branchOf(FIRST_FAMILY_ID, 'M146-TAKEN'), await branchOf(FIRST_FAMILY_ID, 'M146-MOVING')];
      const person = await personOf(FIRST_FAMILY_ID);
      const assign = (branch: string) => (client: Client) => client.query('UPDATE persons SET branch_id=$1 WHERE id=$2', [branch, person]);
      const move = (branch: string) => (client: Client) => client.query('UPDATE branches SET family_id=$1 WHERE id=$2', [second, branch]);
      await atOnce(assign(taken), move(taken));
      await atOnce(move(moving), assign(moving));
    });

    it('does not go down while a second family exists', async () => {
      const before = await shape();
      await expect(run('146_families.down.sql')).rejects.toThrow('more than one family exists');
      expect(await shape()).toEqual(before);
    });
  });
});
