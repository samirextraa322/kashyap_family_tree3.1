import { branchFamily, BranchFamily, Who } from './helpers/branch-family';
import { FamilyAddService } from '../src/modules/change-requests/family-add.service';

describe('Additions inside a private branch are never stuck, and never tell who is in it', () => {
  let t: BranchFamily;
  let dharan: string;
  const add = (who: Who, target: string, name: string, type = 'ADD_CHILD') => t.call(who, 'post', '/change-requests', {
    type, targetPersonId: t.p[target], reason: 'Made-up reason',
    proposedChanges: { primaryNameEnglish: `${name} Madeup`, gender: 'FEMALE', livingStatus: 'LIVING', birthDateAd: '2012-01-01' },
  });
  const toConfirm = async (who: Who) => (await t.must(who, 'get', '/change-requests/to-confirm')) as Array<{ id: string }>;
  const statusOf = async (id: string) => (await t.db.query('SELECT status FROM genealogy_change_requests WHERE id = $1', [id])).rows[0].status as string;
  const admins = async (on: boolean) => {
    for (const name of ['Prvadmin', 'Prvtwo']) {
      if (on) await t.db.query('INSERT INTO family_branch_admins(branch_id, account_id) VALUES($1,$2) ON CONFLICT DO NOTHING', [dharan, t.who[name].userId]);
      else await t.db.query('DELETE FROM family_branch_admins WHERE branch_id = $1', [dharan]);
    }
  };

  beforeAll(async () => {
    t = await branchFamily('family_branches_additions');
    ({ dharan } = await t.branches());
    await admins(true);
    await t.must(t.who.Prvadmin, 'post', `/family-branches/${dharan}/privacy`, { private: true });
  }, 240000);
  afterAll(async () => { await t?.close(); });

  it('goes to the branch admins, who say yes where a relative does', async () => {
    const sent = await add(t.who.Prvcousin, 'Prvcousin', 'Prvnew');
    expect(sent.status).toBe(201);
    const id = sent.body.id as string;
    // The owner runs the records but may not see inside: it is not theirs to decide, or to see.
    expect(JSON.stringify((await t.call(t.who.Pokowner, 'get', '/change-requests')).body)).not.toContain(id);
    expect((await toConfirm(t.who.Poksis)).map((r) => r.id)).not.toContain(id);
    expect((await t.call(t.who.Poksis, 'post', `/change-requests/${id}/confirm`)).status).toBe(404);
    expect((await toConfirm(t.who.Prvadmin)).map((r) => r.id)).toContain(id);
    const told = (await t.db.query("SELECT new_value->'recipientIds' AS ids FROM audit_outbox WHERE action = 'FAMILY_ADD_FOR_BRANCH_ADMIN' AND entity_id = $1", [id])).rows[0].ids;
    expect([...told].sort()).toEqual([t.who.Prvadmin.userId, t.who.Prvtwo.userId].sort());
    expect((await t.must(t.who.Prvadmin, 'post', `/change-requests/${id}/confirm`)).status).toBe('CONFIRMED');
    expect((await t.must(t.who.Prvadmin, 'post', `/change-requests/${id}/confirm`)).status).toBe('ALREADY_DONE');
    expect((await t.db.query("SELECT 1 FROM person_names WHERE full_name = 'Prvnew Madeup'")).rows).toHaveLength(1);
    const view = await t.must(t.who.Prvadmin, 'get', `/family-branches/${dharan}`);
    expect(JSON.stringify(view.members)).toContain('Prvnew');
  });

  it('a branch admin can say no', async () => {
    const id = (await add(t.who.Prvcousin, 'Prvcousin', 'Prvother')).body.id as string;
    expect((await t.must(t.who.Prvtwo, 'post', `/change-requests/${id}/object`)).status).toBe('REFUSED');
    expect(await statusOf(id)).toBe('REJECTED');
  });

  it('with no admin left, says so at once and keeps nothing', async () => {
    await admins(false);
    const before = (await t.db.query('SELECT count(*)::int AS n FROM genealogy_change_requests')).rows[0].n;
    const refused = await add(t.who.Prvcousin, 'Prvcousin', 'Prvthird');
    expect(refused.status).toBe(409);
    expect(refused.body.errorCode).toBe('ADDITION_NOBODY_CAN_CHECK');
    expect(refused.body.messageNepali).toBeTruthy();
    expect(JSON.stringify(refused.body)).not.toMatch(/Prv|private|branch/i);
    expect((await t.db.query('SELECT count(*)::int AS n FROM genealogy_change_requests')).rows[0].n).toBe(before);
    await admins(true);
  });

  it('ends one that was waiting when the last admin goes, and tells the sender', async () => {
    const id = (await add(t.who.Prvcousin, 'Prvcousin', 'Prvfourth')).body.id as string;
    await t.f.app.get(FamilyAddService).tellAdminsOfExpired();
    expect(await statusOf(id)).toBe('PENDING');
    await admins(false);
    await t.f.app.get(FamilyAddService).tellAdminsOfExpired();
    expect(await statusOf(id)).toBe('WITHDRAWN');
    const told = (await t.db.query("SELECT new_value->'recipientIds' AS ids FROM audit_outbox WHERE action = 'FAMILY_ADD_NOT_CHECKED' AND entity_id = $1", [id])).rows[0].ids;
    expect(told).toEqual([t.who.Prvcousin.userId]);
    await admins(true);
  });

  it('a possible duplicate never gives away somebody hidden, in either direction', async () => {
    // From outside: the same name as somebody in the private branch.
    const outside = await add(t.who.Poksis, 'Poksis', 'Prvcousin');
    expect(outside.status).toBe(201);
    expect(outside.body.similarPersonExists).toBeUndefined();
    // From inside: the same name as a living person of the other branch.
    const inside = await add(t.who.Prvcousin, 'Prvcousin', 'Pokchild');
    expect(inside.status).toBe(201);
    expect(inside.body.similarPersonExists).toBeUndefined();
  });

  it('nor does the duplicate check for a new record, for the owner who runs the records', async () => {
    const names = [{ language: 'en', firstName: 'Prvcousin', lastName: 'Madeup', fullName: 'Prvcousin Madeup', isPrimary: true }];
    const looked = await t.call(t.who.Pokowner, 'post', '/genealogy/duplicates/evaluate', { names });
    expect(looked.status).toBeLessThan(300);
    expect(JSON.stringify(looked.body)).not.toContain(t.p.Prvcousin);
    const made = await t.call(t.who.Pokowner, 'post', '/genealogy/people', {
      names, gender: 'FEMALE', livingStatus: 'LIVING', branchId: t.branch, generation: 3, justificationReason: 'Made-up test record',
    });
    expect(made.status).toBe(201);
    expect(JSON.stringify(made.body)).not.toContain(t.p.Prvcousin);
  });
});
