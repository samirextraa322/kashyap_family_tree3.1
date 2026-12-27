import { Test, TestingModule } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import type { NestExpressApplication } from '@nestjs/platform-express';
import { JwtService } from '@nestjs/jwt';
import * as request from 'supertest';
import * as fs from 'fs';
import * as os from 'os';
import * as path from 'path';
import { randomUUID } from 'crypto';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { AuditOutboxRepository } from '../src/database/repositories/audit-outbox.repository';
import { UserRepository } from '../src/database/repositories/user.repository';
import { SessionRepository } from '../src/database/repositories/session.repository';
import { ImageDerivativesService } from '../src/media/image-derivatives.service';
import { Role } from '@kashyap/contracts';
import { getJwtSecret, JWT_ALGORITHM, JWT_AUDIENCE, JWT_ISSUER } from '../src/modules/auth/auth.constants';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

const PNG =
  'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAACXBIWXMAAAPoAAAD6AG1e1JrAAAAEUlEQVQImWMQCdYVCdZlgFAAD9oCUV/9UZEAAAAASUVORK5CYII=';

/** CULTURE-1: one writer, one different checker. Made-up names and made-up text only. */
describe('Culture stories and weekly questions (PostgreSQL/HTTP)', () => {
  let iso: DisposableDatabase;
  let module: TestingModule;
  let app: INestApplication;
  let db: DatabaseService;
  let tempStorage: string;
  let phoneSeq = 0;
  const oldStorage = process.env.STORAGE_PATH;
  const who: Record<string, { id: string; token: string }> = {};

  const base = '/cultural/content';
  const get = (actor: string, url: string) => request(app.getHttpServer()).get(base + url).set({ Authorization: `Bearer ${who[actor].token}` });
  const post = (actor: string, url: string, body: object) =>
    request(app.getHttpServer()).post(base + url).set({ Authorization: `Bearer ${who[actor].token}` }).send(body);

  const story = (extra: Record<string, unknown> = {}) => ({
    titleNepali: 'बनावटी परीक्षण कथा', titleEnglish: 'Made-up test story', contentNepali: 'यो बनावटी परीक्षण पाठ मात्र हो।',
    category: 'STORY', provenance: 'Made-up test source', toldBy: 'Test Storyteller', ...extra,
  });

  type Doc = { id: string; version: number; revision: number };
  async function create(actor = 'writer', extra: Record<string, unknown> = {}): Promise<Doc> {
    const res = await post(actor, '/documents', story(extra)).expect(201);
    return { id: res.body.id, version: res.body.version, revision: 1 };
  }
  const move = (actor: string, d: Doc, action: string, extra: Record<string, unknown> = {}) =>
    post(actor, `/documents/${d.id}/transition`, { version: d.version, revision: d.revision, action, ...extra });
  async function step(d: Doc, actor: string, action: string, extra: Record<string, unknown> = {}) {
    const res = await move(actor, d, action, extra).expect(201);
    d.version = res.body.version;
  }
  async function revise(d: Doc, actor: string, extra: Record<string, unknown> = {}) {
    const res = await post(actor, `/documents/${d.id}/revisions`, { ...story(extra), version: d.version }).expect(201);
    d.version = res.body.version;
    d.revision += 1;
  }
  const publishedIds = async (actor = 'member') => (await get(actor, '/published').expect(200)).body.map((s: { id: string }) => s.id);

  async function account(key: string, role: Role, verified: 'phone' | 'email' | 'none' = 'phone') {
    const users = module.get(UserRepository);
    const user = await users.findOrCreateByPhone(`+97798476880${String(++phoneSeq).padStart(2, '0')}`);
    await users.assignRole(user.id, role);
    await db.query('UPDATE user_accounts SET is_phone_verified=$2 WHERE id=$1', [user.id, verified === 'phone']);
    if (verified === 'email') await db.query('INSERT INTO account_email_identities(email,user_id) VALUES($1,$2)', [`${key}@example.test`, user.id]);
    const session = await module.get(SessionRepository).createSession({
      userId: user.id, refreshTokenHash: randomUUID(), devicePlatform: 'WEB', expiresAt: new Date(Date.now() + 3600000),
    });
    const token = module.get(JwtService).sign(
      { sub: user.id, sid: session.id, tokenType: 'access' },
      { secret: getJwtSecret(), issuer: JWT_ISSUER, audience: JWT_AUDIENCE, algorithm: JWT_ALGORITHM },
    );
    who[key] = { id: user.id, token };
  }

  beforeAll(async () => {
    iso = await createDisposableDatabase('culture_stories');
    process.env.DB_NAME = iso.dbName;
    tempStorage = fs.mkdtempSync(path.join(os.tmpdir(), 'culture-'));
    process.env.STORAGE_PATH = tempStorage;
    module = await Test.createTestingModule({ imports: [AppModule] }).compile();
    const express = module.createNestApplication<NestExpressApplication>();
    express.useBodyParser('json', { limit: '16mb' }); // as in main.ts
    app = express;
    await app.init();
    db = module.get(DatabaseService);
    await assertDatabaseIsolation(db, iso.dbName);
    await account('writer', Role.CULTURAL_HISTORIAN);
    await account('checker', Role.CULTURAL_HISTORIAN, 'email');
    await account('admin', Role.SUPER_ADMIN);
    await account('central', Role.CENTRAL_ADMIN);
    await account('chosen', Role.VERIFIED_MEMBER);
    await account('member', Role.VERIFIED_MEMBER);
    await account('unlinked', Role.REGISTERED_USER);
    await account('unverified', Role.CULTURAL_HISTORIAN, 'none');
  }, 60000);

  afterAll(async () => {
    if (app) await app.close();
    if (iso) await iso.drop();
    if (tempStorage) fs.rmSync(tempStorage, { recursive: true, force: true });
    if (oldStorage === undefined) delete process.env.STORAGE_PATH;
    else process.env.STORAGE_PATH = oldStorage;
  });

  it('needs a second person: the writer sends it, someone else checks and that publishes it', async () => {
    const d = await create();
    await step(d, 'writer', 'SUBMIT');
    const refused = await move('writer', d, 'APPROVE').expect(403);
    expect(JSON.stringify(refused.body)).toContain('You wrote this, so someone else must check it');
    expect(await publishedIds()).not.toContain(d.id);
    const detail = (await get('writer', `/documents/${d.id}`).expect(200)).body;
    expect(detail.can).toMatchObject({ approve: false, edit: false, sendBack: true });
    expect(detail.cannotApproveReason).toBe('You wrote this, so someone else must check it');
    await step(d, 'checker', 'APPROVE');

    const res = await get('member', '/published').expect(200);
    expect(res.headers['cache-control']).toBe('private, no-store');
    const published = res.body.find((s: { id: string }) => s.id === d.id);
    expect(published).toMatchObject({ told_by: 'Test Storyteller', has_picture: false, provenance: 'Made-up test source' });
    for (const url of ['/published', '/stories']) {
      const text = JSON.stringify((await get('member', url).expect(200)).body);
      expect(text).not.toContain(who.writer.id);
      expect(text).not.toContain(who.checker.id);
      expect(text).not.toMatch(/author_id|approved_by|reviewer_id|published_by|asset_id/);
    }
    const events = (await get('writer', `/documents/${d.id}/events`).expect(200)).body.items;
    expect(events.map((e: { action: string }) => e.action)).toEqual(['PUBLISH', 'APPROVE', 'SUBMIT', 'CREATED']);
  });

  it('refuses anyone who wrote any draft since the last publication, on old revisions too', async () => {
    const d = await create('writer');
    await revise(d, 'admin'); // the admin changes the writer's draft and becomes the latest writer
    await step(d, 'admin', 'SUBMIT');
    await move('writer', d, 'APPROVE').expect(403);
    await move('admin', d, 'APPROVE').expect(403);
    await move('writer', { ...d, revision: 1 }, 'APPROVE').expect(409);
    await step(d, 'checker', 'APPROVE');
    // Once published, an earlier writer may check someone else's later change.
    await revise(d, 'admin');
    await step(d, 'admin', 'SUBMIT');
    await step(d, 'writer', 'APPROVE');
  });

  it('publishes once when two people act at the same moment', async () => {
    const d = await create();
    await step(d, 'writer', 'SUBMIT');
    const both = await Promise.all([move('checker', d, 'APPROVE'), move('admin', d, 'APPROVE')]);
    expect(both.map((r) => r.status).sort()).toEqual([201, 409]);
    const e = await create();
    await step(e, 'writer', 'SUBMIT');
    const mixed = await Promise.all([move('writer', e, 'APPROVE'), move('checker', e, 'APPROVE')]);
    expect(mixed[0].status).not.toBe(201);
    expect(mixed[1].status).toBe(201);
    const count = await db.query("SELECT count(*)::int AS n FROM cultural_revision_events WHERE document_id=ANY($1::uuid[]) AND action='PUBLISH'", [[d.id, e.id]]);
    expect(count.rows[0].n).toBe(2);
  });

  it('refuses a suspended or unverified checker, and a writer who is no longer in good standing', async () => {
    const d = await create();
    await step(d, 'writer', 'SUBMIT');
    await move('unverified', d, 'APPROVE').expect(403);
    await post('unverified', '/documents', story()).expect(403);
    for (const key of ['checker', 'writer']) {
      await db.query('UPDATE user_accounts SET is_suspended=TRUE WHERE id=$1', [who[key].id]);
      try {
        const res = await move('checker', d, 'APPROVE');
        expect([401, 403]).toContain(res.status);
        if (key === 'writer') expect(JSON.stringify(res.body)).toContain('The writer can no longer publish');
      } finally {
        await db.query('UPDATE user_accounts SET is_suspended=FALSE WHERE id=$1', [who[key].id]);
      }
    }
    expect(await publishedIds()).not.toContain(d.id);
    await step(d, 'checker', 'APPROVE');
  });

  it('asks what the checker relied on for a festival or ceremony', async () => {
    for (const category of ['FESTIVAL', 'CEREMONY']) {
      const d = await create('writer', { category });
      await step(d, 'writer', 'SUBMIT');
      await move('checker', d, 'APPROVE').expect(400);
      await step(d, 'checker', 'APPROVE', { reliedOn: 'Made-up test note' });
    }
    await post('writer', '/documents', story({ category: 'HISTORY' })).expect(400);
    await post('writer', '/documents', story({ provenance: '' })).expect(400);
  });

  it('lets a chosen member check that one story, and tells everyone else it does not exist', async () => {
    const d = await create();
    await step(d, 'writer', 'SUBMIT');
    await get('chosen', `/documents/${d.id}`).expect(404);
    await move('chosen', d, 'APPROVE').expect(404);
    await post('writer', `/documents/${d.id}/approver`, { version: d.version, approverId: who.chosen.id }).expect(403);
    await post('admin', `/documents/${d.id}/approver`, { version: d.version, approverId: who.writer.id }).expect(403);
    await post('admin', `/documents/${d.id}/approver`, { version: d.version, approverId: who.unlinked.id }).expect(400);
    await post('admin', `/documents/${d.id}/approver`, { version: d.version, approverPersonId: randomUUID() }).expect(400);
    const chosen = await post('admin', `/documents/${d.id}/approver`, { version: d.version, approverId: who.chosen.id }).expect(201);
    d.version = chosen.body.version;
    // The story opens for both of them, and names the person who checks it.
    expect((await get('admin', `/documents/${d.id}`).expect(200)).body.chosenChecker).toBe('A chosen member');
    const branch = (await db.query("INSERT INTO branches(code,name_nepali,name_english) VALUES('CULT_CHOSEN','काल्पनिक शाखा','Made-up branch') RETURNING id")).rows[0].id;
    const person = (await db.query(
      "INSERT INTO persons(branch_id,generation,gender,living_status) VALUES($1,2,'FEMALE','LIVING') RETURNING id", [branch])).rows[0].id;
    await db.query(
      `INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary)
       VALUES($1,'en','Maya','Kalpanik','Maya Kalpanik',TRUE),($1,'ne','माया','काल्पनिक','माया काल्पनिक',TRUE)`, [person]);
    await db.query('UPDATE user_accounts SET person_id=$2 WHERE id=$1', [who.chosen.id, person]);
    const opened = (await get('chosen', `/documents/${d.id}`).expect(200)).body;
    expect(opened.chosenChecker).toBe('माया काल्पनिक');
    expect(opened.can.approve).toBe(true);
    const list = (await get('chosen', '/documents?tab=waiting').expect(200)).body.items;
    expect(list.map((x: { id: string }) => x.id)).toEqual([d.id]);
    await get('member', `/documents/${d.id}`).expect(404);
    expect((await get('member', '/documents').expect(200)).body.items).toEqual([]);
    await step(d, 'chosen', 'APPROVE');
    expect(await publishedIds()).toContain(d.id);
  });

  it('sends a story back only with a note, and keeps every revision', async () => {
    const d = await create();
    await step(d, 'writer', 'SUBMIT');
    await post('writer', `/documents/${d.id}/revisions`, { ...story(), version: d.version }).expect(409);
    await move('checker', d, 'RETURN').expect(400);
    await step(d, 'checker', 'RETURN', { reason: 'Please add who told this' });
    expect((await get('writer', `/documents/${d.id}`).expect(200)).body).toMatchObject({ sentBackNote: 'Please add who told this', can: { send: true, edit: true } });
    await revise(d, 'writer');
    const history = (await get('writer', `/documents/${d.id}/history`).expect(200)).body.items;
    expect(history.map((r: { state: string }) => r.state)).toEqual(['DRAFT', 'ARCHIVED']);
  });

  it('keeps a picture from members until its revision is published', async () => {
    const upload = { clientUploadId: randomUUID(), mimeType: 'image/png', dataBase64: PNG };
    await post('member', '/pictures', upload).expect(403);
    const first = await post('writer', '/pictures', upload).expect(201);
    expect((await post('writer', '/pictures', upload).expect(201)).body.assetId).toBe(first.body.assetId);
    const picture = { pictureAssetId: first.body.assetId, pictureDescription: 'Made-up picture', pictureCredit: 'Test Photographer' };
    // Someone else's unused upload, or an id that is not a story picture, cannot be attached.
    await post('admin', '/documents', story(picture)).expect(400);
    await post('writer', '/documents', story({ ...picture, pictureAssetId: randomUUID() })).expect(400);
    await post('writer', '/documents', story({ pictureAssetId: first.body.assetId })).expect(400);
    const d = await create('writer', picture);
    await module.get(ImageDerivativesService).processPending();

    await get('member', `/documents/${d.id}/picture`).expect(404);
    await get('member', `/published/${d.id}/picture`).expect(404);
    const seen = await get('writer', `/documents/${d.id}/picture`).expect(200);
    expect(seen.headers['content-type']).toBe('image/webp');
    expect(seen.headers['cache-control']).toBe('private, no-store');
    await get('writer', `/documents/${d.id}/picture?variant=original`).expect(400);
    await step(d, 'writer', 'SUBMIT');
    await get('checker', `/documents/${d.id}/picture`).expect(200);
    await get('member', `/published/${d.id}/picture`).expect(404);
    await step(d, 'checker', 'APPROVE');
    await get('unlinked', `/published/${d.id}/picture`).expect(200);
    const published = (await get('member', '/published').expect(200)).body.find((s: { id: string }) => s.id === d.id);
    expect(published).toMatchObject({ has_picture: true, picture_description: 'Made-up picture', picture_credit: 'Test Photographer' });

    // A later draft without the picture changes nothing for members until it is checked.
    await revise(d, 'writer');
    await get('member', `/published/${d.id}/picture`).expect(200);
    await step(d, 'writer', 'SUBMIT');
    await step(d, 'checker', 'APPROVE');
    await get('member', `/published/${d.id}/picture`).expect(404);
    await step(d, 'writer', 'ARCHIVE');
    expect(await publishedIds()).not.toContain(d.id);
    expect((await get('writer', '/documents?tab=drafts').expect(200)).body.items.map((x: { id: string }) => x.id)).toContain(d.id);
  });

  it('lets signed-in people who are not linked read stories and pages them newest first', async () => {
    const made: string[] = [];
    for (let i = 0; i < 22; i++) {
      const d = await create();
      await step(d, 'writer', 'SUBMIT');
      await step(d, 'checker', 'APPROVE');
      made.push(d.id);
    }
    await request(app.getHttpServer()).get(`${base}/stories`).expect(401);
    await post('unlinked', '/documents', story()).expect(403);
    const one = (await get('unlinked', '/stories').expect(200)).body;
    expect(one.items.map((s: { id: string }) => s.id)).toEqual(made.slice().reverse().slice(0, 20));
    const two = (await get('unlinked', `/stories?before=${encodeURIComponent(one.nextBefore)}`).expect(200)).body;
    expect(two.items.slice(0, 2).map((s: { id: string }) => s.id)).toEqual([made[1], made[0]]);
    const seen = [...one.items, ...two.items].map((s: { id: string }) => s.id);
    expect(new Set(seen).size).toBe(seen.length);
    await get('unlinked', '/stories?before=nonsense').expect(400);
  });

  it('serves one weekly question to everyone and lets only admins change them, audited', async () => {
    const all = (await get('admin', '/questions').expect(200)).body;
    expect(all.items).toHaveLength(12);
    await get('writer', '/questions').expect(403);
    await post('writer', '/questions', { textNepali: 'बनावटी प्रश्न?' }).expect(403);
    const a = (await get('unlinked', '/questions/this-week').expect(200)).body;
    const b = (await get('member', '/questions/this-week').expect(200)).body;
    expect(a).toEqual(b);
    expect(a.question.id).toBe(all.currentId);

    const added = (await post('central', '/questions', { textNepali: 'बनावटी प्रश्न?', textEnglish: 'Made-up question?' }).expect(201)).body;
    await post('admin', `/questions/${added.id}/move`, { direction: 'up' }).expect(201);
    let items = (await get('admin', '/questions').expect(200)).body.items;
    expect(items[11].id).toBe(added.id);
    for (const q of items.filter((x: { id: string }) => x.id !== added.id)) {
      await post('admin', `/questions/${q.id}`, { textNepali: q.textNepali, textEnglish: q.textEnglish ?? '', isActive: false }).expect(201);
    }
    expect((await get('member', '/questions/this-week').expect(200)).body.question.id).toBe(added.id);
    await post('admin', `/questions/${added.id}`, { textNepali: added.textNepali, isActive: false }).expect(201);
    expect((await get('member', '/questions/this-week').expect(200)).body).toEqual({ question: null });
    items = (await db.query("SELECT DISTINCT action FROM audit_outbox WHERE action LIKE 'CULTURAL_QUESTION%'")).rows;
    expect(items.map((r: { action: string }) => r.action).sort()).toEqual(['CULTURAL_QUESTION_ADDED', 'CULTURAL_QUESTION_CHANGED', 'CULTURAL_QUESTION_MOVED']);
  });

  it('an edit never changes whose question it is, and another family’s question does not exist for the editor', async () => {
    const shared = (await db.query('SELECT id, text_nepali FROM cultural_weekly_questions WHERE family_id IS NULL LIMIT 1')).rows[0];
    await post('admin', `/questions/${shared.id}`, { textNepali: shared.text_nepali, isActive: true }).expect(201);
    expect((await db.query('SELECT family_id FROM cultural_weekly_questions WHERE id=$1', [shared.id])).rows[0].family_id).toBeNull();
    const family = (await db.query("INSERT INTO families (name_english) VALUES ('Madeup other family') RETURNING id")).rows[0].id;
    const theirs = (await db.query(
      "INSERT INTO cultural_weekly_questions (text_nepali, sort_order, family_id) VALUES ('बनावटी अर्को प्रश्न?', 99, $1) RETURNING id", [family])).rows[0].id;
    await post('admin', `/questions/${theirs}`, { textNepali: 'बदलिएको?', isActive: false }).expect(404);
    await post('admin', `/questions/${theirs}/move`, { direction: 'up' }).expect(404);
    expect((await db.query('SELECT text_nepali, is_active, family_id FROM cultural_weekly_questions WHERE id=$1', [theirs])).rows[0])
      .toEqual({ text_nepali: 'बनावटी अर्को प्रश्न?', is_active: true, family_id: family });
    await db.query('DELETE FROM cultural_weekly_questions WHERE id=$1', [theirs]);
  });

  it('rolls publication back when the audit record cannot be written', async () => {
    const d = await create();
    await step(d, 'writer', 'SUBMIT');
    const spy = jest.spyOn(module.get(AuditOutboxRepository), 'recordAuditIntent').mockRejectedValueOnce(new Error('Made-up audit failure'));
    try {
      await move('checker', d, 'APPROVE').expect(500);
    } finally {
      spy.mockRestore();
    }
    expect(await publishedIds()).not.toContain(d.id);
    await step(d, 'checker', 'APPROVE');
  });

  const picture = async (actor: string) =>
    (await post(actor, '/pictures', { clientUploadId: randomUUID(), mimeType: 'image/png', dataBase64: PNG }).expect(201)).body.assetId as string;
  const mine = async (actor: string) => (await get(actor, '/mine').expect(200)).body.items;
  const notices = async (actor: string) =>
    (await request(app.getHttpServer()).get('/notifications').set({ Authorization: `Bearer ${who[actor].token}` }).expect(200)).body.items
      .filter((n: { action: string }) => n.action.startsWith('CULTURE_ARTICLE_'));

  it('an editor who is no admin writes and sends in one step, hears the result, and never publishes their own', async () => {
    const roots = async (actor: string) =>
      (await request(app.getHttpServer()).get('/our-roots').set({ Authorization: `Bearer ${who[actor].token}` }).expect(200)).body.canWriteArticles;
    // Said by the server, also for an editor who has no family record; never for a member or an unverified editor.
    expect([await roots('writer'), await roots('admin'), await roots('member'), await roots('unlinked'), await roots('unverified')])
      .toEqual([true, true, false, false, false]);
    await post('member', '/documents', story({ send: true })).expect(403);
    await post('writer', '/documents', story({ send: 'yes' })).expect(400);

    const slug = `story-${randomUUID()}`;
    const sent = story({ slug, send: true, pictureAssetId: await picture('writer'), pictureDescription: 'Made-up lamp', pictureCredit: 'Test Photographer' });
    const d: Doc = { ...(await post('writer', '/documents', sent).expect(201)).body, revision: 1 };
    // Sending the same one again after a lost answer adds nothing.
    await post('writer', '/documents', sent).expect(409);
    expect(await mine('writer')).toContainEqual(expect.objectContaining({ id: d.id, state: 'WAITING', note: null }));
    expect(await mine('member')).toEqual([]);
    expect((await mine('checker')).map((x: Doc) => x.id)).not.toContain(d.id);
    await move('writer', d, 'APPROVE').expect(403);

    await step(d, 'checker', 'RETURN', { reason: 'Made-up note' });
    const back = (await mine('writer')).find((x: Doc) => x.id === d.id);
    expect(back).toMatchObject({ state: 'SENT_BACK', note: 'Made-up note', version: d.version, picture_description: 'Made-up lamp' });
    expect((await get('writer', '/documents?tab=drafts').expect(200)).body.items.find((x: Doc) => x.id === d.id).sent_back).toBe(true);
    await post('writer', `/documents/${d.id}/revisions`, {
      ...story({ contentNepali: 'मिलाइएको बनावटी पाठ' }), version: back.version, send: true,
      pictureAssetId: back.picture_asset_id, pictureDescription: 'Made-up lamp', pictureCredit: 'Test Photographer',
    }).expect(201);
    d.version += 1;
    d.revision = 2;
    await move('writer', d, 'APPROVE').expect(403);
    await step(d, 'checker', 'APPROVE');
    expect(await publishedIds()).toContain(d.id);
    expect((await mine('writer')).map((x: Doc) => x.id)).not.toContain(d.id);
    const told = (await notices('writer')).slice(0, 2); // newest first
    expect(told.map((n: { action: string }) => n.action)).toEqual(['CULTURE_ARTICLE_PUBLISHED', 'CULTURE_ARTICLE_RETURNED']);
    expect(told[0]).toMatchObject({ messageEn: 'Your article is published.', messageNe: 'तपाईंको लेख प्रकाशित भयो।' });
    expect(JSON.stringify(told)).not.toMatch(/Made-up|बनावटी/);
    expect(await notices('checker')).toEqual([]);
  });

  it('puts pictures on untouched prepared drafts only, and never on an edited or published one', async () => {
    const attach = (actor: string, slug: string, asset: string) => post(actor, '/documents/prepared/picture', {
      slug, pictureAssetId: asset, pictureDescription: 'Made-up picture', pictureCredit: 'Test Photographer, CC0', pictureSource: 'https://example.test/picture',
    });
    const latest = async (slug: string) => (await db.query(
      'SELECT d.id, d.version, r.* FROM cultural_documents d JOIN cultural_revisions r ON r.document_id=d.id WHERE d.slug=$1 ORDER BY r.revision DESC LIMIT 1', [slug])).rows[0];
    const added = (await post('central', '/documents/prepared', {}).expect(201)).body;
    const slugs = added.needPicture.map((x: { slug: string }) => x.slug);
    expect(slugs).toHaveLength(added.articles);
    expect(added.needPicture[0]).toEqual({ slug: 'learn-what-is-gotra', title: 'What is a gotra?' });
    const [one, edited, published] = slugs;
    // The photos that come with the portal pass the same scan and inspection as any other upload.
    for (const slug of slugs) {
      const dataBase64 = fs.readFileSync(path.resolve(__dirname, `../../../apps/admin/public/prepared-articles/${slug}.jpg`)).toString('base64');
      await post('central', '/pictures', { clientUploadId: randomUUID(), mimeType: 'image/jpeg', dataBase64 }).expect(201);
    }

    await attach('writer', one, await picture('writer')).expect(403);
    // Another admin's name on the draft would leave neither of the two to check it.
    await attach('admin', one, await picture('admin')).expect(409);
    await attach('central', one, await picture('admin')).expect(400); // somebody else's upload
    await attach('central', 'story-something', await picture('central')).expect(400);
    const text = (await latest(one)).content_nepali;
    await attach('central', one, await picture('central')).expect(201);
    const now = await latest(one);
    expect(now).toMatchObject({ revision: 2, state: 'DRAFT', content_nepali: text, picture_description: 'Made-up picture', published_at: null });
    expect(now.provenance).toMatch(/\nPicture: https:\/\/example\.test\/picture$/);
    await attach('central', one, await picture('central')).expect(409);

    const e = await latest(edited);
    await post('central', `/documents/${e.id}/revisions`, story({ version: 1 })).expect(201);
    await attach('central', edited, await picture('central')).expect(409);
    const p = await latest(published);
    const doc = { id: p.id as string, version: 1, revision: 1 };
    await step(doc, 'central', 'SUBMIT');
    await attach('central', published, await picture('central')).expect(409);
    await step(doc, 'admin', 'APPROVE');
    await attach('central', published, await picture('central')).expect(409);
    expect((await latest(published)).picture_asset_id).toBeNull();

    const again = (await post('central', '/documents/prepared', {}).expect(201)).body;
    expect(again.articles).toBe(0);
    expect(again.needPicture.map((x: { slug: string }) => x.slug)).toEqual(slugs.slice(3));
    const other = (await post('admin', '/documents/prepared', {}).expect(201)).body;
    expect(other).toMatchObject({ needPicture: [], othersNeedPicture: slugs.length - 3 });
    // The other admin can still check the draft with its picture.
    const ready = { id: now.id as string, version: 2, revision: 2 };
    await step(ready, 'central', 'SUBMIT');
    await step(ready, 'admin', 'APPROVE');
  });
});
