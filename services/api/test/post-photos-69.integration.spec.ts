import { Test, TestingModule } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import * as request from 'supertest';
import type sharpFactory from 'sharp';
import { randomUUID } from 'crypto';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { UserRepository } from '../src/database/repositories/user.repository';
import { SessionRepository } from '../src/database/repositories/session.repository';
import { ImageDerivativesService } from '../src/media/image-derivatives.service';
import { MalwareScannerService, ScanResultStatus } from '../src/modules/profile/malware-scanner.service';
import { Role } from '@kashyap/contracts';
import { getJwtSecret, JWT_ISSUER, JWT_AUDIENCE, JWT_ALGORITHM } from '../src/modules/auth/auth.constants';
import { createDisposableDatabase, DisposableDatabase, assertDatabaseIsolation } from './helpers/disposable-db';

// eslint-disable-next-line @typescript-eslint/no-require-imports
const sharp: typeof sharpFactory = require('sharp');

type User = { id: string; token: string };
type Post = { id: string; version: number; moderationStatus: string };

describe('PHOTOS-69 post photos', () => {
  let iso: DisposableDatabase;
  let on: INestApplication;
  let module: TestingModule, db: DatabaseService;
  let branch: string;
  let author: User, reader: User, moderator: User, outsider: User, unlinked: User;
  const saved = { auto: process.env.COMMUNITY_POSTS_AUTO_PUBLISH, quota: process.env.REPORT_QUOTA_PER_HOUR };

  const api = (app: INestApplication) => request(app.getHttpServer());
  const bearer = (u: User) => `Bearer ${u.token}`;
  const send = (app: INestApplication, method: 'post' | 'put' | 'delete', url: string, u: User, body?: object) =>
    api(app)[method](url).set('Authorization', bearer(u)).send(body);

  async function create(category = 'DISCUSSION', app = on, as = author): Promise<Post> {
    return (await send(app, 'post', '/community/posts', as, { title: 'Fictional post', content: 'Fictional content', category, branchId: branch }).expect(201)).body;
  }
  async function row(id: string): Promise<{ status: string; version: number }> {
    return (await db.query('SELECT status,version FROM community_posts WHERE id=$1', [id])).rows[0];
  }
  const edit = async (id: string, category = 'DISCUSSION', app = on) => send(app, 'put', `/community/posts/${id}`, author,
    { title: `Changed ${randomUUID()}`, content: 'Changed fictional content', category, version: (await row(id)).version, reason: 'Fictional correction' });
  const moderate = async (id: string, decision: 'PUBLISHED' | 'REJECTED') => send(on, 'post', `/community/posts/${id}/moderate`, moderator,
    { decision, version: (await row(id)).version, notes: 'Fictional review' }).expect(201);
  async function attach(id: string, app = on) {
    const bytes = await sharp({ create: { width: 8, height: 8, channels: 3, background: 'red' } }).png().toBuffer();
    return send(app, 'post', `/community/posts/${id}/media`, author,
      { version: (await row(id)).version, reason: 'Add fictional image', clientUploadId: randomUUID(), mimeType: 'image/png', dataBase64: bytes.toString('base64') });
  }
  const detach = async (id: string) => send(on, 'delete', `/community/posts/${id}/media`, author, { version: (await row(id)).version, reason: 'Remove fictional image' });
  function scanWith(app: INestApplication, status = ScanResultStatus.CLEAN) {
    return jest.spyOn(app.get(MalwareScannerService), 'scanFile').mockResolvedValue({ status, scannerVersion: 'fixture', scannedAt: new Date(), evidence: {
      scanner: 'fixture', engineVersion: '1', status, scannedAt: new Date().toISOString(), durationMs: 1, sha256: 'a'.repeat(64), byteSize: 1 } });
  }

  beforeAll(async () => {
    process.env.REPORT_QUOTA_PER_HOUR = '1000';
    iso = await createDisposableDatabase('comauto'); await assertDatabaseIsolation(iso.client, iso.dbName);
    async function boot(flag: string) {
      process.env.COMMUNITY_POSTS_AUTO_PUBLISH = flag;
      const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
      const app = m.createNestApplication(); await app.init();
      await assertDatabaseIsolation(m.get(DatabaseService), iso.dbName);
      return { m, app };
    }
    const booted = await boot('true'); on = booted.app; module = booted.m;
    db = module.get(DatabaseService);
    const newBranch = async (code: string): Promise<string> => (await db.query(
      "INSERT INTO branches(code,name_nepali,name_english) VALUES($1,'परीक्षण','Fictional') RETURNING id", [code])).rows[0].id;
    branch = await newBranch('AUTO_A');
    const other = await newBranch('AUTO_B');
    async function user(phone: string, role?: Role, br?: string): Promise<User> {
      const u = await module.get(UserRepository).findOrCreateByPhone(phone);
      if (role) await module.get(UserRepository).assignRole(u.id, role, br);
      const s = await module.get(SessionRepository).createSession({ userId: u.id, refreshTokenHash: randomUUID(), devicePlatform: 'WEB', ipAddress: '127.0.0.1', userAgent: 'auto-test', expiresAt: new Date(Date.now() + 3600000) });
      const token = module.get(JwtService).sign({ sub: u.id, sid: s.id, phoneNumber: phone, tokenType: 'access' }, { secret: getJwtSecret(), issuer: JWT_ISSUER, audience: JWT_AUDIENCE, algorithm: JWT_ALGORITHM });
      return { id: u.id, token };
    }
    author = await user('+9779847400001', Role.VERIFIED_MEMBER, branch);
    reader = await user('+9779847400002', Role.VERIFIED_MEMBER, branch);
    moderator = await user('+9779847400003', Role.BRANCH_ADMIN, branch);
    outsider = await user('+9779847400004', Role.VERIFIED_MEMBER, other);
    unlinked = await user('+9779847400005');
  });
  afterEach(() => jest.restoreAllMocks());
  afterAll(async () => {
    if (on) await on.close(); if (iso) await iso.drop();
    for (const [k, v] of [['COMMUNITY_POSTS_AUTO_PUBLISH', saved.auto], ['REPORT_QUOTA_PER_HOUR', saved.quota]] as const) {
      if (v === undefined) delete process.env[k]; else process.env[k] = v;
    }
  });

  async function photos(id: string, count: number) {
    const ids: string[] = [];
    for (let n = 0; n < count; n++) {
      const result = await attach(id).then(r => { expect(r.status).toBe(201); return r; });
      ids.push(result.body.assetId as string);
      await db.query("UPDATE community_post_media SET created_at=NOW()+($2::int * interval '1 second') WHERE asset_id=$1", [ids[n], n]);
    }
    return ids;
  }
  const get = (id: string) => api(on).get(`/community/posts/${id}`).set('Authorization', bearer(author));
  it('PHOTOS-69 six photos in order, seventh refused, legacy media, readers, edits, revision and targeted removal', async () => {
    scanWith(on); const p = await create();
    const ids = await photos(p.id, 6);
    const full = (await get(p.id).expect(200)).body;
    expect(full.photos.map((v: {assetId: string}) => v.assetId)).toEqual(ids);
    expect(full.media).toEqual(full.photos[0]);
    const seventh = await attach(p.id);
    expect(seventh.status).toBe(409); expect(seventh.body.message).toBe('A post can hold up to 6 photos');
    await moderate(p.id, 'PUBLISHED');
    const readerList: Array<{id: string; photos: unknown[]}> = (await api(on).get('/community/posts').set('Authorization', bearer(reader)).expect(200)).body;
    expect(readerList.filter(v => v.id === p.id)).toEqual([expect.objectContaining({photos: full.photos})]);
    for (const [u, suffix] of [[author, ''], [moderator, '?queue=true']] as const) {
      if (suffix) await db.query("UPDATE community_posts SET status='PENDING' WHERE id=$1", [p.id]);
      const list: Array<{id: string; photos: unknown[]}> = (await api(on).get(`/community/posts${suffix}`).set('Authorization', bearer(u)).expect(200)).body;
      expect(list.filter(v => v.id === p.id)).toEqual([expect.objectContaining({photos: full.photos})]);
    }
    expect((await edit(p.id)).status).toBe(200);
    expect((await get(p.id).expect(200)).body.photos).toEqual(full.photos);
    expect((await db.query('SELECT asset_id FROM community_revision_media WHERE post_id=$1 AND version=$2', [p.id, (await row(p.id)).version])).rows).toHaveLength(6);
    const revisions = (await api(on).get(`/community/posts/${p.id}/revisions`).set('Authorization', bearer(author)).expect(200)).body;
    expect(revisions[0].photos).toEqual(full.photos);
    await db.query("UPDATE media_assets SET quarantine_status='PENDING_SCAN' WHERE id=$1", [ids[1]]);
    expect((await get(p.id).expect(200)).body.photos.map((v: {assetId: string}) => v.assetId)).toEqual(ids.filter((_, n) => n !== 1));
    await db.query("UPDATE media_assets SET quarantine_status='CLEAN' WHERE id=$1", [ids[1]]);
    await send(on, 'delete', `/community/posts/${p.id}/media`, author, {version: (await row(p.id)).version, assetId: ids[2]}).expect(200);
    expect((await detach(p.id)).status).toBe(200);
    expect((await get(p.id).expect(200)).body.photos.map((v: {assetId: string}) => v.assetId)).toEqual(ids.filter((_, n) => n !== 0 && n !== 2));
  });
  it('PHOTOS-69 simultaneous uploads at five give exactly six and retry preserves the original result', async () => {
    scanWith(on); const p = await create(); await photos(p.id, 5);
    const bytes = await sharp({create: {width: 8, height: 8, channels: 3, background: 'red'}}).png().toBuffer();
    const body = {version: (await row(p.id)).version, clientUploadId: randomUUID(), mimeType: 'image/png', dataBase64: bytes.toString('base64')};
    const upload = (b: object) => send(on, 'post', `/community/posts/${p.id}/media`, author, b);
    const bodies = [body, {...body, clientUploadId: randomUUID()}];
    const results = await Promise.all(bodies.map(upload));
    expect(results.map(r => r.status).sort()).toEqual([201, 409]);
    expect((await db.query('SELECT asset_id FROM community_post_media WHERE post_id=$1 AND removed_at IS NULL', [p.id])).rows).toHaveLength(6);
    const winner = results.findIndex(r => r.status === 201);
    expect((await upload(bodies[winner]).expect(201)).body).toEqual({assetId: results[winner].body.assetId, alreadyUploaded: true});
  });
  it('PHOTOS-69 one photo keeps media shape and second photo inherits member, stranger, other branch and blocked access', async () => {
    scanWith(on); const p = await create(); const first = await photos(p.id, 1);
    const single = (await get(p.id).expect(200)).body;
    expect(single.media).toEqual({assetId: first[0], mimeType: 'image/png', fileName: expect.any(String)});
    expect(single.photos).toEqual([single.media]);
    const second = (await attach(p.id)).body.assetId as string; await moderate(p.id, 'PUBLISHED');
    jest.spyOn(on.get(ImageDerivativesService), 'read').mockResolvedValue({buffer: Buffer.from('fictional'), mimeType: 'image/png', fileName: 'fictional.png', byteSize: 9});
    const read = (u: User) => api(on).get(`/community/posts/${p.id}/media/${second}`).set('Authorization', bearer(u));
    await read(reader).expect(200);
    expect([403, 404]).toContain((await read(outsider)).status);
    expect([403, 404]).toContain((await read(unlinked)).status);
    await db.query('INSERT INTO chat_blocks(blocker_id,blocked_id) VALUES($1,$2)', [reader.id, author.id]);
    await read(reader).expect(404);
    await db.query('DELETE FROM chat_blocks WHERE blocker_id=$1 AND blocked_id=$2', [reader.id, author.id]);
    await db.query("UPDATE community_posts SET status='REJECTED' WHERE id=$1", [p.id]);
    await read(reader).expect(404);
  });
  it('PHOTOS-69 reels reject photos and photo posts reject reel upload ID reuse', async () => {
    scanWith(on); const p = await create(); await photos(p.id, 2);
    const previous = process.env.COMMUNITY_REELS_ENABLED;
    process.env.COMMUNITY_REELS_ENABLED = 'true';
    try {
      const video = Buffer.concat([Buffer.from('00000018ftypisom'), Buffer.alloc(64)]);
      const reel = (id: string) => api(on).post('/community/reels').set('Authorization', bearer(author))
        .field('uploadId', id).field('branchId', branch).field('caption', 'Fictional reel').field('commentsEnabled', 'true')
        .attach('video', video, {filename: 'fictional.mp4', contentType: 'video/mp4'});
      await reel(p.id).expect(409);
      const id = randomUUID(); await reel(id).expect(201);
      expect((await attach(id)).status).toBe(409);
    } finally {
      if (previous === undefined) delete process.env.COMMUNITY_REELS_ENABLED; else process.env.COMMUNITY_REELS_ENABLED = previous;
    }
  });
  it('PHOTOS-69 retention queues every photo including removed photos', async () => {
    scanWith(on); const p = await create(); const ids = await photos(p.id, 6);
    expect((await detach(p.id)).status).toBe(200);
    await db.query("UPDATE community_posts SET status='DELETED',deleted_at=NOW()-interval '181 days' WHERE id=$1", [p.id]);
    await db.query('DELETE FROM community_moderation_decisions WHERE post_id=$1', [p.id]);
    const {purgeGaps} = await import('../src/modules/retention/retention.gaps');
    await purgeGaps(db, new Date());
    expect((await db.query('SELECT id FROM community_posts WHERE id=$1', [p.id])).rows).toHaveLength(0);
    expect((await db.query("SELECT id FROM media_assets WHERE id=ANY($1::uuid[]) AND retention_status='DELETED'", [ids])).rows).toHaveLength(6);
    expect((await db.query('SELECT DISTINCT asset_id FROM media_deletion_queue WHERE asset_id=ANY($1::uuid[])', [ids])).rows).toHaveLength(6);
  });
  it('PHOTOS-69 migration down retains the oldest current photo', async () => {
    scanWith(on); const p = await create(); const ids = await photos(p.id, 6);
    const {readFileSync} = await import('fs'); const {resolve} = await import('path');
    await db.transaction(async client => {
      await client.query('SAVEPOINT photos_down');
      await client.query(readFileSync(resolve(__dirname, '../../../database/migrations/178_post_photos.down.sql'), 'utf8'));
      expect((await client.query('SELECT asset_id FROM community_post_media WHERE post_id=$1 AND removed_at IS NULL', [p.id])).rows).toEqual([{asset_id: ids[0]}]);
      await client.query('ROLLBACK TO SAVEPOINT photos_down');
    });
  });
  it('PHOTOS-69 account deletion handles all photos', async () => {
    scanWith(on); const p = await create(); const ids = await photos(p.id, 6);
    await db.query("UPDATE user_accounts SET deletion_requested_at=NOW()-interval '31 days',deletion_effective_at=NOW()-interval '1 day' WHERE id=$1", [author.id]);
    const {AccountDeletionService} = await import('../src/modules/profile/account-deletion.service');
    expect((await on.get(AccountDeletionService).runDue()).completed).toBeGreaterThan(0);
    expect((await db.query("SELECT id FROM media_assets WHERE id=ANY($1::uuid[]) AND retention_status='DELETED'", [ids])).rows).toHaveLength(6);
    expect((await db.query("SELECT id FROM community_posts WHERE id=$1 AND deleted_at IS NOT NULL", [p.id])).rows).toHaveLength(1);
  });
});

describe('PHOTOS-69 family wall and home feed', () => {
  let fixture: Awaited<ReturnType<typeof import('./helpers/two-families').twoFamilies>>;
  beforeAll(async () => {
    const {twoFamilies} = await import('./helpers/two-families');
    fixture = await twoFamilies('photos69wall');
    const {APP_CONFIG} = await import('../src/platform/config/app-config');
    const config = fixture.app.get<import('../src/platform/config/app-config').AppConfig>(APP_CONFIG);
    config.severalFamilies.enabled = true; config.severalFamilies.backfillsReady = true;
  });
  afterAll(async () => { jest.restoreAllMocks(); if (fixture) await fixture.close(); });
  it('PHOTOS-69 second photo remains inside its family and home returns one post with all photos', async () => {
    const {app, db, A, B, call} = fixture;
    jest.spyOn(app.get(MalwareScannerService), 'scanFile').mockResolvedValue({status: ScanResultStatus.CLEAN, scannerVersion: 'fixture', scannedAt: new Date(), evidence: {
      scanner: 'fixture', engineVersion: '1', status: ScanResultStatus.CLEAN, scannedAt: new Date().toISOString(), durationMs: 1, sha256: 'a'.repeat(64), byteSize: 1}});
    const p = (await call(A.asha, 'post', '/community/posts', {title: 'Fictional photos', content: 'Fictional family news', category: 'DISCUSSION', branchId: A.branch}).expect(201)).body;
    const ids: string[] = [];
    for (let n = 0; n < 2; n++) {
      const version = (await db.query('SELECT version FROM community_posts WHERE id=$1', [p.id])).rows[0].version as number;
      const bytes = await sharp({create: {width: 8, height: 8, channels: 3, background: 'red'}}).png().toBuffer();
      ids.push((await call(A.asha, 'post', `/community/posts/${p.id}/media`, {version, clientUploadId: randomUUID(), mimeType: 'image/png', dataBase64: bytes.toString('base64')}).expect(201)).body.assetId as string);
    }
    await db.query("UPDATE community_posts SET status='PUBLISHED' WHERE id=$1", [p.id]);
    jest.spyOn(app.get(ImageDerivativesService), 'read').mockResolvedValue({buffer: Buffer.from('fictional'), mimeType: 'image/png', fileName: 'fictional.png', byteSize: 9});
    await call(A.bina, 'get', `/community/posts/${p.id}/media/${ids[1]}`).expect(200);
    await call(B.member, 'get', `/community/posts/${p.id}/media/${ids[1]}`).expect(404);
    const home = (await call(A.bina, 'get', '/me/home').expect(200)).body;
    expect(home.news.status).toBe('available');
    const posts: Array<{id: string; photos: Array<{assetId: string}>}> = home.news.items;
    const found = posts.filter(v => v.id === p.id);
    expect(found).toHaveLength(1);
    expect(found[0].photos.map(v => v.assetId)).toEqual(ids);
  });
});
