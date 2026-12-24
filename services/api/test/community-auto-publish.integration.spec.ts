import { makeSiblings } from './helpers/one-family';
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
import { AuditOutboxRepository } from '../src/database/repositories/audit-outbox.repository';
import { ImageDerivativesService } from '../src/media/image-derivatives.service';
import { MalwareScannerService, ScanResultStatus } from '../src/modules/profile/malware-scanner.service';
import { NotificationDispatcherService } from '../src/modules/notifications/notification-dispatcher.service';
import { Role } from '@kashyap/contracts';
import { getJwtSecret, JWT_ISSUER, JWT_AUDIENCE, JWT_ALGORITHM } from '../src/modules/auth/auth.constants';
import { createDisposableDatabase, DisposableDatabase, assertDatabaseIsolation } from './helpers/disposable-db';

// eslint-disable-next-line @typescript-eslint/no-require-imports
const sharp: typeof sharpFactory = require('sharp');

type User = { id: string; token: string };
type Post = { id: string; version: number; moderationStatus: string };

describe('COM-04 community posts publish automatically', () => {
  let iso: DisposableDatabase;
  let off: INestApplication, on: INestApplication;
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
  async function seenBy(u: User, id: string): Promise<boolean> {
    const list: Post[] = (await api(on).get('/community/posts').set('Authorization', bearer(u)).expect(200)).body;
    return list.some(p => p.id === id);
  }
  const edit = async (id: string, category = 'DISCUSSION', app = on) => send(app, 'put', `/community/posts/${id}`, author,
    { title: `Changed ${randomUUID()}`, content: 'Changed fictional content', category, version: (await row(id)).version, reason: 'Fictional correction' });
  const moderate = async (id: string, decision: 'PUBLISHED' | 'REJECTED') => send(on, 'post', `/community/posts/${id}/moderate`, moderator,
    { decision, version: (await row(id)).version, notes: 'Fictional review' }).expect(201);
  const share = async (id: string) => send(on, 'put', `/community/posts/${id}/sharing`, author, {
    version: (await row(id)).version, reason: 'Fictional sharing change', locality: { district: 'Fictional', municipality: 'Example' },
    localityVisibility: 'VERIFIED_COMMUNITY', contactVisibility: 'PRIVATE', contactConsent: false,
  }).expect(200);
  async function attach(id: string, app = on) {
    const bytes = await sharp({ create: { width: 8, height: 8, channels: 3, background: 'red' } }).png().toBuffer();
    return send(app, 'post', `/community/posts/${id}/media`, author,
      { version: (await row(id)).version, reason: 'Add fictional image', clientUploadId: randomUUID(), mimeType: 'image/png', dataBase64: bytes.toString('base64') });
  }
  const detach = async (id: string) => send(on, 'delete', `/community/posts/${id}/media`, author, { version: (await row(id)).version, reason: 'Remove fictional image' });
  const report = (id: string) => send(on, 'post', `/community/posts/${id}/flag`, reader, { reason: 'Fictional concern' }).expect(201);
  async function outbox(id: string) {
    return (await db.query("SELECT * FROM audit_outbox WHERE entity_id=$1 AND action='COMMUNITY_POST_MODERATED' ORDER BY created_at", [id])).rows;
  }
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
    off = (await boot('false')).app;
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
    if (on) await on.close(); if (off) await off.close(); if (iso) await iso.drop();
    for (const [k, v] of [['COMMUNITY_POSTS_AUTO_PUBLISH', saved.auto], ['REPORT_QUOTA_PER_HOUR', saved.quota]] as const) {
      if (v === undefined) delete process.env[k]; else process.env[k] = v;
    }
  });

  it('flag off: posts, edits and media changes wait for review as before', async () => {
    const post = await create('DISCUSSION', off);
    expect(post).toMatchObject({ moderationStatus: 'PENDING', version: 1 });
    expect(await seenBy(reader, post.id)).toBe(false);
    expect(await outbox(post.id)).toHaveLength(0);
    await moderate(post.id, 'PUBLISHED');
    expect((await edit(post.id, 'DISCUSSION', off)).body.moderationStatus).toBe('PENDING');
    await moderate(post.id, 'PUBLISHED');
    scanWith(off);
    expect((await attach(post.id, off)).status).toBe(201);
    expect((await row(post.id)).status).toBe('PENDING');
  });

  it('flag on: a post is visible to the branch at once, not to other branches or unlinked accounts', async () => {
    const post = await create();
    expect(post).toMatchObject({ moderationStatus: 'PUBLISHED', version: 2 });
    expect(await seenBy(reader, post.id)).toBe(true);
    expect(await seenBy(outsider, post.id)).toBe(false);
    await api(on).get(`/community/posts/${post.id}/reactions`).set('Authorization', bearer(outsider)).expect(403);
    await api(on).get('/community/posts').set('Authorization', bearer(unlinked)).expect(403);
    await send(on, 'post', '/community/posts', unlinked, { title: 'Fictional', content: 'Fictional', category: 'DISCUSSION', branchId: branch }).expect(403);
    await send(on, 'put', `/community/posts/${post.id}/like`, reader, { liked: true }).expect(200);
  });

  it('announcements still need a moderator', async () => {
    await send(on, 'post', '/community/posts', author, { title: 'Fictional', content: 'Fictional', category: 'ANNOUNCEMENT', branchId: branch }).expect(403);
    expect((await create('ANNOUNCEMENT', on, moderator)).moderationStatus).toBe('PUBLISHED');
  });

  it('audits the publication as automatic with no reviewer and does not notify authors about their own action', async () => {
    const post = await create();
    const records = await outbox(post.id);
    expect(records).toHaveLength(1);
    expect(records[0]).toMatchObject({ actor_id: null, actor_role: 'SYSTEM', new_value: { status: 'PUBLISHED', automatic: true, version: 2 } });
    expect((await db.query('SELECT 1 FROM community_moderation_decisions WHERE post_id=$1', [post.id])).rows).toHaveLength(0);
    const dispatcher = module.get(NotificationDispatcherService);
    await dispatcher.processRecord(records[0]); await dispatcher.processRecord(records[0]);
    expect((await db.query('SELECT recipient_user_id FROM notification_inbox WHERE outbox_id=$1', [records[0].id])).rows).toEqual([]);
    expect((await edit(post.id)).status).toBe(200);
    expect(await outbox(post.id)).toHaveLength(1);
  });

  it('a reviewer decision still notifies the author, naming the post in each language', async () => {
    const post = await create('ASSISTANCE');
    await moderate(post.id, 'PUBLISHED');
    const [record] = await outbox(post.id);
    await module.get(NotificationDispatcherService).processRecord(record);
    const inbox = (await api(on).get('/notifications').set('Authorization', bearer(author)).expect(200)).body;
    expect(inbox.items.find((i: { action: string }) => i.action === 'COMMUNITY_POST_MODERATED')).toMatchObject({
      subject: 'Fictional post', messageNe: 'समुदाय पोस्टको समीक्षा अपडेट उपलब्ध छ।', messageEn: 'A community post review update is available' });
  });

  it('names authors of posts and comments only while their profile may be shown', async () => {
    const nameless = await create();
    expect(nameless).toMatchObject({ authorName: null });
    const person = (await db.query(`INSERT INTO persons(gender,living_status,generation,branch_id,is_claimed,claimed_user_id,profile_visibility)
      VALUES('UNKNOWN','LIVING',3,$1,TRUE,$2,'VERIFIED_COMMUNITY') RETURNING id,phone_visibility,address_visibility`, [branch, author.id])).rows[0];
    expect(person).toMatchObject({ phone_visibility: 'IMMEDIATE_FAMILY', address_visibility: 'IMMEDIATE_FAMILY' });
    await db.query(`INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary)
      VALUES($1,'ne','काल्पनिक','लेखक','काल्पनिक लेखक',TRUE),($1,'en','Fictional','Author','Fictional Author',FALSE)`, [person.id]);
    await db.query('UPDATE user_accounts SET person_id=$2 WHERE id=$1', [author.id, person.id]);
    const shown = { authorName: 'काल्पनिक लेखक', authorNameNepali: 'काल्पनिक लेखक', authorNameEnglish: 'Fictional Author' };
    const hidden = { authorName: null, authorNameNepali: null, authorNameEnglish: null };
    const post = await create();
    expect(post).toMatchObject(shown);
    expect((await send(on, 'post', `/community/posts/${post.id}/comments`, author, { content: 'Fictional comment' }).expect(201)).body).toMatchObject(shown);
    async function views(as: User) {
      const list = (await api(on).get('/community/posts').set('Authorization', bearer(as)).expect(200)).body;
      const comments = (await api(on).get(`/community/posts/${post.id}/comments/browse`).set('Authorization', bearer(as)).expect(200)).body.items;
      return [list.find((p: Post) => p.id === post.id), comments[0]];
    }
    // Someone in the same branch who is not family reads the post, not whose it is.
    for (const view of await views(reader)) expect(view).toMatchObject(hidden);
    const relative = (await db.query("INSERT INTO persons(gender,living_status,generation,is_claimed,claimed_user_id) VALUES('UNKNOWN','LIVING',3,TRUE,$1) RETURNING id", [reader.id])).rows[0].id;
    await db.query('UPDATE user_accounts SET person_id=$2 WHERE id=$1', [reader.id, relative]);
    await makeSiblings(db, [person.id, relative]);
    for (const view of await views(reader)) expect(view).toMatchObject(shown);
    for (const change of ["profile_visibility='PRIVATE'", 'is_minor_protected=TRUE', 'is_archived=TRUE', 'is_claimed=FALSE']) {
      await db.query(`UPDATE persons SET ${change} WHERE id=$1`, [person.id]);
      for (const view of await views(reader)) expect(view).toMatchObject(hidden);
      if (change.includes('visibility') || change.includes('minor')) for (const view of await views(author)) expect(view).toMatchObject(shown);
      await db.query("UPDATE persons SET profile_visibility='VERIFIED_COMMUNITY',is_minor_protected=FALSE,is_archived=FALSE,is_claimed=TRUE WHERE id=$1", [person.id]);
    }
    await db.query('UPDATE user_accounts SET is_suspended=TRUE WHERE id=$1', [author.id]);
    for (const view of await views(reader)) expect(view).toMatchObject(hidden);
    await db.query('UPDATE user_accounts SET is_suspended=FALSE,person_id=NULL WHERE id=ANY($1::uuid[])', [[author.id, reader.id]]);
  });

  it('an edit or sharing change keeps a published post published, with revision and version check', async () => {
    const post = await create();
    expect((await edit(post.id)).body).toMatchObject({ moderationStatus: 'PUBLISHED', version: 3 });
    await send(on, 'put', `/community/posts/${post.id}`, author, { title: 'Stale', content: 'Stale', category: 'DISCUSSION', version: 2, reason: 'Fictional correction' }).expect(409);
    await share(post.id);
    expect(await row(post.id)).toEqual({ status: 'PUBLISHED', version: 4 });
    expect((await db.query('SELECT version FROM community_post_revisions WHERE post_id=$1 ORDER BY version', [post.id])).rows.map(r => r.version)).toEqual([1, 3, 4]);
    expect(await seenBy(reader, post.id)).toBe(true);
  });

  it.each(['MISSING_PERSON', 'PROPERTY_ROOM', 'ASSISTANCE'])('%s posts still wait for review, also after edits', async category => {
    const post = await create(category);
    expect(post.moderationStatus).toBe('PENDING');
    expect(await seenBy(reader, post.id)).toBe(false);
    await moderate(post.id, 'PUBLISHED');
    expect((await edit(post.id, category)).body.moderationStatus).toBe('PENDING');
    expect(await seenBy(reader, post.id)).toBe(false);
  });

  it('moving a published post into a reviewed category sends it to review', async () => {
    const post = await create();
    expect((await edit(post.id, 'ASSISTANCE')).body.moderationStatus).toBe('PENDING');
    expect(await seenBy(reader, post.id)).toBe(false);
    expect((await edit(post.id, 'DISCUSSION')).body.moderationStatus).toBe('PENDING');
  });

  it('a post that was already pending is not published by the flag or by an edit', async () => {
    const post = await create('DISCUSSION', off);
    expect(await row(post.id)).toEqual({ status: 'PENDING', version: 1 });
    expect((await edit(post.id)).body.moderationStatus).toBe('PENDING');
    scanWith(on);
    expect((await attach(post.id)).status).toBe(201);
    expect((await row(post.id)).status).toBe('PENDING');
  });

  it('a removed post cannot resurface by edit, sharing, media, category change or appeal', async () => {
    scanWith(on);
    const post = await create();
    await moderate(post.id, 'REJECTED');
    const hidden = async () => {
      expect((await row(post.id)).status).not.toBe('PUBLISHED');
      expect(await seenBy(reader, post.id)).toBe(false);
    };
    await send(on, 'post', `/community/posts/${post.id}/appeal`, author, { version: (await row(post.id)).version, reason: 'Fictional appeal' }).expect(201);
    await hidden();
    expect((await edit(post.id)).status).toBe(200); await hidden();
    expect((await edit(post.id, 'RITUAL')).status).toBe(200); await hidden();
    await share(post.id); await hidden();
    expect((await attach(post.id)).status).toBe(201); await hidden();
    expect((await detach(post.id)).status).toBe(200); await hidden();
    await send(on, 'delete', `/community/posts/${post.id}`, moderator).expect(200);
    await send(on, 'put', `/community/posts/${post.id}`, author, { title: 'Back', content: 'Back', category: 'DISCUSSION', version: (await row(post.id)).version, reason: 'Fictional correction' }).expect(404);
  });

  it('report then removal still works, and a reported or escalated post stays hidden through edits', async () => {
    const post = await create();
    await report(post.id);
    expect(await seenBy(reader, post.id)).toBe(false);
    expect((await edit(post.id)).body.moderationStatus).toBe('PENDING');
    await send(on, 'post', `/community/posts/${post.id}/escalate`, moderator, { version: (await row(post.id)).version, reason: 'Fictional escalation' }).expect(201);
    expect((await edit(post.id)).body.moderationStatus).toBe('PENDING');
    expect(await seenBy(reader, post.id)).toBe(false);

    const second = await create();
    await report(second.id);
    await moderate(second.id, 'REJECTED');
    expect(await seenBy(reader, second.id)).toBe(false);
    expect((await db.query('SELECT status,reviewed_by FROM community_reports WHERE post_id=$1', [second.id])).rows).toEqual([{ status: 'RESOLVED', reviewed_by: moderator.id }]);
    expect((await edit(second.id)).body.moderationStatus).toBe('PENDING');

    // A moderator who keeps a reported post clears the case, so later edits stay published.
    const third = await create();
    await report(third.id);
    await moderate(third.id, 'PUBLISHED');
    expect((await edit(third.id)).body.moderationStatus).toBe('PUBLISHED');
  });

  it.each([
    ['report', "INSERT INTO community_reports(post_id,reporter_user_id,reason) VALUES($1,$2,'Fictional concern')"],
    ['escalation', "INSERT INTO community_escalations(post_id,submitted_by,submitted_version,reason) VALUES($1,$2,1,'Fictional concern')"],
  ])('an open %s on a published post still sends an edit to review', async (_name, sql) => {
    const post = await create();
    await db.query(sql, [post.id, moderator.id]);
    expect((await edit(post.id)).body.moderationStatus).toBe('PENDING');
  });

  it('image changes stay published, and only clean images are stored or served', async () => {
    const post = await create();
    scanWith(on, ScanResultStatus.INFECTED);
    expect((await attach(post.id)).status).toBe(400);
    scanWith(on, ScanResultStatus.SCANNER_FAILED);
    expect((await attach(post.id)).status).toBe(503);
    expect((await db.query('SELECT 1 FROM community_post_media WHERE post_id=$1', [post.id])).rows).toHaveLength(0);

    scanWith(on);
    const uploaded = await attach(post.id);
    expect(uploaded.status).toBe(201);
    expect((await row(post.id)).status).toBe('PUBLISHED');
    const asset: string = uploaded.body.assetId;
    await on.get(ImageDerivativesService).processPending(10);
    const download = () => api(on).get(`/community/posts/${post.id}/media/${asset}`).set('Authorization', bearer(reader));
    await download().expect(200);

    // Even on a published post, an asset that is not CLEAN is withheld from the feed and from download.
    await db.query("UPDATE media_assets SET quarantine_status='PENDING_SCAN' WHERE id=$1", [asset]);
    await download().expect(404);
    const feed: Array<Post & { media: unknown }> = (await api(on).get('/community/posts').set('Authorization', bearer(reader)).expect(200)).body;
    expect(feed.find(p => p.id === post.id)?.media).toBeNull();

    await db.query("UPDATE media_assets SET quarantine_status='CLEAN' WHERE id=$1", [asset]);
    expect((await detach(post.id)).status).toBe(200);
    expect((await row(post.id)).status).toBe('PUBLISHED');
    await download().expect(404);
  });

  it('an approved reel goes back to review when its caption changes', async () => {
    scanWith(on);
    const post = await create();
    expect((await attach(post.id)).status).toBe(201);
    await db.query("UPDATE community_post_media SET reel_status='READY', reel_duration_seconds=10 WHERE post_id=$1", [post.id]);
    expect((await edit(post.id)).body.moderationStatus).toBe('PENDING');
  });

  it('rolls the whole post back when the automatic publication audit fails', async () => {
    const audit = module.get(AuditOutboxRepository);
    const original = audit.recordAuditIntent.bind(audit);
    jest.spyOn(audit, 'recordAuditIntent').mockImplementation(async (data, client) => {
      if (data.action === 'COMMUNITY_POST_MODERATED') throw new Error('Injected publication audit failure');
      return original(data, client);
    });
    const count = async () => (await db.query('SELECT (SELECT count(*) FROM community_posts)::int AS posts,(SELECT count(*) FROM community_post_revisions)::int AS revisions,(SELECT count(*) FROM audit_outbox)::int AS audits')).rows[0];
    const before = await count();
    await send(on, 'post', '/community/posts', author, { title: 'Rollback', content: 'Rollback', category: 'DISCUSSION', branchId: branch }).expect(500);
    expect(await count()).toEqual(before);
  });
});
