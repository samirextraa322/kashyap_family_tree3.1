import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import * as request from 'supertest';
import { randomUUID } from 'crypto';
import { mkdtempSync, readFileSync, rmSync } from 'fs';
import { tmpdir } from 'os';
import { join, resolve } from 'path';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { UserRepository } from '../src/database/repositories/user.repository';
import { SessionRepository } from '../src/database/repositories/session.repository';
import { ChatService } from '../src/modules/chat/chat.service';
import { ChatAttachmentUploadsService } from '../src/modules/chat/chat-attachment-uploads.service';
import { MalwareScannerService, ScanResultStatus } from '../src/modules/profile/malware-scanner.service';
import { NotificationDispatcherService } from '../src/modules/notifications/notification-dispatcher.service';
import { Role } from '@kashyap/contracts';
import { getJwtSecret, JWT_ISSUER, JWT_AUDIENCE, JWT_ALGORITHM } from '../src/modules/auth/auth.constants';
import { createDisposableDatabase, DisposableDatabase, assertDatabaseIsolation } from './helpers/disposable-db';

const PNG_BYTES = Buffer.from(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Wl6SAAAAABJRU5ErkJggg==',
  'base64',
);
const M4A_BYTES = Buffer.concat([Buffer.from([0, 0, 0, 24]), Buffer.from('ftypM4A '), Buffer.alloc(16)]);

describe('CHAT-EVERYDAY replies, mute, push suppression, and search (real PostgreSQL)', () => {
  let iso: DisposableDatabase;
  let app: INestApplication;
  let db: DatabaseService;
  let chat: ChatService;
  let uploads: ChatAttachmentUploadsService;
  let mediaRoot: string;
  let prevMediaDir: string | undefined;
  let branch: string;
  let otherBranch: string;
  let author: TestUser;
  let reader: TestUser;
  let lateMember: TestUser;
  let outsider: TestUser;
  let guest: TestUser;
  let group: string;
  let direct: string;

  interface TestUser {
    id: string;
    personId: string;
    token: string;
    roles: Role[];
    branchIds: string[];
    roleAssignments: Array<{ role: Role; branchId: string }>;
  }

  const auth = (u: TestUser) => `Bearer ${u.token}`;

  beforeAll(async () => {
    mediaRoot = mkdtempSync(join(tmpdir(), 'kft-chat-everyday-'));
    prevMediaDir = process.env.MEDIA_STORAGE_ROOT;
    process.env.MEDIA_STORAGE_ROOT = mediaRoot;
    iso = await createDisposableDatabase('chat_everyday');
    await assertDatabaseIsolation(iso.client, iso.dbName);
    const module = await Test.createTestingModule({ imports: [AppModule] })
      .overrideProvider(MalwareScannerService)
      .useValue({ scanFile: async () => ({ status: ScanResultStatus.CLEAN, evidence: {} }) })
      .compile();
    app = module.createNestApplication();
    await app.listen(0, '127.0.0.1');
    db = module.get(DatabaseService);
    chat = module.get(ChatService);
    uploads = module.get(ChatAttachmentUploadsService);
    await assertDatabaseIsolation(db, iso.dbName);

    branch = (await db.query("INSERT INTO branches(code,name_nepali,name_english) VALUES('EVD_A','परीक्षण अ','Fictional A') RETURNING id")).rows[0].id;
    otherBranch = (await db.query("INSERT INTO branches(code,name_nepali,name_english) VALUES('EVD_B','परीक्षण ब','Fictional B') RETURNING id")).rows[0].id;

    async function user(phone: string, role: Role, b: string, first: string, nepali: string): Promise<TestUser> {
      const u = await module.get(UserRepository).findOrCreateByPhone(phone);
      await module.get(UserRepository).assignRole(u.id, role, b);
      const person = (
        await db.query(
          "INSERT INTO persons(gender,living_status,generation,branch_id,birth_year_bs,is_claimed,claimed_user_id) VALUES('FEMALE','LIVING',3,$1,2040,true,$2) RETURNING id",
          [b, u.id],
        )
      ).rows[0];
      await db.query(
        "INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'en',$2::text,'Test',$2::text || ' Test',true)",
        [person.id, first],
      );
      await db.query(
        "INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'ne',$2::text,'परीक्षण',$2::text || ' परीक्षण',false)",
        [person.id, nepali],
      );
      await db.query('UPDATE user_accounts SET person_id=$2 WHERE id=$1', [u.id, person.id]);
      const session = await module.get(SessionRepository).createSession({
        userId: u.id,
        refreshTokenHash: randomUUID(),
        devicePlatform: 'ANDROID',
        ipAddress: '127.0.0.1',
        userAgent: 'chat-everyday-test',
        expiresAt: new Date(Date.now() + 3600_000),
      });
      const token = module.get(JwtService).sign(
        { sub: u.id, sid: session.id, phoneNumber: phone, tokenType: 'access' },
        { secret: getJwtSecret(), issuer: JWT_ISSUER, audience: JWT_AUDIENCE, algorithm: JWT_ALGORITHM },
      );
      return { id: u.id, personId: person.id, token, roles: [role], branchIds: [b], roleAssignments: [{ role, branchId: b }] };
    }

    author = await user('+9779847400001', Role.BRANCH_ADMIN, branch, 'Asha', 'आशा');
    reader = await user('+9779847400002', Role.VERIFIED_MEMBER, branch, 'Bina', 'बिना');
    lateMember = await user('+9779847400003', Role.VERIFIED_MEMBER, branch, 'Chaya', 'छाया');
    outsider = await user('+9779847400004', Role.BRANCH_ADMIN, otherBranch, 'Dinesh', 'दिनेश');
    guest = await user('+9779847400005', Role.GUEST, branch, 'Esha', 'एशा');

    group = (
      await chat.create(author as never, {
        type: 'GROUP',
        title: 'Fictional everyday group',
        memberPersonIds: [reader.personId],
      })
    ).id;
    direct = (
      await chat.create(author as never, {
        type: 'DIRECT',
        personId: reader.personId,
      })
    ).id;
  }, 60_000);

  afterAll(async () => {
    if (prevMediaDir === undefined) delete process.env.MEDIA_STORAGE_ROOT;
    else process.env.MEDIA_STORAGE_ROOT = prevMediaDir;
    if (app) await app.close();
    if (iso) await iso.drop();
    rmSync(mediaRoot, { recursive: true, force: true });
  });

  async function uploadAndAttach(
    conversationId: string,
    sender: TestUser,
    mimeType: string,
    bytes: Buffer,
    body: { content: string; clientMessageId: string; replyToMessageId?: string; durationSeconds?: number },
  ) {
    const intent = await uploads.createIntent(conversationId, sender as never, {
      mimeType,
      byteSize: bytes.length,
      ...(body.durationSeconds !== undefined ? { durationSeconds: body.durationSeconds } : {}),
    });
    const url = new URL(intent.upload.url, 'http://127.0.0.1');
    await request(app.getHttpServer())
      .put(url.pathname + url.search)
      .set('Authorization', auth(sender))
      .set('Content-Type', mimeType)
      .send(bytes)
      .expect(200);
    return request(app.getHttpServer())
      .post(`/chat/conversations/${conversationId}/attachments`)
      .set('Authorization', auth(sender))
      .send({
        content: body.content,
        clientMessageId: body.clientMessageId,
        intentId: intent.intentId,
        ...(body.replyToMessageId ? { replyToMessageId: body.replyToMessageId } : {}),
      });
  }

  it('supports replies across text, photo, voice, and event messages without storing copied text', async () => {
    const textOrig = await request(app.getHttpServer())
      .post(`/chat/conversations/${group}/messages`)
      .set('Authorization', auth(author))
      .send({ content: 'Original secret greeting', clientMessageId: randomUUID() })
      .expect(201);

    const retryId = randomUUID();
    const replyText = await request(app.getHttpServer())
      .post(`/chat/conversations/${group}/messages`)
      .set('Authorization', auth(reader))
      .send({ content: 'Replying to you', clientMessageId: retryId, replyToMessageId: textOrig.body.id })
      .expect(201);

    // Retry with identical replyToMessageId deduplicates; changing it returns 409.
    const dup = await request(app.getHttpServer())
      .post(`/chat/conversations/${group}/messages`)
      .set('Authorization', auth(reader))
      .send({ content: 'Replying to you', clientMessageId: retryId, replyToMessageId: textOrig.body.id })
      .expect(201);
    expect(dup.body.id).toBe(replyText.body.id);
    expect(dup.body.alreadySent).toBe(true);

    await request(app.getHttpServer())
      .post(`/chat/conversations/${group}/messages`)
      .set('Authorization', auth(reader))
      .send({ content: 'Replying to you', clientMessageId: retryId })
      .expect(409);

    // Photo reply to text & text reply to photo/voice/event
    const photoRes = await uploadAndAttach(group, author, 'image/png', PNG_BYTES, {
      content: 'Photo caption hidden in quote',
      clientMessageId: randomUUID(),
      replyToMessageId: textOrig.body.id,
    });
    expect(photoRes.status).toBe(201);
    const photoMsg = photoRes.body;

    const voiceRes = await uploadAndAttach(group, author, 'audio/mp4', M4A_BYTES, {
      content: 'Voice message',
      clientMessageId: randomUUID(),
      durationSeconds: 12,
      replyToMessageId: photoMsg.id,
    });
    expect(voiceRes.status).toBe(201);
    const voiceMsg = voiceRes.body;

    // Attachment retry changing replyToMessageId returns 409.
    const attachRetry = randomUUID();
    const attached = await uploadAndAttach(group, reader, 'image/png', PNG_BYTES, {
      content: 'Attach reply',
      clientMessageId: attachRetry,
      replyToMessageId: textOrig.body.id,
    });
    expect(attached.status).toBe(201);
    expect(attached.body.id).toBeDefined();
    const conflictAttach = await uploadAndAttach(group, reader, 'image/png', PNG_BYTES, {
      content: 'Attach reply',
      clientMessageId: attachRetry,
      replyToMessageId: photoMsg.id,
    });
    expect(conflictAttach.status).toBe(409);

    // Event card message + reply to it
    const eventRow = (
      await db.query(
        `INSERT INTO calendar_events(title,event_type,audience_scope,starts_at,host_user_id,branch_id,lifecycle_state)
         VALUES('Fictional Puja','GENERAL_EVENT','BRANCH',NOW()+INTERVAL '2 days',$1,$2,'ACTIVE') RETURNING id`,
        [author.id, branch],
      )
    ).rows[0];
    const eventMsg = await request(app.getHttpServer())
      .post(`/chat/conversations/${group}/messages`)
      .set('Authorization', auth(author))
      .send({ eventId: eventRow.id, clientMessageId: randomUUID() })
      .expect(201);

    const replyToEvent = await request(app.getHttpServer())
      .post(`/chat/conversations/${group}/messages`)
      .set('Authorization', auth(reader))
      .send({ content: 'See you at puja', clientMessageId: randomUUID(), replyToMessageId: eventMsg.body.id })
      .expect(201);

    const replyToVoice = await request(app.getHttpServer())
      .post(`/chat/conversations/${group}/messages`)
      .set('Authorization', auth(reader))
      .send({ content: 'Heard you!', clientMessageId: randomUUID(), replyToMessageId: voiceMsg.id })
      .expect(201);

    // DB stores only reply_to_message_id, never a copy of original text.
    const stored = (await db.query('SELECT message_text,reply_to_message_id FROM chat_messages WHERE id=$1', [replyText.body.id])).rows[0];
    expect(stored.message_text).toBe('Replying to you');
    expect(stored.reply_to_message_id).toBe(textOrig.body.id);

    const rows = (await request(app.getHttpServer()).get(`/chat/conversations/${group}/messages`).set('Authorization', auth(reader)).expect(200)).body;
    const byId = new Map<string, Record<string, unknown>>(rows.map((r: Record<string, unknown>) => [r.id as string, r]));
    expect(byId.get(replyText.body.id)?.replyTo).toMatchObject({
      id: textOrig.body.id,
      available: true,
      kind: 'TEXT',
      content: 'Original secret greeting',
      senderUserId: author.id,
      senderNameEnglish: 'Asha Test',
      senderNameNepali: 'आशा परीक्षण',
    });
    expect(byId.get(voiceMsg.id)?.replyTo).toMatchObject({
      id: photoMsg.id,
      available: true,
      kind: 'PHOTO',
      content: '',
    });
    expect(byId.get(replyToVoice.body.id)?.replyTo).toMatchObject({
      id: voiceMsg.id,
      available: true,
      kind: 'VOICE',
      content: '',
    });
    expect(byId.get(replyToEvent.body.id)?.replyTo).toMatchObject({
      id: eventMsg.body.id,
      available: true,
      kind: 'EVENT',
      content: '',
    });

    // When the original is deleted, readers see available: false with NO text or sender.
    await request(app.getHttpServer()).delete(`/chat/conversations/${group}/messages/${textOrig.body.id}`).set('Authorization', auth(author)).expect(200);
    const afterDelete = (await request(app.getHttpServer()).get(`/chat/conversations/${group}/messages`).set('Authorization', auth(reader)).expect(200)).body;
    const deletedQuote = afterDelete.find((r: Record<string, unknown>) => r.id === replyText.body.id).replyTo;
    expect(deletedQuote).toEqual({ id: textOrig.body.id, available: false });

    // Replying to a deleted message or another conversation's message is refused (404).
    await request(app.getHttpServer())
      .post(`/chat/conversations/${group}/messages`)
      .set('Authorization', auth(reader))
      .send({ content: 'Too late', clientMessageId: randomUUID(), replyToMessageId: textOrig.body.id })
      .expect(404);

    const otherMsg = await chat.send(direct, author as never, { content: 'Direct only', clientMessageId: randomUUID() });
    await request(app.getHttpServer())
      .post(`/chat/conversations/${group}/messages`)
      .set('Authorization', auth(reader))
      .send({ content: 'Cross chat', clientMessageId: randomUUID(), replyToMessageId: otherMsg.id })
      .expect(404);

    // A member added later cannot see quotes of messages sent before their history_from_sequence.
    const info = await chat.info(group, author as never);
    await chat.addMember(group, author as never, { version: info.version, personId: lateMember.personId });
    const afterJoin = await request(app.getHttpServer())
      .post(`/chat/conversations/${group}/messages`)
      .set('Authorization', auth(reader))
      .send({ content: 'Late reply to old photo', clientMessageId: randomUUID(), replyToMessageId: photoMsg.id })
      .expect(201);
    const lateRows = (await request(app.getHttpServer()).get(`/chat/conversations/${group}/messages`).set('Authorization', auth(lateMember)).expect(200)).body;
    const lateQuote = lateRows.find((r: Record<string, unknown>) => r.id === afterJoin.body.id).replyTo;
    expect(lateQuote).toEqual({ id: photoMsg.id, available: false });

    // Late member also cannot reply to a message before their history_from_sequence.
    await request(app.getHttpServer())
      .post(`/chat/conversations/${group}/messages`)
      .set('Authorization', auth(lateMember))
      .send({ content: 'Sneaky reply', clientMessageId: randomUUID(), replyToMessageId: photoMsg.id })
      .expect(404);
  });

  it('refuses replies before sender deletion cut-off, and preserves refusals for outsider/removed/blocked/guest', async () => {
    const oldDirect = await chat.send(direct, author as never, { content: 'Before clear', clientMessageId: randomUUID() });
    await request(app.getHttpServer()).delete(`/chat/conversations/${direct}`).set('Authorization', auth(reader)).expect(200);
    // Bring conversation back for reader with a new message from author.
    await chat.send(direct, author as never, { content: 'After clear', clientMessageId: randomUUID() });
    await request(app.getHttpServer())
      .post(`/chat/conversations/${direct}/messages`)
      .set('Authorization', auth(reader))
      .send({ content: 'Reply before cut-off', clientMessageId: randomUUID(), replyToMessageId: oldDirect.id })
      .expect(404);

    // Outsider & guest
    await request(app.getHttpServer())
      .post(`/chat/conversations/${group}/messages`)
      .set('Authorization', auth(outsider))
      .send({ content: 'No access', clientMessageId: randomUUID() })
      .expect(404);
    await request(app.getHttpServer())
      .post(`/chat/conversations/${group}/messages`)
      .set('Authorization', auth(guest))
      .send({ content: 'Guest', clientMessageId: randomUUID() })
      .expect(403);

    // Removed member
    const remGroup = (
      await chat.create(author as never, {
        type: 'GROUP',
        title: 'Removal test group',
        memberPersonIds: [reader.personId],
      })
    ).id;
    const remMsg = await chat.send(remGroup, author as never, { content: 'Hello', clientMessageId: randomUUID() });
    const remInfo = await chat.info(remGroup, author as never);
    await chat.removeMember(remGroup, reader.id, author as never, { version: remInfo.version });
    await request(app.getHttpServer())
      .post(`/chat/conversations/${remGroup}/messages`)
      .set('Authorization', auth(reader))
      .send({ content: 'Removed reply', clientMessageId: randomUUID(), replyToMessageId: remMsg.id })
      .expect(404);
    await request(app.getHttpServer())
      .get(`/chat/conversations/${remGroup}/messages/search?q=Hello`)
      .set('Authorization', auth(reader))
      .expect(404);
    await request(app.getHttpServer())
      .post(`/chat/conversations/${remGroup}/mute`)
      .set('Authorization', auth(reader))
      .send({ duration: '8h' })
      .expect(404);

    // Blocked direct pair cannot send reply
    await chat.block(direct, reader as never);
    try {
      await request(app.getHttpServer())
        .post(`/chat/conversations/${direct}/messages`)
        .set('Authorization', auth(author))
        .send({ content: 'Blocked reply', clientMessageId: randomUUID() })
        .expect(403);
    } finally {
      await chat.unblock(direct, reader as never);
    }
  });

  it('mutes per member, keeps unread counts rising, and suppresses pushes including direct replies in muted groups', async () => {
    const pushFetch = jest.spyOn(global, 'fetch').mockResolvedValue(new Response('{}', { status: 200 }));
    const prevAllow = process.env.ALLOW_SIMULATED_NOTIFICATIONS;
    const prevEnv = process.env.NODE_ENV;
    process.env.ALLOW_SIMULATED_NOTIFICATIONS = 'true';
    process.env.NODE_ENV = 'test';
    const dispatcher = new NotificationDispatcherService(db);
    try {
      await db.query(
        'INSERT INTO notification_preferences(user_id,push_enabled,sms_enabled,email_enabled,chat_enabled) VALUES($1,true,false,false,true) ON CONFLICT(user_id) DO UPDATE SET push_enabled=true,sms_enabled=false,email_enabled=false,chat_enabled=true',
        [reader.id],
      );

      // Outsider & guest cannot mute
      await request(app.getHttpServer()).post(`/chat/conversations/${group}/mute`).set('Authorization', auth(outsider)).send({ duration: '8h' }).expect(404);
      await request(app.getHttpServer()).post(`/chat/conversations/${group}/mute`).set('Authorization', auth(guest)).send({ duration: '8h' }).expect(403);
      await request(app.getHttpServer()).post(`/chat/conversations/${group}/mute`).set('Authorization', auth(reader)).send({ duration: 'invalid' }).expect(400);

      // Timed 8h & 1w & forever
      const m8 = (await request(app.getHttpServer()).post(`/chat/conversations/${group}/mute`).set('Authorization', auth(reader)).send({ duration: '8h' }).expect(201)).body;
      expect(m8.isMuted).toBe(true);
      expect(m8.mutedForever).toBe(false);
      expect(m8.mutedUntil).toBeTruthy();

      const m1w = (await request(app.getHttpServer()).post(`/chat/conversations/${group}/mute`).set('Authorization', auth(reader)).send({ duration: '1w' }).expect(201)).body;
      expect(m1w.isMuted).toBe(true);
      expect(new Date(m1w.mutedUntil).getTime() - Date.now()).toBeGreaterThan(6 * 24 * 3600_000);

      const mForever = (await request(app.getHttpServer()).post(`/chat/conversations/${group}/mute`).set('Authorization', auth(reader)).send({ duration: 'forever' }).expect(201)).body;
      expect(mForever).toEqual({ isMuted: true, mutedForever: true, mutedUntil: null });

      // Author is NOT muted.
      const authorRow = (await chat.list(author as never)).find((c: Record<string, unknown>) => c.id === group);
      expect(authorRow.isMuted).toBe(false);

      // Unread count still rises while muted.
      const beforeUnread = (await chat.list(reader as never)).find((c: Record<string, unknown>) => c.id === group).unreadCount;
      const readerMsg = await chat.send(group, reader as never, { content: 'Ping me back', clientMessageId: randomUUID() });
      const replyInMuted = await chat.send(group, author as never, {
        content: 'Direct reply in muted group',
        clientMessageId: randomUUID(),
        replyToMessageId: readerMsg.id,
      });
      const afterRow = (await chat.list(reader as never)).find((c: Record<string, unknown>) => c.id === group);
      expect(afterRow.isMuted).toBe(true);
      expect(afterRow.unreadCount).toBe(beforeUnread + 1);

      // Direct reply push in muted group is SKIPPED where the push is decided.
      const outbox = (
        await db.query(
          "SELECT * FROM audit_outbox WHERE action='CHAT_MESSAGE_CREATED' AND entity_id=$1 ORDER BY created_at DESC LIMIT 1",
          [replyInMuted.id],
        )
      ).rows[0];
      const results = await dispatcher.processRecord(outbox);
      const readerPush = results.find((r) => r.recipientUserId === reader.id && r.channel === 'PUSH');
      expect(readerPush?.status).toBe('SKIPPED');
      expect(pushFetch).not.toHaveBeenCalled();

      // Unmuting restores push delivery.
      const mOff = (await request(app.getHttpServer()).post(`/chat/conversations/${group}/mute`).set('Authorization', auth(reader)).send({ duration: 'off' }).expect(201)).body;
      expect(mOff).toEqual({ isMuted: false, mutedForever: false, mutedUntil: null });

      const unmutedMsg = await chat.send(group, author as never, { content: 'Now unmuted', clientMessageId: randomUUID() });
      const unmutedOutbox = (
        await db.query(
          "SELECT * FROM audit_outbox WHERE action='CHAT_MESSAGE_CREATED' AND entity_id=$1 ORDER BY created_at DESC LIMIT 1",
          [unmutedMsg.id],
        )
      ).rows[0];
      const unmutedResults = await dispatcher.processRecord(unmutedOutbox);
      expect(unmutedResults.find((r) => r.recipientUserId === reader.id && r.channel === 'PUSH')?.status).toBe('SIMULATED');

      // Muting after a dispatch fails suppresses the retry.
      const failedMsg = await chat.send(group, author as never, { content: 'Retry muted', clientMessageId: randomUUID() });
      const failedOutbox = (
        await db.query(
          "SELECT * FROM audit_outbox WHERE action='CHAT_MESSAGE_CREATED' AND entity_id=$1 ORDER BY created_at DESC LIMIT 1",
          [failedMsg.id],
        )
      ).rows[0];
      const failedJob = (
        await db.query(
          `INSERT INTO notification_dispatches(outbox_id,recipient_user_id,channel,event_type,payload,delivery_status)
           VALUES($1,$2,'PUSH','CHAT_MESSAGE_CREATED',$3,'FAILED') RETURNING id`,
          [failedOutbox.id, reader.id, JSON.stringify({ action: 'CHAT_MESSAGE_CREATED', entityId: failedMsg.id, message: 'New message' })],
        )
      ).rows[0].id;
      await chat.mute(group, reader as never, { duration: '8h' });
      await dispatcher.retryFailedDispatches();
      expect((await db.query('SELECT delivery_status FROM notification_dispatches WHERE id=$1', [failedJob])).rows[0].delivery_status).toBe('SKIPPED');
    } finally {
      pushFetch.mockRestore();
      if (prevAllow === undefined) delete process.env.ALLOW_SIMULATED_NOTIFICATIONS;
      else process.env.ALLOW_SIMULATED_NOTIFICATIONS = prevAllow;
      if (prevEnv === undefined) delete process.env.NODE_ENV;
      else process.env.NODE_ENV = prevEnv;
      await chat.mute(group, reader as never, { duration: 'off' });
    }
  });

  it('searches visible English and Nepali messages newest-first, 20/page, escaping LIKE wildcards and hiding deleted', async () => {
    const searchGroup = (
      await chat.create(author as never, {
        type: 'GROUP',
        title: 'Search test group',
        memberPersonIds: [reader.personId],
      })
    ).id;

    // Outsider and guest refused; <2 chars refused
    await request(app.getHttpServer()).get(`/chat/conversations/${searchGroup}/messages/search?q=hi`).set('Authorization', auth(outsider)).expect(404);
    await request(app.getHttpServer()).get(`/chat/conversations/${searchGroup}/messages/search?q=hi`).set('Authorization', auth(guest)).expect(403);
    await request(app.getHttpServer()).get(`/chat/conversations/${searchGroup}/messages/search?q=a`).set('Authorization', auth(reader)).expect(400);

    // Pre-join message must never match for lateMember
    await chat.send(searchGroup, author as never, { content: 'Dashain secret early', clientMessageId: randomUUID() });
    const sInfo = await chat.info(searchGroup, author as never);
    await chat.addMember(searchGroup, author as never, { version: sInfo.version, personId: lateMember.personId });

    // Deleted message must never match
    const deletedMsg = await chat.send(searchGroup, author as never, { content: 'Dashain deleted text', clientMessageId: randomUUID() });
    await chat.removeMessage(searchGroup, deletedMsg.id, author as never);

    // Nepali + LIKE wildcards
    await chat.send(searchGroup, author as never, { content: 'दशैंको शुभकामना सबैलाई', clientMessageId: randomUUID() });
    await chat.send(searchGroup, author as never, { content: 'Discount 100% pure', clientMessageId: randomUUID() });
    await chat.send(searchGroup, author as never, { content: 'Discount 1000 pure', clientMessageId: randomUUID() });
    await chat.send(searchGroup, author as never, { content: 'Code a_b_c literal', clientMessageId: randomUUID() });
    await chat.send(searchGroup, author as never, { content: 'Code axbxc nonmatch', clientMessageId: randomUUID() });

    const neRes = (await request(app.getHttpServer()).get(`/chat/conversations/${searchGroup}/messages/search?q=${encodeURIComponent('दशैं')}`).set('Authorization', auth(lateMember)).expect(200)).body;
    expect(neRes.items).toHaveLength(1);
    expect(neRes.items[0].content).toContain('दशैंको');

    const pctRes = (await request(app.getHttpServer()).get(`/chat/conversations/${searchGroup}/messages/search?q=${encodeURIComponent('100%')}`).set('Authorization', auth(reader)).expect(200)).body;
    expect(pctRes.items.map((i: { content: string }) => i.content)).toEqual(['Discount 100% pure']);

    const underRes = (await request(app.getHttpServer()).get(`/chat/conversations/${searchGroup}/messages/search?q=${encodeURIComponent('a_b')}`).set('Authorization', auth(reader)).expect(200)).body;
    expect(underRes.items.map((i: { content: string }) => i.content)).toEqual(['Code a_b_c literal']);

    // Deleted & pre-join never match
    const lateDashain = (await request(app.getHttpServer()).get(`/chat/conversations/${searchGroup}/messages/search?q=dashain`).set('Authorization', auth(lateMember)).expect(200)).body;
    expect(lateDashain.items).toHaveLength(0);
    const readerDashain = (await request(app.getHttpServer()).get(`/chat/conversations/${searchGroup}/messages/search?q=dashain`).set('Authorization', auth(reader)).expect(200)).body;
    expect(readerDashain.items.map((i: { content: string }) => i.content)).toEqual(['Dashain secret early']);

    // Pagination: 25 matches -> page 1 has 20 newest + hasMore=true, page 2 has 5 + hasMore=false
    const created: Array<{ id: string; sequence: number }> = [];
    for (let i = 1; i <= 25; i++) {
      created.push(await chat.send(searchGroup, author as never, { content: `Paginate token ${i}`, clientMessageId: randomUUID() }));
    }
    const page1 = (await request(app.getHttpServer()).get(`/chat/conversations/${searchGroup}/messages/search?q=Paginate%20token&page=1`).set('Authorization', auth(reader)).expect(200)).body;
    expect(page1.items).toHaveLength(20);
    expect(page1.hasMore).toBe(true);
    expect(page1.items[0].content).toBe('Paginate token 25');
    expect(page1.items[19].content).toBe('Paginate token 6');

    const page2 = (await request(app.getHttpServer()).get(`/chat/conversations/${searchGroup}/messages/search?q=Paginate%20token&page=2`).set('Authorization', auth(reader)).expect(200)).body;
    expect(page2.items).toHaveLength(5);
    expect(page2.hasMore).toBe(false);
    expect(page2.items[0].content).toBe('Paginate token 5');
    expect(page2.items[4].content).toBe('Paginate token 1');

    // `around` loads messages around a searched sequence
    const targetSeq = created[2].sequence;
    const aroundRes = (await request(app.getHttpServer()).get(`/chat/conversations/${searchGroup}/messages?around=${targetSeq}`).set('Authorization', auth(reader)).expect(200)).body;
    expect(aroundRes.some((m: { id: string }) => m.id === created[2].id)).toBe(true);
    expect(aroundRes[0].sequence).toBeLessThanOrEqual(aroundRes[aroundRes.length - 1].sequence);
  });

  it('rolls back and reapplies migration 123 cleanly', async () => {
    const downSql = readFileSync(resolve(__dirname, '../../../database/migrations/123_chat_everyday.down.sql'), 'utf8');
    const upSql = readFileSync(resolve(__dirname, '../../../database/migrations/123_chat_everyday.sql'), 'utf8');
    await db.query(downSql);
    await db.query(upSql);
    const cols = (
      await db.query(
        "SELECT table_name, column_name FROM information_schema.columns WHERE (table_name='chat_messages' AND column_name='reply_to_message_id') OR (table_name='chat_participants' AND column_name IN ('muted_until','muted_forever')) ORDER BY table_name,column_name",
      )
    ).rows;
    expect(cols).toHaveLength(3);
  });
});
