import { Test } from '@nestjs/testing';
import { INestApplication, ValidationPipe } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import { randomUUID } from 'crypto';
import * as request from 'supertest';
import { LinkRequestDto, Role } from '@kashyap/contracts';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { SessionRepository } from '../src/database/repositories/session.repository';
import { UserRepository } from '../src/database/repositories/user.repository';
import { getJwtSecret, JWT_ALGORITHM, JWT_AUDIENCE, JWT_ISSUER } from '../src/modules/auth/auth.constants';
import { NewcomersService } from '../src/modules/newcomers/newcomers.service';
import { NotificationDispatcherService } from '../src/modules/notifications/notification-dispatcher.service';
import { NotificationInboxService } from '../src/modules/notifications/notification-inbox.service';
import { ProfileService } from '../src/modules/profile/profile.service';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

type Account = { id: string; token: string; personId?: string };

describe('JOIN-29: the first minutes of a new person', () => {
  let app: INestApplication, isolated: DisposableDatabase, db: DatabaseService, branch: string, other: string;

  const one = async <T = Record<string, unknown>>(sql: string, params: unknown[] = []) => (await db.query(sql, params)).rows[0] as T;
  async function person(name: string, inBranch = branch, born = '1960-01-01'): Promise<string> {
    const { id } = await one<{ id: string }>(
      "INSERT INTO persons(branch_id,generation,birth_date_ad,profile_visibility) VALUES($1,3,$2,'VERIFIED_COMMUNITY') RETURNING id", [inBranch, born]);
    await db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'en',$2,'Fictional',$3,TRUE)", [id, name, `${name} Fictional`]);
    return id;
  }
  async function account(name: string, personId?: string, role: Role = personId ? Role.VERIFIED_MEMBER : Role.REGISTERED_USER, inBranch = branch): Promise<Account> {
    const phone = `+97798${Math.floor(10000000 + Math.random() * 90000000)}`;
    const user = await app.get(UserRepository).findOrCreateByPhone(phone);
    await db.query('UPDATE user_accounts SET is_phone_verified=true WHERE id=$1', [user.id]);
    await app.get(UserRepository).assignRole(user.id, role, role === Role.SUPER_ADMIN ? null : inBranch);
    await app.get(ProfileService).completePersonalProfile(user.id, { fullName: `${name} Fictional`, nameLanguage: 'en', birthDate: { calendar: 'AD', value: '1990-02-28' } });
    if (personId) {
      await db.query('UPDATE user_accounts SET person_id=$1 WHERE id=$2', [personId, user.id]);
      await db.query('UPDATE persons SET claimed_user_id=$1,is_claimed=TRUE WHERE id=$2', [user.id, personId]);
    }
    const session = await app.get(SessionRepository).createSession({ userId: user.id, refreshTokenHash: randomUUID(), devicePlatform: 'web', expiresAt: new Date(Date.now() + 3600000) });
    const token = app.get(JwtService).sign({ sub: user.id, sid: session.id, tokenType: 'access' },
      { secret: getJwtSecret(), issuer: JWT_ISSUER, audience: JWT_AUDIENCE, algorithm: JWT_ALGORITHM, expiresIn: '15m' });
    return { id: user.id, token, personId };
  }
  const member = async (name: string) => account(name, await person(name));
  /** Somebody with no place in the tree whom this member let in. */
  async function newcomer(name: string, by: Account): Promise<Account> {
    const made = await account(name);
    await db.query(
      `INSERT INTO access_invites(destination_hash,destination_hint,channel,issuer_kind,issuer_account_id,issuer_person_id,status,expires_at,used_by,used_at)
       VALUES($1,'+977******','sms','member',$2,$3,'used',NOW()+INTERVAL '10 days',$4,NOW())`,
      [randomUUID().replace(/-/g, '').repeat(2), by.id, by.personId, made.id]);
    return made;
  }
  const http = (who: Account, method: 'get' | 'post', path: string, body?: object) =>
    request(app.getHttpServer())[method](path).set('Authorization', `Bearer ${who.token}`).send(body);
  async function askParent(who: Account, parent: Account): Promise<string> {
    const made = (await http(who, 'post', '/genealogy/link-requests', { targetPersonId: parent.personId, relation: 'PARENT_OF_ME' }).expect(201)).body as LinkRequestDto;
    await http(who, 'post', `/genealogy/link-requests/${made.id}/accept`).expect(200);
    return made.id;
  }
  const waiting = async (who: Account) => (await http(who, 'get', '/newcomers/waiting').expect(200)).body;
  const remind = (who: Account, id: string, kind = 'LINK') => http(who, 'post', '/newcomers/remind', { kind, id });
  /** Moves a request and its reminders this many hours into the past. */
  async function age(id: string, hours: number) {
    await db.query(`UPDATE link_requests SET created_at = created_at - make_interval(hours => $2) WHERE id = $1`, [id, hours]);
    await db.query(`UPDATE audit_outbox SET created_at = created_at - make_interval(hours => $2) WHERE entity_id = $1`, [id, hours]);
  }
  async function dispatch(action: string, entityId: string) {
    const rows = (await db.query('SELECT * FROM audit_outbox WHERE action = $1 AND entity_id = $2', [action, entityId])).rows;
    for (const row of rows) await app.get(NotificationDispatcherService).processRecord(row as never);
  }
  const told = async (action: string, id: string) => (await db.query(
    `SELECT n.recipient_user_id FROM notification_inbox n JOIN audit_outbox o ON o.id = n.outbox_id
      WHERE n.action = $1 AND o.entity_id = $2 ORDER BY 1`, [action, id])).rows.map((r) => r.recipient_user_id as string);

  beforeAll(async () => {
    process.env.RELATIVE_INVITES_ENABLED = 'true';
    process.env.ACCESS_INVITE_HASH_KEY = 'isolated-join-29-key-of-32-bytes-x';
    isolated = await createDisposableDatabase('join_29');
    process.env.DB_NAME = isolated.dbName;
    const module = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = module.createNestApplication();
    app.useGlobalPipes(new ValidationPipe({ whitelist: true, transform: true }));
    await app.init();
    db = app.get(DatabaseService);
    await assertDatabaseIsolation(db, isolated.dbName);
    branch = (await one<{ id: string }>("INSERT INTO branches(code,name_nepali,name_english) VALUES('J29_A','काल्पनिक','Fictional') RETURNING id")).id;
    other = (await one<{ id: string }>("INSERT INTO branches(code,name_nepali,name_english) VALUES('J29_B','अर्को','Other') RETURNING id")).id;
  });
  afterAll(async () => { delete process.env.RELATIVE_INVITES_ENABLED; if (app) await app.close(); if (isolated) await isolated.drop(); });

  it('reminds the asked relative once a day and three times in all, and nobody else', async () => {
    const hari = await member('Hari');
    const maya = await newcomer('Maya', hari);
    const id = await askParent(maya, hari);
    // Sending the request was today's notice.
    expect((await waiting(maya)).items[0].remind).toMatchObject({ left: 3, after: expect.any(String) });
    expect((await remind(maya, id).expect(409)).body.errorCode).toBe('REMIND_TOO_SOON');

    for (const left of [2, 1, 0]) {
      await age(id, 25);
      expect((await remind(maya, id).expect(200)).body).toMatchObject({ left });
      if (left) expect((await remind(maya, id).expect(409)).body.errorCode).toBe('REMIND_TOO_SOON');
    }
    await age(id, 25);
    expect((await remind(maya, id).expect(409)).body.errorCode).toBe('REMIND_LIMIT');
    await dispatch('LINK_REQUEST_REMINDER', id);
    expect(await told('LINK_REQUEST_REMINDER', id)).toEqual([hari.id, hari.id, hari.id]);
    const notice = (await app.get(NotificationInboxService).list(hari.id)).items.find((n: { action: string }) => n.action === 'LINK_REQUEST_REMINDER');
    expect(notice).toBeDefined();
  });

  it('says the same to somebody who was blocked, and sends nothing', async () => {
    const hari = await member('Blocker');
    const maya = await newcomer('Blocked', hari);
    const id = await askParent(maya, hari);
    await db.query('INSERT INTO chat_blocks(blocker_id, blocked_id) VALUES($1,$2)', [hari.id, maya.id]);
    await age(id, 25);
    expect((await remind(maya, id).expect(200)).body).toEqual({ left: 2, after: expect.any(String) });
    await dispatch('LINK_REQUEST_REMINDER', id);
    expect(await told('LINK_REQUEST_REMINDER', id)).toEqual([]);
  });

  it('honours the relative who turned family requests off, and a block made before the notice goes out', async () => {
    const quiet = await member('Quiet');
    const maya = await newcomer('Asker', quiet);
    const id = await askParent(maya, quiet);
    await db.query('INSERT INTO notification_preferences(user_id, workflow_enabled) VALUES($1, FALSE) ON CONFLICT (user_id) DO UPDATE SET workflow_enabled = FALSE', [quiet.id]);
    await age(id, 25);
    await remind(maya, id).expect(200);
    await dispatch('LINK_REQUEST_REMINDER', id);
    expect(await told('LINK_REQUEST_REMINDER', id)).toEqual([]);

    await db.query('UPDATE notification_preferences SET workflow_enabled = TRUE WHERE user_id = $1', [quiet.id]);
    await db.query('INSERT INTO chat_blocks(blocker_id, blocked_id) VALUES($1,$2)', [quiet.id, maya.id]);
    await dispatch('LINK_REQUEST_REMINDER', id);
    expect(await told('LINK_REQUEST_REMINDER', id)).toEqual([]);
  });

  it('cannot remind after a no, about somebody else’s request, or a relative who can no longer answer', async () => {
    const hari = await member('Refuser');
    const maya = await newcomer('Refused', hari);
    const id = await askParent(maya, hari);
    const stranger = await account('Stranger');
    await age(id, 25);
    await remind(stranger, id).expect(404);
    await db.query('UPDATE user_accounts SET is_suspended = TRUE WHERE id = $1', [hari.id]);
    await remind(maya, id).expect(200);
    await dispatch('LINK_REQUEST_REMINDER', id);
    expect(await told('LINK_REQUEST_REMINDER', id)).toEqual([]);
    await db.query('UPDATE user_accounts SET is_suspended = FALSE WHERE id = $1', [hari.id]);
    await http(hari, 'post', `/genealogy/link-requests/${id}/decline`).expect(200);
    await age(id, 25);
    await remind(maya, id).expect(404);
  });

  it('after two days tells the admins who may decide, once', async () => {
    const hari = await member('Waited');
    const admin = await account('BranchAdmin', undefined, Role.BRANCH_ADMIN);
    const elsewhere = await account('OtherBranchAdmin', undefined, Role.BRANCH_ADMIN, other);
    const son = await person('AdminChild');
    const closeAdmin = await account('CloseAdmin', son, Role.BRANCH_ADMIN);
    await db.query("INSERT INTO parent_links(parent_id,child_id,parent_type,confidence) VALUES($1,$2,'BIOLOGICAL','VERIFIED')", [hari.personId, son]);
    const chief = await account('Chief', undefined, Role.SUPER_ADMIN);
    const maya = await newcomer('Waiting', hari);
    const link = await askParent(maya, hari);
    const newcomers = app.get(NewcomersService);
    const days = (n: number) => new Date(Date.now() + n * 86_400_000);
    const askOf = async (who: Account) => (await one<{ id: string } | undefined>(
      "SELECT id FROM genealogy_change_requests WHERE requester_user_id = $1 AND request_type = 'ADD_ME'", [who.id]))?.id;

    await newcomers.tellAdmins(days(1.9));
    expect(await askOf(maya)).toBeUndefined();
    await newcomers.tellAdmins(days(2.1));
    await newcomers.tellAdmins(days(2.2));
    const ask = (await askOf(maya))!;
    await dispatch('FAMILY_ADD_FOR_ADMIN', ask);
    expect(await told('FAMILY_ADD_FOR_ADMIN', ask)).toEqual([admin.id, chief.id].sort());
    expect((await db.query("SELECT 1 FROM audit_outbox WHERE action='FAMILY_ADD_FOR_ADMIN' AND entity_id=$1", [ask])).rowCount).toBe(1);
    expect([elsewhere.id, closeAdmin.id, hari.id]).not.toContain((await told('FAMILY_ADD_FOR_ADMIN', ask))[0]);
    expect(link).toBeDefined();

    // Asked straight to the admins: nothing before two days, then once.
    const nobody = await account('AddMe');
    await http(nobody, 'post', '/newcomers/ask', { fatherName: 'Fictional Father' }).expect(200);
    const direct = (await askOf(nobody))!;
    await newcomers.tellAdmins(days(1.9));
    expect((await db.query("SELECT 1 FROM audit_outbox WHERE action='FAMILY_ADD_FOR_ADMIN' AND entity_id=$1", [direct])).rowCount).toBe(0);
    await newcomers.tellAdmins(days(2.1));
    await newcomers.tellAdmins(days(3));
    await dispatch('FAMILY_ADD_FOR_ADMIN', direct);
    // Nobody in the tree was named, so only the main admin may answer.
    expect(await told('FAMILY_ADD_FOR_ADMIN', direct)).toEqual([chief.id]);

    // "This is me".
    const claimant = await account('Claimant');
    const record = await person('Record');
    const claim = (await one<{ id: string }>(
      `INSERT INTO profile_claims (target_person_id, claimant_user_id, status, relationship_description, statement_of_truth)
       VALUES ($1, $2, 'PENDING_TIER1', 'Fictional', TRUE) RETURNING id`, [record, claimant.id])).id;
    await newcomers.tellAdmins(days(1.9));
    expect((await db.query("SELECT 1 FROM audit_outbox WHERE entity_id=$1 AND action='JOIN_CLAIM_FOR_ADMIN'", [claim])).rowCount).toBe(0);
    await newcomers.tellAdmins(days(2.1));
    await newcomers.tellAdmins(days(3));
    await dispatch('JOIN_CLAIM_FOR_ADMIN', claim);
    expect(await told('JOIN_CLAIM_FOR_ADMIN', claim)).toEqual([admin.id, chief.id, closeAdmin.id].sort());
    expect((await db.query("SELECT 1 FROM audit_outbox WHERE entity_id=$1 AND action='JOIN_CLAIM_FOR_ADMIN'", [claim])).rowCount).toBe(1);
  });

  it('answers a search the same for nobody and for somebody hidden, and says only whether this account may look', async () => {
    const hari = await member('Hidden');
    const maya = await account('Looker');
    const search = async (query: string) => (await http(maya, 'get', `/genealogy/search?query=${query}`).expect(200)).body;
    const hidden = await search('Hidden');
    expect(hidden).toEqual(await search('Zzqx'));
    expect(hidden.items).toEqual([]);
    expect((await waiting(maya)).seesFamily).toBe(false);

    const { code } = (await http(hari, 'post', '/genealogy/family-codes').expect(201)).body;
    await http(maya, 'post', '/genealogy/family-codes/redeem', { code }).expect(200);
    expect((await waiting(maya)).seesFamily).toBe(true);
    expect((await search('Hidden')).items).toHaveLength(1);
  });
});
