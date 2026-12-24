import { Test, TestingModule } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import * as request from 'supertest';
import * as fs from 'fs';
import * as os from 'os';
import * as path from 'path';
import { randomUUID } from 'crypto';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { UserRepository } from '../src/database/repositories/user.repository';
import { SessionRepository } from '../src/database/repositories/session.repository';
import { ImageDerivativesService } from '../src/media/image-derivatives.service';
import { Role } from '@kashyap/contracts';
import { getJwtSecret, JWT_ALGORITHM, JWT_AUDIENCE, JWT_ISSUER } from '../src/modules/auth/auth.constants';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

const PNG_1 =
  'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAACXBIWXMAAAPoAAAD6AG1e1JrAAAAEUlEQVQImWMQCdYVCdZlgFAAD9oCUV/9UZEAAAAASUVORK5CYII=';
const PNG_2 =
  'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAACXBIWXMAAAPoAAAD6AG1e1JrAAAAFklEQVQImWPgEpE7kWLEwM7B+esXIwAVBwOo+r/1HgAAAABJRU5ErkJggg==';

/** ALBUM-1: event photos over HTTP and PostgreSQL. Fictional data only. */
describe('Event photos routes (PostgreSQL/HTTP)', () => {
  let iso: DisposableDatabase;
  let module: TestingModule;
  let app: INestApplication;
  let db: DatabaseService;
  let branch: string;
  let communityEventId: string;
  let privateEventId: string;
  let cancelledEventId: string;
  let tempStorage: string;
  const oldStorage = process.env.STORAGE_PATH;
  const accounts: Record<string, { id: string; token: string }> = {};
  let phoneSeq = 0;

  const server = () => app.getHttpServer();
  const auth = (who: string) => ({ Authorization: `Bearer ${accounts[who].token}` });
  const listPhotos = (who: string, eventId: string, before?: string) =>
    request(server())
      .get(`/calendar/events/${eventId}/photos${before ? `?before=${before}` : ''}`)
      .set(auth(who));
  const uploadPhoto = (
    who: string,
    eventId: string,
    body: { clientUploadId: string; mimeType: string; dataBase64: string },
  ) => request(server()).post(`/calendar/events/${eventId}/photos`).set(auth(who)).send(body);
  const downloadPhoto = (who: string, eventId: string, photoId: string, variant = 'thumbnail') =>
    request(server())
      .get(`/calendar/events/${eventId}/photos/${photoId}?variant=${variant}`)
      .set(auth(who));
  const removePhoto = (who: string, eventId: string, photoId: string) =>
    request(server()).delete(`/calendar/events/${eventId}/photos/${photoId}`).set(auth(who));

  async function createAccount(key: string, role: Role): Promise<string> {
    const users = module.get(UserRepository);
    const user = await users.findOrCreateByPhone(`+97798476990${String(++phoneSeq).padStart(2, '0')}`);
    await users.assignRole(user.id, role, branch);
    const session = await module.get(SessionRepository).createSession({
      userId: user.id,
      refreshTokenHash: randomUUID(),
      devicePlatform: 'WEB',
      ipAddress: '127.0.0.1',
      userAgent: 'event-photos-fixture',
      expiresAt: new Date(Date.now() + 3600000),
    });
    const token = module.get(JwtService).sign(
      { sub: user.id, sid: session.id, tokenType: 'access' },
      { secret: getJwtSecret(), issuer: JWT_ISSUER, audience: JWT_AUDIENCE, algorithm: JWT_ALGORITHM },
    );
    accounts[key] = { id: user.id, token };
    return user.id;
  }

  async function createPerson(key: string, userId: string): Promise<string> {
    const row = (
      await db.query(
        `INSERT INTO persons(branch_id, generation, birth_year_bs, is_claimed, claimed_user_id, profile_visibility)
         VALUES($1, 3, 2040, TRUE, $2, 'VERIFIED_COMMUNITY') RETURNING id`,
        [branch, userId],
      )
    ).rows[0];
    await db.query(
      `INSERT INTO person_names(person_id, language, first_name, last_name, full_name, is_primary)
       VALUES($1, 'en', 'Fictional', $2, $3, true)`,
      [row.id, key, `Fictional ${key}`],
    );
    await db.query(
      `INSERT INTO person_names(person_id, language, first_name, last_name, full_name, is_primary)
       VALUES($1, 'ne', 'काल्पनिक', $2, $3, false)`,
      [row.id, key, `काल्पनिक ${key}`],
    );
    await db.query('UPDATE user_accounts SET person_id = $2 WHERE id = $1', [userId, row.id]);
    return row.id;
  }

  beforeAll(async () => {
    iso = await createDisposableDatabase('event_photos');
    await assertDatabaseIsolation(iso.client, iso.dbName);
    tempStorage = fs.mkdtempSync(path.join(os.tmpdir(), 'kashyap-event-photos-'));
    process.env.STORAGE_PATH = tempStorage;
    module = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = module.createNestApplication();
    await app.init();
    db = module.get(DatabaseService);
    await assertDatabaseIsolation(db, iso.dbName);

    branch = (
      await db.query(
        "INSERT INTO branches(code, name_nepali, name_english) VALUES('EVPH1', 'परीक्षण', 'Fictional event photos') RETURNING id",
      )
    ).rows[0].id;

    await createPerson('organizer', await createAccount('organizer', Role.VERIFIED_MEMBER));
    await createPerson('member', await createAccount('member', Role.VERIFIED_MEMBER));
    await createPerson('other', await createAccount('other', Role.VERIFIED_MEMBER));
    await createPerson('guest', await createAccount('guest', Role.GUEST));

    communityEventId = (
      await db.query(
        `INSERT INTO calendar_events(title, event_type, date_bs, host_user_id, audience_scope)
         VALUES('Fictional community event', 'GENERAL_EVENT', '2083-06-10', $1, 'COMMUNITY') RETURNING id`,
        [accounts.organizer.id],
      )
    ).rows[0].id;

    privateEventId = (
      await db.query(
        `INSERT INTO calendar_events(title, event_type, date_bs, host_user_id, audience_scope)
         VALUES('Fictional private event', 'GENERAL_EVENT', '2083-06-11', $1, 'PRIVATE') RETURNING id`,
        [accounts.organizer.id],
      )
    ).rows[0].id;

    cancelledEventId = (
      await db.query(
        `INSERT INTO calendar_events(title, event_type, date_bs, host_user_id, audience_scope, lifecycle_state)
         VALUES('Fictional cancelled event', 'GENERAL_EVENT', '2083-06-12', $1, 'COMMUNITY', 'CANCELLED') RETURNING id`,
        [accounts.organizer.id],
      )
    ).rows[0].id;
  });

  afterAll(async () => {
    if (app) await app.close();
    if (iso) await iso.drop();
    if (tempStorage) fs.rmSync(tempStorage, { recursive: true, force: true });
    if (oldStorage === undefined) delete process.env.STORAGE_PATH;
    else process.env.STORAGE_PATH = oldStorage;
  });

  it('uploads, retries idempotently, rejects mismatched retries, and transitions PROCESSING -> READY', async () => {
    const clientUploadId = randomUUID();
    const first = await uploadPhoto('member', communityEventId, {
      clientUploadId,
      mimeType: 'image/png',
      dataBase64: PNG_1,
    }).expect(201);
    const photoId = first.body.id as string;
    expect(photoId).toMatch(/^[0-9a-f-]{36}$/);

    // Same clientUploadId + same bytes returns the same id.
    const retry = await uploadPhoto('member', communityEventId, {
      clientUploadId,
      mimeType: 'image/png',
      dataBase64: PNG_1,
    }).expect(201);
    expect(retry.body.id).toBe(photoId);

    // Same clientUploadId + different bytes returns 409.
    await uploadPhoto('member', communityEventId, {
      clientUploadId,
      mimeType: 'image/png',
      dataBase64: PNG_2,
    }).expect(409);

    // Before derivatives run, status is PROCESSING and download is neutral 404.
    const processingList = await listPhotos('other', communityEventId).expect(200);
    expect(processingList.body.items).toHaveLength(1);
    expect(processingList.body.items[0].id).toBe(photoId);
    expect(processingList.body.items[0].status).toBe('PROCESSING');
    expect(processingList.body.items[0].uploaderNameEnglish).toBe('Fictional member');
    expect(processingList.body.items[0].uploaderNameNepali).toBe('काल्पनिक member');
    expect(processingList.body.items[0].canRemove).toBe(false);

    // Never expose account ids, asset ids or storage names.
    const serialized = JSON.stringify(processingList.body);
    expect(serialized).not.toContain(accounts.member.id);
    expect(serialized).not.toContain('assetId');
    expect(serialized).not.toContain('storage');
    expect(serialized).not.toContain('event_');

    await downloadPhoto('other', communityEventId, photoId, 'thumbnail').expect(404);

    // Process derivatives -> READY.
    expect(await module.get(ImageDerivativesService).processPending()).toBe(1);
    const readyList = await listPhotos('organizer', communityEventId).expect(200);
    expect(readyList.body.items[0].status).toBe('READY');
    expect(readyList.body.items[0].canRemove).toBe(true);

    for (const variant of ['thumbnail', 'display']) {
      const res = await downloadPhoto('other', communityEventId, photoId, variant).expect(200);
      expect(res.headers['content-type']).toBe('image/webp');
      expect(res.headers['cache-control']).toBe('private, no-store');
      expect(res.headers['x-content-type-options']).toBe('nosniff');
    }

    // Never serve the original.
    await downloadPhoto('organizer', communityEventId, photoId, 'original').expect(400);

    // Audit intent recorded for add (ids only).
    const audits = (
      await db.query(
        `SELECT action, new_value FROM audit_outbox WHERE entity_id = $1 AND action = 'EVENT_PHOTO_ADDED'`,
        [communityEventId],
      )
    ).rows;
    expect(audits).toHaveLength(1);
    expect(audits[0].new_value.photoId).toBe(photoId);
    expect(audits[0].new_value.assetId).toMatch(/^[0-9a-f-]{36}$/);
  });

  it('refuses guests on upload and hides invisible/private/unknown events with the same 404', async () => {
    await uploadPhoto('guest', communityEventId, {
      clientUploadId: randomUUID(),
      mimeType: 'image/png',
      dataBase64: PNG_1,
    }).expect(404); // a guest cannot see community events at all

    for (const eventId of [privateEventId, randomUUID(), 'not-an-id']) {
      const res = await listPhotos('member', eventId).expect(404);
      expect(res.body.message).toBe('Photo not found');
    }
    const postHidden = await uploadPhoto('member', privateEventId, {
      clientUploadId: randomUUID(),
      mimeType: 'image/png',
      dataBase64: PNG_1,
    }).expect(404);
    expect(postHidden.body.message).toBe('Photo not found');

    // Organizer can add and see photos on their private event.
    const priv = await uploadPhoto('organizer', privateEventId, {
      clientUploadId: randomUUID(),
      mimeType: 'image/png',
      dataBase64: PNG_1,
    }).expect(201);
    const privList = await listPhotos('organizer', privateEventId).expect(200);
    expect(privList.body.items.map((item: { id: string }) => item.id)).toEqual([priv.body.id]);
    expect((await downloadPhoto('member', privateEventId, priv.body.id).expect(404)).body.message).toBe(
      'Photo not found',
    );
  });

  it('filters blocked pairs in both directions for list and image bytes', async () => {
    const added = await uploadPhoto('member', communityEventId, {
      clientUploadId: randomUUID(),
      mimeType: 'image/png',
      dataBase64: PNG_2,
    }).expect(201);
    const photoId = added.body.id as string;
    await module.get(ImageDerivativesService).processPending();

    await db.query('INSERT INTO chat_blocks(blocker_id, blocked_id) VALUES($1, $2)', [
      accounts.other.id,
      accounts.member.id,
    ]);
    try {
      const otherList = await listPhotos('other', communityEventId).expect(200);
      expect(otherList.body.items.some((item: { id: string }) => item.id === photoId)).toBe(false);
      await downloadPhoto('other', communityEventId, photoId, 'thumbnail').expect(404);
    } finally {
      await db.query('DELETE FROM chat_blocks WHERE blocker_id = $1 AND blocked_id = $2', [
        accounts.other.id,
        accounts.member.id,
      ]);
    }

    // Reverse direction: member blocks other.
    await db.query('INSERT INTO chat_blocks(blocker_id, blocked_id) VALUES($1, $2)', [
      accounts.member.id,
      accounts.other.id,
    ]);
    try {
      const otherList = await listPhotos('other', communityEventId).expect(200);
      expect(otherList.body.items.some((item: { id: string }) => item.id === photoId)).toBe(false);
      await downloadPhoto('other', communityEventId, photoId, 'thumbnail').expect(404);
    } finally {
      await db.query('DELETE FROM chat_blocks WHERE blocker_id = $1 AND blocked_id = $2', [
        accounts.member.id,
        accounts.other.id,
      ]);
    }

    // After unblocking, visible again.
    await downloadPhoto('other', communityEventId, photoId, 'thumbnail').expect(200);
  });

  it('enforces removal rights and keeps delete idempotent', async () => {
    const uploaded = await uploadPhoto('member', communityEventId, {
      clientUploadId: randomUUID(),
      mimeType: 'image/png',
      dataBase64: PNG_1,
    }).expect(201);
    const photoId = uploaded.body.id as string;

    // Unrelated viewer cannot remove.
    await removePhoto('other', communityEventId, photoId).expect(403);

    // Uploader can remove and repeat idempotently.
    await removePhoto('member', communityEventId, photoId).expect(200, { success: true });
    await removePhoto('member', communityEventId, photoId).expect(200, { success: true });

    const listAfter = await listPhotos('member', communityEventId).expect(200);
    expect(listAfter.body.items.some((item: { id: string }) => item.id === photoId)).toBe(false);

    // Organizer (manager) can remove another member's photo.
    const second = await uploadPhoto('member', communityEventId, {
      clientUploadId: randomUUID(),
      mimeType: 'image/png',
      dataBase64: PNG_2,
    }).expect(201);
    await removePhoto('organizer', communityEventId, second.body.id).expect(200, { success: true });
    await downloadPhoto('organizer', communityEventId, second.body.id).expect(404);

    const removeAudits = (
      await db.query(
        `SELECT action FROM audit_outbox WHERE entity_id = $1 AND action = 'EVENT_PHOTO_REMOVED'`,
        [communityEventId],
      )
    ).rows;
    expect(removeAudits.length).toBeGreaterThanOrEqual(2);
  });

  it('keeps cancelled events viewable while refusing new uploads with 409', async () => {
    const list = await listPhotos('member', cancelledEventId).expect(200);
    expect(list.body).toEqual({ items: [], nextBefore: null });

    await uploadPhoto('organizer', cancelledEventId, {
      clientUploadId: randomUUID(),
      mimeType: 'image/png',
      dataBase64: PNG_1,
    }).expect(409);
  });
});
