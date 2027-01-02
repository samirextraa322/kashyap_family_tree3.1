import { randomUUID } from 'crypto';
import { startedFamilies, StartedFamilies } from './helpers/started-families';
import { duringTreeChange } from './helpers/tree-change';

/** Starting a family: who may, what is made, twice, limits, switch off. Every name is made up. */
describe('Starting a family', () => {
  let t: StartedFamilies;
  const count = async (table: string) => (await t.db.query(`SELECT count(*)::int AS n FROM ${table}`)).rows[0].n as number;
  beforeAll(async () => { t = await startedFamilies('family_start_test'); }, 120000);
  afterAll(async () => { await t.close(); });

  it('makes the family, a branch, the starter as its first person and owner, in one go', async () => {
    const who = await t.newcomer('Tika Madeup', '1970-05-04', 'FEMALE');
    const made = await t.must(who, 'post', '/families', { clientRequestId: randomUUID(), nameNepali: 'काल्पनिक परिवार', originPlace: 'Dharan' });
    expect(made).toMatchObject({ nameNepali: 'काल्पनिक परिवार', nameEnglish: null, originPlace: 'Dharan', role: 'OWNER', isActive: true, memberCount: 1, peopleCount: 1, canManageAdmins: true, additionsCountAtOnce: true });
    expect(made.admins).toEqual([expect.objectContaining({ personId: made.personId, nameEnglish: 'Tika Madeup', role: 'OWNER' })]);
    const row = (await t.db.query(
      `SELECT p.gender, p.family_id, p.birth_date_ad::text AS born, p.claimed_user_id, u.person_id, p.id, p.gotra
         FROM persons p JOIN user_accounts u ON u.id = $1 WHERE p.id = $2`, [who.userId, made.personId])).rows[0];
    expect(row).toMatchObject({ gender: 'FEMALE', family_id: made.familyId, born: '1970-05-04', claimed_user_id: who.userId, person_id: row.id, gotra: null });
    const roles = (await t.db.query('SELECT role, family_grant FROM user_roles WHERE user_id=$1 AND branch_id IS NOT NULL ORDER BY role', [who.userId])).rows;
    expect(roles).toEqual([{ role: 'BRANCH_ADMIN', family_grant: true }, { role: 'VERIFIED_MEMBER', family_grant: false }]);
    const mine = await t.must(who, 'get', '/families/mine');
    expect(mine.families).toHaveLength(1);
    expect(mine).toMatchObject({ canStartFamily: false, cannotStartReason: 'ALREADY_IN_A_FAMILY' });
  });

  it('two taps make one family', async () => {
    const who = await t.newcomer('Dolma Madeup');
    const before = [await count('families'), await count('persons')];
    const body = { clientRequestId: randomUUID(), nameEnglish: 'Twice Madeup' };
    const [a, b] = await Promise.all([t.call(who, 'post', '/families', body), t.call(who, 'post', '/families', body)]);
    expect([a.status, b.status]).toEqual([201, 201]);
    expect(a.body.familyId).toBe(b.body.familyId);
    expect([await count('families'), await count('persons')]).toEqual([before[0] + 1, before[1] + 1]);
  });

  it('a skipped name is the screen’s own words, never a surname', async () => {
    const who = await t.newcomer('Kamal Surnamed');
    expect(await t.must(who, 'post', '/families', { clientRequestId: randomUUID() })).toMatchObject({ nameNepali: 'मेरो परिवार', nameEnglish: 'My Family' });
  });

  it('refuses long names and odd characters, and makes nothing', async () => {
    const who = await t.newcomer('Ramesh Madeup');
    const before = await count('families');
    for (const nameEnglish of ['x'.repeat(61), '<b>bold</b>', '12345', 'a\u0007b']) {
      expect((await t.call(who, 'post', '/families', { clientRequestId: randomUUID(), nameEnglish })).status).toBe(400);
    }
    expect((await t.call(who, 'post', '/families', { clientRequestId: randomUUID(), gotra: 'X' })).status).toBe(400);
    expect(await count('families')).toBe(before);
  });

  it('refuses a child, an unverified account and an account without its details', async () => {
    const child = await t.newcomer('Young Madeup', `${new Date().getFullYear() - 10}-01-01`);
    const unverified = await t.newcomer('Unsure Madeup');
    await t.db.query('UPDATE user_accounts SET is_phone_verified = FALSE WHERE id = $1', [unverified.userId]);
    const bare = await t.newcomer('Bare Madeup');
    await t.db.query("UPDATE user_accounts SET unlinked_profile = '{}' WHERE id = $1", [bare.userId]);
    const before = await count('families');
    for (const [who, code] of [[child, 'MINOR_NOT_ALLOWED'], [unverified, 'ACCOUNT_NOT_VERIFIED'], [bare, 'PROFILE_REQUIRED']] as const) {
      const res = await t.call(who, 'post', '/families', { clientRequestId: randomUUID() });
      expect([res.status < 500, res.body.errorCode ?? res.body.code]).toEqual([true, code]);
      expect((await t.must(who, 'get', '/families/mine')).cannotStartReason).toBe(code);
    }
    expect(await count('families')).toBe(before);
  });

  it('refuses a second family for somebody who has a place in one, or has asked to join', async () => {
    const inA = await t.f.member('Already Zalkul');
    const asA = { token: await t.f.token(inA.userId) };
    await t.db.query('INSERT INTO family_memberships (account_id, family_id, person_id) SELECT $1, family_id, id FROM persons WHERE id=$2', [inA.userId, inA.personId]);
    expect((await t.call(asA, 'post', '/families', { clientRequestId: randomUUID() })).body.errorCode).toBe('ALREADY_IN_A_FAMILY');
    const asking = await t.newcomer('Asking Madeup');
    await t.db.query("INSERT INTO profile_claims(target_person_id,claimant_user_id,status,relationship_description,statement_of_truth) VALUES($1,$2,'PENDING_TIER1','x',TRUE)",
      [await t.f.person('Claimed Zalkul'), asking.userId]);
    expect((await t.call(asking, 'post', '/families', { clientRequestId: randomUUID() })).body.errorCode).toBe('JOIN_ALREADY_ASKED');
  });

  it('allows one start a day and three in all for an account that keeps leaving', async () => {
    const who = await t.newcomer('Leaver Madeup');
    const leave = async () => {
      await t.db.query('DELETE FROM user_roles WHERE user_id=$1 AND branch_id IS NOT NULL', [who.userId]);
      await t.db.query('DELETE FROM family_memberships WHERE account_id=$1', [who.userId]);
      await t.db.query('UPDATE persons SET claimed_user_id=NULL, is_claimed=FALSE WHERE claimed_user_id=$1', [who.userId]);
      await t.db.query('UPDATE user_accounts SET person_id=NULL WHERE id=$1', [who.userId]);
    };
    const start = () => t.call(who, 'post', '/families', { clientRequestId: randomUUID() });
    expect((await start()).status).toBe(201);
    await leave();
    const tooSoon = await start();
    expect([tooSoon.status, tooSoon.body.errorCode]).toEqual([429, 'FAMILY_TOO_SOON']);
    for (let i = 0; i < 2; i++) {
      await t.db.query("UPDATE families SET created_at = NOW() - INTERVAL '3 days' WHERE created_by=$1", [who.userId]);
      expect((await start()).status).toBe(201);
      await leave();
    }
    await t.db.query("UPDATE families SET created_at = NOW() - INTERVAL '3 days' WHERE created_by=$1", [who.userId]);
    expect((await start()).body.errorCode).toBe('FAMILY_LIMIT_REACHED');
  });

  it('what the founder adds counts at once, also a grandparent, and stops counting at once when somebody joins', async () => {
    const { who, family, branch } = await t.start('Founder Madeup');
    const add = (type: string, targetPersonId: string, name: string, extra: object = {}) => t.call(who, 'post', '/change-requests',
      { type, targetPersonId, reason: 'Adding my family', proposedChanges: { primaryNameEnglish: name, ...extra } });
    const father = await add('ADD_PARENT', who.personId, 'Elder Madeup', { gender: 'MALE', livingStatus: 'DECEASED' });
    expect([father.status, father.body.status]).toEqual([201, 'APPROVED']);
    const fatherId = (await t.db.query('SELECT parent_id FROM parent_links WHERE child_id=$1', [who.personId])).rows[0].parent_id;
    expect((await add('ADD_PARENT', fatherId, 'Grand Madeup', { gender: 'MALE' })).body.status).toBe('APPROVED');
    expect((await add('ADD_SPOUSE', who.personId, 'Partner Madeup', { gender: 'FEMALE' })).body.status).toBe('APPROVED');
    expect((await add('ADD_CHILD', who.personId, 'Little Madeup')).body.status).toBe('APPROVED');
    // A second birth father does not fit, and is not left waiting for nobody.
    expect((await add('ADD_PARENT', who.personId, 'Other Madeup', { gender: 'MALE' })).body.errorCode).toBe('ADDITION_DOES_NOT_FIT');
    expect((await t.db.query("SELECT count(*)::int AS n FROM persons WHERE family_id=$1", [family])).rows[0].n).toBe(5);
    expect((await t.db.query("SELECT count(*)::int AS n FROM genealogy_change_requests WHERE requester_user_id=$1 AND status<>'APPROVED'", [who.userId])).rows[0].n).toBe(0);

    await t.member(branch, 'Joined Madeup');
    const later = await add('ADD_CHILD', who.personId, 'Later Madeup');
    expect(later.body.status).toBe('PENDING');
  });

  it('a founder’s family sending says each one is added, also when sent again', async () => {
    const { who } = await t.start('Sender Madeup');
    const body = { sendingId: randomUUID(), people: [{ key: 'f-1', relation: 'PARENT', primaryNameEnglish: 'Father Madeup', livingStatus: 'LIVING', gender: 'MALE' }] };
    for (let i = 0; i < 2; i++) {
      const res = await t.must(who, 'post', '/change-requests/family-sending', body);
      expect(res.people).toEqual([expect.objectContaining({ key: 'f-1', status: 'SENT', added: true })]);
    }
  });

  it('a founder’s sending and a single addition at once take the tree and the member in one order', async () => {
    const { who } = await t.start('Queued Madeup');
    const body = { sendingId: randomUUID(), people: [{ key: 'f-1', relation: 'PARENT', primaryNameEnglish: 'Queued Father', livingStatus: 'LIVING', gender: 'MALE' }] };
    // What a single addition by the same member does: the tree, then the member's own lock.
    const res = await duringTreeChange(t.db, "SELECT pg_advisory_xact_lock(hashtext('family-add:' || $1))", [who.userId],
      () => t.must(who, 'post', '/change-requests/family-sending', body));
    expect(res.people).toEqual([expect.objectContaining({ key: 'f-1', status: 'SENT', added: true })]);
  });

  it('an ordinary member of the first family still waits', async () => {
    const inA = await t.f.member('Waiting Zalkul');
    await t.db.query('INSERT INTO family_memberships (account_id, family_id, person_id) SELECT $1, family_id, id FROM persons WHERE id=$2', [inA.userId, inA.personId]);
    const res = await t.call({ token: await t.f.token(inA.userId) }, 'post', '/change-requests',
      { type: 'ADD_CHILD', targetPersonId: inA.personId, reason: 'Adding', proposedChanges: { primaryNameEnglish: 'Child Zalkul' } });
    expect(res.body.status).toBe('PENDING');
  });

  it('with the switch off there is nothing: no start, no list, and the app is told so', async () => {
    const who = await t.newcomer('Switched Madeup');
    expect((await t.must(who, 'get', '/capabilities')).familiesStart).toBe(true);
    process.env.FAMILIES_START_ENABLED = 'false';
    try {
      expect((await t.call(who, 'post', '/families', { clientRequestId: randomUUID() })).status).toBe(404);
      expect((await t.call(who, 'get', '/families/mine')).status).toBe(404);
      expect((await t.must(who, 'get', '/capabilities')).familiesStart).toBe(false);
    } finally { process.env.FAMILIES_START_ENABLED = 'true'; }
  });
});
