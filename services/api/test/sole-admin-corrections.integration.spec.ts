import { randomUUID } from 'crypto';
import { getCurrentBsDate } from '@kashyap/localization';
import { startedFamilies, StartedFamilies, Who } from './helpers/started-families';

/** A family admin's correction that nobody else could check, and the child mark after a correction. Every name is made up. */
describe('Corrections in a family with one admin, and the child mark', () => {
  const before = process.env.FAMILIES_CONNECT_ENABLED;
  let t: StartedFamilies;
  let count = 0;
  const thisYear = getCurrentBsDate()!.year;
  const ADULT = thisYear - 30;
  const BORDER = thisYear - 18;
  const CHILD = thisYear - 8;

  beforeAll(async () => {
    process.env.FAMILIES_CONNECT_ENABLED = 'true';
    t = await startedFamilies('sole_admin_corrections');
  }, 180000);
  afterAll(async () => {
    await t?.close();
    if (before === undefined) delete process.env.FAMILIES_CONNECT_ENABLED; else process.env.FAMILIES_CONNECT_ENABLED = before;
  });

  const send = (who: Who, type: string, targetPersonId: string, proposedChanges: object) =>
    t.call(who, 'post', '/change-requests', { type, targetPersonId, reason: 'Correcting my family', proposedChanges });
  const edit = async (who: Who, personId: string, changes: object) => {
    const res = await send(who, 'EDIT_PERSON', personId, changes);
    expect([res.status, res.body.errorCode]).toEqual([201, undefined]);
    return res.body as { id: string; status: string };
  };
  const row = async (id: string) => (await t.db.query(
    `SELECT p.is_minor_protected AS marked, p.birth_year_bs AS year, n.full_name AS name, p.living_status AS living
       FROM persons p LEFT JOIN person_names n ON n.person_id = p.id AND n.language = 'en' AND n.is_primary WHERE p.id = $1`, [id])).rows[0];
  const approve = (who: Who, id: string) => t.call(who, 'post', `/change-requests/${id}/review`, { status: 'APPROVED' });
  const actions = async (entityId: string) =>
    (await t.db.query('SELECT action, new_value FROM audit_outbox WHERE entity_id = $1 ORDER BY created_at', [entityId])).rows;

  /** A founder, their father, and the father's other child added with no birth facts (so marked). */
  const family = async () => {
    const n = ++count;
    const made = await t.start(`Owner${n} Madeup`);
    expect((await send(made.who, 'ADD_PARENT', made.who.personId, { primaryNameEnglish: `Father${n} Madeup`, gender: 'MALE' })).body.status).toBe('APPROVED');
    const father = (await t.db.query('SELECT parent_id FROM parent_links WHERE child_id = $1', [made.who.personId])).rows[0].parent_id as string;
    expect((await send(made.who, 'ADD_CHILD', father, { primaryNameEnglish: `Sister${n} Madeup`, gender: 'FEMALE' })).body.status).toBe('APPROVED');
    const sister = (await t.db.query('SELECT child_id FROM parent_links WHERE parent_id = $1 AND child_id <> $2', [father, made.who.personId])).rows[0].child_id as string;
    return { ...made, father, sister, n };
  };
  type Made = Awaited<ReturnType<typeof family>>;
  const secondAdmin = async (made: Made, personId?: string) => {
    const who = await t.member(made.branch, `Second${made.n} Madeup`);
    if (personId) {
      // Their account stands on a record that is already in the family.
      await t.db.query('UPDATE user_accounts SET person_id = NULL WHERE id = $1', [who.userId]);
      await t.db.query('UPDATE persons SET claimed_user_id = NULL, is_claimed = FALSE WHERE id = $1', [who.personId]);
      await t.f.link(who.userId, personId);
      await t.db.query('UPDATE family_memberships SET person_id = $2 WHERE account_id = $1', [who.userId, personId]);
      who.personId = personId;
    }
    await t.must(made.who, 'post', `/families/${made.family}/admins`, { personId: who.personId });
    return who;
  };

  it('the only admin’s correction of a name and a birth year counts at once, and is written down as such', async () => {
    const made = await family();
    // An ordinary member cannot check anything, so they change nothing about this.
    await t.member(made.branch, 'Plain Madeup');
    const done = await edit(made.who, made.father, { primaryNameEnglish: 'Corrected Madeup', birthYearBs: ADULT - 30 });
    expect(done.status).toBe('APPROVED');
    expect(await row(made.father)).toMatchObject({ name: 'Corrected Madeup', year: ADULT - 30 });
    expect(await actions(done.id)).toEqual(expect.arrayContaining([expect.objectContaining({
      action: 'CHANGE_REQUEST_APPLIED_WITHOUT_SECOND_ADMIN', new_value: expect.objectContaining({ appliedWithoutSecondAdmin: true }),
    })]));
    // Their own record too.
    expect((await edit(made.who, made.who.personId, { primaryNameEnglish: 'Myself Madeup' })).status).toBe('APPROVED');
  });

  it('with a second eligible admin it waits for them, as before', async () => {
    const made = await family();
    const other = await secondAdmin(made);
    const sent = await edit(made.who, made.father, { primaryNameEnglish: 'Waiting Madeup' });
    expect(sent.status).toBe('PENDING');
    expect((await approve(made.who, sent.id)).status).toBe(403);
    expect((await row(made.father)).name).toBe(`Father${made.n} Madeup`);
    expect((await approve(other, sent.id)).body.status).toBe('APPROVED');
    expect((await row(made.father)).name).toBe('Waiting Madeup');
  });

  it('a second admin who must stand aside, is suspended or is leaving does not count', async () => {
    const recused = await family();
    // The sister is the second admin, so the father is her immediate family.
    await t.db.query('UPDATE persons SET is_minor_protected = FALSE, birth_year_bs = $2 WHERE id = $1', [recused.sister, ADULT]);
    await secondAdmin(recused, recused.sister);
    expect((await edit(recused.who, recused.father, { primaryNameEnglish: 'Aside Madeup' })).status).toBe('APPROVED');

    for (const change of [
      'is_suspended = TRUE', 'is_active = FALSE', 'deleted_at = NOW()',
      "deletion_requested_at = NOW(), deletion_effective_at = NOW() + INTERVAL '30 days'",
    ]) {
      const made = await family();
      const other = await secondAdmin(made);
      await t.db.query(`UPDATE user_accounts SET ${change} WHERE id = $1`, [other.userId]);
      expect([change, (await edit(made.who, made.father, { primaryNameEnglish: 'Alone Madeup' })).status]).toEqual([change, 'APPROVED']);
    }
  });

  it('a record that is another account’s own still waits for somebody', async () => {
    const made = await family();
    const member = await t.member(made.branch, 'Theirs Madeup');
    expect((await edit(made.who, member.personId, { primaryNameEnglish: 'Changed Madeup' })).status).toBe('PENDING');
    expect((await row(member.personId)).name).toBe('Theirs Madeup');
    // Also where only the membership says whose it is.
    await t.db.query('UPDATE persons SET claimed_user_id = NULL, is_claimed = FALSE WHERE id = $1', [member.personId]);
    await t.db.query('UPDATE user_accounts SET person_id = NULL WHERE id = $1', [member.userId]);
    expect((await edit(made.who, member.personId, { primaryNameEnglish: 'Changed Madeup' })).status).toBe('PENDING');
  });

  it('an ordinary member’s correction waits, another family’s admin cannot send one, and a death is never one person’s word', async () => {
    const made = await family();
    const stranger = await family();
    const member = await t.member(made.branch, 'Member Madeup');
    const relative = await t.person(made.branch, 'Relative Madeup');
    await t.parent(member.personId, relative);
    expect((await edit(member, relative, { primaryNameEnglish: 'Member Said' })).status).toBe('PENDING');
    const across = await send(stranger.who, 'EDIT_PERSON', made.father, { primaryNameEnglish: 'Across Madeup' });
    expect(across.status).toBe(404);
    for (const changes of [{ livingStatus: 'DECEASED' }, { deathYearBs: ADULT }, { primaryNameEnglish: 'X Madeup', branchId: made.branch }]) {
      expect((await edit(made.who, made.father, changes)).status).toBe('PENDING');
    }
    expect((await send(made.who, 'REMOVE_PARENT_LINK', made.sister, { parentPersonId: made.father })).body.status).toBe('PENDING');
    expect(await row(made.father)).toMatchObject({ name: `Father${made.n} Madeup`, living: 'LIVING' });
  });

  it('two corrections at the same moment are both carried out, one after the other', async () => {
    const made = await family();
    const [a, b] = await Promise.all([
      edit(made.who, made.father, { primaryNameEnglish: 'Both Madeup' }),
      edit(made.who, made.father, { birthYearBs: ADULT - 25 }),
    ]);
    expect([a.status, b.status]).toEqual(['APPROVED', 'APPROVED']);
    expect(await row(made.father)).toMatchObject({ name: 'Both Madeup', year: ADULT - 25 });
  });

  it('the child mark is lifted only for a certain adult, and put back for a child', async () => {
    const made = await family();
    expect((await row(made.sister)).marked).toBe(true);
    await edit(made.who, made.sister, { primaryNameEnglish: 'Still Unknown' });
    expect((await row(made.sister)).marked).toBe(true);
    await edit(made.who, made.sister, { birthYearBs: BORDER });
    expect((await row(made.sister)).marked).toBe(true);
    const lifted = await edit(made.who, made.sister, { birthYearBs: ADULT });
    expect((await row(made.sister)).marked).toBe(false);
    expect((await actions(made.sister)).filter((a) => a.action === 'PERSON_MINOR_MARK_CHANGED').map((a) => a.new_value))
      .toEqual([{ isMinorProtected: false, changeRequestId: lifted.id }]);
    // A border year changes nothing on an unmarked record either.
    await edit(made.who, made.sister, { birthYearBs: BORDER });
    expect((await row(made.sister)).marked).toBe(false);
    await edit(made.who, made.sister, { birthYearBs: CHILD });
    expect((await row(made.sister)).marked).toBe(true);
    // A full adult date with a child's year beside it is a contradiction: it stays protected.
    await edit(made.who, made.sister, { birthDateBs: `${ADULT}-01-01` });
    expect((await row(made.sister)).marked).toBe(false);
    await edit(made.who, made.sister, { birthYearBs: CHILD });
    expect((await row(made.sister)).marked).toBe(true);
  });

  it('an approval by a second admin lifts the mark the same way', async () => {
    const made = await family();
    const other = await secondAdmin(made);
    const sent = await edit(made.who, made.sister, { birthYearBs: ADULT });
    expect([sent.status, (await row(made.sister)).marked]).toEqual(['PENDING', true]);
    // The second admin is the founder's member, not the sister's family, so may decide.
    expect((await approve(other, sent.id)).body.status).toBe('APPROVED');
    expect((await row(made.sister)).marked).toBe(false);
  });

  it('keeps the mark while somebody is their guardian, or somebody put it there by hand', async () => {
    const guarded = await family();
    await t.db.query('INSERT INTO person_guardians (minor_person_id, guardian_account_id, created_by) VALUES ($1, $2, $2)',
      [guarded.sister, guarded.who.userId]);
    await edit(guarded.who, guarded.sister, { birthYearBs: ADULT });
    expect((await row(guarded.sister)).marked).toBe(true);

    const hand = await family();
    const version = (await t.db.query('SELECT version FROM persons WHERE id = $1', [hand.sister])).rows[0].version;
    await t.must(hand.who, 'patch', `/genealogy/people/${hand.sister}`,
      { version, isMinorProtected: true, justificationReason: 'The family asked for this record to stay protected' });
    await edit(hand.who, hand.sister, { birthYearBs: ADULT });
    expect((await row(hand.sister)).marked).toBe(true);
  });

  it('a connected family sees the sister only after the adult year is recorded', async () => {
    const A = await family();
    const B = await t.start('Spouse Bemrai');
    await t.db.query("UPDATE persons SET gender = 'FEMALE' WHERE id = $1", [A.who.personId]);
    const inA = await t.person(A.branch, 'Spouse Bemrai');
    const inB = await t.person(B.branch, `Owner${A.n} Madeup`, '1980-01-01', 'FEMALE');
    for (const [a, b] of [[A.who.personId, inA], [B.who.personId, inB]]) {
      await t.db.query(
        "INSERT INTO spouse_links (person_id, spouse_id, status, confidence, family_id) SELECT $1, $2, 'CURRENT', 'VERIFIED', family_id FROM persons WHERE id = $1", [a, b]);
    }
    const asked = await t.must(A.who, 'post', '/family-connections', {});
    await t.must(B.who, 'post', '/family-connections/answer', { code: asked.code, accept: true });
    await t.must(A.who, 'post', `/family-connections/${asked.connectionId}/confirm`, { same: true });
    await t.db.query("UPDATE family_connections SET opens_at = CURRENT_TIMESTAMP - INTERVAL '1 second' WHERE status = 'ANSWERED'");
    const sees = async () => (await t.call(B.who, 'get', `/genealogy/people/${A.sister}`)).status;
    expect((await t.call(B.who, 'get', `/genealogy/people/${A.father}`)).status).toBe(200);
    expect(await sees()).toBe(404);
    expect((await edit(A.who, A.sister, { birthYearBs: ADULT })).status).toBe('APPROVED');
    expect(await sees()).toBe(200);
  });
});
