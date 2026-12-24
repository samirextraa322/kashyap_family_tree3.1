import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import { randomUUID } from 'crypto';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { AccountDeletionService } from '../src/modules/profile/account-deletion.service';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

/** SAFE-GAPS #5: published culture story pictures stay (uploader cleared); avatars, drafts, and event photos are deleted. */
describe('Account deletion media preservation (SAFE-GAPS #5)', () => {
  let iso: DisposableDatabase;
  let app: INestApplication;
  let db: DatabaseService;
  let job: AccountDeletionService;

  beforeAll(async () => {
    iso = await createDisposableDatabase('account_deletion_media');
    await assertDatabaseIsolation(iso.client, iso.dbName);
    const mod = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = mod.createNestApplication();
    await app.init();
    db = mod.get(DatabaseService);
    job = mod.get(AccountDeletionService);
  }, 60000);

  afterAll(async () => {
    if (app) await app.close();
    if (iso) await iso.drop();
  });

  async function insertAsset(userId: string, bucket: string, prefix: string): Promise<string> {
    const id = randomUUID();
    const file = `${prefix}_${id}.png`;
    await db.query(
      `INSERT INTO media_assets(id, uploader_user_id, storage_key, bucket, file_name, mime_type, byte_size, is_private, quarantine_status, retention_status, storage_path)
       VALUES($1, $2, $3, $4, $3, 'image/png', 64, TRUE, 'CLEAN', 'ACTIVE', $5)`,
      [id, userId, file, bucket, `/tmp/${file}`],
    );
    return id;
  }

  it('keeps published culture story pictures with uploader cleared, while deleting event photos, drafts, and avatars', async () => {
    const userId = (await db.query<{ id: string }>(
      `INSERT INTO user_accounts(phone_number, is_phone_verified, deletion_requested_at, deletion_effective_at)
       VALUES('+9779847111222', TRUE, NOW() - INTERVAL '31 days', NOW() - INTERVAL '1 day') RETURNING id`,
    )).rows[0].id;
    const checkerId = (await db.query<{ id: string }>(
      `INSERT INTO user_accounts(phone_number, is_phone_verified) VALUES('+9779847111223', TRUE) RETURNING id`,
    )).rows[0].id;

    // 1. Published culture story picture + thumbnail derivative
    const pubPic = await insertAsset(userId, 'private-community', 'community');
    const pubDeriv = await insertAsset(userId, 'private-derivatives', 'derivative');
    await db.query(
      `INSERT INTO media_derivatives(source_asset_id, kind, asset_id, width, height, source_checksum, transform)
       VALUES($1, 'thumbnail', $2, 100, 100, 'abc', '{}'::jsonb)`,
      [pubPic, pubDeriv],
    );
    const pubDoc = (await db.query<{ id: string }>(
      `INSERT INTO cultural_documents(slug, published_revision) VALUES($1, NULL) RETURNING id`,
      ['pub-story-' + randomUUID().slice(0, 8)],
    )).rows[0].id;
    await db.query(
      `INSERT INTO cultural_pictures(asset_id, document_id, client_upload_id, uploaded_by) VALUES($1, $2, $3, $4)`,
      [pubPic, pubDoc, randomUUID(), userId],
    );
    await db.query(
      `INSERT INTO cultural_revisions(document_id, revision, state, title_nepali, content_nepali, category, provenance, author_id, approved_by, approved_at, published_by, published_at, picture_asset_id, picture_description, picture_credit)
       VALUES($1, 1, 'PUBLISHED', 'कथा', 'पाठ', 'STORY', 'source', $2, $3, NOW(), $3, NOW(), $4, 'A fictional scene', 'Family album')`,
      [pubDoc, userId, checkerId, pubPic],
    );
    await db.query(`UPDATE cultural_documents SET published_revision = 1 WHERE id = $1`, [pubDoc]);

    // 2. Draft-only culture story picture (never published)
    const draftPic = await insertAsset(userId, 'private-community', 'community');
    const draftDoc = (await db.query<{ id: string }>(
      `INSERT INTO cultural_documents(slug) VALUES($1) RETURNING id`,
      ['draft-story-' + randomUUID().slice(0, 8)],
    )).rows[0].id;
    await db.query(
      `INSERT INTO cultural_pictures(asset_id, document_id, client_upload_id, uploaded_by) VALUES($1, $2, $3, $4)`,
      [draftPic, draftDoc, randomUUID(), userId],
    );
    await db.query(
      `INSERT INTO cultural_revisions(document_id, revision, state, title_nepali, content_nepali, category, provenance, author_id, picture_asset_id, picture_description, picture_credit)
       VALUES($1, 1, 'DRAFT', 'मस्यौदा', 'पाठ', 'STORY', 'source', $2, $3, 'Draft scene', 'Family album')`,
      [draftDoc, userId, draftPic],
    );

    // 3. Event photo
    const eventPic = await insertAsset(userId, 'private-events', 'event');
    const eventId = (await db.query<{ id: string }>(
      `INSERT INTO calendar_events(host_user_id, title, event_type, audience_scope, starts_at)
       VALUES($1, 'Fictional event', 'GENERAL_EVENT', 'PRIVATE', NOW() + INTERVAL '2 days') RETURNING id`,
      [checkerId],
    )).rows[0].id;
    await db.query(
      `INSERT INTO calendar_event_photos(event_id, asset_id, uploader_user_id, client_upload_id) VALUES($1, $2, $3, $4)`,
      [eventId, eventPic, userId, randomUUID()],
    );

    // 4. Member's own avatar (even if referenced in a published story — pictures of themselves always go!)
    const avatarPic = await insertAsset(userId, 'private-avatars', 'avatar');
    await db.query(`UPDATE user_accounts SET avatar_asset_id = $2 WHERE id = $1`, [userId, avatarPic]);

    const res = await job.runDue(new Date());
    expect(res.completed).toBe(1);

    const statusOf = async (assetId: string) =>
      (await db.query<{ retention_status: string; uploader_user_id: string | null }>(
        'SELECT retention_status, uploader_user_id FROM media_assets WHERE id = $1', [assetId],
      )).rows[0];
    const queued = async (assetId: string) =>
      (await db.query('SELECT 1 FROM media_deletion_queue WHERE asset_id = $1', [assetId])).rows.length;

    // Published story picture & derivative preserved with uploader cleared.
    expect(await statusOf(pubPic)).toEqual({ retention_status: 'ACTIVE', uploader_user_id: null });
    expect(await statusOf(pubDeriv)).toEqual({ retention_status: 'ACTIVE', uploader_user_id: null });
    expect(await queued(pubPic)).toBe(0);
    expect(await queued(pubDeriv)).toBe(0);
    const picRow = (await db.query<{ uploaded_by: string | null }>('SELECT uploaded_by FROM cultural_pictures WHERE asset_id = $1', [pubPic])).rows[0];
    expect(picRow.uploaded_by).toBeNull();

    // Draft picture, event photo, and avatar are deleted and queued.
    expect((await statusOf(draftPic)).retention_status).toBe('DELETED');
    expect(await queued(draftPic)).toBe(1);
    expect((await statusOf(eventPic)).retention_status).toBe('DELETED');
    expect(await queued(eventPic)).toBe(1);
    expect((await statusOf(avatarPic)).retention_status).toBe('DELETED');
    expect(await queued(avatarPic)).toBe(1);
  }, 60000);
});
