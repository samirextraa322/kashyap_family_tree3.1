import { ErrorCode, Role } from '@kashyap/contracts';
import * as request from 'supertest';
import { ValidationPipe } from '@nestjs/common';
import { startMembership } from '../src/database/repositories/families';
import { familyFixture, FamilyFixture } from './helpers/family-fixture';

/** Who sees which possible duplicates, and where an account goes when its record is merged. Every name is made up. */
describe('Duplicate review stays inside what the administrator may see and administer', () => {
  let f: FamilyFixture;
  let otherBranch: string;
  type Who = { token: string };
  let superAdmin: Who, central: Who, branchAdmin: Who, verifier: Who;
  const pairs: Record<'mine' | 'half' | 'theirs', { id: string; a: string; b: string }> = {} as never;
  let made = 0;

  const call = (who: Who, method: 'get' | 'post' | 'patch', url: string, body?: object) =>
    request(f.app.getHttpServer())[method](url).set('Authorization', `Bearer ${who.token}`).send(body);
  const person = async (name: string, branch = f.branchId) => {
    const id = await f.person(`${name} Fictional`);
    if (branch !== f.branchId) await f.db.query('UPDATE persons SET branch_id=$2 WHERE id=$1', [id, branch]);
    return id;
  };
  const candidate = async (x: string, y: string, name: string) => {
    const [a, b] = [x, y].sort();
    const id = (await f.db.query(
      `INSERT INTO duplicate_candidates(person_a_id,person_b_id,confidence_score,detection_signals) VALUES($1,$2,0.9,$3) RETURNING id`,
      [a, b, JSON.stringify({ nameSimilarity: 0.9, matchingNames: [name], sharedParentsCount: 0, reasons: [] })])).rows[0].id as string;
    return { id, a, b };
  };
  const admin = async (role: Role, branch: string | null) => {
    const userId = await f.account(null, Role.REGISTERED_USER);
    await f.db.query('DELETE FROM user_roles WHERE user_id=$1', [userId]);
    await f.db.query('INSERT INTO user_roles(user_id,role,branch_id) VALUES($1,$2,$3)', [userId, role, branch]);
    return { token: await f.token(userId) };
  };

  beforeAll(async () => {
    f = await familyFixture('duplicate_scope');
    f.app.useGlobalPipes(new ValidationPipe({ whitelist: true, transform: true, forbidNonWhitelisted: true }));
    otherBranch = (await f.db.query("INSERT INTO branches(code,name_nepali,name_english) VALUES('B-OTHER','अर्को','Other Fictional') RETURNING id")).rows[0].id;
    superAdmin = await admin(Role.SUPER_ADMIN, null);
    central = await admin(Role.CENTRAL_ADMIN, null);
    branchAdmin = await admin(Role.BRANCH_ADMIN, f.branchId);
    verifier = await admin(Role.BRANCH_VERIFIER, f.branchId);
    pairs.mine = await candidate(await person('Mineone'), await person('Minetwo'), 'Mineone Fictional');
    pairs.half = await candidate(await person('Halfmine'), await person('Hiddenhalf', otherBranch), 'Hiddenhalf Fictional');
    pairs.theirs = await candidate(await person('Hiddenone', otherBranch), await person('Hiddentwo', otherBranch), 'Hiddentwo Fictional');
  }, 180000);
  afterAll(async () => { await f?.close(); });

  it('lists, counts and pages only pairs with both records in the administrator’s branch', async () => {
    for (const who of [branchAdmin, verifier]) {
      const res = await call(who, 'get', '/genealogy/duplicates/candidates').expect(200);
      expect(res.body.items.map((i: { id: string }) => i.id)).toEqual([pairs.mine.id]);
      expect(res.body.total).toBe(1);
      expect(JSON.stringify(res.body)).not.toMatch(/Hidden|Halfmine/);
      const second = await call(who, 'get', '/genealogy/duplicates/candidates?page=2&limit=1').expect(200);
      expect(second.body).toEqual({ items: [], total: 1 });
      const attention = await call(who, 'get', '/audit/attention').expect(200);
      expect(attention.body.items.find((i: { key: string }) => i.key === 'duplicates').count).toBe(1);
    }
  });

  it('leaves the main admins with the whole queue', async () => {
    for (const who of [superAdmin, central]) {
      const res = await call(who, 'get', '/genealogy/duplicates/candidates').expect(200);
      expect(res.body.total).toBe(3);
      expect(res.body.items).toHaveLength(3);
      const attention = await call(who, 'get', '/audit/attention').expect(200);
      expect(attention.body.items.find((i: { key: string }) => i.key === 'duplicates').count).toBe(3);
    }
  });

  it('does not hand out another pair’s signals through the candidate id of a comparison', async () => {
    const res = await call(branchAdmin, 'get', `/genealogy/duplicates/compare?personAId=${pairs.mine.a}&personBId=${pairs.mine.b}&candidateId=${pairs.theirs.id}`).expect(200);
    expect(res.body.candidateId).toBe(pairs.mine.id);
    expect(JSON.stringify(res.body)).not.toContain('Hidden');
  });

  it('leaves a relative the administrator may not see out of the comparison', async () => {
    const hidden = await person('Hiddenparent', otherBranch);
    await f.parent(hidden, pairs.mine.a);
    const url = `/genealogy/duplicates/compare?personAId=${pairs.mine.a}&personBId=${pairs.mine.b}`;
    const res = await call(branchAdmin, 'get', url).expect(200);
    expect(JSON.stringify(res.body)).not.toMatch(new RegExp(`Hiddenparent|${hidden}`));
    const whole = await call(superAdmin, 'get', url).expect(200);
    expect(JSON.stringify(whole.body)).toContain('Hiddenparent');
  });

  it('refuses the comparison, the dismissal and the merge of a pair that is only half theirs', async () => {
    const { id, a, b } = pairs.half;
    await call(branchAdmin, 'get', `/genealogy/duplicates/compare?personAId=${a}&personBId=${b}`).expect(403);
    await call(branchAdmin, 'patch', `/genealogy/duplicates/candidates/${id}`, { status: 'NOT_A_DUPLICATE', notes: 'Fictional' }).expect(403);
    await call(branchAdmin, 'post', '/genealogy/duplicates/merge', merge(a, b)).expect(403);
  });

  it('tells a branch admin nothing about an archived record outside their branch', async () => {
    const gone = await person('Hiddengone', otherBranch);
    await f.db.query("UPDATE persons SET is_archived=TRUE WHERE id=$1", [gone]);
    const res = await call(branchAdmin, 'post', '/genealogy/duplicates/merge', merge(pairs.mine.a, gone));
    expect([res.status, res.body.errorCode]).toEqual([403, ErrorCode.BRANCH_MISMATCH]);
  });

  const merge = (stays: string, goes: string, versions: [number, number] = [1, 1]) => ({
    survivingPersonId: stays, mergedPersonId: goes, justificationReason: 'Fictional: one person twice',
    survivingPersonVersion: versions[0], mergedPersonVersion: versions[1],
  });
  const record = async (id: string) => (await f.db.query('SELECT claimed_user_id AS account, is_claimed AS claimed, is_archived AS archived, version FROM persons WHERE id=$1', [id])).rows[0];
  const accountPerson = async (userId: string) => (await f.db.query('SELECT person_id FROM user_accounts WHERE id=$1', [userId])).rows[0].person_id;
  const memberships = async (userId: string) => (await f.db.query('SELECT person_id AS person, status FROM family_memberships WHERE account_id=$1', [userId])).rows;
  const joined = async () => {
    const who = await f.member(`Joined${++made} Fictional`);
    await startMembership(f.db, who.userId, who.personId);
    return who;
  };
  const doMerge = async (stays: string, goes: string) => {
    // The route merges only a pair from the duplicates list.
    await f.db.query(
      `INSERT INTO duplicate_candidates (person_a_id, person_b_id, confidence_score, detection_signals)
       VALUES (LEAST($1::uuid, $2::uuid), GREATEST($1::uuid, $2::uuid), 0.9, '{}') ON CONFLICT DO NOTHING`, [stays, goes]);
    return call(superAdmin, 'post', '/genealogy/duplicates/merge', merge(stays, goes, [(await record(stays)).version, (await record(goes)).version]));
  };

  it('moves the account of the record that goes to the record that stays, in one step', async () => {
    const stays = await person('Stays'), who = await joined();
    const res = await doMerge(stays, who.personId);
    expect(res.status).toBe(201);
    expect(await record(stays)).toMatchObject({ account: who.userId, claimed: true });
    expect(await record(who.personId)).toMatchObject({ account: null, claimed: false, archived: true });
    expect(await accountPerson(who.userId)).toBe(stays);
    expect(await memberships(who.userId)).toEqual([{ person: stays, status: 'ACTIVE' }]);
  });

  it('moves it also when only the record that stays was already marked claimed', async () => {
    const stays = await person('Marked'), who = await joined();
    await f.db.query('UPDATE persons SET is_claimed=TRUE WHERE id=$1', [stays]);
    expect((await doMerge(stays, who.personId)).status).toBe(201);
    expect(await record(stays)).toMatchObject({ account: who.userId, claimed: true });
    expect(await record(who.personId)).toMatchObject({ account: null, claimed: false });
  });

  it('keeps the account where it is when the record that stays has it', async () => {
    const who = await joined(), goes = await person('Extra');
    expect((await doMerge(who.personId, goes)).status).toBe(201);
    expect(await record(who.personId)).toMatchObject({ account: who.userId, claimed: true });
    expect(await accountPerson(who.userId)).toBe(who.personId);
  });

  it('refuses two records with two accounts, however each one is noted', async () => {
    const both = [await joined(), await joined()];
    // The record that stays has an account which it does not note; the other notes one that has no place in the tree.
    const unnoted = await joined(), noted = await joined();
    await f.db.query('UPDATE persons SET claimed_user_id=NULL, is_claimed=FALSE WHERE id=$1', [unnoted.personId]);
    await f.db.query('UPDATE user_accounts SET person_id=NULL WHERE id=$1', [noted.userId]);
    for (const [stays, goes] of [both, [unnoted, noted]]) {
      const res = await doMerge(stays.personId, goes.personId);
      expect([res.status, res.body.errorCode, res.body.message]).toEqual([400, ErrorCode.CANNOT_MERGE_CLAIMED_PERSONS,
        'These two records belong to two different accounts, so they cannot be merged (DUP_5005).']);
      expect(await record(goes.personId)).toMatchObject({ account: goes.userId, archived: false });
    }
  });
});
