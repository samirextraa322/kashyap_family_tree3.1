import { mkdtempSync, promises as files } from 'fs';
import * as os from 'os';
import * as path from 'path';
import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import * as request from 'supertest';
import { randomUUID } from 'crypto';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { UserRepository } from '../src/database/repositories/user.repository';
import { SessionRepository } from '../src/database/repositories/session.repository';
import { ChatService } from '../src/modules/chat/chat.service';
import { Role } from '@kashyap/contracts';
import { getJwtSecret, JWT_ISSUER, JWT_AUDIENCE, JWT_ALGORITHM } from '../src/modules/auth/auth.constants';
import { createDisposableDatabase, DisposableDatabase, assertDatabaseIsolation } from './helpers/disposable-db';

interface TestActor {
  id: string;
  phoneNumber: string;
  personId: string;
  sessionId: string;
  token: string;
  roles: Role[];
  branchIds: string[];
  roleAssignments: Array<{ role: Role; branchId: string }>;
}

/** Minimal valid ftypM4A header so matchesMagicBytes('audio/mp4', ...) passes. */
const FAKE_M4A = Buffer.concat([
  Buffer.from([0x00, 0x00, 0x00, 0x18]),
  Buffer.from('ftypM4A ', 'ascii'),
  Buffer.from([0x00, 0x00, 0x00, 0x00]),
  Buffer.from('M4A mp42isom', 'ascii'),
  Buffer.from('fictional-audio-bytes', 'utf8'),
]);

describe('ELDER-VOICES (real PostgreSQL + HTTP)', () => {
  let iso: DisposableDatabase;
  let app: INestApplication;
  let db: DatabaseService;
  let chat: ChatService;
  let storageDir: string;
  const oldStorage = process.env.STORAGE_PATH;
  let branchId: string;
  let questionId: string;

  let elder: TestActor;
  let sita: TestActor; // daughter (CLOSE, asker)
  let cousin: TestActor; // cousin (RELATIVES)
  let stranger: TestActor; // unconnected member
  let admin: TestActor; // central admin, unconnected
  let formerMember: TestActor; // child whose role is removed later
  let blockedChild: TestActor; // child blocked by elder
  let minorMember: TestActor; // under 18 (AD DOB)
  let uncertainMember: TestActor; // no DOB at all
  let yearOnlyMinor: TestActor; // year-only BS <= 18 years ago
  let deceasedElder: TestActor; // elder who passes away after sharing

  let directConvId: string;

  const auth = (u: TestActor) => `Bearer ${u.token}`;

  async function makeActor(
    phone: string,
    role: Role,
    nameEn: string,
    opts: {
      birthDateAd?: string | null;
      birthYearBs?: number | null;
      isMinorProtected?: boolean;
      profileVisibility?: string;
    } = {},
  ): Promise<TestActor> {
    const userRepo = app.get(UserRepository);
    const sessionRepo = app.get(SessionRepository);
    const jwt = app.get(JwtService);
    const u = await userRepo.findOrCreateByPhone(phone);
    await userRepo.assignRole(u.id, role, branchId);
    const person = (
      await db.query<{ id: string }>(
        `INSERT INTO persons(
           gender, living_status, generation, branch_id,
           birth_date_ad, birth_year_bs, is_minor_protected,
           profile_visibility, is_claimed, claimed_user_id
         ) VALUES('FEMALE', 'LIVING', 3, $1, $2, $3, $4, $5, true, $6)
         RETURNING id`,
        [
          branchId,
          opts.birthDateAd ?? null,
          opts.birthYearBs ?? null,
          opts.isMinorProtected ?? false,
          opts.profileVisibility ?? 'PUBLIC',
          u.id,
        ],
      )
    ).rows[0];
    await db.query(
      `INSERT INTO person_names(person_id, language, first_name, last_name, full_name, is_primary)
       VALUES($1, 'en', $2, 'Fictional', $3, true)`,
      [person.id, nameEn, `${nameEn} Fictional`],
    );
    await db.query('UPDATE user_accounts SET person_id = $2 WHERE id = $1', [u.id, person.id]);
    const session = await sessionRepo.createSession({
      userId: u.id,
      refreshTokenHash: randomUUID(),
      devicePlatform: 'WEB',
      ipAddress: '127.0.0.1',
      userAgent: 'elder-voices-test',
      expiresAt: new Date(Date.now() + 3600000),
    });
    const token = jwt.sign(
      { sub: u.id, sid: session.id, phoneNumber: phone, tokenType: 'access' },
      { secret: getJwtSecret(), issuer: JWT_ISSUER, audience: JWT_AUDIENCE, algorithm: JWT_ALGORITHM },
    );
    return {
      id: u.id,
      phoneNumber: phone,
      personId: person.id,
      sessionId: session.id,
      token,
      roles: [role],
      branchIds: [branchId],
      roleAssignments: [{ role, branchId }],
    };
  }

  async function linkParent(parentPersonId: string, childPersonId: string) {
    await db.query(
      `INSERT INTO parent_links(parent_id, child_id, parent_type, confidence)
       VALUES($1, $2, 'BIOLOGICAL', 'VERIFIED')`,
      [parentPersonId, childPersonId],
    );
  }

  async function uploadVoiceReply(sender: TestActor, convId: string, replyToMessageId: string): Promise<string> {
    const intentRes = await request(app.getHttpServer())
      .post(`/chat/conversations/${convId}/attachment-intents`)
      .set('Authorization', auth(sender))
      .send({ mimeType: 'audio/mp4', byteSize: FAKE_M4A.length, durationSeconds: 12 })
      .expect(201);

    await request(app.getHttpServer())
      .put(intentRes.body.upload.url)
      .set('Authorization', auth(sender))
      .set('Content-Type', 'audio/mp4')
      .send(FAKE_M4A)
      .expect(200);

    const msgRes = await request(app.getHttpServer())
      .post(`/chat/conversations/${convId}/attachments`)
      .set('Authorization', auth(sender))
      .send({
        content: 'Voice message',
        clientMessageId: randomUUID(),
        intentId: intentRes.body.intentId,
        replyToMessageId,
      })
      .expect(201);

    return msgRes.body.id as string;
  }

  async function askAndReply(
    asker: TestActor,
    responder: TestActor,
    opts: { voice?: boolean; text?: string } = {},
  ): Promise<{ convId: string; questionMsgId: string; answerMsgId: string }> {
    const conv = await chat.create(asker, { type: 'DIRECT', personId: responder.personId });
    const qRes = await request(app.getHttpServer())
      .post(`/chat/conversations/${conv.id}/messages`)
      .set('Authorization', auth(asker))
      .send({
        content: 'What game did you like best?',
        clientMessageId: randomUUID(),
        questionId,
      })
      .expect(201);

    let answerMsgId: string;
    if (opts.voice) {
      answerMsgId = await uploadVoiceReply(responder, conv.id, qRes.body.id);
    } else {
      const aRes = await request(app.getHttpServer())
        .post(`/chat/conversations/${conv.id}/messages`)
        .set('Authorization', auth(responder))
        .send({
          content: opts.text ?? 'We played marbles in the courtyard.',
          clientMessageId: randomUUID(),
          replyToMessageId: qRes.body.id,
        })
        .expect(201);
      answerMsgId = aRes.body.id;
    }
    return { convId: conv.id, questionMsgId: qRes.body.id, answerMsgId };
  }

  beforeAll(async () => {
    storageDir = mkdtempSync(path.join(os.tmpdir(), 'kft-elder-voices-'));
    process.env.STORAGE_PATH = storageDir;
    iso = await createDisposableDatabase('elder_voices');
    await assertDatabaseIsolation(iso.client, iso.dbName);

    const module = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = module.createNestApplication();
    await app.listen(0, '127.0.0.1');
    db = module.get(DatabaseService);
    chat = module.get(ChatService);
    await assertDatabaseIsolation(db, iso.dbName);

    branchId = (
      await db.query<{ id: string }>(
        "INSERT INTO branches(code, name_nepali, name_english) VALUES('EV_A', 'परीक्षण', 'Fictional EV') RETURNING id",
      )
    ).rows[0].id;

    questionId = (
      await db.query<{ id: string }>(
        'SELECT id FROM cultural_weekly_questions WHERE is_active ORDER BY sort_order, id LIMIT 1',
      )
    ).rows[0].id;

    elder = await makeActor('+9779848000001', Role.VERIFIED_MEMBER, 'Aama', { birthDateAd: '1950-04-10', profileVisibility: 'VERIFIED_COMMUNITY' });
    sita = await makeActor('+9779848000002', Role.VERIFIED_MEMBER, 'Sita', { birthDateAd: '1985-06-15' });
    cousin = await makeActor('+9779848000003', Role.VERIFIED_MEMBER, 'Ramesh', { birthDateAd: '1988-02-20' });
    stranger = await makeActor('+9779848000004', Role.VERIFIED_MEMBER, 'Stranger', { birthDateAd: '1990-01-01' });
    admin = await makeActor('+9779848000005', Role.CENTRAL_ADMIN, 'Admin', { birthDateAd: '1980-03-03' });
    formerMember = await makeActor('+9779848000006', Role.VERIFIED_MEMBER, 'Former', { birthDateAd: '1992-07-07' });
    blockedChild = await makeActor('+9779848000007', Role.VERIFIED_MEMBER, 'Blocked', { birthDateAd: '1991-08-08' });
    minorMember = await makeActor('+9779848000008', Role.VERIFIED_MEMBER, 'Young', { birthDateAd: '2012-05-05' });
    uncertainMember = await makeActor('+9779848000009', Role.VERIFIED_MEMBER, 'UnknownAge', {});
    yearOnlyMinor = await makeActor('+9779848000010', Role.VERIFIED_MEMBER, 'YearOnly', { birthYearBs: 2066 });
    deceasedElder = await makeActor('+9779848000011', Role.VERIFIED_MEMBER, 'LateElder', { birthDateAd: '1940-01-01', profileVisibility: 'VERIFIED_COMMUNITY' });

    // Verified family graph:
    // grandparent -> elder, uncle -> cousin
    // elder -> sita, formerMember, blockedChild
    // elder -> deceasedElder's child (link sita as child of deceasedElder too for close family visibility)
    const grandparent = (
      await db.query<{ id: string }>(
        "INSERT INTO persons(gender, living_status, generation, branch_id, birth_date_ad) VALUES('MALE', 'DECEASED', 1, $1, '1920-01-01') RETURNING id",
        [branchId],
      )
    ).rows[0].id;
    const uncle = (
      await db.query<{ id: string }>(
        "INSERT INTO persons(gender, living_status, generation, branch_id, birth_date_ad) VALUES('MALE', 'LIVING', 2, $1, '1955-01-01') RETURNING id",
        [branchId],
      )
    ).rows[0].id;

    await linkParent(grandparent, elder.personId);
    await linkParent(grandparent, uncle);
    await linkParent(uncle, cousin.personId);
    await linkParent(elder.personId, sita.personId);
    await linkParent(elder.personId, formerMember.personId);
    await linkParent(elder.personId, blockedChild.personId);
    await linkParent(deceasedElder.personId, sita.personId);

    // Block in one direction between elder and blockedChild.
    await db.query('INSERT INTO chat_blocks(blocker_id, blocked_id) VALUES($1, $2)', [elder.id, blockedChild.id]);

    directConvId = (await chat.create(sita, { type: 'DIRECT', personId: elder.personId })).id;
  });

  afterAll(async () => {
    if (app) await app.close();
    if (iso) await iso.drop();
    if (storageDir) await files.rm(storageDir, { recursive: true, force: true });
    if (oldStorage === undefined) delete process.env.STORAGE_PATH;
    else process.env.STORAGE_PATH = oldStorage;
  });

  it('an ordinary message kept as the answer closes the question for both, and Home stops asking it', async () => {
    const answeredFor = async (who: TestActor): Promise<string[]> =>
      (await request(app.getHttpServer()).get('/elder-answers/elders').set('Authorization', auth(who)).expect(200)).body.answeredQuestionIds;
    const other = (await db.query<{ id: string }>(
      "INSERT INTO cultural_weekly_questions(text_nepali,text_english,sort_order) VALUES('काल्पनिक प्रश्न','Fictional question',900) RETURNING id")).rows[0].id;
    const asked = await chat.send(directConvId, sita, { content: 'Fictional question', clientMessageId: randomUUID(), questionId: other });
    expect(await answeredFor(sita)).not.toContain(other);
    const plain = await chat.send(directConvId, elder, { content: 'We played by the river', clientMessageId: randomUUID() });
    await request(app.getHttpServer()).post(`/elder-answers/${plain.id}/decide`).set('Authorization', auth(elder))
      .send({ audience: 'PRIVATE', questionId: other }).expect(201);
    const seen = (await request(app.getHttpServer()).get(`/chat/conversations/${directConvId}/messages`).set('Authorization', auth(elder)).expect(200)).body;
    expect(seen.find((m: { id: string }) => m.id === asked.id).question.answeredByMe).toBe(true);
    expect(await answeredFor(sita)).toContain(other);
    expect(await answeredFor(blockedChild)).not.toContain(other);
    await db.query('DELETE FROM elder_question_answers WHERE answer_message_id=$1', [plain.id]);
  });

  it('Rule 1 & 2: links question, shares nothing by default/silence, blocks asker from sharing, asks once', async () => {
    const { questionMsgId, answerMsgId } = await askAndReply(sita, elder, { voice: true });

    // Elder sees question metadata on the question message and questionContext on their own reply.
    const elderMsgs = (await request(app.getHttpServer()).get(`/chat/conversations/${directConvId}/messages`).set('Authorization', auth(elder)).expect(200)).body;
    const qForElder = elderMsgs.find((m: { id: string }) => m.id === questionMsgId);
    expect(qForElder.question?.id).toBe(questionId);
    expect(qForElder.question?.answeredByMe).toBe(true);
    const aForElder = elderMsgs.find((m: { id: string }) => m.id === answerMsgId);
    expect(aForElder.questionContext?.decided).toBe(false);

    // Asker does NOT receive questionContext / elder sharing state.
    const sitaMsgs = (await request(app.getHttpServer()).get(`/chat/conversations/${directConvId}/messages`).set('Authorization', auth(sita)).expect(200)).body;
    expect(sitaMsgs.find((m: { id: string }) => m.id === answerMsgId).questionContext).toBeUndefined();

    // Nothing is shared by default or silence.
    const beforePerson = (await request(app.getHttpServer()).get(`/elder-answers/person/${elder.personId}`).set('Authorization', auth(sita)).expect(200)).body;
    expect(beforePerson.items).toHaveLength(0);
    const beforeHome = (await request(app.getHttpServer()).get('/elder-answers/home').set('Authorization', auth(sita)).expect(200)).body;
    expect(beforeHome.answer).toBeNull();

    // Asker cannot share/decide the elder's answer.
    await request(app.getHttpServer())
      .post(`/elder-answers/${answerMsgId}/decide`)
      .set('Authorization', auth(sita))
      .send({ audience: 'RELATIVES' })
      .expect(403);

    // Private ("No, only for Sita") keeps it off Stories & Home, and cannot be decided twice.
    await request(app.getHttpServer())
      .post(`/elder-answers/${answerMsgId}/decide`)
      .set('Authorization', auth(elder))
      .send({ audience: 'PRIVATE' })
      .expect(201);

    await request(app.getHttpServer())
      .post(`/elder-answers/${answerMsgId}/decide`)
      .set('Authorization', auth(elder))
      .send({ audience: 'RELATIVES' })
      .expect(409);

    const afterPrivate = (await request(app.getHttpServer()).get(`/elder-answers/person/${elder.personId}`).set('Authorization', auth(sita)).expect(200)).body;
    expect(afterPrivate.items).toHaveLength(0);

    // Rule 6: a reported answer is read like any other reported chat message, and only then. It never opens the stories.
    await request(app.getHttpServer())
      .post(`/chat/conversations/${directConvId}/messages/${answerMsgId}/report`)
      .set('Authorization', auth(sita))
      .send({ reason: 'Fictional report on private answer' })
      .expect(201);
    const reportRow = (await db.query<{ id: string }>('SELECT id FROM chat_message_reports WHERE message_id = $1', [answerMsgId])).rows[0];
    const reportsList = (await request(app.getHttpServer()).get('/chat/reports').set('Authorization', auth(admin)).expect(200)).body;
    const listed = reportsList.find((r: { id: string }) => r.id === reportRow.id);
    expect(listed.content).not.toBe('');
    const stories = (await request(app.getHttpServer()).get(`/elder-answers/person/${elder.personId}`).set('Authorization', auth(admin)).expect(200)).body;
    expect(stories.items).toHaveLength(0);
  });

  it('Rule 3, 4 & 7: enforces audience, profile cap, blocks, former members, strangers, revocation, old audio URL, and zero push alerts', async () => {
    const { answerMsgId } = await askAndReply(sita, elder, { voice: true });

    const inboxBefore = (await db.query('SELECT count(*)::int AS n FROM notification_inbox')).rows[0].n;
    const dispatchBefore = (await db.query('SELECT count(*)::int AS n FROM notification_dispatches')).rows[0].n;

    // Concurrent decide calls commit exactly one decision.
    const results = await Promise.all(
      Array.from({ length: 3 }, () =>
        request(app.getHttpServer())
          .post(`/elder-answers/${answerMsgId}/decide`)
          .set('Authorization', auth(elder))
          .send({ audience: 'RELATIVES' }),
      ),
    );
    const created = results.filter((r) => r.status === 201);
    // A repeated yes is answered with the first one; nothing is kept twice.
    expect(new Set(created.map((r) => r.body.id)).size).toBe(1);
    expect(created.filter((r) => !r.body.alreadyDecided)).toHaveLength(1);
    const answerId = created[0].body.id as string;

    // Rule 7: no new notifications created.
    expect((await db.query('SELECT count(*)::int AS n FROM notification_inbox')).rows[0].n).toBe(inboxBefore);
    expect((await db.query('SELECT count(*)::int AS n FROM notification_dispatches')).rows[0].n).toBe(dispatchBefore);

    // Asker cannot change audience or withdraw.
    await request(app.getHttpServer()).patch(`/elder-answers/${answerId}/audience`).set('Authorization', auth(sita)).send({ audience: 'IMMEDIATE_FAMILY' }).expect(403);
    await request(app.getHttpServer()).post(`/elder-answers/${answerId}/withdraw`).set('Authorization', auth(sita)).expect(403);

    // Close family (Sita) and relative (Cousin) can see; stranger, blocked child, admin cannot.
    expect((await request(app.getHttpServer()).get(`/elder-answers/person/${elder.personId}`).set('Authorization', auth(sita)).expect(200)).body.items).toHaveLength(1);
    const cousinView = (await request(app.getHttpServer()).get(`/elder-answers/person/${elder.personId}`).set('Authorization', auth(cousin)).expect(200)).body;
    expect(cousinView.items).toHaveLength(1);
    const oldSignedUrl = cousinView.items[0].audio.url as string;
    expect(typeof oldSignedUrl).toBe('string');

    expect((await request(app.getHttpServer()).get(`/elder-answers/person/${elder.personId}`).set('Authorization', auth(stranger)).expect(200)).body.items).toHaveLength(0);
    expect((await request(app.getHttpServer()).get(`/elder-answers/person/${elder.personId}`).set('Authorization', auth(blockedChild)).expect(200)).body.items).toHaveLength(0);
    expect((await request(app.getHttpServer()).get(`/elder-answers/person/${elder.personId}`).set('Authorization', auth(admin)).expect(200)).body.items).toHaveLength(0);
    await request(app.getHttpServer()).get(`/elder-answers/${answerId}/audio`).set('Authorization', auth(admin)).expect(404);
    await request(app.getHttpServer()).get(`/elder-answers/${answerId}/audio`).set('Authorization', auth(stranger)).expect(404);
    await request(app.getHttpServer()).get(`/elder-answers/${answerId}/audio`).set('Authorization', auth(blockedChild)).expect(404);

    // Home shows at most one card.
    const home = (await request(app.getHttpServer()).get('/elder-answers/home').set('Authorization', auth(cousin)).expect(200)).body;
    expect(home.answer?.id).toBe(answerId);
    expect((await request(app.getHttpServer()).get('/elder-answers/home').set('Authorization', auth(stranger)).expect(200)).body.answer).toBeNull();
    expect((await request(app.getHttpServer()).get('/elder-answers/home').set('Authorization', auth(blockedChild)).expect(200)).body.answer).toBeNull();

    // Cousin can play via the signed URL while allowed.
    await request(app.getHttpServer()).get(oldSignedUrl).set('Authorization', auth(cousin)).expect(200);

    // Former member loses access immediately.
    await db.query("UPDATE user_roles SET role = 'REGISTERED_USER' WHERE user_id = $1", [formerMember.id]);
    await request(app.getHttpServer()).get(`/elder-answers/person/${elder.personId}`).set('Authorization', auth(formerMember)).expect(403);
    await request(app.getHttpServer()).get(`/elder-answers/${answerId}/audio`).set('Authorization', auth(formerMember)).expect(403);

    // Profile visibility caps story audience: IMMEDIATE_FAMILY hides RELATIVES story from cousin.
    await db.query("UPDATE persons SET profile_visibility = 'IMMEDIATE_FAMILY' WHERE id = $1", [elder.personId]);
    expect((await request(app.getHttpServer()).get(`/elder-answers/person/${elder.personId}`).set('Authorization', auth(cousin)).expect(200)).body.items).toHaveLength(0);
    await request(app.getHttpServer()).get(oldSignedUrl).set('Authorization', auth(cousin)).expect(404);
    expect((await request(app.getHttpServer()).get(`/elder-answers/person/${elder.personId}`).set('Authorization', auth(sita)).expect(200)).body.items).toHaveLength(1);
    await db.query("UPDATE persons SET profile_visibility = 'VERIFIED_COMMUNITY' WHERE id = $1", [elder.personId]);

    // Elder changes audience to IMMEDIATE_FAMILY: old signed URL fails immediately, cousin loses access, Sita keeps it.
    await request(app.getHttpServer())
      .patch(`/elder-answers/${answerId}/audience`)
      .set('Authorization', auth(elder))
      .send({ audience: 'IMMEDIATE_FAMILY' })
      .expect(200);
    await request(app.getHttpServer()).get(oldSignedUrl).set('Authorization', auth(cousin)).expect(404);
    expect((await request(app.getHttpServer()).get(`/elder-answers/person/${elder.personId}`).set('Authorization', auth(cousin)).expect(200)).body.items).toHaveLength(0);
    const sitaSignedUrl = (await request(app.getHttpServer()).get(`/elder-answers/person/${elder.personId}`).set('Authorization', auth(sita)).expect(200)).body.items[0].audio.url as string;
    await request(app.getHttpServer()).get(sitaSignedUrl).set('Authorization', auth(sita)).expect(200);

    // Elder withdraws answer: disappears and BOTH direct and old signed audio URLs return 404.
    await request(app.getHttpServer()).post(`/elder-answers/${answerId}/withdraw`).set('Authorization', auth(elder)).expect(201);
    expect((await request(app.getHttpServer()).get(`/elder-answers/person/${elder.personId}`).set('Authorization', auth(sita)).expect(200)).body.items).toHaveLength(0);
    expect((await request(app.getHttpServer()).get('/elder-answers/home').set('Authorization', auth(sita)).expect(200)).body.answer).toBeNull();
    await request(app.getHttpServer()).get(`/elder-answers/${answerId}/audio`).set('Authorization', auth(sita)).expect(404);
    await request(app.getHttpServer()).get(sitaSignedUrl).set('Authorization', auth(sita)).expect(404);
  });

  it('Rule 4 (deceased): kept answers stay as they were when an elder passes away', async () => {
    const { answerMsgId } = await askAndReply(sita, deceasedElder, { voice: true });
    const decided = (
      await request(app.getHttpServer())
        .post(`/elder-answers/${answerMsgId}/decide`)
        .set('Authorization', auth(deceasedElder))
        .send({ audience: 'IMMEDIATE_FAMILY' })
        .expect(201)
    ).body;

    // Elder passes away and their account is deactivated.
    await db.query("UPDATE persons SET living_status = 'DECEASED' WHERE id = $1", [deceasedElder.personId]);
    await db.query('UPDATE user_accounts SET is_active = FALSE WHERE id = $1', [deceasedElder.id]);

    const seen = (await request(app.getHttpServer()).get(`/elder-answers/person/${deceasedElder.personId}`).set('Authorization', auth(sita)).expect(200)).body;
    expect(seen.items.map((i: { id: string }) => i.id)).toContain(decided.id);
    await request(app.getHttpServer()).get(`/elder-answers/${decided.id}/audio`).set('Authorization', auth(sita)).expect(200);
  });

  it('Rule 5: refuses keeping or sharing for under 18 or possibly under 18', async () => {
    for (const young of [minorMember, uncertainMember, yearOnlyMinor]) {
      // Directly link sita as parent so direct chat is eligible in fixture setup?
      // Chat create checks isMinorOrUncertainAge too, so insert conversation+messages directly to test the server rule itself!
      const conv = (
        await db.query<{ id: string }>(
          `INSERT INTO chat_conversations(conversation_type, direct_key, is_group, created_by, title)
           VALUES('DIRECT', $1, false, $2, 'Private conversation') RETURNING id`,
          [[sita.id, young.id].sort().join(':'), sita.id],
        )
      ).rows[0];
      await db.query('INSERT INTO chat_participants(conversation_id, user_id) VALUES($1, $2), ($1, $3)', [conv.id, sita.id, young.id]);
      const qMsg = (
        await db.query<{ id: string }>(
          `INSERT INTO chat_messages(conversation_id, sender_id, message_text, client_message_id, question_id)
           VALUES($1, $2, 'Question', $3, $4) RETURNING id`,
          [conv.id, sita.id, randomUUID(), questionId],
        )
      ).rows[0];
      const aMsg = (
        await db.query<{ id: string }>(
          `INSERT INTO chat_messages(conversation_id, sender_id, message_text, client_message_id, reply_to_message_id)
           VALUES($1, $2, 'Answer', $3, $4) RETURNING id`,
          [conv.id, young.id, randomUUID(), qMsg.id],
        )
      ).rows[0];

      // Note: direct chat eligibility blocks minors in chat.access, so server refuses (403).
      const res = await request(app.getHttpServer())
        .post(`/elder-answers/${aMsg.id}/decide`)
        .set('Authorization', auth(young))
        .send({ audience: 'IMMEDIATE_FAMILY' });
      expect([403]).toContain(res.status);
    }

    // Also test a living adult who gets marked is_minor_protected BEFORE decide (bypasses chat eligibility? check directly).
    const { answerMsgId } = await askAndReply(sita, elder, { text: 'Story while age check runs' });
    await db.query('UPDATE persons SET is_minor_protected = TRUE WHERE id = $1', [elder.personId]);
    const res = await request(app.getHttpServer())
      .post(`/elder-answers/${answerMsgId}/decide`)
      .set('Authorization', auth(elder))
      .send({ audience: 'IMMEDIATE_FAMILY' });
    expect(res.status).toBe(403);
    await db.query('UPDATE persons SET is_minor_protected = FALSE WHERE id = $1', [elder.personId]);
  });

  it('Rule 6: admin can hide a reported kept answer through existing reports', async () => {
    const { answerMsgId } = await askAndReply(sita, elder, { voice: true });
    const decided = (
      await request(app.getHttpServer())
        .post(`/elder-answers/${answerMsgId}/decide`)
        .set('Authorization', auth(elder))
        .send({ audience: 'RELATIVES' })
        .expect(201)
    ).body;

    // Report through the elder-answers endpoint (uses chat_message_reports).
    const rep = (
      await request(app.getHttpServer())
        .post(`/elder-answers/${decided.id}/report`)
        .set('Authorization', auth(cousin))
        .send({ reason: 'Fictional report on kept story' })
        .expect(201)
    ).body;
    expect(rep.id).toBeTruthy();

    // Admin resolves as REMOVED through the existing /chat/reports/:reportId/resolve endpoint.
    await request(app.getHttpServer())
      .post(`/chat/reports/${rep.id}/resolve`)
      .set('Authorization', auth(admin))
      .send({ decision: 'REMOVED', note: 'Hidden after review' })
      .expect(201);

    // Hidden from Stories, Home, and audio.
    const seen = (await request(app.getHttpServer()).get(`/elder-answers/person/${elder.personId}`).set('Authorization', auth(sita)).expect(200)).body;
    expect(seen.items.map((i: { id: string }) => i.id)).not.toContain(decided.id);
    await request(app.getHttpServer()).get(`/elder-answers/${decided.id}/audio`).set('Authorization', auth(sita)).expect(404);
  });
});
