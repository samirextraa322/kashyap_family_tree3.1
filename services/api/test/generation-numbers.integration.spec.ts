import { startedFamilies, StartedFamilies, Who } from './helpers/started-families';
import { alignGenerations } from '../src/database/repositories/generations';

/** A parent is one generation above the child, spouses are equal, and what was chosen by number keeps reaching the same people. */
describe('Generation numbers in a family started in the app', () => {
  let t: StartedFamilies;
  let count = 0;

  beforeAll(async () => { t = await startedFamilies('generation_numbers'); }, 180000);
  afterAll(async () => { await t?.close(); });

  const add = async (who: Who, type: string, target: string, name: string, gender = 'MALE') => {
    const res = await t.call(who, 'post', '/change-requests',
      { type, targetPersonId: target, reason: 'Adding my family', proposedChanges: { primaryNameEnglish: name, gender } });
    expect([res.status, res.body.status]).toEqual([201, 'APPROVED']);
    return (await t.db.query("SELECT person_id FROM person_names WHERE full_name = $1", [name])).rows[0].person_id as string;
  };
  const numbers = async (...ids: string[]) => {
    const found = (await t.db.query('SELECT id, generation FROM persons WHERE id = ANY($1::uuid[])', [ids])).rows;
    return ids.map((id) => found.find((r) => r.id === id).generation);
  };
  const founder = async () => { const n = ++count; return { ...(await t.start(`Owner${n} Madeup`)), n }; };

  it('stays right when a parent, a grandparent, a sister and a child are added', async () => {
    const { who, n } = await founder();
    const father = await add(who, 'ADD_PARENT', who.personId, `Father${n} Madeup`);
    expect(await numbers(father, who.personId)).toEqual([1, 2]);
    const grandfather = await add(who, 'ADD_PARENT', father, `Grand${n} Madeup`);
    expect(await numbers(grandfather, father, who.personId)).toEqual([1, 2, 3]);
    const sister = await add(who, 'ADD_CHILD', father, `Sister${n} Madeup`, 'FEMALE');
    const wife = await add(who, 'ADD_SPOUSE', who.personId, `Partner${n} Madeup`, 'FEMALE');
    const child = await add(who, 'ADD_CHILD', who.personId, `Little${n} Madeup`);
    expect(await numbers(grandfather, father, who.personId, sister, wife, child)).toEqual([1, 2, 3, 3, 3, 4]);
    // The partner's father is above the whole tree as far as she goes, and nothing has to move.
    const inLaw = await add(who, 'ADD_PARENT', wife, `Inlaw${n} Madeup`);
    expect(await numbers(inLaw, wife, grandfather)).toEqual([2, 3, 1]);
  });

  it('keeps follows, notices, event guests and generation names on the same people', async () => {
    const { who, family, branch, n } = await founder();
    const child = await add(who, 'ADD_CHILD', who.personId, `Little${n} Madeup`);
    const reader = await t.member(branch, `Reader${n} Madeup`);
    await t.db.query('UPDATE persons SET generation = 2 WHERE id = $1', [reader.personId]);
    await t.db.query("INSERT INTO parent_links (parent_id, child_id, confidence, family_id) VALUES ($1, $2, 'VERIFIED', $3)",
      [who.personId, reader.personId, family]);

    await t.must(who, 'post', '/notifications/follows', { targetType: 'GENERATION', branchId: branch, generation: 2 });
    await t.must(who, 'post', '/notifications/follows', { targetType: 'GENERATION', branchId: branch, generation: 1 });
    const audience = { audienceSelection: { type: 'GENERATION', branchId: branch, generation: 2 } };
    const preview = await t.must(who, 'post', '/calendar/events/preview', audience);
    const event = await t.must(who, 'post', '/calendar/events', {
      title: 'Fictional gathering', eventType: 'KUL_PUJA', audienceScope: 'INVITED_ONLY', familyId: family,
      startsAt: new Date(Date.now() + 86400000 * 4).toISOString(), audienceSelection: audience.audienceSelection,
      audiencePreviewId: preview.previewId,
    });
    const sent = await t.must(who, 'post', '/notifications/broadcasts',
      { requestId: '7d444840-9dc0-41d1-8d9b-5c5e6f7a8b9c', title: 'Fictional notice', body: 'Fictional', scope: 'GENERATION', generation: 2, familyId: family });
    await t.db.query("INSERT INTO branch_generation_catalogue (branch_id, generation, name_nepali, name_english) VALUES ($1, 1, 'क', 'First'), ($1, 2, 'ख', 'Second')", [branch]);
    const open = (await t.db.query(
      `INSERT INTO genealogy_change_requests (requester_user_id, request_type, target_person_id, base_version, proposed_changes, reason, status)
       SELECT $1, 'UPDATE_PERSON', id, version, '{"primaryNameEnglish":"Renamed Madeup"}', 'Correcting my family', 'PENDING'
         FROM persons WHERE id = $2 RETURNING base_version`, [who.userId, child])).rows[0].base_version;
    const reach = async () => ({
      follow: (await t.db.query(`SELECT p.id FROM notification_follows f JOIN persons p ON p.branch_id = f.branch_id AND p.generation = f.generation
        WHERE f.user_id = $1 ORDER BY p.id`, [who.userId])).rows.map((r) => r.id),
      notice: (await t.must(reader, 'get', '/notifications/broadcasts')).map((b: { id: string }) => b.id),
      guests: (await t.must(who, 'post', '/calendar/events/preview',
        { audienceSelection: (await t.must(who, 'get', `/calendar/events/${event.id}`)).audienceSelection })).recipients.map((r: { personId: string }) => r.personId),
    });
    const before = await reach();
    expect(before.notice).toEqual([sent.id]);
    expect(before.guests).toContain(reader.personId);

    // With others in the family the founder's addition waits, so this one comes in by another admin's approval.
    const checker = await t.member(branch, `Checker${n} Madeup`);
    await t.must(who, 'post', `/families/${family}/admins`, { personId: checker.personId });
    const asked = await t.must(who, 'post', '/change-requests', { type: 'ADD_PARENT', targetPersonId: who.personId,
      reason: 'Adding my family', proposedChanges: { primaryNameEnglish: `Father${n} Madeup`, gender: 'MALE' } });
    expect(asked.status).toBe('PENDING');
    await t.must(checker, 'post', `/change-requests/${asked.id}/review`, { status: 'APPROVED' });
    const father = (await t.db.query('SELECT person_id FROM person_names WHERE full_name = $1', [`Father${n} Madeup`])).rows[0].person_id;
    expect(await numbers(father, who.personId, child, reader.personId)).toEqual([1, 2, 3, 3]);
    expect(await reach()).toEqual(before);
    expect((await t.db.query('SELECT generation, target_key FROM notification_follows WHERE user_id = $1 ORDER BY generation', [who.userId])).rows)
      .toEqual([{ generation: 2, target_key: `${branch}:2` }, { generation: 3, target_key: `${branch}:3` }]);
    expect((await t.db.query('SELECT generation, name_english FROM branch_generation_catalogue WHERE branch_id = $1 ORDER BY generation', [branch])).rows)
      .toEqual([{ generation: 2, name_english: 'First' }, { generation: 3, name_english: 'Second' }]);
    // The open correction is not stale.
    expect((await t.db.query('SELECT version FROM persons WHERE id = $1', [child])).rows[0].version).toBe(open);
  });

  it('leaves other trees of the same branch and other families alone', async () => {
    const a = await founder();
    const b = await founder();
    // A second tree in A's branch, joined to nobody.
    const apart = await t.person(a.branch, `Apart${a.n} Madeup`);
    const apartChild = await t.person(a.branch, `Apartchild${a.n} Madeup`);
    await t.parent(apart, apartChild);
    await t.db.query('UPDATE persons SET generation = 2 WHERE id = $1', [apartChild]);
    await t.must(a.who, 'post', '/notifications/follows', { targetType: 'GENERATION', branchId: a.branch, generation: 1 });
    await t.must(b.who, 'post', '/notifications/follows', { targetType: 'GENERATION', branchId: b.branch, generation: 1 });
    await add(a.who, 'ADD_PARENT', a.who.personId, `Father${a.n} Madeup`);
    expect(await numbers(a.who.personId, apart, apartChild, b.who.personId)).toEqual([2, 1, 2, 1]);
    const follows = async (who: Who) => (await t.db.query('SELECT generation FROM notification_follows WHERE user_id = $1', [who.userId])).rows[0].generation;
    // A shares the number with the other tree, so it goes with the follower's own.
    expect([await follows(a.who), await follows(b.who)]).toEqual([2, 1]);
  });

  it('takes two parents added at the same moment above two couples of one tree', async () => {
    const { who, n } = await founder();
    const wife = await add(who, 'ADD_SPOUSE', who.personId, `Partner${n} Madeup`, 'FEMALE');
    const [his, hers] = await Promise.all([
      add(who, 'ADD_PARENT', who.personId, `His${n} Madeup`), add(who, 'ADD_PARENT', wife, `Hers${n} Madeup`)]);
    expect(await numbers(his, hers, who.personId, wife)).toEqual([1, 1, 2, 2]);
  });

  it('keeps the numbers and records it when one person would need two', async () => {
    const { who, family, branch, n } = await founder();
    const child = await add(who, 'ADD_CHILD', who.personId, `Little${n} Madeup`);
    const grandchild = await add(who, 'ADD_CHILD', child, `Smaller${n} Madeup`);
    // A marriage between a parent and a grandchild of the same tree cannot give both one number.
    await t.db.transaction(async (client) => {
      await client.query("INSERT INTO spouse_links (person_id, spouse_id, confidence, family_id) VALUES ($1, $2, 'VERIFIED', $3)", [who.personId, grandchild, family]);
      await alignGenerations(client, who.personId, grandchild, 0);
    });
    expect(await numbers(who.personId, child, grandchild)).toEqual([1, 2, 3]);
    expect((await t.db.query("SELECT count(*)::int AS n FROM audit_outbox WHERE action = 'GENERATION_CONTRADICTION' AND entity_id = $1", [grandchild])).rows[0].n).toBe(1);
    expect(branch).toBeTruthy();
  });

  it('numbers two existing trees as one when they are linked', async () => {
    const { who, branch, n } = await founder();
    const child = await add(who, 'ADD_CHILD', who.personId, `Little${n} Madeup`);
    const elder = await t.person(branch, `Elder${n} Madeup`);
    const top = await t.person(branch, `Top${n} Madeup`);
    await t.parent(top, elder);
    await t.db.query('UPDATE persons SET generation = 2 WHERE id = $1', [elder]);
    await t.db.transaction(async (client) => {
      await t.parent(elder, who.personId);
      await alignGenerations(client, elder, who.personId, 1);
    });
    expect(await numbers(top, elder, who.personId, child)).toEqual([1, 2, 3, 4]);
  });
});
