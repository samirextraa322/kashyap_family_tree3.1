import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import * as request from 'supertest';
import { randomUUID } from 'crypto';
import { Role } from '@kashyap/contracts';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { UserRepository } from '../src/database/repositories/user.repository';
import { SessionRepository } from '../src/database/repositories/session.repository';
import { NotificationFollowsService } from '../src/modules/notifications/notification-follows.service';
import { GenealogyService } from '../src/modules/genealogy/genealogy.service';
import { getJwtSecret, JWT_ALGORITHM, JWT_AUDIENCE, JWT_ISSUER } from '../src/modules/auth/auth.constants';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

describe('PORTAL-109: every follow is reachable, named and in force (real PostgreSQL and HTTP)', () => {
  let iso: DisposableDatabase, app: INestApplication, db: DatabaseService, follows: NotificationFollowsService, genealogy: GenealogyService;
  let module: import('@nestjs/testing').TestingModule;
  let seq = 0;
  type Member = { id: string; token: string; personId: string };

  beforeAll(async () => {
    iso = await createDisposableDatabase('follows109');
    await assertDatabaseIsolation(iso.client, iso.dbName);
    module = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = module.createNestApplication();
    await app.init();
    db = module.get(DatabaseService);
    follows = module.get(NotificationFollowsService);
    genealogy = module.get(GenealogyService);
    await assertDatabaseIsolation(db, iso.dbName);
  }, 60000);
  afterAll(async () => { if (app) await app.close(); if (iso) await iso.drop(); });

  async function person(name: string, visibility = 'PUBLIC'): Promise<string> {
    const id = (await db.query<{ id: string }>(
      "INSERT INTO persons(gender,living_status,generation,birth_year_bs,profile_visibility) VALUES('MALE','LIVING',3,2035,$1) RETURNING id", [visibility])).rows[0].id;
    await db.query(`INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary)
      VALUES($1,'en',$2,'Fictional',$3,true)`, [id, name, `${name} Fictional`]);
    return id;
  }
  async function member(role = 'VERIFIED_MEMBER'): Promise<Member> {
    const phone = `+97798473${String(10000 + ++seq)}`;
    const user = await module.get(UserRepository).findOrCreateByPhone(phone);
    const personId = await person(`Member ${seq}`);
    await db.query('UPDATE persons SET is_claimed=TRUE,claimed_user_id=$2 WHERE id=$1', [personId, user.id]);
    await db.query('UPDATE user_accounts SET person_id=$2 WHERE id=$1', [user.id, personId]);
    await db.query('INSERT INTO user_roles(user_id,role) VALUES($1,$2)', [user.id, role]);
    const session = await module.get(SessionRepository).createSession({ userId: user.id, refreshTokenHash: randomUUID(), devicePlatform: 'WEB',
      ipAddress: '127.0.0.1', userAgent: 'follows-fixture', expiresAt: new Date(Date.now() + 3600000) });
    const token = module.get(JwtService).sign({ sub: user.id, sid: session.id, phoneNumber: phone, tokenType: 'access' },
      { secret: getJwtSecret(), issuer: JWT_ISSUER, audience: JWT_AUDIENCE, algorithm: JWT_ALGORITHM });
    return { id: user.id, token, personId };
  }
  const followRow = async (userId: string, personId: string, minutesAgo = 0) => (await db.query<{ id: string }>(
    `INSERT INTO notification_follows(user_id,target_type,target_key,person_id,created_at)
     VALUES($1,'PERSON',$2::text,$2::uuid,NOW()-($3||' minutes')::interval) RETURNING id`, [userId, personId, String(minutesAgo)])).rows[0].id;
  const get = (who: Member, query = '') => request(app.getHttpServer()).get(`/notifications/follows${query}`).set('Authorization', `Bearer ${who.token}`);
  async function every(who: Member, limit = 50) {
    const items: any[] = [];
    let cursor: string | null = null;
    do {
      const body: any = (await get(who, `?limit=${limit}${cursor ? `&cursor=${encodeURIComponent(cursor)}` : ''}`).expect(200)).body;
      items.push(...body.items);
      cursor = body.nextCursor;
    } while (cursor);
    return items;
  }

  it('keeps the 201st follow listed, removable and in force; no parameter answers as before', async () => {
    const follower = await member();
    const oldest = await person('Oldest');
    const oldestFollow = await followRow(follower.id, oldest, 10_000);
    for (let i = 0; i < 200; i++) await followRow(follower.id, await person(`Newer ${i}`), 200 - i);

    const plain = (await get(follower).expect(200)).body;
    expect(Array.isArray(plain)).toBe(true);
    expect(plain).toHaveLength(200);
    expect(Object.keys(plain[0]).sort()).toEqual(['branchId', 'createdAt', 'generation', 'id', 'personId', 'relationshipGroup', 'targetType']);

    expect(await follows.recipientsForPerson(oldest)).toEqual([follower.id]);

    const all = await every(follower);
    expect(all).toHaveLength(201);
    expect(new Set(all.map((f) => f.id)).size).toBe(201);
    expect(all[200]).toMatchObject({ id: oldestFollow, personId: oldest, active: true, personName: { english: 'Oldest Fictional' } });

    await request(app.getHttpServer()).delete(`/notifications/follows/${oldestFollow}`).set('Authorization', `Bearer ${follower.token}`).expect(200);
    expect(await follows.recipientsForPerson(oldest)).toEqual([]);
    expect(await every(follower)).toHaveLength(200);
  }, 120000);

  it('names only whom the reader may see, and lists the rest so they can still be ended', async () => {
    const follower = await member();
    const seen = await person('Seen');
    const hidden = await person('Hidden', 'PRIVATE');
    const seenFollow = await followRow(follower.id, seen, 1);
    const hiddenFollow = await followRow(follower.id, hidden, 2);

    const body = (await get(follower, '?limit=50').expect(200)).body;
    expect(body.items).toEqual([
      expect.objectContaining({ id: seenFollow, personId: seen, active: true, personName: expect.objectContaining({ english: 'Seen Fictional' }) }),
      expect.objectContaining({ id: hiddenFollow, personId: null, active: false, personName: null, createdAt: expect.any(String) }),
    ]);
    expect(JSON.stringify(body)).not.toContain('Hidden');
    expect(JSON.stringify(body)).not.toContain(hidden);
    expect((await get(follower).expect(200)).body.map((f: any) => f.id)).toEqual([seenFollow]);
    await get(follower, '?limit=0').expect(400);
    await get(follower, '?cursor=nonsense').expect(400);
    // Somebody else's follows are never in the page.
    expect((await get(await member(), '?limit=50').expect(200)).body.items).toEqual([]);
  }, 60000);

  it('tells exactly those who may open the page, whatever the kinship and the choice', async () => {
    const target = await person('Target');
    const chain = async (from: string, ...names: string[]) => {
      let above = from;
      const ids: string[] = [];
      for (const name of names) {
        const id = await person(name);
        await db.query("INSERT INTO parent_links(parent_id,child_id,confidence) VALUES($1,$2,'VERIFIED')", [above, id]);
        ids.push(above = id);
      }
      return ids;
    };
    // An ancestor six generations up: the target and a far cousin descend from different children of theirs.
    const ancestor = await person('Ancestor');
    const link = (parent: string, child: string) => db.query("INSERT INTO parent_links(parent_id,child_id,confidence) VALUES($1,$2,'VERIFIED')", [parent, child]);
    const [, , , targetParent] = await chain(ancestor, 'Line a1', 'Line a2', 'Line a3', 'Target parent');
    await link(targetParent, target);
    const near = await member(), sibling = await member(), far = await member(), stranger = await member(), admin = await member('SUPER_ADMIN'),
      unverified = await member('REGISTERED_USER');
    await link(target, near.personId);
    await link(targetParent, sibling.personId);
    const cousinLine = await chain(ancestor, 'Line b1', 'Line b2', 'Line b3', 'Line b4');
    await link(cousinLine[3], far.personId);
    const everyone = [near, sibling, far, stranger, admin, unverified];
    for (const who of everyone) await followRow(who.id, target);

    await db.query('UPDATE persons SET show_in_family_line=TRUE WHERE id=$1', [target]);
    // VERIFIED_COMMUNITY is the choice that leaves a far line relative with the name and nothing else.
    for (const visibility of ['PUBLIC', 'VERIFIED_COMMUNITY', 'RELATIVES', 'IMMEDIATE_FAMILY', 'PRIVATE']) {
      await db.query('UPDATE persons SET profile_visibility=$2 WHERE id=$1', [target, visibility]);
      const expected: string[] = [];
      for (const who of everyone) {
        if (who === unverified) continue;
        const roles = who === admin ? [Role.SUPER_ADMIN] : [Role.VERIFIED_MEMBER];
        const viewer = await genealogy.withCircles({ userId: who.id, personId: who.personId, roles, roleAssignments: roles.map((role) => ({ role })), branchIds: [], isVerifiedMember: true });
        if (await genealogy.getOpenPerson(target, viewer!).then(() => true, () => false)) expected.push(who.id);
      }
      expect([visibility, (await follows.recipientsForPerson(target)).sort()]).toEqual([visibility, expected.sort()]);
      // The test means something only if the answers differ between people.
      if (visibility !== 'PRIVATE') expect(expected).toContain(near.id);
      if (visibility === 'VERIFIED_COMMUNITY') expect(expected).not.toContain(far.id);
      if (visibility === 'PUBLIC') expect(expected).toContain(stranger.id);
      if (visibility === 'PRIVATE') expect(expected).not.toContain(stranger.id);
    }
    // A relative known by name only is named, not linked, and gets nothing.
    await db.query("UPDATE persons SET profile_visibility='VERIFIED_COMMUNITY' WHERE id=$1", [target]);
    const [row] = (await get(far, '?limit=50').expect(200)).body.items;
    expect(row).toMatchObject({ personId: null, active: false, personName: { english: 'Target Fictional' } });
  }, 90000);

  it('asks the database the same number of questions for 2 followers as for 12', async () => {
    const target = await person('Counted');
    const count = async () => {
      const spy = jest.spyOn(db, 'query');
      const told = await follows.recipientsForPerson(target);
      const asked = spy.mock.calls.length;
      spy.mockRestore();
      return { told: told.length, asked };
    };
    for (let i = 0; i < 2; i++) await followRow((await member()).id, target);
    const two = await count();
    for (let i = 0; i < 10; i++) await followRow((await member()).id, target);
    const twelve = await count();
    expect([two.told, twelve.told]).toEqual([2, 12]);
    expect(twelve.asked).toBe(two.asked);
  }, 90000);
});
