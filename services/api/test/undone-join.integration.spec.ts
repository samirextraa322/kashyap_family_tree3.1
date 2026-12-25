import { randomUUID } from 'crypto';
import * as request from 'supertest';
import { Role } from '@kashyap/contracts';
import { ClaimsService } from '../src/modules/claims/claims.service';
import { ProfileService } from '../src/modules/profile/profile.service';
import { familyFixture, FamilyFixture, Member } from './helpers/family-fixture';

/**
 * An account joined to the wrong person, undone, and joined to the right one. Nothing of the first person stays
 * with the account, and nothing the account did stays on the first person. Made-up people only.
 */
describe('A join that was undone leaves nothing behind', () => {
  let f: FamilyFixture;
  const http = () => request(f.app.getHttpServer());
  const one = async <T = Record<string, unknown>>(sql: string, params: unknown[] = []) => (await f.db.query(sql, params)).rows[0] as T;
  const as = async (m: { userId: string }) => ({ Authorization: `Bearer ${await f.token(m.userId)}` });

  beforeAll(async () => { f = await familyFixture('undone_join'); }, 60000);
  afterAll(async () => { await f?.close(); });

  /** Maya's child Bimala has not joined; the newcomer is joined to Bimala by mistake with an approved claim. */
  async function wronglyJoined(tag: string) {
    const maya = await f.member(`Maya${tag} Fictional`);
    const newcomer = await f.member(`Newcomer${tag} Fictional`);
    const right = newcomer.personId;
    const wrong = (await f.member(`Bimala${tag} Fictional`));
    const bimala = wrong.personId;
    await f.db.query('UPDATE user_accounts SET person_id=NULL WHERE id=ANY($1::uuid[])', [[newcomer.userId, wrong.userId]]);
    await f.db.query('UPDATE persons SET claimed_user_id=NULL,is_claimed=FALSE WHERE id=ANY($1::uuid[])', [[right, bimala]]);
    await f.db.query("UPDATE persons SET birth_date_ad='1980-01-01' WHERE id=ANY($1::uuid[])", [[right, bimala, maya.personId]]);
    await f.parent(maya.personId, bimala);
    const admin = { userId: await f.account(null, Role.SUPER_ADMIN) };
    await f.db.query("DELETE FROM user_roles WHERE user_id=$1 AND role='VERIFIED_MEMBER'", [newcomer.userId]);
    const claim = await one<{ id: string }>(
      `INSERT INTO profile_claims(target_person_id,claimant_user_id,status,via,relationship_description,statement_of_truth,reviewed_at,tier2_reviewed_by)
       VALUES($1,$2,'APPROVED','invitation','Fictional',TRUE,NOW(),$3) RETURNING *`, [bimala, newcomer.userId, admin.userId]);
    await join(newcomer.userId, bimala, admin.userId);
    const undo = () => f.db.transaction((tx) => f.app.get(ClaimsService).undoApprovedJoin(tx, claim as never, admin.userId, 'Fictional: wrong person'));
    return { maya, newcomer, right, bimala, admin, undo };
  }
  async function join(userId: string, personId: string, grantedBy: string) {
    await f.db.query('UPDATE user_accounts SET person_id=$2 WHERE id=$1', [userId, personId]);
    await f.db.query('UPDATE persons SET claimed_user_id=$1,is_claimed=TRUE WHERE id=$2', [userId, personId]);
    await f.db.query(`INSERT INTO user_roles(user_id,role,branch_id,granted_by) SELECT $1,'VERIFIED_MEMBER',branch_id,$3 FROM persons WHERE id=$2`, [userId, personId, grantedBy]);
  }

  it('takes the account off the family’s events, and keeps the real person invited and unanswered', async () => {
    const s = await wronglyJoined('A');
    const event = (await http().post('/calendar/events').set(await as(s.maya)).send({
      title: 'Made-up private gathering', eventType: 'GENERAL_EVENT', audienceScope: 'INVITED_ONLY',
      startsAt: new Date(Date.now() + 6 * 86400000).toISOString(), reminderOffsets: [], invitedUserIds: [s.newcomer.userId],
    }).expect(201)).body.id as string;
    await http().get(`/calendar/events/${event}`).set(await as(s.newcomer)).expect(200);
    await http().post(`/calendar/events/${event}/rsvp`).set(await as(s.newcomer)).send({ response: 'GOING' }).expect(201);
    await s.undo();

    const seen = async () => ({
      page: (await http().get(`/calendar/events/${event}`).set(await as(s.newcomer))).status,
      list: JSON.stringify((await http().get('/calendar/events').set(await as(s.newcomer)).expect(200)).body).includes('Made-up private gathering'),
    });
    expect(await seen()).toEqual({ page: 404, list: false });
    await join(s.newcomer.userId, s.right, s.admin.userId);
    expect(await seen()).toEqual({ page: 404, list: false });
    expect(await one('SELECT invited_user_id,invited_person_id,rsvp_status,revoked_at FROM event_invitations WHERE event_id=$1 AND invited_person_id=$2', [event, s.bimala]))
      .toEqual({ invited_user_id: null, invited_person_id: s.bimala, rsvp_status: 'INVITED', revoked_at: null });
  });

  it('closes the family’s chats for the account, also after it joins the right person', async () => {
    const s = await wronglyJoined('B');
    const other = await f.member('OtherB Fictional');
    await f.db.query("UPDATE persons SET birth_date_ad='1980-01-01' WHERE id=$1", [other.personId]);
    await f.parent(s.maya.personId, other.personId);
    const direct = (await http().post('/chat/conversations').set(await as(s.maya)).send({ type: 'DIRECT', personId: s.bimala }).expect(201)).body.id as string;
    const group = (await http().post('/chat/conversations').set(await as(s.newcomer)).send({ type: 'GROUP', title: 'Made-up group', memberPersonIds: [s.maya.personId, other.personId] }).expect(201)).body.id as string;
    for (const id of [direct, group]) {
      await http().post(`/chat/conversations/${id}/messages`).set(await as(s.maya)).send({ content: 'Fictional family secret', clientMessageId: randomUUID() }).expect(201);
    }
    await s.undo();
    await join(s.newcomer.userId, s.right, s.admin.userId);

    const list = (await http().get('/chat/conversations').set(await as(s.newcomer)).expect(200)).body;
    expect(JSON.stringify(list)).not.toContain('Fictional family secret');
    for (const id of [direct, group]) {
      const read = await http().get(`/chat/conversations/${id}/messages`).set(await as(s.newcomer));
      expect(JSON.stringify(read.body)).not.toContain('Fictional family secret');
    }
    // The group the account made still has somebody who looks after it, and the others keep their messages.
    const owner = (await f.db.query("SELECT user_id FROM chat_participants WHERE conversation_id=$1 AND group_role='OWNER' AND left_at IS NULL", [group])).rows;
    expect(owner).toHaveLength(1);
    expect(owner[0].user_id).not.toBe(s.newcomer.userId);
    expect(JSON.stringify((await http().get(`/chat/conversations/${group}/messages`).set(await as(s.maya)).expect(200)).body)).toContain('Fictional family secret');
  });

  it('takes the account’s stories off the wrong person’s page', async () => {
    const s = await wronglyJoined('C');
    const direct = (await http().post('/chat/conversations').set(await as(s.maya)).send({ type: 'DIRECT', personId: s.bimala }).expect(201)).body.id as string;
    const question = (await one<{ id: string }>('SELECT id FROM cultural_weekly_questions LIMIT 1')).id;
    const send = async (m: Member, content: string) => (await http().post(`/chat/conversations/${direct}/messages`).set(await as(m)).send({ content, clientMessageId: randomUUID() }).expect(201)).body.id as string;
    const asked = await send(s.maya, 'Fictional question'), told = await send(s.newcomer, 'A stranger’s made-up story');
    await f.db.query(`INSERT INTO elder_question_answers(question_id,question_message_id,answer_message_id,conversation_id,elder_user_id,elder_person_id,asker_user_id,audience,kept_at)
      VALUES($1,$2,$3,$4,$5,$6,$7,'RELATIVES',NOW())`, [question, asked, told, direct, s.newcomer.userId, s.bimala, s.maya.userId]);
    const page = async () => JSON.stringify((await http().get(`/elder-answers/person/${s.bimala}`).set(await as(s.maya)).expect(200)).body);
    expect(await page()).toContain('made-up story');
    await s.undo();
    expect(await page()).not.toContain('made-up story');
  });

  it('puts back what the account wrote over the person’s own details and privacy, and nothing another wrote since', async () => {
    const s = await wronglyJoined('D');
    const details = () => one('SELECT current_address,occupation,education,biography,address_visibility,profile_visibility,show_in_family_line FROM persons WHERE id=$1', [s.bimala]);
    await f.db.query("UPDATE persons SET occupation='Fictional teacher',biography='Written by family',address_visibility='PRIVATE',profile_visibility='IMMEDIATE_FAMILY',show_in_family_line=FALSE WHERE id=$1", [s.bimala]);
    const profile = f.app.get(ProfileService);
    await profile.updateProfile(s.newcomer.userId, { currentAddress: 'Stranger’s made-up street 1', occupation: 'Stranger’s work', biography: 'Stranger’s life' });
    await profile.updateProfile(s.newcomer.userId, { currentAddress: 'Stranger’s made-up street 2', education: 'Stranger’s school' });
    await profile.updatePrivacySettings(s.newcomer.userId, { profileVisibility: 'PUBLIC', addressVisibility: 'PUBLIC', showInFamilyLine: true } as never);
    await f.db.query("UPDATE persons SET education='Corrected by an administrator' WHERE id=$1", [s.bimala]);
    await s.undo();
    expect(await details()).toEqual({
      current_address: null, occupation: 'Fictional teacher', education: 'Corrected by an administrator', biography: 'Written by family',
      address_visibility: 'PRIVATE', profile_visibility: 'IMMEDIATE_FAMILY', show_in_family_line: false,
    });
  });

  it('forgets the birth date the account gave as its own', async () => {
    const s = await wronglyJoined('E');
    await f.db.query('UPDATE persons SET birth_date_ad=NULL WHERE id=$1', [s.bimala]);
    await http().post('/change-requests/my-birth-date').set(await as(s.newcomer)).send({ calendar: 'AD', value: '1991-02-03' }).expect(201);
    expect(await one('SELECT birth_date_ad::text AS d FROM persons WHERE id=$1', [s.bimala])).toEqual({ d: '1991-02-03' });
    await s.undo();
    expect(await one('SELECT birth_date_ad::text AS d,birth_date_bs,birth_year_bs,birth_source FROM persons WHERE id=$1', [s.bimala]))
      .toEqual({ d: null, birth_date_bs: null, birth_year_bs: null, birth_source: 'verified' });
  });

  it('ends a request to the wrong account, so the newcomer can ask the right person', async () => {
    const s = await wronglyJoined('F');
    const child = await f.account(null, Role.REGISTERED_USER);
    await f.db.query("UPDATE user_accounts SET is_phone_verified=TRUE,unlinked_profile=$2 WHERE id=$1", [child,
      JSON.stringify({ personalProfile: { fullName: 'Fictional Newborn', nameLanguage: 'en', birthDate: { calendar: 'AD', value: '2003-04-05' } } })]);
    await f.db.query(`INSERT INTO link_requests(parent_person_id,parent_account_id,child_account_id,proposer_account_id,proposer_relation,parent_role,status,expires_at,kind)
      VALUES($1,$2,$3,$3,'PARENT_OF_ME','BIOLOGICAL','proposed',NOW()+INTERVAL '7 days','parent_child')`, [s.bimala, s.newcomer.userId, child]);
    const asked = async () => JSON.stringify((await http().get('/genealogy/link-requests').set(await as(s.newcomer)).expect(200)).body);
    expect(await asked()).toContain('"proposed"');
    await s.undo();
    expect(await asked()).not.toContain('"proposed"');
    expect((await f.db.query("SELECT 1 FROM link_requests WHERE parent_person_id=$1 AND status IN ('proposed','half_accepted','needs_review')", [s.bimala])).rows).toEqual([]);
  });

  it('takes away posts for relatives, so the right family never reads them with the first family’s comments', async () => {
    const s = await wronglyJoined('G');
    const aunt = await f.member('AuntG Fictional');
    await f.parent(aunt.personId, s.right);
    const write = async (audience: string) => (await http().post('/community/posts').set(await as(s.newcomer))
      .send({ title: 'Made-up', content: `Fictional news for ${audience}`, category: 'DISCUSSION', audience }).expect(201)).body.id as string;
    const family = await write('RELATIVES'), open = await write('EVERYONE');
    await f.db.query("UPDATE community_posts SET status='PUBLISHED' WHERE id=ANY($1::uuid[])", [[family, open]]);
    await http().post(`/community/posts/${family}/comments`).set(await as(s.maya)).send({ content: 'Fictional family secret' }).expect(201);
    await s.undo();
    await join(s.newcomer.userId, s.right, s.admin.userId);
    for (const reader of [aunt, s.newcomer, s.maya]) {
      expect((await http().get(`/community/posts/${family}/comments`).set(await as(reader))).status).toBe(404);
      expect((await http().get(`/community/posts/${open}`).set(await as(reader))).status).toBe(200);
    }
  });
});
