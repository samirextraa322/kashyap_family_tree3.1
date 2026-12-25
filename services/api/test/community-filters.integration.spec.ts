import { INestApplication } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import { Test } from '@nestjs/testing';
import { Role } from '@kashyap/contracts';
import { randomUUID } from 'crypto';
import * as request from 'supertest';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { SessionRepository } from '../src/database/repositories/session.repository';
import { UserRepository } from '../src/database/repositories/user.repository';
import { getJwtSecret, JWT_ALGORITHM, JWT_AUDIENCE, JWT_ISSUER } from '../src/modules/auth/auth.constants';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

/** The filter chips of Community: a filter only ever takes posts away. Fictional people only. */
describe('Community feed filters', () => {
  let iso: DisposableDatabase;
  let app: INestApplication;
  let db: DatabaseService;
  type Member = { id: string; token: string };
  let reader: Member, friend: Member, blocked: Member, stranger: Member;
  const auth = (u: Member) => ({ Authorization: `Bearer ${u.token}` });
  const CATEGORIES = ['ANNOUNCEMENT', 'DISCUSSION', 'RITUAL', 'ACHIEVEMENT', 'MISSING_PERSON',
    'PROPERTY_ROOM', 'ASSISTANCE', 'COMMUNITY_PROGRAM', 'MEMORY'];
  /** What the app's chips ask for. */
  const CHIPS = ['ANNOUNCEMENT', 'COMMUNITY_PROGRAM', 'MEMORY', 'RITUAL', 'ACHIEVEMENT',
    'ASSISTANCE,MISSING_PERSON,PROPERTY_ROOM'];
  /** Titles of posts the reader must never be shown. */
  const hidden: string[] = [];
  let shown: { title: string; category: string }[];
  let branch: string;

  beforeAll(async () => {
    iso = await createDisposableDatabase('community_filters');
    await assertDatabaseIsolation(iso.client, iso.dbName);
    const mod = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = mod.createNestApplication();
    await app.init();
    db = mod.get(DatabaseService);
    const users = mod.get(UserRepository);
    const sessions = mod.get(SessionRepository);
    const jwt = mod.get(JwtService);
    const newBranch = async (code: string) => (await db.query(
      "INSERT INTO branches(code, name_nepali, name_english) VALUES($1, 'परीक्षण', 'Fictional') RETURNING id", [code])).rows[0].id;
    branch = await newBranch('FLT_A');
    const elsewhere = await newBranch('FLT_B');
    async function user(phone: string, b: string): Promise<Member> {
      const u = await users.findOrCreateByPhone(phone);
      await users.setPhoneVerified(u.id, true);
      await users.assignRole(u.id, Role.VERIFIED_MEMBER, b);
      const session = await sessions.createSession({
        userId: u.id, refreshTokenHash: randomUUID(), devicePlatform: 'WEB', ipAddress: '127.0.0.1',
        userAgent: 'filter-fixture', expiresAt: new Date(Date.now() + 3600_000),
      });
      const token = jwt.sign({ sub: u.id, sid: session.id, tokenType: 'access' },
        { secret: getJwtSecret(), issuer: JWT_ISSUER, audience: JWT_AUDIENCE, algorithm: JWT_ALGORITHM });
      return { id: u.id, token };
    }
    reader = await user('+9779847444001', branch);
    friend = await user('+9779847444002', branch);
    blocked = await user('+9779847444003', branch);
    stranger = await user('+9779847444004', elsewhere);

    async function post(title: string, category: string, by: Member, more: { status?: string; audience?: string; branch?: string; deleted?: boolean } = {}) {
      return (await db.query(
        `INSERT INTO community_posts(author_user_id, branch_id, title, content, category, status, audience, deleted_at)
         VALUES($1, $2, $3, 'Fictional words', $4, $5, $6, $7) RETURNING id`,
        [by.id, more.branch ?? branch, title, category, more.status ?? 'PUBLISHED', more.audience ?? 'EVERYONE',
          more.deleted ? new Date() : null])).rows[0].id as string;
    }
    shown = [];
    for (const category of CATEGORIES) {
      await post(`open ${category}`, category, friend);
      shown.push({ title: `open ${category}`, category });
      const cases: [string, Member, Parameters<typeof post>[3]][] = [
        ['waiting', friend, { status: 'PENDING' }],
        ['rejected', friend, { status: 'REJECTED' }],
        ['relatives of a stranger', friend, { audience: 'RELATIVES' }],
        ['of another branch', stranger, { branch: elsewhere }],
        ['deleted', friend, { deleted: true }],
        ['of a blocked member', blocked, {}],
      ];
      for (const [why, by, more] of cases) {
        await post(`${why} ${category}`, category, by, more);
        hidden.push(`${why} ${category}`);
      }
      const reported = await post(`reported ${category}`, category, friend);
      await db.query(
        "INSERT INTO community_reports(post_id, reporter_user_id, reason, status) VALUES($1, $2, 'Fictional report', 'OPEN')",
        [reported, reader.id]);
      hidden.push(`reported ${category}`);
    }
    await request(app.getHttpServer()).post('/chat/blocks').set(auth(reader)).send({ userId: blocked.id }).expect(201);
  }, 120000);

  afterAll(async () => {
    if (app) await app.close();
    if (iso) await iso.drop();
  });

  const read = async (query: string) =>
    (await request(app.getHttpServer()).get(`/community/posts?${query}`).set(auth(reader)).expect(200)).body;
  const titles = (rows: { title: string }[]) => rows.map(row => row.title).sort();

  it('shows the reader the same posts with a filter as without, only fewer', async () => {
    const all = await read('queue=false');
    expect(titles(all)).toEqual(titles(shown));
    for (const chip of [...CHIPS, 'MEMORY,RITUAL', CATEGORIES.join(',')]) {
      const asked = chip.split(',');
      const page = await read(`category=${chip}&limit=50`);
      expect(titles(page.items)).toEqual(titles(shown.filter(post => asked.includes(post.category))));
      expect(page.items.filter((post: { title: string }) => hidden.includes(post.title))).toEqual([]);
    }
  });

  it('pages through several categories without a hidden post', async () => {
    const seen: string[] = [];
    let cursor: string | null = null;
    do {
      const page: { items: { title: string }[]; nextCursor: string | null } = await read(
        `category=ASSISTANCE,MISSING_PERSON,PROPERTY_ROOM&limit=1${cursor ? `&cursor=${cursor}` : ''}`);
      seen.push(...page.items.map(post => post.title));
      cursor = page.nextCursor;
    } while (cursor);
    expect(seen.sort()).toEqual(['open ASSISTANCE', 'open MISSING_PERSON', 'open PROPERTY_ROOM']);
  });

  it('refuses a category it does not know, alone or among others', async () => {
    for (const bad of ['SECRET', 'MEMORY,SECRET', 'MEMORY,', '']) {
      await request(app.getHttpServer()).get(`/community/posts?category=${bad}`).set(auth(reader)).expect(400);
    }
    await request(app.getHttpServer()).get('/community/posts?category=MEMORY&category=RITUAL').set(auth(reader)).expect(400);
  });

  it('takes a memory from a member, and keeps it in the whole feed for every app', async () => {
    const made = (await request(app.getHttpServer()).post('/community/posts').set(auth(friend))
      .send({ title: 'Fictional memory', content: 'Fictional words', category: 'MEMORY', branchId: branch }).expect(201)).body;
    expect(made.category).toBe('MEMORY');
    await request(app.getHttpServer()).put(`/community/posts/${made.id}`).set(auth(friend))
      .send({ title: 'Fictional memory', content: 'Changed words', category: 'MEMORY', version: made.version, reason: 'Fix words' }).expect(200);
  });
});
