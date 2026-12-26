import { ThrottlerStorage } from '@nestjs/throttler';
import { additionReviewers } from '../src/database/repositories/addition-reviewers';
import { FIRST_FAMILY_ID } from '../src/database/repositories/families';
import { hiddenIds } from '../src/modules/auth';
import { twoFamilies, TwoFamilies } from './helpers/two-families';

/** One person in two families: what they write goes to one of them, and nobody crosses over through them. */
describe('Writing as a member of two families', () => {
  let t: TwoFamilies;
  beforeAll(async () => {
    t = await twoFamilies('family_walls_writes');
    jest.spyOn(t.f.moduleRef.get<ThrottlerStorage>(ThrottlerStorage, { strict: false }), 'increment')
      .mockResolvedValue({ totalHits: 1, timeToExpire: 60, isBlocked: false, timeToBlockExpire: 0 });
    // ZalAsha is of the first family by their person, and also a member of family B.
    await t.db.query('INSERT INTO family_memberships(account_id,family_id) VALUES($1,$2)', [t.A.asha.userId, t.B.family]);
  }, 180000);
  afterAll(async () => { await t?.close(); });

  const familyOf = async (table: string, id: string) => (await t.db.query(`SELECT family_id FROM ${table} WHERE id=$1`, [id])).rows[0].family_id;
  const post = (extra: object) => t.call(t.A.asha, 'post', '/community/posts', { title: 'Fictional', content: 'Fictional words', category: 'DISCUSSION', ...extra });
  const event = (extra: object) => t.call(t.A.asha, 'post', '/calendar/events', { title: 'Fictional', description: 'Fictional', location: 'Fictional',
    eventType: 'GENERAL_EVENT', audienceScope: 'INVITED_ONLY', startsAt: new Date(Date.now() + 5 * 86_400_000).toISOString(), reminderOffsets: [], ...extra });

  it('writes into the family of their own person when none is chosen, else into the chosen one', async () => {
    for (const [extra, family] of [[{}, FIRST_FAMILY_ID], [{ familyId: t.B.family }, t.B.family]] as const) {
      const res = await post(extra);
      expect([res.status, res.body.message]).toEqual([201, undefined]);
      expect(await familyOf('community_posts', res.body.id)).toBe(family);
    }
    const made = await event({ familyId: t.B.family, invitedUserIds: [] });
    expect([made.status, made.body.message]).toEqual([201, undefined]);
    expect(await familyOf('calendar_events', made.body.id)).toBe(t.B.family);
  });

  it('answers the same for a family they are not in and for one that does not exist', async () => {
    const other = (await t.db.query("INSERT INTO families(name_english) VALUES('Third Madeup family') RETURNING id")).rows[0].id;
    const [theirs, none] = [await post({ familyId: other }), await post({ familyId: '11111111-1111-4111-8111-111111111111' })];
    expect([theirs.status, theirs.body.errorCode]).toEqual([404, 'FAMILY_NOT_FOUND']);
    expect([none.status, none.body.errorCode]).toEqual([404, 'FAMILY_NOT_FOUND']);
  });

  it('does not put somebody of one family on an event of the other', async () => {
    const before = (await t.db.query('SELECT count(*)::int AS n FROM event_invitations')).rows[0].n;
    const res = await event({ invitedUserIds: [t.B.member.userId] });
    expect(res.status).toBe(403);
    expect((await t.db.query('SELECT count(*)::int AS n FROM event_invitations')).rows[0].n).toBe(before);
  });

  it('does not make a group of people who share no family', async () => {
    await t.db.query("UPDATE persons SET profile_visibility='PUBLIC' WHERE id=$1", [t.B.member.personId]);
    // Each of them alone may be in a group with the writer; the two together may not.
    const res = await t.call(t.A.asha, 'post', '/chat/conversations', { type: 'GROUP', title: 'Fictional group', memberPersonIds: [t.A.open.personId, t.B.member.personId] });
    expect(res.status).toBe(403);
  });

  it('asks only admins of the request’s family to look at a request to be added', async () => {
    const newcomer = await t.B.newcomer('Bemwaiting');
    const request = (await t.db.query(`INSERT INTO genealogy_change_requests(requester_user_id,request_type,status,base_version,version,proposed_changes,reason,resubmission_count)
      VALUES($1,'ADD_ME','PENDING',0,1,$2,'Fictional',0) RETURNING id`, [newcomer.userId, JSON.stringify({ relativePersonId: t.B.people.Bemmember })])).rows[0].id;
    const asked = await t.db.transaction((tx) => additionReviewers(tx, request));
    expect(asked).not.toContain(t.A.chief.userId);
  });

  it('hides a QR code of one family from the other, and shows it to its own', async () => {
    const code = (await t.db.query(`INSERT INTO qr_join_codes(target_person_id,inviter_user_id,inviter_person_id,inviter_session_id,token_hash,expires_at)
      VALUES($1,$2,$3,gen_random_uuid(),repeat('a',64),NOW()+INTERVAL '5 minutes') RETURNING id`, [t.A.open.personId, t.A.chief.userId, t.A.open.personId])).rows[0].id;
    expect(await hiddenIds(t.db, t.B.member.userId, [code])).toEqual([code]);
    expect(await hiddenIds(t.db, null, [code])).toEqual([code]);
    expect(await hiddenIds(t.db, t.A.chief.userId, [code])).toEqual([]);
  });
});
