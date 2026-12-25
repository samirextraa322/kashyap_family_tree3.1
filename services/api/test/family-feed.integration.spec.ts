import { createHash, randomUUID } from 'crypto';
import * as request from 'supertest';
import type sharpFactory from 'sharp';
import { Role } from '@kashyap/contracts';
import { ImageDerivativesService } from '../src/media/image-derivatives.service';
import { MediaStorageService } from '../src/media/media-storage.service';
import { MalwareScannerService, ScanResultStatus } from '../src/modules/profile/malware-scanner.service';
import { CommunityAnswersService } from '../src/modules/community/community-answers.service';
import { NotificationDispatcherService } from '../src/modules/notifications/notification-dispatcher.service';
import { tellCloseFamily } from '../src/modules/genealogy';
import { familyFixture, type FamilyFixture, type Member } from './helpers/family-fixture';

// eslint-disable-next-line @typescript-eslint/no-require-imports
const sharp: typeof sharpFactory = require('sharp');

type Method = 'get' | 'post' | 'put' | 'patch' | 'delete';
interface Answer { status: number; body: Record<string, unknown> }

/**
 * Every way to one post over the API. A way added to the controller belongs in this table too:
 * the last test in "every way" fails when a route with a post id is missing here.
 */
const WAYS: Array<{ route: string; method: Method; body?: object; member?: boolean }> = [
  { route: 'posts/:id', method: 'get', member: true },
  { route: 'posts/:id/comments', method: 'get', member: true },
  { route: 'posts/:id/comments/browse', method: 'get', member: true },
  { route: 'posts/:id/comments', method: 'post', body: { content: 'Fictional comment' }, member: true },
  { route: 'posts/:id/comments/:commentId', method: 'delete', body: { reason: 'Fictional reason' } },
  { route: 'posts/:id/comments/:commentId/flag', method: 'post', body: { category: 'OTHER', reason: 'Fictional reason' } },
  { route: 'posts/:id/comments/:commentId/restore', method: 'post', body: { version: 1, reason: 'Fictional reason' } },
  { route: 'posts/:id/comment-reports', method: 'get' },
  { route: 'posts/:id/comment-reports/:sequence/review', method: 'post', body: { decision: 'KEEP', notes: 'Fictional notes' } },
  { route: 'posts/:id/like', method: 'put', body: { liked: true }, member: true },
  { route: 'posts/:id/reactions', method: 'get', member: true },
  { route: 'posts/:id/media/:assetId', method: 'get', member: true },
  { route: 'posts/:id/media/:assetId?variant=thumbnail', method: 'get', member: true },
  { route: 'posts/:id/media/:assetId?variant=original', method: 'get' },
  { route: 'posts/:id/media/:assetId/retry', method: 'post' },
  { route: 'posts/:id/media', method: 'delete', body: { version: 1 } },
  { route: 'posts/:id/media', method: 'post', body: { version: 1, clientUploadId: '55555555-5555-4555-8555-555555555555', mimeType: 'image/png', dataBase64: 'PNG' } },
  { route: 'reels/:id/video', method: 'get' },
  { route: 'posts/:id/flag', method: 'post', body: { reason: 'Fictional reason' } },
  { route: 'posts/:id/reports', method: 'get' },
  { route: 'posts/:id/escalate', method: 'post', body: { version: 1, reason: 'Fictional reason' } },
  { route: 'posts/:id/appeal', method: 'post', body: { version: 1, reason: 'Fictional reason' } },
  { route: 'posts/:id/moderate', method: 'post', body: { version: 1, decision: 'REJECTED', notes: 'Fictional notes' } },
  { route: 'posts/:id/revisions', method: 'get' },
  { route: 'posts/:id/moderation-history', method: 'get' },
  { route: 'posts/:id', method: 'put', body: { title: 'Fictional', content: 'Fictional', category: 'DISCUSSION', version: 1 } },
  { route: 'posts/:id/sharing', method: 'put', body: { version: 1, locality: null, localityVisibility: 'PRIVATE', contactVisibility: 'PRIVATE', contactConsent: false } },
  { route: 'posts/:id/audience', method: 'put', body: { audience: 'EVERYONE' } },
  { route: 'posts/:id', method: 'delete' },
];
/** Every list a post can appear in. */
const LISTS = ['posts', 'posts?limit=10', 'posts?q=Banyan', 'posts?category=DISCUSSION', 'posts?page=1', 'posts?branchId=BRANCH', 'reels'];

describe('FAMILY-FEED', () => {
  let f: FamilyFixture;
  let author: Member, sister: Member, cousin: Member, line: Member, outsider: Member, blocked: Member, hiddenSister: Member;
  let unlinked: string, moderator: string, admin: string;
  const tokens = new Map<string, string>();
  const saved: Record<string, string | undefined> = {};
  let now = new Date('2026-12-25T06:00:00Z'); // 11:45 in Nepal
  let png = '';

  const as = async (userId: string) => {
    if (!tokens.has(userId)) tokens.set(userId, await f.token(userId));
    return `Bearer ${tokens.get(userId)}`;
  };
  const call = async (userId: string, method: Method, path: string, body?: object): Promise<Answer> => {
    const sent = request(f.app.getHttpServer())[method](path.startsWith('/') ? path : `/community/${path}`).set('Authorization', await as(userId));
    const res = await (body ? sent.send(body) : sent);
    return { status: res.status, body: res.body };
  };
  const post = async (audience?: string, userId = author.userId, extra: object = {}) => {
    const made = await call(userId, 'post', 'posts', { title: 'Banyan picnic', content: 'Fictional words', category: 'DISCUSSION', ...(audience ? { audience } : {}), ...extra });
    expect(made.status).toBe(201);
    return made.body as { id: string; version: number; audience: string };
  };
  const row = async (id: string) => (await f.db.query('SELECT status,version,audience FROM community_posts WHERE id=$1', [id])).rows[0];
  const listed = async (userId: string, path: string, id: string) => {
    const res = await call(userId, 'get', path.replace('BRANCH', f.branchId));
    expect(res.status).toBe(200);
    const items = (Array.isArray(res.body) ? res.body : res.body.items) as Array<{ id: string }>;
    return items.some((item) => item.id === id);
  };
  const flag = (userId: string, id: string) => call(userId, 'post', `posts/${id}/flag`, { reason: 'Fictional concern' });
  const inbox = async (userId = author.userId) => {
    const body = (await call(userId, 'get', '/notifications')).body as { unreadCount: number; items: Array<Record<string, unknown>> };
    return { unread: body.unreadCount, lines: body.items.filter((item) => item.action === 'COMMUNITY_POST_ANSWERED') };
  };
  const alerts = async (id: string) => (await f.db.query("SELECT * FROM audit_outbox WHERE entity_id=$1 AND action='COMMUNITY_POST_COMMENTED' ORDER BY created_at", [id])).rows;
  const noticed = async (id: string) => (await f.db.query("SELECT outbox_id,on_day::text AS day FROM community_post_answer_notices WHERE post_id=$1 AND kind='ALERT' ORDER BY on_day", [id])).rows;
  const comment = (userId: string, id: string) => call(userId, 'post', `posts/${id}/comments`, { content: 'Fictional comment' });
  const heart = (userId: string, id: string, liked = true) => call(userId, 'put', `posts/${id}/like`, { liked });

  beforeAll(async () => {
    for (const [key, value] of Object.entries({ COMMUNITY_POSTS_AUTO_PUBLISH: 'true', COMMUNITY_REELS_ENABLED: 'true', REPORT_QUOTA_PER_HOUR: '1000', ALLOW_SIMULATED_NOTIFICATIONS: 'true' })) {
      saved[key] = process.env[key]; process.env[key] = value;
    }
    f = await familyFixture('famfeed');
    // Grandparent - parent - author, sister, hidden sister; uncle - cousin. The line person hangs far above the grandparent.
    const chain = [await f.person('Top One'), await f.person('Top Two'), await f.person('Top Three'), await f.person('Grand Parent')];
    for (let i = 1; i < chain.length; i++) await f.parent(chain[i - 1], chain[i]);
    const parent = await f.person('Parent One'), uncle = await f.person('Uncle One');
    await f.parent(chain[3], parent); await f.parent(chain[3], uncle);
    [author, sister, cousin, line, outsider, blocked, hiddenSister] = [
      await f.member('Author One'), await f.member('Sister One'), await f.member('Cousin One'), await f.member('Line One'),
      await f.member('Outsider One'), await f.member('Blocked Sister'), await f.member('Hidden Sister', { visibility: 'PRIVATE' })];
    for (const m of [author, sister, blocked, hiddenSister]) await f.parent(parent, m.personId);
    await f.parent(uncle, cousin.personId);
    const far = await f.person('Far One'); await f.parent(chain[0], far); await f.parent(far, line.personId);
    await f.db.query('UPDATE persons SET show_in_family_line=TRUE WHERE id=ANY($1::uuid[])', [[author.personId, line.personId]]);
    unlinked = await f.account();
    moderator = await f.account(null, Role.BRANCH_ADMIN);
    admin = await f.account(null, Role.SUPER_ADMIN);
    await f.db.query('INSERT INTO chat_blocks(blocker_id,blocked_id) VALUES($1,$2)', [author.userId, blocked.userId]);
    jest.spyOn(f.moduleRef.get(MalwareScannerService), 'scanFile').mockResolvedValue({ status: ScanResultStatus.CLEAN, scannerVersion: 'fixture', scannedAt: new Date(), evidence: {
      scanner: 'fixture', engineVersion: '1', status: ScanResultStatus.CLEAN, scannedAt: new Date().toISOString(), durationMs: 1, sha256: 'a'.repeat(64), byteSize: 1 } });
    png = (await sharp({ create: { width: 8, height: 8, channels: 3, background: 'red' } }).png().toBuffer()).toString('base64');
    // The services read this clock when it is there; the app itself has none.
    (f.moduleRef.get(CommunityAnswersService) as unknown as { clock: () => Date }).clock = () => now;
    (f.moduleRef.get(NotificationDispatcherService) as unknown as { clock: () => Date }).clock = () => now;
  });
  beforeEach(() => { now = new Date('2026-12-25T06:00:00Z'); });
  afterAll(async () => {
    if (f) await f.close();
    for (const [key, value] of Object.entries(saved)) if (value === undefined) delete process.env[key]; else process.env[key] = value;
  });

  /** A relatives-only post with a photo, a comment, and (for the video route) a second post made into a reel. */
  async function furnished(audience: string) {
    const made = await post(audience, author.userId, { branchId: f.branchId });
    const uploaded = await call(author.userId, 'post', `posts/${made.id}/media`, { version: made.version, clientUploadId: randomUUID(), mimeType: 'image/png', dataBase64: png });
    expect(uploaded.status).toBe(201);
    await f.moduleRef.get(ImageDerivativesService).processPending(10);
    const commentId = (await comment(author.userId, made.id)).body.id as string;
    return { id: made.id, assetId: uploaded.body.assetId as string, commentId };
  }
  async function reel(audience: string) {
    const made = await post(audience);
    const storage = f.moduleRef.get(MediaStorageService);
    const id = randomUUID(), name = `community_${id}.mp4`;
    const film = Buffer.from('fictional video');
    const path = await storage.put('private-community', name, film, 'video/mp4', author.userId);
    await f.db.query(`INSERT INTO media_assets(id,uploader_user_id,storage_key,bucket,file_name,mime_type,byte_size,sha256_checksum,is_private,quarantine_status,retention_status,storage_path)
      VALUES($1,$2,$3,'private-community',$3,'video/mp4',15,$4,TRUE,'CLEAN','ACTIVE',$5)`, [id, author.userId, name, createHash('sha256').update(film).digest('hex'), path]);
    await f.db.query(`INSERT INTO community_post_media(asset_id,post_id,client_upload_id,submitted_version,change_reason,reel_status,reel_duration_seconds,reel_output_asset_id)
      VALUES($1,$2,$3,1,'Fictional reel','READY',5,$1)`, [id, made.id, randomUUID()]);
    return made.id;
  }
  const fill = (route: string, ids: { id: string; assetId: string; commentId: string }) =>
    route.replace(':id', ids.id).replace(':assetId', ids.assetId).replace(':commentId', ids.commentId).replace(':sequence', '1');
  const sent = (body?: object) => body && 'dataBase64' in body ? { ...body, dataBase64: png } : body;

  describe('every way to a post for relatives', () => {
    let ids: { id: string; assetId: string; commentId: string };
    let video: string;
    beforeAll(async () => { ids = await furnished('RELATIVES'); video = await reel('RELATIVES'); });
    const target = (route: string) => route.startsWith('reels') ? { ...ids, id: video } : ids;

    it('knows every route of the controller that takes a post', () => {
      const routes: string[] = [];
      const server = f.app.getHttpAdapter().getInstance() as { router?: { stack: RouteLayer[] }; _router?: { stack: RouteLayer[] } };
      interface RouteLayer { route?: { path: string; methods: Record<string, boolean> } }
      for (const layer of (server._router ?? server.router)!.stack) {
        const path = layer.route?.path ?? '';
        if (/^\/community\/(posts|reels)\/:id/.test(path)) for (const method of Object.keys(layer.route!.methods)) routes.push(`${method} ${path.replace('/community/', '')}`);
      }
      expect(routes.length).toBeGreaterThan(20);
      expect([...new Set(routes)].sort()).toEqual([...new Set(WAYS.map((way) => `${way.method} ${way.route.split('?')[0]}`))].sort());
    });

    it.each(WAYS)('$method $route answers everybody outside like a post that does not exist', async (way) => {
      const missing = fill(way.route, { ...ids, id: randomUUID() });
      for (const [who, userId] of Object.entries({ outsider: outsider.userId, line: line.userId, unlinked, blocked: blocked.userId, moderator, admin })) {
        const real = await call(userId, way.method, fill(way.route, target(way.route)), sent(way.body));
        const none = await call(userId, way.method, missing, sent(way.body));
        expect({ who, status: real.status, message: real.body.message }).toEqual({ who, status: 404, message: none.body.message });
        expect(none.status).toBe(404);
      }
      expect((await row(ids.id)).status).toBe('PUBLISHED');
    });

    it.each(WAYS.filter((way) => way.member || way.route.startsWith('reels')))('$method $route opens for close family and relatives', async (way) => {
      for (const userId of [sister.userId, cousin.userId, author.userId]) {
        expect([200, 201]).toContain((await call(userId, way.method, fill(way.route, target(way.route)), sent(way.body))).status);
      }
    });

    it.each(LISTS)('list %s holds it for relatives only', async (path) => {
      const id = path === 'reels' ? video : ids.id;
      for (const userId of [author.userId, sister.userId, cousin.userId]) expect(await listed(userId, path, id)).toBe(true);
      for (const userId of [outsider.userId, line.userId, unlinked, blocked.userId, moderator, admin]) expect(await listed(userId, path, id)).toBe(false);
    });

    it('is not in the review list, and shows its audience to the author only', async () => {
      for (const userId of [moderator, admin]) expect(await listed(userId, 'posts?queue=true', ids.id)).toBe(false);
      expect((await call(author.userId, 'get', `posts/${ids.id}`)).body.audience).toBe('RELATIVES');
      expect((await call(sister.userId, 'get', `posts/${ids.id}`)).body).not.toHaveProperty('audience');
    });

    it('follows the family links and the author\'s own page at once', async () => {
      const seen = async (userId: string) => (await call(userId, 'get', `posts/${ids.id}/media/${ids.assetId}`)).status;
      expect(await seen(cousin.userId)).toBe(200);
      await f.db.query("UPDATE persons SET profile_visibility='IMMEDIATE_FAMILY' WHERE id=$1", [author.personId]);
      expect([await seen(sister.userId), await seen(cousin.userId)]).toEqual([200, 404]);
      await f.db.query("UPDATE persons SET profile_visibility='PRIVATE' WHERE id=$1", [author.personId]);
      expect([await seen(sister.userId), await seen(author.userId)]).toEqual([404, 200]);
      await f.db.query("UPDATE persons SET profile_visibility='VERIFIED_COMMUNITY' WHERE id=$1", [author.personId]);
      await f.db.query("UPDATE parent_links SET confidence='UNVERIFIED' WHERE child_id=$1", [author.personId]);
      expect([await seen(sister.userId), await seen(author.userId)]).toEqual([404, 200]);
      await f.db.query("UPDATE parent_links SET confidence='VERIFIED' WHERE child_id=$1", [author.personId]);
      await f.db.query('UPDATE persons SET is_claimed=FALSE,claimed_user_id=NULL WHERE id=$1', [author.personId]);
      expect([await seen(sister.userId), await seen(author.userId)]).toEqual([404, 200]);
      await f.db.query('UPDATE persons SET is_claimed=TRUE,claimed_user_id=$2 WHERE id=$1', [author.personId, author.userId]);
      expect(await seen(sister.userId)).toBe(200);
    });
  });

  describe('choosing and changing the audience', () => {
    it('an app that says nothing, and every older post, stays for everyone', async () => {
      const made = await post();
      expect((await row(made.id)).audience).toBe('EVERYONE');
      expect(await listed(outsider.userId, 'posts', made.id)).toBe(true);
      expect((await f.db.query("SELECT column_default FROM information_schema.columns WHERE table_name='community_posts' AND column_name='audience'")).rows[0].column_default).toContain('EVERYONE');
      expect((await call(author.userId, 'post', 'posts', { title: 'Fictional', content: 'Fictional', category: 'DISCUSSION', audience: 'FRIENDS' })).status).toBe(400);
    });

    it('a post sent twice is one post and keeps its audience', async () => {
      const clientPostId = randomUUID();
      const first = await post('RELATIVES', author.userId, { clientPostId });
      const again = await call(author.userId, 'post', 'posts', { title: 'Banyan picnic', content: 'Fictional words', category: 'DISCUSSION', clientPostId });
      expect(again.body).toMatchObject({ id: first.id, audience: 'RELATIVES', alreadyCreated: true });
      expect((await row(first.id)).audience).toBe('RELATIVES');
      expect(await listed(outsider.userId, 'posts', first.id)).toBe(false);
    });

    it('nobody without a place in the tree, or with a page kept to themselves, can choose relatives', async () => {
      const body = { title: 'Fictional', content: 'Fictional', category: 'DISCUSSION', audience: 'RELATIVES' };
      expect((await call(unlinked, 'get', 'audience')).body).toEqual({ canChooseRelatives: false, reason: 'NOT_IN_TREE' });
      expect(await call(unlinked, 'post', 'posts', body)).toMatchObject({ status: 409, body: { code: 'NOT_IN_TREE' } });
      expect((await call(hiddenSister.userId, 'get', 'audience')).body).toEqual({ canChooseRelatives: false, reason: 'PAGE_HIDDEN' });
      expect(await call(hiddenSister.userId, 'post', 'posts', body)).toMatchObject({ status: 409, body: { code: 'PAGE_HIDDEN' } });
      expect((await call(author.userId, 'get', 'audience')).body).toEqual({ canChooseRelatives: true });
      const open = await post(undefined, unlinked);
      expect((await call(unlinked, 'put', `posts/${open.id}/audience`, { audience: 'RELATIVES' })).status).toBe(409);
    });

    it('narrowing works at once for the post, its photo addresses and its comments; only the author can', async () => {
      const ids = await furnished('EVERYONE');
      const before = await row(ids.id);
      const photo = `posts/${ids.id}/media/${ids.assetId}`;
      expect((await call(outsider.userId, 'get', photo)).status).toBe(200);
      for (const userId of [outsider.userId, sister.userId, admin]) expect((await call(userId, 'put', `posts/${ids.id}/audience`, { audience: 'RELATIVES' })).status).toBe(403);
      expect((await call(author.userId, 'put', `posts/${ids.id}/audience`, {})).status).toBe(400);
      expect((await call(author.userId, 'put', `posts/${ids.id}/audience`, { audience: 'RELATIVES' })).body).toEqual({ audience: 'RELATIVES' });
      for (const path of [photo, `posts/${ids.id}/comments`, `posts/${ids.id}`]) expect((await call(outsider.userId, 'get', path)).status).toBe(404);
      expect((await call(sister.userId, 'get', photo)).status).toBe(200);
      // The words did not change: no new version, no review.
      expect(await row(ids.id)).toEqual({ ...before, audience: 'RELATIVES' });
      await call(author.userId, 'put', `posts/${ids.id}/audience`, { audience: 'EVERYONE' });
      expect((await call(outsider.userId, 'get', photo)).status).toBe(200);
    });

    it('a post for everyone in one branch still keeps other branches out', async () => {
      const other = (await f.db.query("INSERT INTO branches(code,name_nepali,name_english) VALUES('B-FAM2','परीक्षण','Fictional') RETURNING id")).rows[0].id;
      const everyone = await post('EVERYONE', author.userId, { branchId: f.branchId }), family = await post('RELATIVES', author.userId, { branchId: f.branchId });
      await f.db.query('UPDATE user_roles SET branch_id=$2 WHERE user_id=$1', [cousin.userId, other]);
      expect((await call(cousin.userId, 'get', `posts/${everyone.id}`)).status).toBe(403);
      expect((await call(cousin.userId, 'get', `posts/${family.id}`)).status).toBe(404);
      await f.db.query('UPDATE user_roles SET branch_id=$2 WHERE user_id=$1', [cousin.userId, f.branchId]);
    });
  });

  describe('editing', () => {
    it('an ordinary post needs no reason, and the author is told truly whether a change is reviewed', async () => {
      const plain = await post('RELATIVES');
      expect(plain).toMatchObject({ changesAreReviewed: false });
      const edited = await call(author.userId, 'put', `posts/${plain.id}`, { title: 'Banyan', content: 'Changed', category: 'DISCUSSION', version: plain.version });
      expect(edited).toMatchObject({ status: 200, body: { moderationStatus: 'PUBLISHED', changesAreReviewed: false, audience: 'RELATIVES' } });
      const watched = (await call(author.userId, 'post', 'posts', { title: 'Fictional', content: 'Fictional', category: 'ASSISTANCE' })).body;
      expect(watched).toMatchObject({ moderationStatus: 'PENDING', changesAreReviewed: true });
      expect((await call(sister.userId, 'get', `posts/${plain.id}`)).body).not.toHaveProperty('changesAreReviewed');
    });
  });

  describe('reports', () => {
    it('the author is not told that somebody reported the post, or that it went to a higher admin', async () => {
      const made = await post('RELATIVES', author.userId, { branchId: f.branchId });
      const told = async () => {
        const { version: _version, updatedAt: _updatedAt, ...rest } = (await call(author.userId, 'get', `posts/${made.id}`)).body;
        return rest;
      };
      const before = await told();
      expect((await flag(sister.userId, made.id)).status).toBe(201);
      expect(await told()).toEqual(before);
      expect((await call(moderator, 'post', `posts/${made.id}/escalate`, { version: made.version, reason: 'Fictional reason' })).status).toBe(201);
      expect(await told()).toEqual(before);
      expect((await call(admin, 'get', `posts/${made.id}`)).body).toMatchObject({ escalated: true });
    });

    it('one report hides the post for that person only, and an admin can look at it', async () => {
      const made = await post('RELATIVES', author.userId, { branchId: f.branchId });
      expect((await flag(sister.userId, made.id)).status).toBe(201);
      expect((await flag(sister.userId, made.id)).status).toBe(201); // a second tap
      expect(await row(made.id)).toMatchObject({ status: 'PUBLISHED', version: made.version });
      expect([await listed(sister.userId, 'posts', made.id), await listed(cousin.userId, 'posts', made.id), await listed(author.userId, 'posts', made.id)]).toEqual([false, true, true]);
      expect((await call(sister.userId, 'get', `posts/${made.id}/comments`)).status).toBe(404);
      for (const userId of [moderator, admin]) {
        expect(await listed(userId, 'posts?queue=true', made.id)).toBe(true);
        expect((await call(userId, 'get', `posts/${made.id}`)).body).toMatchObject({ reportsCount: 1, canModerate: true, canEscalate: true, audience: 'RELATIVES' });
      }
      expect((await call(author.userId, 'get', `posts/${made.id}`)).body.reportsCount).toBeUndefined();
      // Kept: the author hears nothing, the reporter sees it again, and the admin no longer does.
      expect((await call(moderator, 'post', `posts/${made.id}/moderate`, { decision: 'PUBLISHED', version: made.version, notes: 'Fictional notes' })).status).toBe(201);
      const [decision] = (await f.db.query("SELECT * FROM audit_outbox WHERE entity_id=$1 AND action='COMMUNITY_POST_MODERATED' AND actor_id=$2", [made.id, moderator])).rows;
      expect(await f.moduleRef.get(NotificationDispatcherService).processRecord(decision)).toEqual([]);
      expect(await listed(sister.userId, 'posts', made.id)).toBe(true);
      expect((await call(moderator, 'get', `posts/${made.id}`)).status).toBe(404);
    });

    it('two different people hide it for everybody; the author\'s own report does not count', async () => {
      const made = await post();
      await flag(author.userId, made.id); await flag(sister.userId, made.id);
      expect((await row(made.id)).status).toBe('PUBLISHED');
      await flag(cousin.userId, made.id);
      expect((await row(made.id)).status).toBe('PENDING');
      expect(await listed(outsider.userId, 'posts', made.id)).toBe(false);
      expect(await listed(author.userId, 'posts', made.id)).toBe(true);
    });

    it('two reports at the same moment hide it', async () => {
      const made = await post();
      await Promise.all([flag(sister.userId, made.id), flag(cousin.userId, made.id)]);
      expect((await row(made.id)).status).toBe('PENDING');
    });
  });

  describe('the author hears back', () => {
    it('one line a day for each post, counting people and naming nobody', async () => {
      const made = await post('RELATIVES');
      const before = (await inbox()).lines.length;
      await heart(sister.userId, made.id); await comment(sister.userId, made.id); await comment(cousin.userId, made.id);
      await heart(author.userId, made.id); await comment(author.userId, made.id);
      let mine = (await inbox()).lines;
      expect(mine).toHaveLength(before + 1);
      expect(mine[0]).toMatchObject({ messageEn: '2 people answered your post', messageNe: '२ जनाले तपाईंको पोस्टमा जवाफ दिनुभयो', subject: 'Banyan picnic', postId: made.id, readAt: null });
      expect(JSON.stringify(mine[0])).not.toMatch(/Sister|Cousin/);
      expect(JSON.stringify(mine[0])).not.toContain(sister.userId);
      await call(author.userId, 'post', `/notifications/${mine[0].id}/read`);
      // The same person again leaves it read; the next day has its own line.
      await heart(sister.userId, made.id, false); await heart(sister.userId, made.id);
      expect((await inbox()).lines[0].readAt).not.toBeNull();
      now = new Date('2026-12-25T18:20:00Z'); // 00:05 on the 26th in Nepal
      await comment(cousin.userId, made.id);
      mine = (await inbox()).lines;
      expect(mine.filter((item) => item.postId === made.id).map((item) => item.messageEn)).toEqual(['1 person answered your post', '2 people answered your post']);
    });

    it('stops counting someone who takes it back, is blocked, or can no longer see the post', async () => {
      const made = await post('RELATIVES');
      await heart(sister.userId, made.id); await heart(cousin.userId, made.id);
      const count = async () => (await inbox()).lines.find((item) => item.postId === made.id)?.messageEn;
      expect(await count()).toBe('2 people answered your post');
      await f.db.query("UPDATE persons SET profile_visibility='IMMEDIATE_FAMILY' WHERE id=$1", [author.personId]);
      expect(await count()).toBe('1 person answered your post');
      await f.db.query("UPDATE persons SET profile_visibility='VERIFIED_COMMUNITY' WHERE id=$1", [author.personId]);
      await f.db.query('INSERT INTO chat_blocks(blocker_id,blocked_id) VALUES($1,$2)', [cousin.userId, author.userId]);
      expect(await count()).toBe('1 person answered your post');
      await f.db.query('DELETE FROM chat_blocks WHERE blocker_id=$1', [cousin.userId]);
      await heart(cousin.userId, made.id, false); await heart(sister.userId, made.id, false);
      const unread = (await inbox()).unread;
      expect(await count()).toBeUndefined();
      expect((await f.db.query("SELECT count(*)::int AS n FROM notification_inbox WHERE recipient_user_id=$1 AND read_at IS NULL", [author.userId])).rows[0].n).toBeGreaterThan(unread);
    });

    it('a moderator who looks at a reported post is no answer from the family', async () => {
      const made = await post('RELATIVES', author.userId, { branchId: f.branchId });
      await flag(sister.userId, made.id);
      await comment(moderator, made.id);
      expect((await inbox()).lines.find((item) => item.postId === made.id)).toBeUndefined();
      expect(await noticed(made.id)).toEqual([]);
    });

    it('one phone alert a day, for comments, never for hearts; no text or name in it', async () => {
      const dispatcher = f.moduleRef.get(NotificationDispatcherService);
      const made = await post('RELATIVES');
      await heart(sister.userId, made.id);
      expect(await alerts(made.id)).toHaveLength(0);
      await comment(sister.userId, made.id); await comment(cousin.userId, made.id); await comment(author.userId, made.id);
      const [first, ...more] = await alerts(made.id);
      expect(more).toEqual([]);
      expect(first).toMatchObject({ actor_id: null, new_value: { day: '2026-12-25' } });
      expect(await dispatcher.processRecord(first)).toEqual([expect.objectContaining({ recipientUserId: author.userId, channel: 'PUSH', status: 'SIMULATED' })]);
      const dispatch = (await f.db.query('SELECT id,payload FROM notification_dispatches WHERE outbox_id=$1', [first.id])).rows[0];
      expect(JSON.stringify(dispatch.payload)).not.toMatch(/Sister|Cousin|Banyan|Fictional/);
      expect((await call(author.userId, 'get', `/notifications/deliveries/${dispatch.id}/target`)).body).toEqual({ kind: 'post', id: made.id });
      // The line about answers itself sends nothing.
      const line = (await f.db.query("SELECT * FROM audit_outbox WHERE entity_id=$1 AND action='COMMUNITY_POST_ANSWERED'", [made.id])).rows[0];
      expect(await dispatcher.processRecord(line)).toEqual([]);
    });

    it('waits for the morning, counts for that day, and is dropped when the comment is gone', async () => {
      const dispatcher = f.moduleRef.get(NotificationDispatcherService);
      const made = await post('RELATIVES');
      now = new Date('2026-12-25T16:30:00Z'); // 22:15 in Nepal
      const written = await comment(sister.userId, made.id);
      const [late] = await alerts(made.id);
      expect(await noticed(made.id)).toMatchObject([{ day: '2026-12-26' }]);
      expect(await dispatcher.processRecord(late)).toMatchObject([{ channel: 'PUSH', status: 'PENDING' }]);
      expect((await f.db.query('SELECT next_retry_at FROM notification_dispatches WHERE outbox_id=$1', [late.id])).rows[0].next_retry_at.toISOString()).toBe('2026-12-26T01:15:00.000Z');
      now = new Date('2026-12-26T04:00:00Z');
      await comment(cousin.userId, made.id);
      expect(await alerts(made.id)).toHaveLength(1);
      await f.db.query('UPDATE community_comments SET deleted_at=now() WHERE post_id=$1', [made.id]);
      await dispatcher.recoverStrandedJobs(now);
      expect((await f.db.query('SELECT delivery_status FROM notification_dispatches WHERE outbox_id=$1', [late.id])).rows[0].delivery_status).toBe('SKIPPED');
      expect(written.status).toBe(201);
    });

    it('the switch turns both off', async () => {
      expect((await call(author.userId, 'get', '/notifications/preferences')).body.postAnswersEnabled).toBe(true);
      const made = await post('RELATIVES'), quiet = await post('RELATIVES');
      await comment(sister.userId, made.id);
      expect((await call(author.userId, 'patch', '/notifications/preferences', { postAnswersEnabled: false })).body.postAnswersEnabled).toBe(false);
      // Switched off after the comment, before the phone was told.
      expect(await f.moduleRef.get(NotificationDispatcherService).processRecord((await alerts(made.id))[0])).toEqual([]);
      await comment(sister.userId, quiet.id);
      expect((await inbox()).lines.find((item) => item.postId === quiet.id)).toBeUndefined();
      expect(await alerts(quiet.id)).toEqual([]);
      await call(author.userId, 'patch', '/notifications/preferences', { postAnswersEnabled: true });
    });
  });

  describe('when a relative joins', () => {
    const joined = async (userId: string) => (await call(userId, 'get', '/chat/newly-joined')).body.items as Array<Record<string, unknown>>;
    const join = (m: Member, ago = '1 day') => f.db.query(`INSERT INTO profile_claims(target_person_id,claimant_user_id,status,relationship_description,statement_of_truth,reviewed_at)
      VALUES($1,$2,'APPROVED','Fictional',TRUE,NOW()-$3::interval)`, [m.personId, m.userId, ago]);

    it('the people in whose circles they stand are told, for a week, with a chat only where one is allowed', async () => {
      await join(sister); await join(hiddenSister); await join(outsider); await join(blocked); await join(cousin, '8 days');
      expect(await joined(author.userId)).toEqual([expect.objectContaining({ personId: sister.personId, nameEnglish: 'Sister One', canMessage: true })]);
      expect((await joined(cousin.userId)).map((item) => item.personId).sort()).toEqual([sister.personId, blocked.personId].sort());
      expect(await joined(outsider.userId)).toEqual([]);
      expect(await joined(line.userId)).toEqual([]);
      expect(await joined(unlinked)).toEqual([]);
      expect((await joined(sister.userId)).map((item) => item.personId)).toEqual([blocked.personId]);
      await f.db.query("UPDATE persons SET birth_date_ad='2015-01-01' WHERE id=$1", [sister.personId]);
      expect(await joined(author.userId)).toEqual([expect.objectContaining({ personId: sister.personId, canMessage: false })]);
      expect((await joined(cousin.userId)).map((item) => item.personId)).toEqual([blocked.personId]);
      await f.db.query("UPDATE persons SET birth_date_ad='1980-01-01' WHERE id=$1", [sister.personId]);
    });

    it('someone who came in by an admin\'s invitation counts as well', async () => {
      const seen = async () => (await joined(author.userId)).map((item) => item.personId);
      expect(await seen()).not.toContain(cousin.personId);
      await f.db.query(`INSERT INTO person_link_invitations(target_person_id,issuer_user_id,recipient_channel,recipient_hash,token_hash,creation_key,payload_hash,reason,expires_at,consumed_at,consumed_by)
        VALUES($1,$2,'EMAIL',$3,$4,$5,$3,'Fictional',NOW()+INTERVAL '1 day',NOW(),$6)`,
      [cousin.personId, author.userId, 'c'.repeat(64), 'd'.repeat(64), randomUUID(), cousin.userId]);
      expect(await seen()).toContain(cousin.personId);
    });

    it('brothers and sisters get the line that parents get, but not about someone who hides their page', async () => {
      const intent = async () => (await f.db.query(`INSERT INTO audit_outbox(action,entity_type,entity_id,status) VALUES('FICTIONAL_JOIN','RELATIVE_INVITATION',$1,'PENDING') RETURNING id`, [randomUUID()])).rows[0].id;
      const told = async (id: string) => (await f.db.query('SELECT recipient_user_id FROM notification_inbox WHERE outbox_id=$1', [id])).rows.map((r) => r.recipient_user_id).sort();
      const open = await intent();
      await tellCloseFamily(f.db, open, sister.personId, []);
      expect(await told(open)).toEqual([author.userId, blocked.userId, hiddenSister.userId].sort());
      const hidden = await intent();
      await tellCloseFamily(f.db, hidden, hiddenSister.personId, []);
      expect(await told(hidden)).toEqual([]);
    });

    it('a brother or sister reads the name only while the circles let them', async () => {
      const announce = async (who: Member, inviter: Member) => {
        const claim = (await f.db.query('SELECT id FROM profile_claims WHERE target_person_id=$1 LIMIT 1', [who.personId])).rows[0].id;
        const invitation = (await f.db.query(`INSERT INTO relative_invitations(target_person_id,inviter_user_id,inviter_person_id,relation,token_hash,status,expires_at,opened_by,opened_at,decided_by,decided_at,claim_id)
          VALUES($1,$2,$3,'SIBLING',$4,'JOINED',NOW()+interval '1 day',$5,NOW(),$2,NOW(),$6) RETURNING id`,
        [who.personId, inviter.userId, inviter.personId, (randomUUID() + randomUUID()).replace(/-/g, ''), who.userId, claim])).rows[0].id;
        const outbox = (await f.db.query("INSERT INTO audit_outbox(action,entity_type,entity_id,status) VALUES('FICTIONAL_JOIN','RELATIVE_INVITATION',$1,'PENDING') RETURNING id", [invitation])).rows[0].id;
        await tellCloseFamily(f.db, outbox, who.personId, [inviter.userId]);
        return async () => {
          const line = (await f.db.query('SELECT id FROM notification_inbox WHERE outbox_id=$1 AND recipient_user_id=$2', [outbox, author.userId])).rows[0].id;
          const items = (await call(author.userId, 'get', '/notifications?limit=50')).body.items as Array<Record<string, unknown>>;
          return items.find((item) => item.id === line)?.messageEn;
        };
      };
      const byStranger = await announce(sister, outsider);
      expect(await byStranger()).toBe('Sister One joined the family.');
      await f.db.query("UPDATE persons SET profile_visibility='PRIVATE' WHERE id=$1", [sister.personId]);
      expect(await byStranger()).toBe('Someone in your family joined the app.');
      await f.db.query("UPDATE persons SET profile_visibility='VERIFIED_COMMUNITY' WHERE id=$1", [sister.personId]);
      expect(await (await announce(sister, cousin))()).toBe('Sister One joined the family. Invited by Cousin One.');
    });
  });
});
