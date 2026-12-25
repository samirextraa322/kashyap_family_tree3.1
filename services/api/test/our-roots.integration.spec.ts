import * as request from 'supertest';
import { ChangeRequestStatus, ChangeRequestType, Role } from '@kashyap/contracts';
import { ChangeRequestsService } from '../src/modules/change-requests/change-requests.service';
import type { AuthenticatedUser } from '../src/modules/auth';
import { familyFixture, FamilyFixture } from './helpers/family-fixture';

/** OUR-ROOTS: made-up people, made-up gotras ("क-गोत्र") and made-up texts only. */
describe('Our roots (PostgreSQL/HTTP)', () => {
  let f: FamilyFixture;
  let otherBranch: string;
  const token: Record<string, string> = {};
  const user: Record<string, string> = {};
  const person: Record<string, string> = {};

  const get = (who: string, url: string) => request(f.app.getHttpServer()).get(url).set({ Authorization: `Bearer ${token[who]}` });
  const post = (who: string, url: string, body: object = {}) =>
    request(f.app.getHttpServer()).post(url).set({ Authorization: `Bearer ${token[who]}` }).send(body);
  const page = async (who: string) => (await get(who, '/our-roots').expect(200)).body;
  const topic = async (who: string, name: string) => (await page(who)).topics.find((t: { topic: string }) => t.topic === name);
  const texts = async (who: string, name: string) => (await topic(who, name)).texts.map((t: { text: string }) => t.text);
  const write = async (who: string, body: object) => (await post(who, '/our-roots/texts', body).expect(201)).body.id as string;
  const move = async (who: string, id: string, action: string, extra: object = {}) => {
    const d = (await get('admin', `/cultural/content/documents/${id}`).expect(200)).body;
    return post(who, `/cultural/content/documents/${id}/transition`, { version: d.version, revision: d.revision.revision, action, ...extra });
  };
  const approve = async (id: string, who = 'admin') => expect((await move(who, id, 'APPROVE')).status).toBe(201);
  const set = (who: string, sql: string, value: unknown) => f.db.query(`UPDATE persons SET ${sql} WHERE id = $1`, [person[who], value]);

  async function join(key: string, name: string, role = Role.VERIFIED_MEMBER, opts = {}) {
    user[key] = await f.account(null, role);
    person[key] = await f.person(name, opts);
    await f.link(user[key], person[key]);
    token[key] = await f.token(user[key]);
  }

  beforeAll(async () => {
    f = await familyFixture('our_roots');
    otherBranch = (await f.db.query("INSERT INTO branches(code,name_nepali,name_english) VALUES('B-OTHER','अर्को','Other Branch') RETURNING id")).rows[0].id;
    await join('asha', 'Asha Madeup', Role.VERIFIED_MEMBER, { gender: 'FEMALE' });
    await join('brother', 'Bina Madeup');
    await join('distant', 'Dhan Madeup'); // same branch, no link to the others
    await join('stranger', 'Sano Madeup');
    await join('samegotra', 'Gita Madeup');
    await join('newcomer', 'Naya Madeup', Role.REGISTERED_USER);
    for (const [key, role] of [['admin', Role.CENTRAL_ADMIN], ['historian', Role.CULTURAL_HISTORIAN]] as const) {
      user[key] = await f.account(null, role);
      token[key] = await f.token(user[key]);
    }
    user.unlinked = await f.account(null, Role.REGISTERED_USER);
    token.unlinked = await f.token(user.unlinked);
    await set('stranger', 'branch_id = $2', otherBranch);
    await set('samegotra', 'branch_id = $2', otherBranch);
    await set('samegotra', 'gotra = $2', 'क-गोत्र');
    await set('asha', 'gotra = $2', 'क-गोत्र');

    // greatgrand -> grand -> father -> asha + brother; the mother is recorded too.
    for (const [key, name, gender] of [['father', 'Father Madeup', 'MALE'], ['mother', 'Mother Madeup', 'FEMALE'],
      ['grand', 'Grand Madeup', 'MALE'], ['great', 'Great Madeup', 'MALE']]) {
      person[key] = await f.person(name, { gender, living: 'DECEASED' });
    }
    for (const [a, b] of [['great', 'grand'], ['grand', 'father'], ['father', 'asha'], ['mother', 'asha'], ['father', 'brother']]) {
      await f.parent(person[a], person[b]);
    }
  }, 120000);
  afterAll(async () => { if (f) await f.close(); });

  describe('my vansha', () => {
    it('names the oldest forefather by the father line and counts only people the viewer may see', async () => {
      const { vansha } = await page('asha');
      expect(vansha).toMatchObject({
        gotra: 'क-गोत्र', gotraConfirmed: true, branchEnglish: 'Fictional Branch',
        forefather: { personId: person.great, nameEnglish: 'Great Madeup', generationsBack: 3 }, people: 6, generations: 4,
      });
      await set('grand', 'profile_visibility = $2', 'PRIVATE');
      const hidden = (await page('asha')).vansha;
      // The way up stops at a hidden person: neither they nor anyone behind them is named or counted as an ancestor.
      expect(hidden.forefather).toMatchObject({ personId: person.father, generationsBack: 1 });
      expect(hidden.people).toBe(5);
      expect(JSON.stringify(hidden)).not.toContain('Grand');
      await set('grand', 'profile_visibility = $2', 'VERIFIED_COMMUNITY');
    });

    it('never states a gotra nobody recorded, and says when the recorded one is only the old default', async () => {
      expect((await page('distant')).vansha).toMatchObject({ gotra: null, gotraConfirmed: false, forefather: null, people: 1, generations: 1 });
      await set('distant', 'gotra = $2', 'कश्यप');
      await set('distant', 'created_at = $2', '2020-01-01');
      expect((await page('distant')).vansha).toMatchObject({ gotra: 'कश्यप', gotraConfirmed: false });
      await post('distant', '/our-roots/texts', { topic: 'PRAVAR', text: 'Made-up', scope: 'GOTRA' }).expect(403);
      await set('distant', 'gotra = $2', null);
    });

    it('tells someone outside the tree nothing about any family', async () => {
      expect(await page('unlinked')).toEqual({ linked: false, canWrite: false, canWriteArticles: false, vansha: null, topics: [] });
      await post('unlinked', '/our-roots/texts', { topic: 'VILLAGE', text: 'Made-up' }).expect(403);
      await request(f.app.getHttpServer()).get('/our-roots').expect(401);
    });

    it('a gotra asked for through a change request is recorded only once somebody else approves it', async () => {
      const service = f.moduleRef.get(ChangeRequestsService);
      const ask = (gotra: unknown) => post('distant', '/change-requests', {
        type: ChangeRequestType.EDIT_PERSON, targetPersonId: person.distant, proposedChanges: { gotra }, reason: 'Told at home',
      });
      for (const bad of ['', '   ', null, 5, 'x'.repeat(101)]) await ask(bad).expect(400);
      const id = (await ask('ख-गोत्र').expect(201)).body.id;
      expect((await page('distant')).vansha).toMatchObject({ gotra: null, gotraAsked: true });
      const reviewer = { id: user.admin, roles: [Role.SUPER_ADMIN], roleAssignments: [], branchIds: [] } as unknown as AuthenticatedUser;
      const seen = await service.getRequestById(id, reviewer);
      expect(seen.visualDiff?.fields).toEqual([expect.objectContaining({ field: 'gotra', fieldLabelEnglish: 'Gotra', newValue: 'ख-गोत्र' })]);
      await service.reviewRequest(id, reviewer, { status: ChangeRequestStatus.APPROVED, reviewNotes: 'Checked' });
      expect((await page('distant')).vansha).toMatchObject({ gotra: 'ख-गोत्र', gotraConfirmed: true, gotraAsked: false });
      const row = (await f.db.query('SELECT gotra_checked_at, gender, birth_date_ad IS NOT NULL AS born FROM persons WHERE id=$1', [person.distant])).rows[0];
      expect(row).toMatchObject({ gender: 'MALE', born: true });
      expect(row.gotra_checked_at).not.toBeNull();
      await set('distant', 'gotra = $2', null);
    });
  });

  describe('what the family knows', () => {
    it('shows a text to the branch only after a second person checked it, and never to another family', async () => {
      const id = await write('asha', { topic: 'KULDEVTA', text: 'Made-up kuldevta story', toldBy: 'Test Grandmother' });
      expect(await texts('brother', 'KULDEVTA')).toEqual([]);
      expect((await topic('asha', 'KULDEVTA')).waiting).toEqual([expect.objectContaining({ id, state: 'WAITING', text: 'Made-up kuldevta story' })]);
      expect((await topic('brother', 'KULDEVTA')).waiting).toEqual([]);

      await approve(id);
      expect((await topic('brother', 'KULDEVTA')).texts).toEqual([expect.objectContaining({
        text: 'Made-up kuldevta story', toldBy: 'Test Grandmother', scope: 'BRANCH', mine: false, writerEnglish: 'Asha Madeup', writtenAt: expect.any(String),
      })]);
      for (const outsider of ['stranger', 'samegotra']) expect(await texts(outsider, 'KULDEVTA')).toEqual([]);
      // A linked account that is not a member yet reads none, in the same branch too.
      expect(await texts('newcomer', 'KULDEVTA')).toEqual([]);
    });

    it('never reaches the stories everybody reads', async () => {
      for (const url of ['/cultural/content/published', '/cultural/content/published?q=kuldevta', '/cultural/content/stories']) {
        expect(JSON.stringify((await get('stranger', url).expect(200)).body)).not.toContain('Made-up kuldevta story');
      }
      const id = (await f.db.query("SELECT id FROM cultural_documents WHERE family_topic='KULDEVTA'")).rows[0].id;
      await get('stranger', `/cultural/content/documents/${id}`).expect(404);
      // The database itself refuses to publish a family text to everybody.
      await expect(f.db.query("UPDATE cultural_revisions SET state='PUBLISHED' WHERE document_id=$1", [id])).rejects.toThrow(/family_check/);
    });

    it('does not name a writer whom the reader may not see', async () => {
      const [seen] = (await topic('distant', 'KULDEVTA')).texts;
      expect(seen).toMatchObject({ text: 'Made-up kuldevta story', writerEnglish: null, writerNepali: null });
      expect(JSON.stringify(await page('distant'))).not.toContain('Asha');
    });

    it('a text for a gotra reaches that gotra in every branch, and nobody else', async () => {
      await post('distant', '/our-roots/texts', { topic: 'PRAVAR', text: 'Made-up', scope: 'GOTRA' }).expect(403);
      const id = await write('asha', { topic: 'PRAVAR', text: 'Made-up pravar text', scope: 'GOTRA' });
      await approve(id, 'historian');
      expect(await texts('samegotra', 'PRAVAR')).toEqual(['Made-up pravar text']);
      for (const outsider of ['brother', 'distant', 'stranger']) expect(await texts(outsider, 'PRAVAR')).toEqual([]);
      // An old default nobody confirmed opens nothing.
      await f.db.query("UPDATE cultural_documents SET family_gotra='कश्यप' WHERE id=$1", [id]);
      await set('stranger', 'gotra = $2', 'कश्यप');
      await set('stranger', 'created_at = $2', '2020-01-01');
      expect(await texts('stranger', 'PRAVAR')).toEqual([]);
      await set('stranger', 'gotra_checked_at = $2', new Date());
      expect(await texts('stranger', 'PRAVAR')).toEqual(['Made-up pravar text']);
      await set('stranger', 'gotra = $2', null);
    });

    it('is checked by somebody else: never the writer, even an admin, and never an ordinary member', async () => {
      await f.db.query('INSERT INTO user_roles(user_id,role) VALUES($1,$2)', [user.brother, Role.CENTRAL_ADMIN]);
      const id = await write('brother', { topic: 'SURNAME', text: 'Made-up surname text' });
      const own = await move('brother', id, 'APPROVE');
      expect(own.status).toBe(403);
      expect(JSON.stringify(own.body)).toContain('You wrote this, so someone else must check it');
      expect((await move('asha', id, 'APPROVE')).status).toBe(404);
      expect(await texts('asha', 'SURNAME')).toEqual([]);
      // Words belong to the writer: a checker can send them back, not change them.
      expect((await move('admin', id, 'RETURN', { reason: 'Please say who told you' })).status).toBe(201);
      const d = (await get('admin', `/cultural/content/documents/${id}`).expect(200)).body;
      expect(d).toMatchObject({ family: { topic: 'SURNAME', branch: 'Fictional Branch', gotra: null }, can: { edit: false, send: false } });
      await post('admin', `/cultural/content/documents/${id}/revisions`, {
        titleNepali: 'x', contentNepali: 'x', category: 'STORY', provenance: 'x', version: d.version,
      }).expect(403);
      expect((await move('admin', id, 'SUBMIT')).status).toBe(403);
      expect((await topic('brother', 'SURNAME')).waiting).toEqual([expect.objectContaining({ state: 'SENT_BACK', note: 'Please say who told you' })]);
      await post('asha', `/our-roots/texts/${id}`, { text: 'Not mine' }).expect(404);
      await post('brother', `/our-roots/texts/${id}`, { text: 'Made-up surname text, better', toldBy: 'Test Uncle' }).expect(201);
      await approve(id);
      expect(await texts('asha', 'SURNAME')).toEqual(['Made-up surname text, better']);
      await f.db.query('DELETE FROM user_roles WHERE user_id=$1 AND role=$2', [user.brother, Role.CENTRAL_ADMIN]);
    });

    it('a chosen checker must be of the same branch or gotra', async () => {
      const id = await write('asha', { topic: 'CUSTOMS', text: 'Made-up custom' });
      const choose = async (who: string) => post('admin', `/cultural/content/documents/${id}/approver`, {
        approverId: user[who], version: (await get('admin', `/cultural/content/documents/${id}`)).body.version,
      });
      expect((await choose('stranger')).status).toBe(400);
      expect((await choose('distant')).status).toBe(201);
      await set('distant', 'branch_id = $2', otherBranch);
      expect((await move('distant', id, 'APPROVE')).status).toBe(403);
      await set('distant', 'branch_id = $2', f.branchId);
      expect((await move('distant', id, 'APPROVE')).status).toBe(201);
      expect(await texts('brother', 'CUSTOMS')).toEqual(['Made-up custom']);
    });

    it('new words wait while the old ones stay, and the writer can take a text back', async () => {
      const id = (await topic('asha', 'CUSTOMS')).texts[0].id;
      await post('asha', `/our-roots/texts/${id}`, { text: 'Made-up custom, corrected' }).expect(201);
      expect(await texts('brother', 'CUSTOMS')).toEqual(['Made-up custom']);
      await approve(id);
      expect(await texts('brother', 'CUSTOMS')).toEqual(['Made-up custom, corrected']);
      await post('brother', `/our-roots/texts/${id}/withdraw`).expect(404);
      await post('asha', `/our-roots/texts/${id}/withdraw`).expect(201);
      expect(await texts('brother', 'CUSTOMS')).toEqual([]);
      await post('asha', `/our-roots/texts/${id}/withdraw`).expect(404);
    });

    it('two taps at once make one text, and wrong input is refused in plain words', async () => {
      const sent = await Promise.all([1, 2].map(() => post('asha', '/our-roots/texts', { topic: 'VILLAGE', text: 'Made-up village' })));
      expect(sent.map((r) => r.status).sort()).toEqual([201, 409]);
      for (const bad of [{ topic: 'CASTE', text: 'x' }, { topic: 'VILLAGE', text: '  ' }, { topic: 'VILLAGE', text: 'x'.repeat(2001) },
        { topic: 'VILLAGE', text: 'x', scope: 'ALL' }, { topic: 'VILLAGE', text: 'x', branchId: otherBranch }]) {
        await post('asha', '/our-roots/texts', bad).expect(400);
      }
    });

    it('shows an admin which topics are still empty, and nobody else', async () => {
      await get('asha', '/our-roots/coverage').expect(403);
      await get('historian', '/our-roots/coverage').expect(403);
      const { branches, gotras } = (await get('admin', '/our-roots/coverage').expect(200)).body;
      const row = branches.find((b: { name: string }) => b.name === 'Fictional Branch');
      expect(row.topics).toEqual([
        { topic: 'KULDEVTA', written: 1, waiting: 0 }, { topic: 'VILLAGE', written: 0, waiting: 1 }, { topic: 'PRAVAR', written: 0, waiting: 0 },
        { topic: 'CUSTOMS', written: 0, waiting: 0 }, { topic: 'SURNAME', written: 1, waiting: 0 },
      ]);
      expect(gotras).toEqual([expect.objectContaining({ name: 'क-गोत्र', people: 2 })]);
      const list = (await get('admin', '/cultural/content/documents?tab=waiting').expect(200)).body.items;
      expect(list).toEqual([expect.objectContaining({ family_topic: 'VILLAGE', family_branch: 'Fictional Branch' })]);
    });
  });

  it('an elder’s answer appears under its topic only for the elder’s own family who may already hear it', async () => {
    const q = (await f.db.query("INSERT INTO cultural_weekly_questions(text_nepali,sort_order,topic) VALUES('बनावटी प्रश्न',99,'VILLAGE') RETURNING id")).rows[0].id;
    const conversation = (await f.db.query('INSERT INTO chat_conversations(created_by) VALUES($1) RETURNING id', [user.brother])).rows[0].id;
    const message = async (sender: string, text: string) =>
      (await f.db.query('INSERT INTO chat_messages(conversation_id,sender_id,message_text) VALUES($1,$2,$3) RETURNING id', [conversation, user[sender], text])).rows[0].id;
    await f.db.query(
      `INSERT INTO elder_question_answers(question_id,question_message_id,answer_message_id,conversation_id,elder_user_id,elder_person_id,asker_user_id,audience,kept_at)
       VALUES($1,$2,$3,$4,$5,$6,$7,'RELATIVES',now())`,
      [q, await message('brother', 'Q'), await message('asha', 'Made-up answer'), conversation, user.asha, person.asha, user.brother]);
    const topics = async (who: string) => (await get(who, '/elder-answers/topics').expect(200)).body.items;
    expect(await topics('brother')).toEqual([expect.objectContaining({ topic: 'VILLAGE', text: 'Made-up answer' })]);
    // The same branch, but not in the elder's circles.
    expect(await topics('distant')).toEqual([]);
    // A close relative of another family line may hear it on the elder's page, but it is not about their roots.
    await set('brother', 'branch_id = $2', otherBranch);
    expect(await topics('brother')).toEqual([]);
    expect((await get('brother', `/elder-answers/person/${person.asha}`).expect(200)).body.items).toHaveLength(1);
    await set('brother', 'branch_id = $2', f.branchId);
    await f.db.query('UPDATE cultural_weekly_questions SET topic=NULL WHERE id=$1', [q]);
    expect(await topics('brother')).toEqual([]);
  });

  it('prepared articles come in as drafts only, once, and only for an admin', async () => {
    await post('asha', '/cultural/content/documents/prepared').expect(403);
    await post('historian', '/cultural/content/documents/prepared').expect(403);
    const before = (await get('asha', '/cultural/content/published').expect(200)).body.length;
    const first = (await post('admin', '/cultural/content/documents/prepared').expect(201)).body;
    expect(first.articles).toBeGreaterThanOrEqual(8);
    expect((await post('admin', '/cultural/content/documents/prepared').expect(201)).body).toMatchObject({ articles: 0, questions: 0 });
    expect((await get('asha', '/cultural/content/published').expect(200)).body).toHaveLength(before);
    const rows = (await f.db.query("SELECT DISTINCT r.state FROM cultural_documents d JOIN cultural_revisions r ON r.document_id=d.id WHERE d.slug LIKE 'learn-%'")).rows;
    expect(rows).toEqual([{ state: 'DRAFT' }]);
    expect((await f.db.query('SELECT count(*)::int AS n FROM cultural_weekly_questions WHERE topic IS NOT NULL AND is_active')).rows[0].n).toBe(0);
  });

  it('someone who deletes their account takes unchecked words with them; checked ones stay without a name', async () => {
    const { AccountDeletionService } = jest.requireActual('../src/modules/profile/account-deletion.service');
    const service = f.moduleRef.get(AccountDeletionService, { strict: false }) as { removeUncheckedFamilyTexts(c: unknown, id: string): Promise<void> };
    expect((await get('asha', '/me/export').expect(200)).body.familyTexts.map((t: { text: string }) => t.text)).toContain('Made-up village');
    await f.db.transaction((c) => service.removeUncheckedFamilyTexts(c, user.asha));
    expect((await f.db.query("SELECT 1 FROM cultural_revisions WHERE content_nepali='Made-up village'")).rowCount).toBe(0);
    await f.db.query('UPDATE user_accounts SET person_id=NULL WHERE id=$1', [user.asha]);
    expect((await topic('brother', 'KULDEVTA')).texts).toEqual([expect.objectContaining({ text: 'Made-up kuldevta story', writerEnglish: null })]);
  });
});
