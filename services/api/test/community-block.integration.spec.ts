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

/** SAFE-GAPS #7: community feed and comments hide blocked/blocking members; admins still see everything; block list endpoints work. */
describe('Community blocking and block management (SAFE-GAPS #7)', () => {
  let iso: DisposableDatabase;
  let app: INestApplication;
  let db: DatabaseService;
  let branch: string;
  let alice: { id: string; token: string };
  let bob: { id: string; token: string };
  let carol: { id: string; token: string };
  let superAdmin: { id: string; token: string };
  const auth = (u: { token: string }) => ({ Authorization: `Bearer ${u.token}` });

  beforeAll(async () => {
    iso = await createDisposableDatabase('community_block');
    await assertDatabaseIsolation(iso.client, iso.dbName);
    const mod = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = mod.createNestApplication();
    await app.init();
    db = mod.get(DatabaseService);
    const users = mod.get(UserRepository);
    const sessions = mod.get(SessionRepository);
    const jwt = mod.get(JwtService);
    branch = (await db.query("INSERT INTO branches(code, name_nepali, name_english) VALUES('BLK_A', 'परीक्षण', 'Fictional Block') RETURNING id")).rows[0].id;
    async function user(phone: string, role: Role, b: string | null) {
      const u = await users.findOrCreateByPhone(phone);
      await users.setPhoneVerified(u.id, true);
      await users.assignRole(u.id, role, b);
      const session = await sessions.createSession({
        userId: u.id, refreshTokenHash: randomUUID(), devicePlatform: 'WEB', ipAddress: '127.0.0.1',
        userAgent: 'block-fixture', expiresAt: new Date(Date.now() + 3600_000),
      });
      const token = jwt.sign({ sub: u.id, sid: session.id, tokenType: 'access' },
        { secret: getJwtSecret(), issuer: JWT_ISSUER, audience: JWT_AUDIENCE, algorithm: JWT_ALGORITHM });
      return { id: u.id, token };
    }
    alice = await user('+9779847333001', Role.VERIFIED_MEMBER, branch);
    bob = await user('+9779847333002', Role.VERIFIED_MEMBER, branch);
    carol = await user('+9779847333003', Role.VERIFIED_MEMBER, branch);
    superAdmin = await user('+9779847333004', Role.SUPER_ADMIN, null);
  }, 60000);

  afterAll(async () => {
    if (app) await app.close();
    if (iso) await iso.drop();
  });

  it('hides posts and comments both ways for blocked members, keeps admin visibility, and supports block/list/unblock', async () => {
    const server = app.getHttpServer();
    const bobPost = (await db.query<{ id: string }>(
      "INSERT INTO community_posts(author_user_id, branch_id, title, content, category, status) VALUES($1, $2, 'Bob Post', 'Hello from Bob', 'DISCUSSION', 'PUBLISHED') RETURNING id",
      [bob.id, branch],
    )).rows[0].id;
    const carolPost = (await db.query<{ id: string }>(
      "INSERT INTO community_posts(author_user_id, branch_id, title, content, category, status) VALUES($1, $2, 'Carol Post', 'Hello from Carol', 'DISCUSSION', 'PUBLISHED') RETURNING id",
      [carol.id, branch],
    )).rows[0].id;
    const bobComment = (await db.query<{ id: string }>(
      "INSERT INTO community_comments(post_id, author_user_id, content) VALUES($1, $2, 'Bob comment') RETURNING id",
      [carolPost, bob.id],
    )).rows[0].id;
    await db.query(
      "INSERT INTO community_comments(post_id, author_user_id, content) VALUES($1, $2, 'Alice comment')",
      [carolPost, alice.id],
    );

    // Alice blocks Bob via the new block endpoint.
    await request(server).post('/chat/blocks').set(auth(alice)).send({ userId: bob.id }).expect(201);
    const listRes = await request(server).get('/chat/blocks').set(auth(alice)).expect(200);
    expect(listRes.body.items.map((i: { userId: string }) => i.userId)).toEqual([bob.id]);

    // Alice does not see Bob's post or Bob's comment on Carol's post; comment count matches visible comments.
    const aliceFeed = (await request(server).get('/community/posts').set(auth(alice)).expect(200)).body as Array<{ id: string; commentsCount: number }>;
    expect(aliceFeed.map((p) => p.id)).not.toContain(bobPost);
    const carolRowForAlice = aliceFeed.find((p) => p.id === carolPost)!;
    expect(carolRowForAlice.commentsCount).toBe(1);
    const aliceComments = (await request(server).get(`/community/posts/${carolPost}/comments/browse`).set(auth(alice)).expect(200)).body.items;
    expect(aliceComments.map((c: { id: string }) => c.id)).not.toContain(bobComment);
    await request(server).get(`/community/posts/${bobPost}/comments`).set(auth(alice)).expect(404);

    // Reverse direction: Bob does not see Alice's comment on Carol's post either.
    const bobComments = (await request(server).get(`/community/posts/${carolPost}/comments/browse`).set(auth(bob)).expect(200)).body.items;
    expect(bobComments.every((c: { authorUserId: string }) => c.authorUserId !== alice.id)).toBe(true);

    // Admin still sees everything in the portal.
    const adminFeed = (await request(server).get('/community/posts').set(auth(superAdmin)).expect(200)).body as Array<{ id: string; commentsCount: number }>;
    expect(adminFeed.map((p) => p.id)).toEqual(expect.arrayContaining([bobPost, carolPost]));
    expect(adminFeed.find((p) => p.id === carolPost)!.commentsCount).toBe(2);
    const adminComments = (await request(server).get(`/community/posts/${carolPost}/comments/browse`).set(auth(superAdmin)).expect(200)).body.items;
    expect(adminComments).toHaveLength(2);

    // Unblock restores visibility.
    await request(server).delete(`/chat/blocks/${bob.id}`).set(auth(alice)).expect(200);
    expect((await request(server).get('/chat/blocks').set(auth(alice)).expect(200)).body.items).toEqual([]);
    const restoredFeed = (await request(server).get('/community/posts').set(auth(alice)).expect(200)).body as Array<{ id: string }>;
    expect(restoredFeed.map((p) => p.id)).toContain(bobPost);
  });
});
