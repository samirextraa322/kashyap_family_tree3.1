import { INestApplication, ValidationPipe } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import { Test } from '@nestjs/testing';
import { Gender, LivingStatus, PrivacyVisibility, Role } from '@kashyap/contracts';
import { randomUUID } from 'crypto';
import * as request from 'supertest';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { PersonRepository } from '../src/database/repositories/person.repository';
import { SessionRepository } from '../src/database/repositories/session.repository';
import { FIRST_FAMILY_ID } from '../src/database/repositories/families';
import { UserRepository } from '../src/database/repositories/user.repository';
import { getJwtSecret, JWT_ALGORITHM, JWT_AUDIENCE, JWT_ISSUER } from '../src/modules/auth/auth.constants';
import type { AuthenticatedUser } from '../src/modules/auth';
import { ClaimsService } from '../src/modules/claims/claims.service';
import { NewcomersService } from '../src/modules/newcomers/newcomers.service';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

/** LAST-GAPS: the first person of an empty tree, and a place moved to a new account. Rules: docs/architecture/JOINING_RULES.md. Fictional data only. */
describe('last gaps: who gets into the tree (integration)', () => {
  let isoDb: DisposableDatabase;
  let app: INestApplication;
  let db: DatabaseService;
  let jwt: JwtService;
  let sessions: SessionRepository;
  let users: UserRepository;
  let persons: PersonRepository;
  let newcomers: NewcomersService;
  let claims: ClaimsService;
  let branchId: string;
  let phone = 0;

  const http = () => request(app.getHttpServer());

  interface Account { id: string; token: string; personId?: string }

  const account = async (opts: { dobAd?: string; role?: Role } = {}): Promise<Account> => {
    const a = await users.findOrCreateByPhone(`+97798460${String(++phone).padStart(5, '0')}`);
    await users.setPhoneVerified(a.id, true);
    await users.assignRole(a.id, opts.role ?? Role.REGISTERED_USER, opts.role ? branchId : null);
    await db.query('UPDATE user_accounts SET unlinked_profile = $1 WHERE id = $2', [
      JSON.stringify({ personalProfile: { fullName: 'Fictional Newcomer', nameLanguage: 'en', birthDate: { calendar: 'AD', value: opts.dobAd ?? '2000-01-01' } } }),
      a.id,
    ]);
    const session = await sessions.createSession({
      userId: a.id, refreshTokenHash: randomUUID(), devicePlatform: 'web', ipAddress: '127.0.0.1',
      expiresAt: new Date(Date.now() + 3600_000),
    });
    const token = jwt.sign({ sub: a.id, sid: session.id, tokenType: 'access' },
      { secret: getJwtSecret(), issuer: JWT_ISSUER, audience: JWT_AUDIENCE, algorithm: JWT_ALGORITHM, expiresIn: '15m' });
    return { id: a.id, token };
  };

  interface PersonOpts {
    visibility?: PrivacyVisibility; birthDateAd?: string; birthYearBs?: number; living?: LivingStatus;
    archived?: boolean; minorProtected?: boolean; claimedBy?: string; parent?: string; ne?: string; englishPrimary?: boolean;
  }

  const person = async (en: string, opts: PersonOpts = {}): Promise<string> => {
    const name = (language: 'en' | 'ne', full: string, primary: boolean) =>
      ({ language, first_name: full.split(' ')[0], last_name: full.split(' ').slice(1).join(' '), full_name: full, is_primary: primary });
    const p = await persons.createPerson(
      {
        branch_id: branchId, generation: 3, gender: Gender.MALE, living_status: opts.living ?? LivingStatus.LIVING,
        birth_date_ad: opts.birthDateAd, birth_year_bs: opts.birthYearBs,
        profile_visibility: opts.visibility ?? PrivacyVisibility.VERIFIED_COMMUNITY,
        is_archived: opts.archived ?? false, is_minor_protected: opts.minorProtected ?? false,
        is_claimed: Boolean(opts.claimedBy), claimed_user_id: opts.claimedBy,
      },
      [name('ne', opts.ne ?? `${en} नेपाली`, true), name('en', en, opts.englishPrimary ?? true)],
    );
    if (opts.claimedBy) await db.query('UPDATE user_accounts SET person_id = $1 WHERE id = $2', [p.id, opts.claimedBy]);
    if (opts.parent) {
      await db.query(`INSERT INTO parent_links (parent_id, child_id, confidence) VALUES ($1, $2, 'VERIFIED')`, [opts.parent, p.id]);
    }
    return p.id;
  };

  const linkedMember = async (en: string, opts: PersonOpts & { dobAd?: string } = {}): Promise<Account> => {
    const a = await account({ role: Role.VERIFIED_MEMBER, dobAd: opts.dobAd ?? '1970-01-01' });
    a.personId = await person(en, { birthDateAd: opts.dobAd ?? '1970-01-01', ...opts, claimedBy: a.id });
    return a;
  };

  const auth = (a: Account) => `Bearer ${a.token}`;
  const newcomer = async (name: string, dobAd = '1990-01-01'): Promise<Account> => {
    const a = await account({ dobAd });
    await db.query('UPDATE user_accounts SET unlinked_profile = $1 WHERE id = $2', [
      JSON.stringify({ personalProfile: { fullName: name, nameLanguage: 'en', birthDate: { calendar: 'AD', value: dobAd } } }), a.id]);
    return a;
  };
  const superAdmin = () => account({ role: Role.SUPER_ADMIN });
  const as = (a: Account) => ({ id: a.id, roles: [Role.SUPER_ADMIN], roleAssignments: [], branchIds: [], phoneNumber: '', sessionId: '' }) as unknown as AuthenticatedUser;
  // Through the service: the route's per-minute limit would be shared by the whole file.
  const ask = async (a: Account, extra: Record<string, unknown> = {}) => (await newcomers.ask(a.id, { fatherName: 'Madeup Father', ...extra })).id;
  const post = (a: Account, path: string, body: Record<string, unknown>) => http().post(path).set('Authorization', auth(a)).send(body);
  const placeOf = async (a: Account) =>
    (await db.query('SELECT person_id FROM user_accounts WHERE id = $1', [a.id])).rows[0].person_id as string | null;
  const holder = async (personId: string) =>
    (await db.query('SELECT claimed_user_id FROM persons WHERE id = $1', [personId])).rows[0].claimed_user_id as string | null;
  const rolesOf = async (a: Account) =>
    (await db.query('SELECT role FROM user_roles WHERE user_id = $1 ORDER BY role', [a.id])).rows.map((r: { role: string }) => r.role);
  const count = async () => (await db.query('SELECT count(*)::int AS n FROM persons WHERE is_archived = FALSE')).rows[0].n as number;
  const refusal = async (run: Promise<unknown>) => {
    try { await run; } catch (error) {
      const e = error as { getStatus(): number; getResponse(): { errorCode?: string } };
      return { status: e.getStatus(), code: e.getResponse().errorCode };
    }
    throw new Error('Was not refused');
  };

  beforeAll(async () => {
    process.env.NODE_ENV = 'test';
    process.env.MIN_AGE_ENFORCEMENT_ENABLED = 'false';
    isoDb = await createDisposableDatabase('last_gaps');
    await assertDatabaseIsolation(isoDb.client, isoDb.dbName);
    const moduleRef = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = moduleRef.createNestApplication();
    app.useGlobalPipes(new ValidationPipe({ whitelist: true, transform: true }));
    await app.listen(0);
    db = moduleRef.get(DatabaseService);
    jwt = moduleRef.get(JwtService);
    sessions = moduleRef.get(SessionRepository);
    users = moduleRef.get(UserRepository);
    persons = moduleRef.get(PersonRepository);
    newcomers = moduleRef.get(NewcomersService);
    claims = moduleRef.get(ClaimsService);
    await assertDatabaseIsolation(db, isoDb.dbName);
    branchId = (await db.query<{ id: string }>(
      `INSERT INTO branches (name_nepali, name_english, code) VALUES ('कास्की (काल्पनिक)', 'Kaski (Fictional)', $1) RETURNING id`,
      ['KSK-' + randomUUID().slice(0, 8)],
    )).rows[0].id;
  }, 120_000);

  afterAll(async () => {
    if (app) await app.close();
    if (isoDb) await isoDb.drop();
  });

  // In this order: the tree is empty only until the first person is in it.
  describe('the first person of an empty tree', () => {
    it('is nobody without the main admin', async () => {
      const a = await newcomer('First Newname');
      const id = await ask(a);
      const branchAdmin = await account({ role: Role.BRANCH_ADMIN });
      for (const who of [a, branchAdmin, await account({ role: Role.VERIFIED_MEMBER })]) {
        await post(who, `/newcomers/${id}/add-first`, { branchId }).expect(403);
        await http().get('/newcomers/empty-tree').set('Authorization', auth(who)).expect(403);
        // A token that still says main admin is not enough either.
        expect((await refusal(newcomers.addFirst(as(who), id, { branchId }))).status).toBe(403);
      }
      const admin = await superAdmin();
      await post(admin, `/newcomers/${id}/add`, { relativePersonId: randomUUID(), relation: 'CHILD' }).expect(404);
      expect(await count()).toBe(0);
      expect(await placeOf(a)).toBeNull();
    });

    it('is never the admin who answers, a child, a closed account, or somebody who took the request back', async () => {
      const admin = await superAdmin();
      const own = await ask(admin);
      expect((await refusal(newcomers.addFirst(as(admin), own, { branchId }))).status).toBe(403);
      const young = await ask(await newcomer('Young Newname', `${new Date().getFullYear() - 15}-01-01`));
      expect((await refusal(newcomers.addFirst(as(admin), young, { branchId }))).status).toBe(409);
      const stopped = await newcomer('Stopped Newname');
      const stoppedAsk = await ask(stopped);
      await db.query('UPDATE user_accounts SET is_suspended = TRUE WHERE id = $1', [stopped.id]);
      expect((await refusal(newcomers.addFirst(as(admin), stoppedAsk, { branchId }))).status).toBe(409);
      const back = await newcomer('Back Newname');
      const backAsk = await ask(back);
      await post(back, `/change-requests/${backAsk}/withdraw`, {}).expect(201);
      expect((await refusal(newcomers.addFirst(as(admin), backAsk, { branchId }))).status).toBe(409);
      const fine = await ask(await newcomer('Fine Newname'));
      await post(admin, `/newcomers/${fine}/add-first`, {}).expect(400);
      expect((await refusal(newcomers.addFirst(as(admin), fine, { branchId: randomUUID() }))).status).toBe(404);
      expect(await count()).toBe(0);
    });

    it('is not offered while even one person, living or not, is in the tree', async () => {
      const admin = await superAdmin();
      const id = await ask(await newcomer('Late Newname'));
      const elder = await person('Elder Onlytest', { living: LivingStatus.DECEASED });
      expect((await newcomers.treeIsEmpty(as(admin))).empty).toBe(false);
      expect(await refusal(newcomers.addFirst(as(admin), id, { branchId }))).toEqual({ status: 409, code: 'TREE_NOT_EMPTY' });
      await db.query('UPDATE persons SET is_archived = TRUE WHERE id = $1', [elder]);
      expect((await newcomers.treeIsEmpty(as(admin))).empty).toBe(true);
    });

    it('is one of two who are answered at the same moment, as an ordinary member, and it is recorded', async () => {
      const pair = [await newcomer('Asha Newname'), await newcomer('Binod Newname')];
      const ids = [await ask(pair[0]), await ask(pair[1])];
      const admins = [await superAdmin(), await superAdmin()];
      const done = await Promise.allSettled(ids.map((id, i) => newcomers.addFirst(as(admins[i]), id, { branchId })));
      expect(done.map((d) => d.status).sort()).toEqual(['fulfilled', 'rejected']);
      expect(await count()).toBe(1);
      const won = done[0].status === 'fulfilled' ? 0 : 1;
      const first = await placeOf(pair[won]);
      expect(first).not.toBeNull();
      expect(await placeOf(pair[1 - won])).toBeNull();
      expect(await rolesOf(pair[won])).toEqual(['REGISTERED_USER', 'VERIFIED_MEMBER']);
      expect((await db.query('SELECT family_id, person_id, role, status FROM family_memberships WHERE account_id = $1', [pair[won].id])).rows)
        .toEqual([{ family_id: FIRST_FAMILY_ID, person_id: first, role: 'MEMBER', status: 'ACTIVE' }]);
      expect((await db.query('SELECT birth_source, gender, is_claimed FROM persons WHERE id = $1', [first])).rows[0])
        .toEqual({ birth_source: 'self_reported', gender: 'UNKNOWN', is_claimed: true });
      expect((await db.query('SELECT status, reviewed_by FROM profile_claims WHERE claimant_user_id = $1', [pair[won].id])).rows)
        .toEqual([{ status: 'APPROVED', reviewed_by: admins[won].id }]);
      expect((await db.query("SELECT 1 FROM audit_outbox WHERE entity_id = $1 AND action = 'CHANGE_REQUEST_APPROVED_AND_MERGED'", [ids[won]])).rowCount).toBe(1);
      // Pressing twice is once.
      expect((await newcomers.addFirst(as(admins[won]), ids[won], { branchId })).personId).toBe(first);
      expect(await count()).toBe(1);
      // The other one now has a relative to be added to.
      await newcomers.add(as(admins[0]), ids[1 - won], { relativePersonId: first, relation: 'CHILD' });
      expect(await count()).toBe(2);
    });
  });

  describe('the same person with a new account', () => {
    let admin: Account;
    beforeAll(async () => { admin = await superAdmin(); });

    /** A member who was added by an admin, and the new empty account of the same person. */
    const pair = async (name: string) => {
      const old = await newcomer(name);
      const personId = await person(name);
      await newcomers.add(as(admin), await ask(old), { connectPersonId: personId });
      const fresh = await newcomer(name);
      return { old, personId, fresh, id: await ask(fresh, { usedBefore: true }) };
    };
    const move = (by: Account, id: string, personId: string, reason = 'Spoke by phone, same person') =>
      newcomers.moveJoin(as(by), id, { personId, reason });

    it('signing in with a new number makes an empty account that nothing joins by name', async () => {
      const { old, personId, fresh, id } = await pair('Same Name');
      expect(await placeOf(fresh)).toBeNull();
      expect(await holder(personId)).toBe(old.id);
      const { items } = await newcomers.waiting(fresh.id);
      expect(items[0]).toMatchObject({ kind: 'ADD_ME', state: 'WAITING', asked: { usedBefore: true } });
      expect(JSON.stringify(items)).not.toContain(old.id);
      expect(JSON.stringify(items)).not.toContain(personId);
      const queue = await http().get(`/change-requests/${id}`).set('Authorization', auth(admin)).expect(200);
      expect(queue.body.proposedChanges.usedBefore).toBe(true);
    });

    it('is moved by the main admin: one join undone, one approved, both recorded, and the old account told', async () => {
      const { old, personId, fresh, id } = await pair('Moved Name');
      const stopped = await post(admin, `/newcomers/${id}/add`, { connectPersonId: personId }).expect(409);
      expect(stopped.body).toMatchObject({ errorCode: 'RECORD_HAS_ACCOUNT', canMove: true });
      await post(admin, `/newcomers/${id}/move-join`, { personId, reason: 'Spoke by phone, same person' }).expect(200);
      expect(await holder(personId)).toBe(fresh.id);
      expect(await placeOf(fresh)).toBe(personId);
      expect(await placeOf(old)).toBeNull();
      expect(await rolesOf(old)).toEqual(['REGISTERED_USER']);
      expect(await rolesOf(fresh)).toEqual(['REGISTERED_USER', 'VERIFIED_MEMBER']);
      expect((await db.query('SELECT claimant_user_id, status FROM profile_claims WHERE target_person_id = $1 ORDER BY created_at', [personId])).rows)
        .toEqual([{ claimant_user_id: old.id, status: 'SUPERSEDED' }, { claimant_user_id: fresh.id, status: 'APPROVED' }]);
      const audits = (await db.query(
        `SELECT action FROM audit_outbox WHERE actor_id = $1 AND (entity_id = $2 OR entity_id IN (SELECT id::text FROM profile_claims WHERE target_person_id = $3))
           AND action IN ('JOIN_UNDONE_FOR_NEW_ACCOUNT', 'CHANGE_REQUEST_APPROVED_AND_MERGED')`, [admin.id, id, personId])).rows;
      expect(audits.map((r: { action: string }) => r.action).sort()).toEqual(['CHANGE_REQUEST_APPROVED_AND_MERGED', 'JOIN_UNDONE_FOR_NEW_ACCOUNT']);
      const told = await newcomers.waiting(old.id);
      expect(told.movedAt).toEqual(expect.any(String));
      expect(JSON.stringify(told)).not.toContain(fresh.id);
      expect((await newcomers.waiting(fresh.id)).movedAt).toBeUndefined();
      // Pressing twice is once.
      expect(await move(admin, id, personId)).toEqual({ status: 'MOVED', personId });
      expect((await db.query('SELECT 1 FROM profile_claims WHERE target_person_id = $1', [personId])).rowCount).toBe(2);
    });

    it('clears the old account out of the family, but keeps what the person truly wrote about themself', async () => {
      const { old, personId, id } = await pair('Kept Name');
      await db.query("UPDATE persons SET occupation = 'Fictional farmer' WHERE id = $1", [personId]);
      await db.query(
        `INSERT INTO audit_outbox (action, entity_type, entity_id, actor_id, old_value, new_value, status)
         VALUES ('PROFILE_UPDATED', 'PERSON', $1, $2, '{}', '{"occupation": "Fictional farmer"}', 'PENDING')`, [personId, old.id]);
      const written = await post(old, '/community/posts', { title: 'Made-up', content: 'Fictional news', category: 'DISCUSSION', audience: 'RELATIVES' }).expect(201);
      await move(admin, id, personId);
      expect((await db.query('SELECT occupation FROM persons WHERE id = $1', [personId])).rows[0].occupation).toBe('Fictional farmer');
      expect((await db.query('SELECT status FROM community_posts WHERE id = $1', [written.body.id])).rows[0].status).toBe('DELETED');
    });

    it('also moves a join that was made before every join had its own line', async () => {
      const old = await linkedMember('Invited Name');
      const id = await ask(await newcomer('Invited Name'));
      await move(admin, id, old.personId!);
      expect(await rolesOf(old)).toEqual([]);
      expect((await db.query('SELECT status FROM profile_claims WHERE target_person_id = $1 ORDER BY status', [old.personId])).rows)
        .toEqual([{ status: 'APPROVED' }, { status: 'SUPERSEDED' }]);
    });

    it('is not moved by the newcomer, a member or a branch admin, who learns nothing about the other account', async () => {
      const { old, personId, fresh, id } = await pair('Guarded Name');
      const branchAdmin = await account({ role: Role.BRANCH_ADMIN });
      for (const who of [fresh, old, branchAdmin]) {
        await post(who, `/newcomers/${id}/move-join`, { personId, reason: 'I say so myself' }).expect(403);
        expect((await refusal(move(who, id, personId))).status).toBe(403);
      }
      const seen = await post(branchAdmin, `/newcomers/${id}/add`, { connectPersonId: personId }).expect(409);
      expect(seen.body.errorCode).toBe('RECORD_HAS_ACCOUNT');
      expect(seen.body.canMove).toBeUndefined();
      expect(seen.body.lastSignInAt).toBeUndefined();
      expect(JSON.stringify(seen.body)).not.toContain(old.id);
      expect(await holder(personId)).toBe(old.id);
    });

    it('is not moved by an admin for themself, their close family, or a relative they let in', async () => {
      const relative = await linkedMember('Relative Admin');
      await users.assignRole(relative.id, Role.SUPER_ADMIN, null);
      // Their own place, to a second account of theirs.
      const second = await ask(await newcomer('Relative Admin'));
      expect((await refusal(move(relative, second, relative.personId!))).status).toBe(403);
      // Their child's place.
      const child = await linkedMember('Child Name', { parent: relative.personId });
      const childAsk = await ask(await newcomer('Child Name'));
      expect((await refusal(move(relative, childAsk, child.personId!))).status).toBe(403);
      expect(await holder(child.personId!)).toBe(child.id);
      // The place of somebody whose invitation they made themself.
      const invited = await pair('Invited Relative');
      const inviter = await linkedMember('Inviting Admin');
      await users.assignRole(inviter.id, Role.SUPER_ADMIN, null);
      await db.query(
        `INSERT INTO relative_invitations (inviter_user_id, inviter_person_id, target_person_id, relation, token_hash, status, expires_at, opened_by, opened_at, decided_by, decided_at, claim_id)
         SELECT $1, $2, $3, 'CHILD', $4, 'JOINED', NOW() + INTERVAL '1 day', $5, NOW(), $1, NOW(), id FROM profile_claims WHERE target_person_id = $3`,
        [inviter.id, inviter.personId, invited.personId, 'a'.repeat(64), invited.old.id]);
      expect((await refusal(move(inviter, invited.id, invited.personId))).status).toBe(403);
      expect(await holder(invited.personId)).toBe(invited.old.id);
      // Taking somebody else's place for their own new account.
      const taker = await superAdmin();
      const takes = await ask(taker);
      const { personId, old } = await pair('Wanted Name');
      expect((await refusal(move(taker, takes, personId))).status).toBe(403);
      expect(await holder(personId)).toBe(old.id);
    });

    it('waits for an open dispute, and for an admin role to be taken away first', async () => {
      const disputed = await pair('Disputed Name');
      await db.query("UPDATE profile_claims SET status = 'DISPUTED' WHERE target_person_id = $1", [disputed.personId]);
      expect((await refusal(move(admin, disputed.id, disputed.personId))).status).toBe(409);
      expect(await holder(disputed.personId)).toBe(disputed.old.id);
      const helper = await pair('Helper Name');
      await users.assignRole(helper.old.id, Role.BRANCH_ADMIN, branchId);
      expect(await refusal(move(admin, helper.id, helper.personId))).toEqual({ status: 409, code: 'OLD_ACCOUNT_HAS_ROLE' });
      expect(await holder(helper.personId)).toBe(helper.old.id);
    });

    it('leaves the old join alone when the new account or the record cannot be approved', async () => {
      const { old, personId, fresh, id } = await pair('Untouched Name');
      await db.query('UPDATE user_accounts SET is_suspended = TRUE WHERE id = $1', [fresh.id]);
      expect((await refusal(move(admin, id, personId))).status).toBe(409);
      await db.query('UPDATE user_accounts SET is_suspended = FALSE WHERE id = $1', [fresh.id]);
      await db.query("UPDATE persons SET living_status = 'DECEASED' WHERE id = $1", [personId]);
      expect((await refusal(move(admin, id, personId))).status).toBe(409);
      await db.query("UPDATE persons SET living_status = 'LIVING' WHERE id = $1", [personId]);
      expect((await refusal(move(admin, id, personId, 'ok'))).status).toBe(400);
      expect(await refusal(move(admin, id, await person('Nobody Joined')))).toEqual({ status: 409, code: 'RECORD_HAS_NO_ACCOUNT' });
      await post(fresh, `/change-requests/${id}/withdraw`, {}).expect(201);
      expect((await refusal(move(admin, id, personId))).status).toBe(409);
      expect(await holder(personId)).toBe(old.id);
      expect(await placeOf(old)).toBe(personId);
      expect(await rolesOf(old)).toContain('VERIFIED_MEMBER');
      expect((await db.query('SELECT status FROM profile_claims WHERE target_person_id = $1', [personId])).rows).toEqual([{ status: 'APPROVED' }]);
    });

    it('goes to one of two accounts answered at the same moment', async () => {
      const { personId, id, fresh } = await pair('Twice Name');
      const other = await newcomer('Twice Name');
      const otherId = await ask(other);
      const second = await superAdmin();
      const done = await Promise.allSettled([move(admin, id, personId), move(second, otherId, personId)]);
      // The second one, if it came after, undid the first on purpose; there is never more than one holder.
      expect(done.some((d) => d.status === 'fulfilled')).toBe(true);
      const now = await holder(personId);
      expect([fresh.id, other.id]).toContain(now);
      expect((await db.query('SELECT 1 FROM user_accounts WHERE person_id = $1', [personId])).rowCount).toBe(1);
      expect((await db.query("SELECT 1 FROM profile_claims WHERE target_person_id = $1 AND status = 'APPROVED'", [personId])).rowCount).toBe(1);
    });
  });

  it('takes member access away when the join of somebody an admin added is undone', async () => {
    const admin = await superAdmin();
    const a = await newcomer('Wrong Name');
    await newcomers.add(as(admin), await ask(a), { connectPersonId: await person('Wrong Name') });
    expect(await rolesOf(a)).toContain('VERIFIED_MEMBER');
    const claim = (await db.query('SELECT * FROM profile_claims WHERE claimant_user_id = $1', [a.id])).rows[0];
    await db.transaction((tx) => claims.undoApprovedJoin(tx, claim, admin.id, 'Made-up reason'));
    expect(await placeOf(a)).toBeNull();
    expect(await rolesOf(a)).toEqual(['REGISTERED_USER']);
  });
});
