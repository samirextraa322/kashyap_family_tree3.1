import { randomUUID } from 'crypto';
import { startedFamilies, StartedFamilies, Who } from './helpers/started-families';

/** "To review" for a family's owner and admins: what waits, what it shows, and who is kept out. Made-up names. */
describe('A family admin’s waiting requests, for the app', () => {
  let t: StartedFamilies;
  let owner: Who, admin: Who, member: Who, other: Who, newcomer: Who;
  let B: string, branchB: string, C: string, target: string, claim: string;
  const claims = (who: Who, family = B) => t.call(who, 'get', `/claims/to-decide?familyId=${family}`);
  const changes = (who: Who, family = B) => t.call(who, 'get', `/change-requests/to-decide?familyId=${family}`);
  const ids = (res: { body: { id: string }[] }) => res.body.map((item) => item.id);

  beforeAll(async () => {
    t = await startedFamilies('review_queue_test');
    const b = await t.start('Bimala Madeup', 'Bemba family');
    owner = b.who; B = b.family; branchB = b.branch;
    member = await t.member(branchB, 'Mohan Madeup');
    admin = await t.member(branchB, 'Asmita Madeup');
    await t.parent(owner.personId, member.personId);
    await t.must(owner, 'post', `/families/${B}/admins`, { personId: admin.personId });
    const c = await t.start('Chitra Madeup', 'Other family');
    other = c.who; C = c.family;
    target = await t.person(branchB, 'Niraj Madeup');
    newcomer = await t.newcomer('Niraj Newcomer');
    claim = (await t.db.query(
      `INSERT INTO profile_claims(target_person_id,claimant_user_id,status,relationship_description,statement_of_truth)
       VALUES($1,$2,'PENDING_TIER1','That is me',TRUE) RETURNING id`, [target, newcomer.userId])).rows[0].id;
  }, 180000);
  afterAll(async () => { await t?.close(); });

  it('is for the family’s own admins only', async () => {
    for (const list of [claims, changes]) {
      for (const who of [member, other, newcomer]) {
        const res = await list(who);
        expect([res.status, res.body.errorCode]).toEqual([403, 'FAMILY_ADMIN_REQUIRED']);
        expect(JSON.stringify(res.body)).not.toContain('Niraj');
      }
      expect((await list(owner, C)).status).toBe(403);
      expect((await list(owner, randomUUID())).status).toBe(403);
      expect((await list(owner, 'x')).status).toBe(403);
      expect((await list({ ...owner, token: '' })).status).toBe(401);
      expect((await list(other, C)).body).toEqual([]);
    }
  });

  it('shows who says they are whom, the first yes, and that the second needs another admin', async () => {
    const [card] = (await claims(owner)).body;
    expect(card).toMatchObject({
      id: claim, status: 'PENDING_TIER1', claimantName: 'Niraj Newcomer', said: 'That is me', firstYesBy: null,
      block: null, otherReviewer: true, warnings: [], personName: { en: 'Niraj Madeup' },
    });
    await t.must(owner, 'post', `/claims/${claim}/tier1-review`, { decision: 'VOUCHED', notes: 'I know them' });
    const [mine] = (await claims(owner)).body;
    expect(mine).toMatchObject({ status: 'PENDING_TIER2', block: 'FIRST_REVIEWER', firstYesBy: { name: 'Bimala Madeup', you: true } });
    expect((await claims(admin)).body[0]).toMatchObject({ block: null, firstYesBy: { you: false } });
    await t.must(admin, 'post', `/claims/${claim}/tier2-review`, { decision: 'APPROVED', notes: 'Agreed' });
    expect((await claims(admin)).body).toEqual([]);
  });

  it('marks a protected child and says when nobody else could decide', async () => {
    const child = await t.person(branchB, 'Little Madeup', '2020-01-01');
    await t.db.query('UPDATE persons SET is_minor_protected = TRUE WHERE id = $1', [child]);
    const who = await t.newcomer('Little Newcomer');
    const id = (await t.db.query(
      `INSERT INTO profile_claims(target_person_id,claimant_user_id,status,relationship_description,statement_of_truth)
       VALUES($1,$2,'PENDING_TIER1','Me',TRUE) RETURNING id`, [child, who.userId])).rows[0].id;
    expect((await claims(owner)).body[0]).toMatchObject({ id, warnings: ['PROTECTED_CHILD'] });
    await t.db.query("UPDATE user_accounts SET is_suspended = TRUE WHERE id = $1", [admin.userId]);
    expect((await claims(owner)).body[0].otherReviewer).toBe(false);
    await t.db.query("UPDATE user_accounts SET is_suspended = FALSE WHERE id = $1", [admin.userId]);
    await t.db.query("UPDATE profile_claims SET status = 'WITHDRAWN' WHERE id = $1", [id]);
  });

  it('shows only what differs in a correction, never the admin’s own request', async () => {
    const sent = await t.must(member, 'post', '/change-requests', {
      type: 'EDIT_PERSON', targetPersonId: member.personId, reason: 'Fix',
      proposedChanges: { primaryNameEnglish: 'Mohan Corrected', gender: 'MALE' },
    });
    expect(sent.status).toBe('PENDING');
    const [card] = (await changes(admin)).body;
    expect(card).toMatchObject({
      id: sent.id, type: 'EDIT_PERSON', requesterName: { en: 'Mohan Madeup' }, personName: { en: 'Mohan Madeup' },
      block: null, warnings: [], changes: [{ field: 'primaryNameEnglish', old: 'Mohan Madeup', new: 'Mohan Corrected' }],
    });
    // The owner is the sender's parent: listed, without the details, for another admin to decide.
    expect((await changes(owner)).body[0]).toMatchObject({ id: sent.id, block: 'CLOSE_FAMILY', changes: [], otherReviewer: true });
    const own = await t.must(admin, 'post', '/change-requests',
      { type: 'ADD_CHILD', targetPersonId: admin.personId, reason: 'My child', proposedChanges: { primaryNameEnglish: 'Sabin Madeup', birthYearBs: 2040 } });
    expect(ids(await changes(admin))).not.toContain(own.id);
    expect((await changes(owner)).body.find((item: { id: string }) => item.id === own.id)).toMatchObject({
      type: 'ADD_CHILD', addedName: { en: 'Sabin Madeup' }, personName: { en: 'Asmita Madeup' }, linksExisting: false,
      changes: [{ field: 'birthYearBs', old: null, new: 2040 }],
    });
    expect((await changes(other, C)).body).toEqual([]);
    await t.must(admin, 'post', `/change-requests/${sent.id}/review`, { status: 'REJECTED', reviewNotes: 'No' });
    expect(ids(await changes(admin))).not.toContain(sent.id);
  });

  it('warns of a person who may already be there, and of a relative who said it is not right', async () => {
    await t.parent(member.personId, await t.person(branchB, 'Kiran Madeup', '1984-01-01'));
    const sent = await t.must(member, 'post', '/change-requests',
      { type: 'ADD_CHILD', targetPersonId: member.personId, reason: 'Child', proposedChanges: { primaryNameEnglish: 'Kiran Madeup', gender: 'MALE', birthYearBs: 2040 } });
    await t.db.query("UPDATE genealogy_change_requests SET relative_state = 'OBJECTED' WHERE id = $1", [sent.id]);
    const card = (await changes(admin)).body.find((item: { id: string }) => item.id === sent.id);
    expect(card.warnings).toEqual(expect.arrayContaining(['RELATIVE_OBJECTED', 'POSSIBLE_DUPLICATE']));
    // While a relative is still being asked, it is not the admin's yet.
    await t.db.query("UPDATE genealogy_change_requests SET relative_state = 'OPEN', relative_expires_at = NOW() + INTERVAL '1 day' WHERE id = $1", [sent.id]);
    expect(ids(await changes(admin))).not.toContain(sent.id);
  });
});
