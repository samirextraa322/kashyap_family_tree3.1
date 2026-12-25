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
import { UserRepository } from '../src/database/repositories/user.repository';
import { getJwtSecret, JWT_ALGORITHM, JWT_AUDIENCE, JWT_ISSUER } from '../src/modules/auth/auth.constants';
import { NewcomersService } from '../src/modules/newcomers/newcomers.service';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

/** START-RIGHT: a newcomer who is not found, waits, or is refused still has a way on. Fictional data only. */
describe('start right (integration)', () => {
  let isoDb: DisposableDatabase;
  let app: INestApplication;
  let db: DatabaseService;
  let jwt: JwtService;
  let sessions: SessionRepository;
  let users: UserRepository;
  let persons: PersonRepository;
  let newcomers: NewcomersService;
  let branchId: string;
  let phone = 0;

  const http = () => request(app.getHttpServer());

  interface Account { id: string; token: string; personId?: string }

  const account = async (opts: { dobAd?: string; role?: Role } = {}): Promise<Account> => {
    const a = await users.findOrCreateByPhone(`+97798450${String(++phone).padStart(5, '0')}`);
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
  const ask = (a: Account, body: Record<string, unknown>) => http().post('/newcomers/ask').set('Authorization', auth(a)).send(body);
  const waiting = async (a: Account) => (await http().get('/newcomers/waiting').set('Authorization', auth(a)).expect(200)).body.items;
  const add = (a: Account, id: string, body: Record<string, unknown>) => http().post(`/newcomers/${id}/add`).set('Authorization', auth(a)).send(body);
  const propose = (a: Account, targetPersonId: string) =>
    http().post('/genealogy/link-requests').set('Authorization', auth(a)).set('Idempotency-Key', randomUUID())
      .send({ targetPersonId, relation: 'PARENT_OF_ME', parentRole: 'BIOLOGICAL' });
  const newcomer = async (name: string, dobAd = '2000-01-01'): Promise<Account> => {
    const a = await account({ dobAd });
    await db.query('UPDATE user_accounts SET unlinked_profile = $1 WHERE id = $2', [
      JSON.stringify({ personalProfile: { fullName: name, nameLanguage: 'en', birthDate: { calendar: 'AD', value: dobAd } } }), a.id]);
    return a;
  };
  const myPerson = async (a: Account) =>
    (await db.query('SELECT person_id FROM user_accounts WHERE id = $1', [a.id])).rows[0].person_id as string | null;
  const days = (n: number) => new Date(Date.now() + n * 86_400_000);
  const open = async (a: Account) =>
    (await db.query("SELECT id, proposed_changes FROM genealogy_change_requests WHERE requester_user_id = $1 AND request_type = 'ADD_ME' AND status = 'PENDING'", [a.id])).rows;

  let father: Account;
  let admin: Account;
  let hidden: string;

  beforeAll(async () => {
    process.env.NODE_ENV = 'test';
    process.env.MIN_AGE_ENFORCEMENT_ENABLED = 'false';
    isoDb = await createDisposableDatabase('start_right');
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
    await assertDatabaseIsolation(db, isoDb.dbName);
    branchId = (await db.query<{ id: string }>(
      `INSERT INTO branches (name_nepali, name_english, code) VALUES ('कास्की (काल्पनिक)', 'Kaski (Fictional)', $1) RETURNING id`,
      ['KSK-' + randomUUID().slice(0, 8)],
    )).rows[0].id;
    father = await linkedMember('Devendra Testbahadur', { visibility: PrivacyVisibility.PUBLIC });
    admin = await account({ role: Role.SUPER_ADMIN });
    hidden = await person('Hidden Testperson', { visibility: PrivacyVisibility.PRIVATE });
  }, 120_000);

  afterAll(async () => {
    if (app) await app.close();
    if (isoDb) await isoDb.drop();
  });

  describe('asking to be added', () => {
    it('keeps one open request, which a second send changes', async () => {
      const a = await newcomer('Sarita Testbahadur');
      const first = await ask(a, { fatherName: 'Devendra', motherName: 'Kamala' }).expect(200);
      const second = await ask(a, { relativePersonId: father.personId }).expect(200);
      expect(second.body.id).toBe(first.body.id);
      expect(await open(a)).toHaveLength(1);
      const [item] = await waiting(a);
      expect(item).toMatchObject({ kind: 'ADD_ME', state: 'WAITING', who: 'ADMIN', asked: { relativePersonId: father.personId } });
      expect(item.name.en).toBe('Devendra Testbahadur');
      expect(await myPerson(a)).toBeNull();
    });

    it('answers a hidden relative like one who does not exist, and never mentions similar people', async () => {
      const a = await newcomer('Hidden Testperson');
      const hiddenAnswer = await ask(a, { relativePersonId: hidden }).expect(404);
      const missing = await ask(a, { relativePersonId: randomUUID() }).expect(404);
      expect(hiddenAnswer.body.errorCode).toBe(missing.body.errorCode);
      expect(hiddenAnswer.body.message).toBe(missing.body.message);
      const sent = await ask(a, { fatherName: 'Somebody' }).expect(200);
      expect(Object.keys(sent.body)).toEqual(['id']);
    });

    it('needs somebody named, refuses a member, and counts the day', async () => {
      const a = await newcomer('Bishnu Testbahadur');
      await ask(a, {}).expect(400);
      await ask(father, { fatherName: 'x' }).expect(409);
      for (let i = 0; i < 5; i++) {
        const sent = await ask(a, { fatherName: 'Devendra' }).expect(200);
        await http().post(`/change-requests/${sent.body.id}/withdraw`).set('Authorization', auth(a)).expect(201);
      }
      await ask(a, { fatherName: 'Devendra' }).expect(429);
    });

    it('cannot be made through the ordinary change request route or approved there', async () => {
      const a = await newcomer('Kiran Testbahadur');
      await http().post('/change-requests').set('Authorization', auth(a))
        .send({ type: 'ADD_ME', proposedChanges: {}, reason: 'x' }).expect(400);
      const { body } = await ask(a, { fatherName: 'Devendra' }).expect(200);
      await http().post(`/change-requests/${body.id}/review`).set('Authorization', auth(admin)).send({ status: 'APPROVED' }).expect(400);
      expect(await myPerson(a)).toBeNull();
    });

    it('lets an admin add them as the child of the named relative, and only an admin', async () => {
      const a = await newcomer('Anita Newname');
      const { body } = await ask(a, { relativePersonId: father.personId }).expect(200);
      const queue = await http().get('/change-requests?status=PENDING').set('Authorization', auth(admin)).expect(200);
      expect(queue.body.find((r: { id: string }) => r.id === body.id)).toMatchObject({ type: 'ADD_ME', proposedChanges: { primaryNameEnglish: 'Anita Newname' } });
      await add(father, body.id, { relativePersonId: father.personId, relation: 'CHILD' }).expect(403);
      await add(a, body.id, { relativePersonId: father.personId, relation: 'CHILD' }).expect(403);
      const done = await add(admin, body.id, { relativePersonId: father.personId, relation: 'CHILD' }).expect(200);
      expect(await myPerson(a)).toBe(done.body.personId);
      expect((await db.query('SELECT 1 FROM parent_links WHERE parent_id = $1 AND child_id = $2', [father.personId, done.body.personId])).rowCount).toBe(1);
      expect((await db.query("SELECT status, via FROM profile_claims WHERE claimant_user_id = $1", [a.id])).rows).toEqual([{ status: 'APPROVED', via: 'verifier' }]);
      expect(await waiting(a)).toEqual([]);
      // Twice is once.
      await add(admin, body.id, { relativePersonId: father.personId, relation: 'CHILD' }).expect(200);
      expect((await db.query('SELECT count(*)::int AS n FROM parent_links WHERE parent_id = $1 AND child_id = $2', [father.personId, done.body.personId])).rows[0].n).toBe(1);
    });

    it('shows a newcomer only to the admins of the branch they named, or the main admin', async () => {
      const other = (await db.query<{ id: string }>(
        `INSERT INTO branches (name_nepali, name_english, code) VALUES ('अर्को (काल्पनिक)', 'Other (Fictional)', $1) RETURNING id`,
        ['OTH-' + randomUUID().slice(0, 8)])).rows[0].id;
      const elsewhere = await account({ role: Role.VERIFIED_MEMBER });
      await users.assignRole(elsewhere.id, Role.BRANCH_ADMIN, other);
      const here = await account({ role: Role.VERIFIED_MEMBER });
      await users.assignRole(here.id, Role.BRANCH_ADMIN, branchId);
      const sees = async (who: Account, id: string) => ({
        list: (await http().get('/change-requests?status=PENDING').set('Authorization', auth(who)).expect(200)).body
          .some((r: { id: string }) => r.id === id),
        open: (await http().get(`/change-requests/${id}`).set('Authorization', auth(who))).status,
      });
      const refuse = (who: Account, id: string) =>
        http().post(`/change-requests/${id}/review`).set('Authorization', auth(who)).send({ status: 'REJECTED', reviewNotes: 'Made-up refusal' });

      // Through the service: the route's per-minute limit is shared by this file.
      const named = (await newcomers.ask((await newcomer('Named Newname')).id, { relativePersonId: father.personId })).id;
      expect(await sees(elsewhere, named)).toEqual({ list: false, open: 403 });
      expect(await sees(here, named)).toEqual({ list: true, open: 200 });
      await refuse(elsewhere, named).expect(403);

      const unnamed = (await newcomers.ask((await newcomer('Unnamed Newname')).id, { fatherName: 'Someone Madeup' })).id;
      for (const who of [elsewhere, here]) {
        expect(await sees(who, unnamed)).toEqual({ list: false, open: 403 });
        await refuse(who, unnamed).expect(403);
      }
      expect(await sees(admin, unnamed)).toEqual({ list: true, open: 200 });
    });

    it('does not let an admin who is close family answer', async () => {
      const relativeAdmin = await linkedMember('Admin Child', { parent: father.personId });
      await users.assignRole(relativeAdmin.id, Role.BRANCH_ADMIN, branchId);
      const a = await newcomer('Puja Newname');
      const { body } = await ask(a, { relativePersonId: father.personId }).expect(200);
      await add(relativeAdmin, body.id, { relativePersonId: father.personId, relation: 'CHILD' }).expect(403);
      expect(await myPerson(a)).toBeNull();
    });

    it('asks before writing somebody who may already be in the tree, and can connect them instead', async () => {
      const already = await person('Gopal Onlytest', { birthDateAd: '2000-01-01' });
      const a = await newcomer('Gopal Onlytest');
      const { body } = await ask(a, { relativePersonId: father.personId }).expect(200);
      const stopped = await add(admin, body.id, { relativePersonId: father.personId, relation: 'CHILD' }).expect(409);
      expect(stopped.body.errorCode).toBe('DUPLICATE_CANDIDATE_DETECTED');
      await add(admin, body.id, { connectPersonId: already }).expect(200);
      expect(await myPerson(a)).toBe(already);
    });

    it('keeps a child protected and never makes them a spouse or parent', async () => {
      const a = await newcomer('Young Newname', `${new Date().getFullYear() - 15}-01-01`);
      const { body } = await ask(a, { relativePersonId: father.personId }).expect(200);
      await add(admin, body.id, { relativePersonId: father.personId, relation: 'SPOUSE' }).expect(409);
      const done = await add(admin, body.id, { relativePersonId: father.personId, relation: 'CHILD' }).expect(200);
      expect((await db.query('SELECT is_minor_protected FROM persons WHERE id = $1', [done.body.personId])).rows[0].is_minor_protected).toBe(true);
    });

    it('says a refusal without naming who refused', async () => {
      const a = await newcomer('Refused Newname');
      const { body } = await ask(a, { relativePersonId: father.personId }).expect(200);
      await http().post(`/change-requests/${body.id}/review`).set('Authorization', auth(admin)).send({ status: 'REJECTED', reviewNotes: 'private note' }).expect(201);
      const [item] = await waiting(a);
      expect(item).toMatchObject({ kind: 'ADD_ME', state: 'REFUSED' });
      expect(item.name).toBeUndefined();
      expect(JSON.stringify(item)).not.toContain('private note');
    });
  });

  describe('a relative who does not answer', () => {
    it('is passed to an admin after three days, once', async () => {
      const a = await newcomer('Waiting Newname');
      const sent = await propose(a, father.personId!).expect(201);
      expect(await newcomers.tellAdmins(days(1.9))).toBe(0);
      expect((await waiting(a))[0]).toMatchObject({ kind: 'LINK', state: 'WAITING', who: 'RELATIVE' });
      expect(await newcomers.tellAdmins(days(2.1))).toBe(1);
      expect(await newcomers.tellAdmins(days(4))).toBe(0);
      const rows = await open(a);
      expect(rows).toHaveLength(1);
      expect(rows[0].proposed_changes).toMatchObject({ linkRequestId: sent.body.id, relativePersonId: father.personId });
      const items = await waiting(a);
      expect(items.find((i: { kind: string }) => i.kind === 'LINK')).toMatchObject({ adminToo: true });
      // Taken back once by the admin's side: it does not come again.
      await http().post(`/change-requests/${rows[0].id}/withdraw`).set('Authorization', auth(a)).expect(201);
      expect(await newcomers.tellAdmins(days(5))).toBe(0);
    });

    it('closes the admin item when the newcomer takes the request back', async () => {
      const a = await newcomer('Takeback Newname');
      const sent = await propose(a, father.personId!).expect(201);
      await newcomers.tellAdmins(days(3.1));
      expect(await open(a)).toHaveLength(1);
      await http().post(`/genealogy/link-requests/${sent.body.id}/withdraw`).set('Authorization', auth(a)).expect(200);
      await newcomers.tellAdmins(days(3.2));
      expect(await open(a)).toHaveLength(0);
      expect(await waiting(a)).toEqual([]);
    });

    it('shows a declined request with no name, and asking another way is then open', async () => {
      const a = await newcomer('Declined Newname');
      const sent = await propose(a, father.personId!).expect(201);
      await ask(a, { fatherName: 'Devendra' }).expect(409);
      await http().post(`/genealogy/link-requests/${sent.body.id}/decline`).set('Authorization', auth(father)).expect(200);
      const [item] = await waiting(a);
      expect(item).toMatchObject({ kind: 'LINK', state: 'REFUSED' });
      expect(item.name).toBeUndefined();
      // Through the service: this file has used up the route's per-minute limit.
      await expect(newcomers.ask(a.id, { fatherName: 'Devendra' })).resolves.toHaveProperty('id');
    });
  });
});
