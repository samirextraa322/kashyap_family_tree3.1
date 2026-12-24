import { Test } from '@nestjs/testing';
import { INestApplication, ValidationPipe } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import { randomUUID } from 'crypto';
import * as request from 'supertest';
import { LinkRequestDto, LinkRequestListResponseDto, Role } from '@kashyap/contracts';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { SessionRepository } from '../src/database/repositories/session.repository';
import { UserRepository } from '../src/database/repositories/user.repository';
import { getJwtSecret, JWT_ALGORITHM, JWT_AUDIENCE, JWT_ISSUER } from '../src/modules/auth/auth.constants';
import { AuthenticatedUser } from '../src/modules/auth/decorators/current-user.decorator';
import { LinkSampleReviewService } from '../src/modules/genealogy/link-sample-review.service';
import { NotificationInboxService } from '../src/modules/notifications/notification-inbox.service';
import { ProfileService } from '../src/modules/profile/profile.service';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

type Account = AuthenticatedUser & { token: string };

describe('INVITE-LINK 7: a newcomer without a link is the spouse, brother or sister of a member', () => {
  let app: INestApplication, isolated: DisposableDatabase, db: DatabaseService, branch: string;

  const one = async <T = Record<string, unknown>>(sql: string, params: unknown[] = []) => (await db.query(sql, params)).rows[0] as T;
  async function person(name: string, born: string | null = null): Promise<string> {
    const { id } = await one<{ id: string }>(
      "INSERT INTO persons(branch_id,generation,birth_date_ad,profile_visibility) VALUES($1,3,$2,'VERIFIED_COMMUNITY') RETURNING id", [branch, born]);
    await db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'en',$2,'Fictional',$3,TRUE)", [id, name, `${name} Fictional`]);
    return id;
  }
  async function account(name: string, personId?: string, role: Role = personId ? Role.VERIFIED_MEMBER : Role.REGISTERED_USER, born = '1990-02-28'): Promise<Account> {
    const phone = `+97798${Math.floor(10000000 + Math.random() * 90000000)}`;
    const user = await app.get(UserRepository).findOrCreateByPhone(phone);
    await db.query('UPDATE user_accounts SET is_phone_verified=true WHERE id=$1', [user.id]);
    await app.get(UserRepository).assignRole(user.id, role, role === Role.SUPER_ADMIN ? null : branch);
    await app.get(ProfileService).completePersonalProfile(user.id, { fullName: `${name} Fictional`, nameLanguage: 'en', birthDate: { calendar: 'AD', value: born } });
    if (personId) {
      await db.query('UPDATE user_accounts SET person_id=$1 WHERE id=$2', [personId, user.id]);
      await db.query('UPDATE persons SET claimed_user_id=$1,is_claimed=TRUE WHERE id=$2', [user.id, personId]);
    }
    const session = await app.get(SessionRepository).createSession({ userId: user.id, refreshTokenHash: randomUUID(), devicePlatform: 'web', expiresAt: new Date(Date.now() + 3600000) });
    const token = app.get(JwtService).sign({ sub: user.id, sid: session.id, tokenType: 'access' },
      { secret: getJwtSecret(), issuer: JWT_ISSUER, audience: JWT_AUDIENCE, algorithm: JWT_ALGORITHM, expiresIn: '15m' });
    return { id: user.id, token, personId, roles: [role], roleAssignments: [{ role, branchId: branch }], branchIds: [branch], sessionId: session.id, phoneNumber: phone } as unknown as Account;
  }
  /** Someone who has no place in the tree and was let in by this member, as today. */
  async function newcomer(name: string, inviter: Account, born?: string): Promise<Account> {
    const made = await account(name, undefined, Role.REGISTERED_USER, born);
    await db.query(
      `INSERT INTO access_invites(destination_hash,destination_hint,channel,issuer_kind,issuer_account_id,issuer_person_id,status,expires_at,used_by,used_at)
       VALUES($1,'+977******','sms','member',$2,$3,'used',NOW()+INTERVAL '10 days',$4,NOW())`,
      [randomUUID().replace(/-/g, '').repeat(2), inviter.id, inviter.personId, made.id]);
    return made;
  }
  const parentOf = (parent: string, child: string, type = 'BIOLOGICAL', confidence = 'VERIFIED') =>
    db.query('INSERT INTO parent_links(parent_id,child_id,parent_type,confidence) VALUES($1,$2,$3,$4)', [parent, child, type, confidence]);
  const parentsOf = async (child: string) => (await db.query('SELECT parent_id FROM parent_links WHERE child_id=$1', [child])).rows.map((r) => r.parent_id as string).sort();
  const place = async (who: Account) => (await one<{ person_id: string | null }>('SELECT person_id FROM user_accounts WHERE id=$1', [who.id])).person_id;
  const call = (who: Account, method: 'get' | 'post', path: string, body?: object) =>
    request(app.getHttpServer())[method](`/genealogy/link-requests${path}`).set('Authorization', `Bearer ${who.token}`).send(body);
  const ask = (who: Account, member: Account, relation: string) => call(who, 'post', '', { targetPersonId: member.personId, relation });
  const list = async (who: Account, query = '?relations=all') => (await call(who, 'get', query).expect(200)).body as LinkRequestListResponseDto;
  async function agree(who: Account, member: Account, relation: string): Promise<LinkRequestDto> {
    const { id } = (await ask(who, member, relation).expect(201)).body as LinkRequestDto;
    await call(who, 'post', `/${id}/accept`).expect(200);
    expect(await place(who)).toBeNull();
    return (await call(member, 'post', `/${id}/accept`).expect(200)).body as LinkRequestDto;
  }
  async function hari(parents: string[] = []) {
    const personId = await person('Hari', '1988-05-05');
    for (const parent of parents) await parentOf(parent, personId);
    return account('Hari', personId);
  }

  beforeAll(async () => {
    process.env.RELATIVE_INVITES_ENABLED = 'true';
    process.env.ACCESS_INVITE_HASH_KEY = 'isolated-spouse-sibling-key-32-bytes';
    isolated = await createDisposableDatabase('spouse_sibling');
    process.env.DB_NAME = isolated.dbName;
    const module = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = module.createNestApplication();
    app.useGlobalPipes(new ValidationPipe({ whitelist: true, transform: true }));
    await app.init();
    db = app.get(DatabaseService);
    await assertDatabaseIsolation(db, isolated.dbName);
    branch = (await one<{ id: string }>("INSERT INTO branches(code,name_nepali,name_english) VALUES('SPS_A','काल्पनिक','Fictional') RETURNING id")).id;
  });
  afterEach(() => { process.env.RELATIVE_INVITES_ENABLED = 'true'; });
  afterAll(async () => { delete process.env.RELATIVE_INVITES_ENABLED; if (app) await app.close(); if (isolated) await isolated.drop(); });

  it('a spouse joins next to the member who says yes, in the same generation and without parents', async () => {
    const member = await hari();
    const maya = await newcomer('Maya', member);
    const done = await agree(maya, member, 'SPOUSE_OF_ME');
    expect(done).toMatchObject({ kind: 'spouse', status: 'committed', proposerRelation: 'SPOUSE_OF_ME' });
    const mayaPerson = (await place(maya))!;
    expect(await one('SELECT generation, branch_id FROM persons WHERE id=$1', [mayaPerson])).toEqual({ generation: 3, branch_id: branch });
    expect((await db.query('SELECT status,confidence,trust FROM spouse_links WHERE $1 IN (person_id,spouse_id) AND $2 IN (person_id,spouse_id)', [mayaPerson, member.personId])).rows)
      .toEqual(Array(2).fill({ status: 'CURRENT', confidence: 'VERIFIED', trust: 'mutual_consent' }));
    expect(await parentsOf(mayaPerson)).toEqual([]);
  });

  it('a second current spouse goes to a reviewer, and the newcomer is not told why', async () => {
    const member = await hari();
    const gita = await person('Gita');
    await db.query("INSERT INTO spouse_links(person_id,spouse_id,status,confidence) VALUES($1,$2,'CURRENT','VERIFIED')", [gita, member.personId]);
    const maya = await newcomer('Maya', member);
    expect(await agree(maya, member, 'SPOUSE_OF_ME')).toMatchObject({ status: 'needs_review', reviewReason: 'SPOUSE_ALREADY_RECORDED' });
    expect((await list(maya)).outgoing[0]).toMatchObject({ status: 'needs_review', reviewReason: null });
    expect(await place(maya)).toBeNull();
  });

  it('a brother or sister is placed under the common parents the member was shown, who are told quietly and may undo it', async () => {
    const ramPerson = await person('Ram', '1960-01-01');
    const ram = await account('Ram', ramPerson);
    const sitaPerson = await person('Sita');
    const member = await hari([ramPerson, sitaPerson]);
    const asha = await newcomer('Asha', member);
    await ask(asha, member, 'SIBLING_OF_ME').expect(201);
    const shown = (await list(member)).incoming[0];
    expect(shown.commonParentNames).toHaveLength(2);
    expect(shown.commonParentNames).toEqual(expect.arrayContaining([{ en: 'Ram Fictional' }, { en: 'Sita Fictional' }]));
    // The newcomer is not shown whose child they would be before the yes.
    expect((await list(asha)).outgoing[0]).not.toHaveProperty('commonParentNames');
    await call(asha, 'post', `/${shown.id}/accept`).expect(200);
    await call(member, 'post', `/${shown.id}/accept`).expect(200);
    const ashaPerson = (await place(asha))!;
    expect(await parentsOf(ashaPerson)).toEqual([ramPerson, sitaPerson].sort());

    const notices = (await app.get(NotificationInboxService).list(ram.id)).items as Array<{ action: string; messageEn: string }>;
    expect(notices.filter((n) => n.action === 'RELATIVE_JOINED').map((n) => n.messageEn)).toEqual(['Asha Fictional joined the family. Confirmed by Hari Fictional.']);

    const sample = await one<{ id: string }>('SELECT id FROM link_samples WHERE link_request_id=$1', [shown.id]);
    const admin = await account('Admin', undefined, Role.SUPER_ADMIN);
    expect(await app.get(LinkSampleReviewService).decideSample(admin, sample.id, { decision: 'revert', reason: 'Fictional mistake' })).toMatchObject({ edgeArchived: true, personArchived: true });
    expect(await place(asha)).toBeNull();
    expect(await parentsOf(ashaPerson)).toEqual([]);
    expect(await parentsOf(member.personId!)).toEqual([ramPerson, sitaPerson].sort());
  });

  it('says plainly that the common parent is missing, and never makes one', async () => {
    const member = await hari();
    const unsure = await person('Unsure');
    await parentOf(unsure, member.personId!, 'BIOLOGICAL', 'UNVERIFIED');
    const asha = await newcomer('Asha', member);
    const people = async () => (await one<{ n: number }>('SELECT count(*)::int AS n FROM persons')).n;
    const before = await people();
    const refused = await ask(asha, member, 'SIBLING_OF_ME').expect(422);
    expect(refused.body.errorCode).toBe('COMMON_PARENT_MISSING');
    expect(await people()).toBe(before);
    expect((await list(asha)).outgoing).toEqual([]);
  });

  it('an adoptive parent, an impossible age or the same child already waiting goes to a reviewer', async () => {
    const adoptive = await person('Ram');
    const first = await hari();
    await parentOf(adoptive, first.personId!, 'ADOPTIVE');
    expect(await agree(await newcomer('Asha', first), first, 'SIBLING_OF_ME')).toMatchObject({ status: 'needs_review', reviewReason: 'COMMON_PARENT_UNCLEAR' });

    const young = await person('Ram', '1970-01-01');
    const second = await hari([young]);
    expect(await agree(await newcomer('Asha', second, '1975-01-01'), second, 'SIBLING_OF_ME')).toMatchObject({ status: 'needs_review', reviewReason: 'AGE_GAP_OUT_OF_RANGE' });

    const ram = await person('Ram', '1960-01-01');
    const third = await hari([ram]);
    await parentOf(ram, await person('Asha', '1990-02-28'));
    const asha = await newcomer('Asha', third);
    expect(await agree(asha, third, 'SIBLING_OF_ME')).toMatchObject({ status: 'needs_review', reviewReason: 'DUPLICATE_CANDIDATE_FOUND' });
    expect(await place(asha)).toBeNull();
  });

  it('is only for someone without a place in the tree, and a stranger learns nothing', async () => {
    const member = await hari();
    const other = await account('Kiran', await person('Kiran', '1985-01-01'));
    await ask(other, member, 'SPOUSE_OF_ME').expect((r) => { expect([404, 409]).toContain(r.status); });
    const stranger = await account('Stranger');
    const hidden = await ask(stranger, member, 'SPOUSE_OF_ME').expect(404);
    const nobody = await call(stranger, 'post', '', { targetPersonId: randomUUID(), relation: 'SPOUSE_OF_ME' }).expect(404);
    expect(hidden.body.message).toBe(nobody.body.message);
  });

  it('older apps are not sent the new kinds, and while switched off nobody can ask or say yes', async () => {
    const member = await hari();
    const maya = await newcomer('Maya', member);
    const { id } = (await ask(maya, member, 'SPOUSE_OF_ME').expect(201)).body as LinkRequestDto;
    await call(maya, 'post', `/${id}/accept`).expect(200);
    expect((await list(member, '')).incoming).toEqual([]);
    expect((await list(member)).incoming).toHaveLength(1);
    process.env.RELATIVE_INVITES_ENABLED = 'false';
    expect((await list(member)).incoming).toEqual([]);
    await call(member, 'post', `/${id}/accept`).expect(404);
    const refused = await ask(await newcomer('Asha', member), member, 'SPOUSE_OF_ME').expect(400);
    expect(refused.body.errorCode).toBe('INVALID_RELATION');
    expect(await place(maya)).toBeNull();
  });
});
