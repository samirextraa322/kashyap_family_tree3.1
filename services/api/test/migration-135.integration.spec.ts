import * as fs from 'fs';
import * as path from 'path';
import { createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

/** Migration 135 goes up, down and up again; going down closes what waited and keeps its record. */
describe('Migration 135 (additions on waiting people)', () => {
  let isolated: DisposableDatabase;
  const run = (file: string) => isolated.client.query(fs.readFileSync(path.resolve(__dirname, '../../../database/migrations', file), 'utf8'));
  beforeAll(async () => { isolated = await createDisposableDatabase('mig135'); });
  afterAll(async () => { if (isolated) await isolated.drop(); });

  it('up, down with one waiting, up', async () => {
    const user = (await isolated.client.query("INSERT INTO user_accounts(phone_number) VALUES('+9779800000135') RETURNING id")).rows[0].id;
    const add = async (status: string, first: string | null) => (await isolated.client.query(
      `INSERT INTO genealogy_change_requests(requester_user_id,request_type,status,proposed_changes,reason,waits_for_id)
       VALUES($1,'ADD_PARENT',$2,'{}','Fictional',$3) RETURNING id`, [user, status, first])).rows[0].id;
    const first = await add('PENDING', null);
    const second = await add('ON_HOLD', first);
    await run('135_additions_on_waiting_people.down.sql');
    const rows = (await isolated.client.query('SELECT id, status FROM genealogy_change_requests')).rows;
    expect(rows).toEqual(expect.arrayContaining([{ id: first, status: 'PENDING' }, { id: second, status: 'WITHDRAWN' }]));
    await run('135_additions_on_waiting_people.sql');
    await run('135_additions_on_waiting_people.sql');
    await expect(isolated.client.query('UPDATE genealogy_change_requests SET waits_for_id = id WHERE id = $1', [first])).rejects.toThrow(/check/);
  });
});
