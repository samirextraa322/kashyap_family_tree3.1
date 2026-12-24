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

/** SAFE-GAPS #2: "Close family only" (IMMEDIATE_FAMILY) people can be invited by their close family only. Fictional data only. */
describe('Close family only event invitations (SAFE-GAPS #2)', () => {
  let iso: DisposableDatabase;
  let app: INestApplication;
  let db: DatabaseService;
  let users: UserRepository;
  let branch: string;
  let index = 0;

  interface Member { id: string; personId: string; token: string }
  const auth = (u: Member) => ({ Authorization: `Bearer ${u.token}` });

  beforeAll(async () => {
    iso = await createDisposableDatabase('calendar_close_family');
    await assertDatabaseIsolation(iso.client, iso.dbName);
    const mod = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = mod.createNestApplication();
    await app.init();
    db = mod.get(DatabaseService);
    users = mod.get(UserRepository);
    await assertDatabaseIsolation(db, iso.dbName);
    branch = (await db.query(
      "INSERT INTO branches(code, name_nepali, name_english) VALUES('CF_TEST', 'परीक्षण', 'Fictional close family') RETURNING id",
    )).rows[0].id;
  }, 60000);

  afterAll(async () => {
    if (app) await app.close();
    if (iso) await iso.drop();
  });

  async function makeMember(name: string, role: Role = Role.VERIFIED_MEMBER, gen = 2): Promise<Member> {
    const phone = '+9779847888' + String(++index).padStart(3, '0');
    const u = await users.findOrCreateByPhone(phone);
    await users.setPhoneVerified(u.id, true);
    const personId = (await db.query(
      "INSERT INTO persons(branch_id, generation, birth_year_bs, is_claimed, claimed_user_id) VALUES($1, $2, 2040, TRUE, $3) RETURNING id",
      [branch, gen, u.id],
    )).rows[0].id;
    await db.query(
      "INSERT INTO person_names(person_id, language, first_name, last_name, full_name, is_primary) VALUES($1, 'en', $2, 'Test', $3, TRUE)",
      [personId, name.split(' ')[0], name],
    );
    await db.query('UPDATE user_accounts SET person_id = $2 WHERE id = $1', [u.id, personId]);
    await users.assignRole(u.id, role, role === Role.SUPER_ADMIN ? null : branch);
    if (role !== Role.VERIFIED_MEMBER) {
      await users.assignRole(u.id, Role.VERIFIED_MEMBER, branch);
    }
    const session = await app.get(SessionRepository).createSession({
      userId: u.id, refreshTokenHash: randomUUID(), devicePlatform: 'WEB', ipAddress: '127.0.0.1',
      userAgent: 'close-family-fixture', expiresAt: new Date(Date.now() + 3600_000),
    });
    const token = app.get(JwtService).sign(
      { sub: u.id, sid: session.id, tokenType: 'access' },
      { secret: getJwtSecret(), issuer: JWT_ISSUER, audience: JWT_AUDIENCE, algorithm: JWT_ALGORITHM },
    );
    return { id: u.id, personId, token };
  }

  it('allows close family to search and invite an IMMEDIATE_FAMILY person, and refuses everyone else including admins without revealing them', async () => {
    const parent = await makeMember('Parent CloseOne', Role.VERIFIED_MEMBER, 2);
    const sibling = await makeMember('Sibling CloseOne', Role.VERIFIED_MEMBER, 3);
    const target = await makeMember('Target CloseOnly', Role.VERIFIED_MEMBER, 3);
    const cousin = await makeMember('Cousin FarOne', Role.VERIFIED_MEMBER, 3);
    const aunt = await makeMember('Aunt FarOne', Role.VERIFIED_MEMBER, 2);
    const grandparent = await makeMember('Grandparent Root', Role.VERIFIED_MEMBER, 1);
    const branchAdmin = await makeMember('BranchAdmin Outside', Role.BRANCH_ADMIN, 3);
    const superAdmin = await makeMember('SuperAdmin Outside', Role.SUPER_ADMIN, 3);
    const missingUserId = randomUUID();
    const missingPersonId = randomUUID();

    await db.query("UPDATE persons SET profile_visibility = 'IMMEDIATE_FAMILY' WHERE id = $1", [target.personId]);
    for (const [p, c] of [
      [grandparent.personId, parent.personId],
      [grandparent.personId, aunt.personId],
      [aunt.personId, cousin.personId],
      [parent.personId, sibling.personId],
      [parent.personId, target.personId],
    ]) {
      await db.query("INSERT INTO parent_links(parent_id, child_id, confidence) VALUES($1, $2, 'VERIFIED')", [p, c]);
    }

    // Close family (parent & sibling) can invite target via PEOPLE preset, direct invitedUserIds, and search.
    const parentSearch = await request(app.getHttpServer())
      .get('/calendar/invitees').query({ q: 'CloseOnly', audienceScope: 'PRIVATE' })
      .set(auth(parent)).expect(200);
    expect(parentSearch.body.map((r: { userId: string }) => r.userId)).toEqual([target.id]);

    const siblingPreview = await request(app.getHttpServer())
      .post('/calendar/events/preview').set(auth(sibling))
      .send({ audienceScope: 'INVITED_ONLY', audienceSelection: { type: 'PEOPLE', personIds: [target.personId] } })
      .expect(201);
    expect(siblingPreview.body.recipients.map((r: { userId: string }) => r.userId)).toEqual([target.id]);

    const parentDirect = await request(app.getHttpServer())
      .post('/calendar/events/preview').set(auth(parent))
      .send({ audienceScope: 'PRIVATE', invitedUserIds: [target.id] })
      .expect(201);
    expect(parentDirect.body.recipients.map((r: { userId: string }) => r.userId)).toEqual([target.id]);

    // Nobody outside close family (relative, branch admin, super admin) can find or invite target.
    for (const outsider of [cousin, branchAdmin, superAdmin]) {
      const search = await request(app.getHttpServer())
        .get('/calendar/invitees').query({ q: 'CloseOnly', audienceScope: 'PRIVATE' })
        .set(auth(outsider)).expect(200);
      expect(search.body).toEqual([]);

      const targetPeople = await request(app.getHttpServer())
        .post('/calendar/events/preview').set(auth(outsider))
        .send({ audienceScope: 'INVITED_ONLY', audienceSelection: { type: 'PEOPLE', personIds: [target.personId] } })
        .expect(403);
      const fakePeople = await request(app.getHttpServer())
        .post('/calendar/events/preview').set(auth(outsider))
        .send({ audienceScope: 'INVITED_ONLY', audienceSelection: { type: 'PEOPLE', personIds: [missingPersonId] } })
        .expect(403);
      expect(targetPeople.body.message).toBe(fakePeople.body.message);

      const targetDirect = await request(app.getHttpServer())
        .post('/calendar/events/preview').set(auth(outsider))
        .send({ audienceScope: 'PRIVATE', invitedUserIds: [target.id] })
        .expect(403);
      const fakeDirect = await request(app.getHttpServer())
        .post('/calendar/events/preview').set(auth(outsider))
        .send({ audienceScope: 'PRIVATE', invitedUserIds: [missingUserId] })
        .expect(403);
      expect(targetDirect.body.message).toBe(fakeDirect.body.message);
    }

    // Branch selection by a Super Admin must also exclude the IMMEDIATE_FAMILY person they are not close family of.
    const branchPreview = await request(app.getHttpServer())
      .post('/calendar/events/preview').set(auth(superAdmin))
      .send({ audienceScope: 'INVITED_ONLY', audienceSelection: { type: 'BRANCH', branchId: branch } })
      .expect(201);
    expect(branchPreview.body.recipients.map((r: { userId: string }) => r.userId)).not.toContain(target.id);
  });
});
