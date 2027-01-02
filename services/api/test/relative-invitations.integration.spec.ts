import { Test } from '@nestjs/testing';
import { INestApplication, Logger } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import { randomUUID } from 'crypto';
import { RelativeInvitationIssuedDto, Role } from '@kashyap/contracts';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { AuditOutboxRepository } from '../src/database/repositories/audit-outbox.repository';
import { SessionRepository } from '../src/database/repositories/session.repository';
import { UserRepository } from '../src/database/repositories/user.repository';
import { getJwtSecret, JWT_ALGORITHM, JWT_AUDIENCE, JWT_ISSUER } from '../src/modules/auth/auth.constants';
import { AuthenticatedUser } from '../src/modules/auth/decorators/current-user.decorator';
import { ClaimsService } from '../src/modules/claims/claims.service';
import { MemberDisputesService } from '../src/modules/claims/member-disputes.service';
import { RelativeInvitationsService } from '../src/modules/claims/relative-invitations.service';
import { NotificationDispatcherService } from '../src/modules/notifications/notification-dispatcher.service';
import { NotificationInboxService } from '../src/modules/notifications/notification-inbox.service';
import { ProfileService } from '../src/modules/profile/profile.service';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';
import { duringTreeChange } from './helpers/tree-change';

type Account = AuthenticatedUser & { token: string; email: string };
const KIND = { status: 404, response: { errorCode: 'RELATIVE_INVITE_UNAVAILABLE' } };
const NOT_ALLOWED = { status: 404, response: { errorCode: 'RELATIVE_INVITE_NOT_ALLOWED' } };

describe('INVITE-LINK: a relative invites, a link asks, only the inviter lets in', () => {
  let app: INestApplication, isolated: DisposableDatabase, db: DatabaseService, service: RelativeInvitationsService, url: string;
  let branch: string;

  const one = async <T = Record<string, unknown>>(sql: string, params: unknown[] = []) => (await db.query(sql, params)).rows[0] as T;
  async function person(names: { ne?: string; en?: string } = {}, columns: Record<string, unknown> = {}): Promise<string> {
    const keys = ['branch_id', ...Object.keys(columns)], values = [branch, ...Object.values(columns)];
    const { id } = await one<{ id: string }>(`INSERT INTO persons(${keys.join(',')}) VALUES(${keys.map((_, i) => `$${i + 1}`).join(',')}) RETURNING id`, values);
    for (const [language, name] of Object.entries(names)) {
      await db.query('INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,$2,$3,$4,$5,TRUE)', [id, language, name!.split(' ')[0], name!.split(' ')[1] ?? '', name]);
    }
    return id;
  }
  async function account(options: { personId?: string; role?: Role; name?: string; profile?: boolean } = {}): Promise<Account> {
    const phone = `+97798${Math.floor(10000000 + Math.random() * 90000000)}`;
    const user = await app.get(UserRepository).findOrCreateByPhone(phone);
    await db.query('UPDATE user_accounts SET is_phone_verified=true WHERE id=$1', [user.id]);
    const role = options.role ?? (options.personId ? Role.VERIFIED_MEMBER : Role.REGISTERED_USER);
    await app.get(UserRepository).assignRole(user.id, role, role === Role.SUPER_ADMIN ? null : branch);
    const email = `${(options.name ?? 'person').split(' ')[0].toLowerCase()}-${randomUUID()}@example.test`;
    await db.query('INSERT INTO account_email_identities(email,user_id) VALUES($1,$2)', [email, user.id]);
    if (options.profile !== false) {
      await app.get(ProfileService).completePersonalProfile(user.id, { fullName: options.name ?? 'Fictional Person', nameLanguage: 'en', birthDate: { calendar: 'AD', value: '1990-02-28' } });
    }
    if (options.personId) {
      await db.query('UPDATE user_accounts SET person_id=$1 WHERE id=$2', [options.personId, user.id]);
      await db.query('UPDATE persons SET claimed_user_id=$1,is_claimed=TRUE WHERE id=$2', [user.id, options.personId]);
    }
    const session = await app.get(SessionRepository).createSession({ userId: user.id, refreshTokenHash: randomUUID(), devicePlatform: 'web', expiresAt: new Date(Date.now() + 3600000) });
    const token = app.get(JwtService).sign({ sub: user.id, sid: session.id, tokenType: 'access' },
      { secret: getJwtSecret(), issuer: JWT_ISSUER, audience: JWT_AUDIENCE, algorithm: JWT_ALGORITHM, expiresIn: '15m' });
    return { id: user.id, email, token, personId: options.personId, roles: [role], roleAssignments: [{ role, branchId: branch }], branchIds: [branch], sessionId: session.id, phoneNumber: phone } as unknown as Account;
  }
  const parentOf = (parent: string, child: string, confidence = 'VERIFIED') =>
    db.query("INSERT INTO parent_links(parent_id,child_id,parent_type,confidence) VALUES($1,$2,'BIOLOGICAL',$3)", [parent, child, confidence]);
  const married = (a: string, b: string, status = 'CURRENT', confidence = 'VERIFIED') =>
    db.query('INSERT INTO spouse_links(person_id,spouse_id,status,confidence) VALUES($1,$2,$3,$4)', [a, b, status, confidence]);
  const tokenOf = (issued: RelativeInvitationIssuedDto) => issued.link.split('#')[1];
  const statusOf = async (id: string) => (await one<{ status: string }>('SELECT status FROM relative_invitations WHERE id=$1', [id])).status;
  const linkedPerson = async (accountId: string) => (await one<{ person_id: string | null }>('SELECT person_id FROM user_accounts WHERE id=$1', [accountId])).person_id;

  /** Hari, joined, whose child Sita is in the tree and has not joined. */
  async function family() {
    const hariPerson = await person({ en: 'Hari Fictional', ne: 'हरि काल्पनिक' });
    const sitaPerson = await person({ en: 'Sita Fictional', ne: 'सीता काल्पनिक' });
    await parentOf(hariPerson, sitaPerson);
    const hari = await account({ personId: hariPerson, name: 'Hari Fictional' });
    return { hari, hariPerson, sitaPerson };
  }

  beforeAll(async () => {
    process.env.RELATIVE_INVITES_ENABLED = 'true';
    isolated = await createDisposableDatabase('relative_invites');
    process.env.DB_NAME = isolated.dbName;
    const module = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = module.createNestApplication(); await app.init(); await app.listen(0, '127.0.0.1'); url = await app.getUrl();
    db = app.get(DatabaseService); service = app.get(RelativeInvitationsService);
    await assertDatabaseIsolation(db, isolated.dbName);
    branch = (await one<{ id: string }>("INSERT INTO branches(code,name_nepali,name_english) VALUES('REL_A','काल्पनिक','Fictional') RETURNING id")).id;
  });
  afterEach(() => { process.env.RELATIVE_INVITES_ENABLED = 'true'; });
  afterAll(async () => { delete process.env.RELATIVE_INVITES_ENABLED; if (app) await app.close(); if (isolated) await isolated.drop(); });

  it('the yes holds the tree before any row, so a change of the tree at the same moment makes no circle', async () => {
    const { hari, sitaPerson } = await family();
    const issued = await service.issue(hari, { personId: sitaPerson });
    const sita = await account({ name: 'Sita Newcomer' });
    await service.answer(sita, { token: tokenOf(issued), isMe: true });
    expect(await duringTreeChange(db, 'SELECT 1 FROM persons WHERE id=$1 FOR UPDATE', [sitaPerson],
      () => service.confirm(hari, issued.id, { isThem: true }))).toEqual({ status: 'JOINED' });
  });

  it('goes from link to question to yes: only the yes joins, with member access and nothing more', async () => {
    const { hari, sitaPerson } = await family();
    const issued = await service.issue(hari, { personId: sitaPerson });
    const token = tokenOf(issued);
    expect(token).toMatch(/^[A-Za-z0-9_-]{43}$/);
    expect(issued.nameEn).toBe('Sita Fictional');
    expect(JSON.stringify(await one('SELECT * FROM relative_invitations WHERE id=$1', [issued.id]))).not.toContain(token);

    const sita = await account({ name: 'Sita Newcomer' });
    expect(await service.open(sita, { token })).toEqual({
      person: { nameNe: 'सीता काल्पनिक', nameEn: 'Sita Fictional' }, inviter: { nameNe: 'हरि काल्पनिक', nameEn: 'Hari Fictional', photo: null },
    });
    expect(await statusOf(issued.id)).toBe('OPEN');
    expect(await service.progressOf(sita)).toBeNull();

    expect((await service.answer(sita, { token, isMe: true })).status).toBe('WAITING');
    expect((await service.answer(sita, { token, isMe: true })).status).toBe('WAITING'); // double tap
    expect(await linkedPerson(sita.id)).toBeNull();
    expect((await service.progressOf(sita))?.status).toBe('WAITING');

    const mine = await service.mine(hari);
    expect(mine.relatives).toMatchObject([{ personId: sitaPerson, relation: 'CHILD', invitation: { id: issued.id, status: 'WAITING' } }]);
    expect(mine.replies).toMatchObject([{ id: issued.id, nameEn: 'Sita Fictional', account: { name: 'Sita Newcomer', contact: 's…@e…test' } }]);
    expect(JSON.stringify(mine)).not.toContain(sita.email);

    expect(await service.confirm(hari, issued.id, { isThem: true })).toEqual({ status: 'JOINED' });
    expect(await service.confirm(hari, issued.id, { isThem: true })).toEqual({ status: 'JOINED' }); // double tap
    expect(await linkedPerson(sita.id)).toBe(sitaPerson);
    expect((await db.query('SELECT role FROM user_roles WHERE user_id=$1 ORDER BY role', [sita.id])).rows.map(r => r.role)).toEqual(['REGISTERED_USER', 'VERIFIED_MEMBER']);
    expect((await db.query("SELECT via,status FROM profile_claims WHERE target_person_id=$1", [sitaPerson])).rows).toEqual([{ via: 'invitation', status: 'APPROVED' }]);
    expect((await service.progressOf(sita))?.status).toBe('JOINED');
    expect((await service.mine(hari)).relatives).toEqual([]);
    const audit = JSON.stringify((await db.query("SELECT * FROM audit_outbox WHERE entity_id=$1", [issued.id])).rows);
    expect(audit).not.toContain(token); expect(audit).not.toContain(sita.email);
  });

  it('lists no relative to a stranger or to an unconfirmed newcomer', async () => {
    await family();
    for (const who of [await account({ profile: false }), await account({ name: 'Sita Newcomer' })]) {
      expect(await service.mine(who)).toEqual({ relatives: [], replies: [] });
    }
  });

  it('tells the one who waits that the invitation ran out, and names nobody', async () => {
    const { hari, sitaPerson } = await family();
    const issued = await service.issue(hari, { personId: sitaPerson });
    const sita = await account({ name: 'Sita Newcomer' });
    await service.answer(sita, { token: tokenOf(issued), isMe: true });
    await db.query("UPDATE relative_invitations SET created_at=NOW()-INTERVAL '15 days',expires_at=NOW()-INTERVAL '1 second' WHERE id=$1", [issued.id]);
    expect(await service.progressOf(sita)).toEqual({ status: 'EXPIRED' });
    // Taken back by the inviter is not the same thing.
    await db.query("UPDATE relative_invitations SET status='CANCELLED',decided_at=NOW() WHERE id=$1", [issued.id]);
    expect(await service.progressOf(sita)).toEqual({ status: 'CLOSED' });
  });

  it('a forwarded link never lets a stranger in: the inviter says no and the stranger has seen two names only', async () => {
    const { hari, sitaPerson } = await family();
    const issued = await service.issue(hari, { personId: sitaPerson });
    const stranger = await account({ name: 'Wrong Person' });
    await service.answer(stranger, { token: tokenOf(issued), isMe: true });
    expect(await service.confirm(hari, issued.id, { isThem: false })).toEqual({ status: 'DECLINED' });
    expect(await linkedPerson(stranger.id)).toBeNull();
    expect((await db.query("SELECT 1 FROM user_roles WHERE user_id=$1 AND role='VERIFIED_MEMBER'", [stranger.id])).rows).toEqual([]);
    expect(await service.progressOf(stranger)).toEqual({ status: 'DECLINED' });
    await expect(service.open(stranger, { token: tokenOf(issued) })).rejects.toMatchObject(KIND);
    await expect(service.confirm(hari, issued.id, { isThem: true })).rejects.toMatchObject({ status: 409 });
    // Sita can still be invited again.
    expect((await service.mine(hari)).relatives[0]).not.toHaveProperty('invitation');
    await service.issue(hari, { personId: sitaPerson });
  });

  it('"This is not me" leaves the link for the right person', async () => {
    const { hari, sitaPerson } = await family();
    const issued = await service.issue(hari, { personId: sitaPerson });
    expect(await service.answer(await account(), { token: tokenOf(issued), isMe: false })).toEqual({ status: 'CLOSED' });
    expect(await statusOf(issued.id)).toBe('OPEN');
    expect((await service.answer(await account(), { token: tokenOf(issued), isMe: true })).status).toBe('WAITING');
  });

  it('two people opening one link: one asks, the other gets the kind answer', async () => {
    const { hari, sitaPerson } = await family();
    const issued = await service.issue(hari, { personId: sitaPerson });
    const people = [await account(), await account()];
    const results = await Promise.allSettled(people.map(p => service.answer(p, { token: tokenOf(issued), isMe: true })));
    expect(results.filter(r => r.status === 'fulfilled')).toHaveLength(1);
    expect((results.find(r => r.status === 'rejected') as PromiseRejectedResult).reason).toMatchObject(KIND);
  });

  it('gives one kind answer for unknown, malformed, used, expired, cancelled and replaced links', async () => {
    const { hari, sitaPerson } = await family();
    const guest = await account();
    const answers: string[] = [];
    const refused = async (token: unknown) => {
      const error = await service.open(guest, { token }).catch(e => e);
      expect(error).toMatchObject(KIND); answers.push(JSON.stringify(error.getResponse()));
      await expect(service.answer(guest, { token, isMe: true })).rejects.toMatchObject(KIND);
    };
    await refused('A'.repeat(43)); await refused('short'); await refused(7);
    const replaced = await service.issue(hari, { personId: sitaPerson });
    const cancelled = await service.issue(hari, { personId: sitaPerson });
    expect(await statusOf(replaced.id)).toBe('REPLACED');
    await refused(tokenOf(replaced));
    await service.cancel(hari, cancelled.id); await service.cancel(hari, cancelled.id);
    await refused(tokenOf(cancelled));
    const old = await service.issue(hari, { personId: sitaPerson });
    await db.query("UPDATE relative_invitations SET created_at=NOW()-INTERVAL '8 days',expires_at=NOW()-INTERVAL '1 second' WHERE id=$1", [old.id]);
    await refused(tokenOf(old));
    const used = await service.issue(hari, { personId: sitaPerson });
    await service.answer(await account(), { token: tokenOf(used), isMe: true });
    await refused(tokenOf(used));
    expect(new Set(answers).size).toBe(1);
    expect(answers[0]).not.toContain('Sita');
  });

  it('lives 7 days', async () => {
    const { hari, sitaPerson } = await family();
    const issued = await service.issue(hari, { personId: sitaPerson });
    expect(new Date(issued.expiresAt).getTime() - new Date(issued.createdAt).getTime()).toBe(7 * 86_400_000);
  });

  it('lets a member invite a parent, child, current spouse or sibling by verified links, and nobody else', async () => {
    const me = await person({ en: 'Hari Fictional' }), mother = await person({ en: 'Mother Fictional' }), child = await person(), wife = await person(), sister = await person();
    const formerWife = await person(), unproven = await person(), cousin = await person(), uncle = await person(), grandmother = await person(), stranger = await person(), doubtful = await person();
    await parentOf(mother, me); await parentOf(me, child); await married(wife, me); await parentOf(mother, sister); await married(me, formerWife, 'DIVORCED');
    await parentOf(me, unproven, 'UNVERIFIED'); await married(me, doubtful, 'CURRENT', 'UNVERIFIED');
    await parentOf(grandmother, mother); await parentOf(grandmother, uncle); await parentOf(uncle, cousin);
    const hari = await account({ personId: me });
    const relations = Object.fromEntries((await service.mine(hari)).relatives.map(r => [r.personId, r.relation]));
    expect(relations).toEqual({ [mother]: 'PARENT', [child]: 'CHILD', [wife]: 'SPOUSE', [sister]: 'SIBLING' });
    for (const id of Object.keys(relations)) await service.issue(hari, { personId: id });
    // Not close, not verified, oneself, hidden or missing: the same words.
    const refusals = new Set<string>();
    for (const id of [formerWife, unproven, doubtful, cousin, uncle, grandmother, stranger, me, randomUUID()]) {
      const error = await service.issue(hari, { personId: id }).catch(e => e);
      expect(error).toMatchObject(NOT_ALLOWED); refusals.add(JSON.stringify(error.getResponse()));
    }
    expect(refusals.size).toBe(1);
  });

  it('does not invite the dead, the joined, the archived, those with an open claim, or children', async () => {
    const parent = await person(), hari = await account({ personId: parent });
    const today = new Date(), child = `${today.getUTCFullYear() - 10}-01-01`;
    const ids = {
      dead: await person({}, { living_status: 'DECEASED' }), archived: await person({}, { is_archived: true }),
      protectedMinor: await person({}, { is_minor_protected: true }), young: await person({}, { birth_date_ad: child }), youngBs: await person({}, { birth_year_bs: 2073 }),
      claimed: await person(), open: await person(), undated: await person(), adult: await person({}, { birth_date_ad: '1990-01-01' }),
    };
    for (const id of Object.values(ids)) await parentOf(parent, id);
    await account({ personId: ids.claimed });
    await db.query("INSERT INTO profile_claims(target_person_id,claimant_user_id,status,relationship_description) VALUES($1,$2,'PENDING_TIER1','Fictional')", [ids.open, (await account()).id]);
    expect((await service.mine(hari)).relatives.map(r => r.personId).sort()).toEqual([ids.undated, ids.adult].sort());
    for (const key of ['dead', 'protectedMinor', 'young', 'youngBs', 'claimed', 'open'] as const) {
      const error = await service.issue(hari, { personId: ids[key] }).catch(e => e);
      expect([404, 409]).toContain(error.status);
    }
    await expect(service.issue(hari, { personId: ids.archived })).rejects.toMatchObject(NOT_ALLOWED);
    expect(await one('SELECT count(*)::int AS n FROM relative_invitations WHERE inviter_user_id=$1', [hari.id])).toEqual({ n: 0 });
  });

  it('needs a verified, linked, adult member', async () => {
    const { sitaPerson } = await family();
    await expect(service.issue(await account(), { personId: sitaPerson })).rejects.toMatchObject({ status: 403 });
    const second = await person(); await parentOf(second, sitaPerson);
    const inviter = await account({ personId: second });
    await db.query('UPDATE persons SET is_minor_protected=TRUE WHERE id=$1', [second]);
    await expect(service.issue(inviter, { personId: sitaPerson })).rejects.toMatchObject({ status: 403 });
    await db.query('UPDATE persons SET is_minor_protected=FALSE WHERE id=$1', [second]);
    await db.query('UPDATE user_accounts SET is_suspended=TRUE WHERE id=$1', [inviter.id]);
    await expect(service.issue(inviter, { personId: sitaPerson })).rejects.toMatchObject({ status: 403 });
  });

  it('keeps at most 10 open and 20 new ones a day, and a new link for one person replaces the old one even when tapped twice', async () => {
    const parent = await person(), hari = await account({ personId: parent });
    const children: string[] = [];
    for (let i = 0; i < 11; i++) { children.push(await person()); await parentOf(parent, children[i]); }
    for (const id of children.slice(0, 10)) await service.issue(hari, { personId: id });
    await expect(service.issue(hari, { personId: children[10] })).rejects.toMatchObject({ response: { errorCode: 'RELATIVE_INVITE_LIMIT' } });
    const [a, b] = await Promise.all([service.issue(hari, { personId: children[0] }), service.issue(hari, { personId: children[0] })]);
    expect([await statusOf(a.id), await statusOf(b.id)].sort()).toEqual(['OPEN', 'REPLACED']);
    for (let i = 0; i < 8; i++) await service.issue(hari, { personId: children[0] });
    await expect(service.issue(hari, { personId: children[0] })).rejects.toMatchObject({ status: 429, response: { errorCode: 'RELATIVE_INVITE_DAILY_LIMIT' } });
  });

  it('checks the inviter again at the yes: a lost family link, role or account joins nobody', async () => {
    const spoil: Array<(f: Awaited<ReturnType<typeof family>>) => Promise<unknown>> = [
      f => db.query('DELETE FROM parent_links WHERE parent_id=$1', [f.hariPerson]),
      f => db.query("UPDATE parent_links SET confidence='UNVERIFIED' WHERE parent_id=$1", [f.hariPerson]),
      f => db.query('UPDATE user_accounts SET is_suspended=TRUE WHERE id=$1', [f.hari.id]),
      f => db.query('DELETE FROM user_roles WHERE user_id=$1', [f.hari.id]),
      f => db.query('UPDATE persons SET is_minor_protected=TRUE WHERE id=$1', [f.sitaPerson]),
      f => db.query("UPDATE persons SET living_status='DECEASED' WHERE id=$1", [f.sitaPerson]),
    ];
    for (const change of spoil) {
      const f = await family(), sita = await account();
      const issued = await service.issue(f.hari, { personId: f.sitaPerson });
      await service.answer(sita, { token: tokenOf(issued), isMe: true });
      await change(f);
      await expect(service.confirm(f.hari, issued.id, { isThem: true })).rejects.toBeDefined();
      expect(await linkedPerson(sita.id)).toBeNull();
      // A link sent earlier stops opening too.
    }
    const f = await family(), issued = await service.issue(f.hari, { personId: f.sitaPerson });
    await db.query('DELETE FROM parent_links WHERE parent_id=$1', [f.hariPerson]);
    await expect(service.open(await account(), { token: tokenOf(issued) })).rejects.toMatchObject(KIND);
  });

  it('checks the newcomer again at the yes, and only the inviter can answer', async () => {
    const f = await family(), sita = await account(), other = await family();
    const issued = await service.issue(f.hari, { personId: f.sitaPerson });
    await service.answer(sita, { token: tokenOf(issued), isMe: true });
    await expect(service.confirm(other.hari, issued.id, { isThem: true })).rejects.toMatchObject({ status: 404 });
    await expect(service.confirm(sita, issued.id, { isThem: true })).rejects.toMatchObject({ status: 404 });
    await expect(service.cancel(other.hari, issued.id)).rejects.toMatchObject({ status: 404 });
    await db.query('UPDATE user_accounts SET is_suspended=TRUE WHERE id=$1', [sita.id]);
    await expect(service.confirm(f.hari, issued.id, { isThem: true })).rejects.toMatchObject({ status: 409 });
    await db.query('UPDATE user_accounts SET is_suspended=FALSE, person_id=$2 WHERE id=$1', [sita.id, await person()]);
    await expect(service.confirm(f.hari, issued.id, { isThem: true })).rejects.toMatchObject({ status: 409 });
    expect((await one<{ is_claimed: boolean }>('SELECT is_claimed FROM persons WHERE id=$1', [f.sitaPerson])).is_claimed).toBe(false);
  });

  it('joins one account when two relatives say yes at once to two different people', async () => {
    const f = await family(), motherPerson = await person(); await parentOf(motherPerson, f.sitaPerson);
    const mother = await account({ personId: motherPerson }), a = await account(), b = await account();
    const one1 = await service.issue(f.hari, { personId: f.sitaPerson }), two = await service.issue(mother, { personId: f.sitaPerson });
    await service.answer(a, { token: tokenOf(one1), isMe: true }); await service.answer(b, { token: tokenOf(two), isMe: true });
    const results = await Promise.allSettled([service.confirm(f.hari, one1.id, { isThem: true }), service.confirm(mother, two.id, { isThem: true })]);
    expect(results.filter(r => r.status === 'fulfilled')).toHaveLength(1);
    expect((await one<{ n: number }>('SELECT count(*)::int AS n FROM user_accounts WHERE person_id=$1', [f.sitaPerson])).n).toBe(1);
    const loser = results[0].status === 'rejected' ? a : b;
    expect((await db.query("SELECT 1 FROM user_roles WHERE user_id=$1 AND role='VERIFIED_MEMBER'", [loser.id])).rows).toEqual([]);
  });

  it('asks the newcomer for their own details first, and tells a member nothing about somebody else’s link', async () => {
    const f = await family(), issued = await service.issue(f.hari, { personId: f.sitaPerson });
    const unfinished = await account({ profile: false });
    await expect(service.answer(unfinished, { token: tokenOf(issued), isMe: true })).rejects.toMatchObject({ response: { errorCode: 'PROFILE_NEEDED' } });
    const memberAnswer = async (token: string) => JSON.stringify((await service.open(f.hari, { token }).catch(e => e)).getResponse());
    expect(await memberAnswer(tokenOf(issued))).toBe(await memberAnswer('B'.repeat(43)));
    expect(await statusOf(issued.id)).toBe('OPEN');
  });

  it('a newcomer who opens a second link, or stops waiting, leaves the first one', async () => {
    const f = await family(), g = await family(), sita = await account();
    const first = await service.issue(f.hari, { personId: f.sitaPerson }), second = await service.issue(g.hari, { personId: g.sitaPerson });
    await service.answer(sita, { token: tokenOf(first), isMe: true });
    await service.answer(sita, { token: tokenOf(second), isMe: true });
    expect([await statusOf(first.id), await statusOf(second.id)]).toEqual(['WITHDRAWN', 'WAITING']);
    await expect(service.confirm(f.hari, first.id, { isThem: true })).rejects.toMatchObject({ status: 409 });
    await service.withdraw(sita);
    expect(await statusOf(second.id)).toBe('WITHDRAWN');
    expect(await service.progressOf(sita)).toBeNull();
  });

  it('changes nothing when the audit record cannot be written', async () => {
    const f = await family(), sita = await account(), issued = await service.issue(f.hari, { personId: f.sitaPerson });
    await service.answer(sita, { token: tokenOf(issued), isMe: true });
    const spy = jest.spyOn(app.get(AuditOutboxRepository), 'recordAuditIntent').mockRejectedValueOnce(new Error('Fictional audit outage'));
    try { await expect(service.confirm(f.hari, issued.id, { isThem: true })).rejects.toThrow('Fictional audit outage'); } finally { spy.mockRestore(); }
    expect(await linkedPerson(sita.id)).toBeNull(); expect(await statusOf(issued.id)).toBe('WAITING');
    expect((await db.query('SELECT 1 FROM profile_claims WHERE target_person_id=$1', [f.sitaPerson])).rows).toEqual([]);
  });

  it('tells the inviter, then the newcomer, and gives the other close family one quiet line with names', async () => {
    const f = await family(), motherPerson = await person({ en: 'Maya Fictional' }), brotherPerson = await person();
    await parentOf(motherPerson, f.sitaPerson); await parentOf(f.hariPerson, brotherPerson);
    const mother = await account({ personId: motherPerson }), brother = await account({ personId: brotherPerson }), sita = await account({ name: 'Sita Newcomer' });
    const issued = await service.issue(f.hari, { personId: f.sitaPerson });
    const run = async (action: string) => {
      const record = await one<{ id: string }>('SELECT * FROM audit_outbox WHERE entity_id=$1 AND action=$2', [issued.id, action]);
      return (await app.get(NotificationDispatcherService).processRecord(record)).map(r => r.recipientUserId);
    };
    expect(await run('RELATIVE_INVITE_ISSUED')).toEqual([]);
    await service.answer(sita, { token: tokenOf(issued), isMe: true });
    expect(new Set(await run('RELATIVE_INVITE_TO_CONFIRM'))).toEqual(new Set([f.hari.id]));
    await service.confirm(f.hari, issued.id, { isThem: true });
    expect(new Set(await run('RELATIVE_INVITE_CONFIRMED'))).toEqual(new Set([sita.id]));
    expect(await run('RELATIVE_JOINED')).toEqual([]); // no phone notification
    const inbox = app.get(NotificationInboxService);
    const joined = (await inbox.list(mother.id)).items.filter(i => i.action === 'RELATIVE_JOINED');
    expect(joined).toMatchObject([{ messageEn: 'Sita Fictional joined the family. Invited by Hari Fictional.', personId: f.sitaPerson }]);
    // The brother is told too, by name because they see each other in the family.
    expect((await inbox.list(brother.id)).items.filter(i => i.action === 'RELATIVE_JOINED')).toMatchObject([{ messageEn: 'Sita Fictional joined the family. Invited by Hari Fictional.', personId: f.sitaPerson }]);
    for (const nobody of [f.hari, sita]) expect((await inbox.list(nobody.id)).items.filter(i => i.action === 'RELATIVE_JOINED')).toEqual([]);
    const stored = JSON.stringify((await db.query('SELECT * FROM notification_inbox')).rows) + JSON.stringify((await db.query('SELECT * FROM notification_dispatches')).rows);
    expect(stored).not.toContain('Sita'); expect(stored).not.toContain(tokenOf(issued));

    // "Not right?" is the existing report, and an upheld one undoes the join.
    const dispute = await app.get(MemberDisputesService).submit(f.sitaPerson, mother, { submissionKey: randomUUID(), reason: 'Fictional: this is not her' });
    const admin = await account({ role: Role.SUPER_ADMIN });
    await app.get(ClaimsService).resolveDispute(dispute.id, admin, { decision: 'RESOLVED', notes: 'Fictional check' } as never);
    expect(await linkedPerson(sita.id)).toBeNull();
    expect((await db.query("SELECT 1 FROM user_roles WHERE user_id=$1 AND role='VERIFIED_MEMBER'", [sita.id])).rows).toEqual([]);
    expect(await statusOf(issued.id)).toBe('UNDONE');
    expect((await inbox.list(mother.id)).items.find(i => i.action === 'RELATIVE_JOINED')).not.toHaveProperty('personId');
  });

  it('shows a super administrator every invitation and who confirmed, and lets an independent one undo a join', async () => {
    const f = await family(), sita = await account({ name: 'Sita Newcomer' }), admin = await account({ role: Role.SUPER_ADMIN });
    const issued = await service.issue(f.hari, { personId: f.sitaPerson });
    await service.answer(sita, { token: tokenOf(issued), isMe: true });
    await expect(service.undo(admin, issued.id, { reason: 'Too early' })).rejects.toMatchObject({ status: 409 });
    await service.confirm(f.hari, issued.id, { isThem: true });
    const row = (await service.adminList(admin)).items.find(i => i.id === issued.id);
    expect(row).toMatchObject({ status: 'JOINED', canUndo: true, person: { nameEn: 'Sita Fictional' }, inviter: { userId: f.hari.id, nameEn: 'Hari Fictional' }, account: { name: 'Sita Newcomer', contact: 's…@e…test' } });
    expect(JSON.stringify(row)).not.toContain(tokenOf(issued));
    for (const other of [f.hari, sita, await account({ role: Role.BRANCH_ADMIN })]) {
      await expect(service.adminList(other)).rejects.toMatchObject({ status: 403 });
      await expect(service.undo(other, issued.id, { reason: 'No' })).rejects.toMatchObject({ status: 403 });
    }
    // Close family, even as administrator, may not.
    const uncleAdmin = await account({ role: Role.SUPER_ADMIN }), siblingPerson = await person();
    await parentOf(f.hariPerson, siblingPerson); await db.query('UPDATE user_accounts SET person_id=$1 WHERE id=$2', [siblingPerson, uncleAdmin.id]);
    await expect(service.undo(uncleAdmin, issued.id, { reason: 'Family' })).rejects.toMatchObject({ status: 403 });
    await expect(service.undo(admin, issued.id, {})).rejects.toMatchObject({ status: 400 });

    await Promise.all([service.undo(admin, issued.id, { reason: 'Wrong person joined' }), service.undo(admin, issued.id, { reason: 'Wrong person joined' })]);
    expect(await linkedPerson(sita.id)).toBeNull();
    expect(await one('SELECT is_claimed,claimed_user_id FROM persons WHERE id=$1', [f.sitaPerson])).toEqual({ is_claimed: false, claimed_user_id: null });
    expect((await db.query("SELECT 1 FROM user_roles WHERE user_id=$1 AND role='VERIFIED_MEMBER'", [sita.id])).rows).toEqual([]);
    expect((await db.query('SELECT status FROM profile_claims WHERE target_person_id=$1', [f.sitaPerson])).rows).toEqual([{ status: 'SUPERSEDED' }]);
    expect((await service.adminList(admin)).items.find(i => i.id === issued.id)).toMatchObject({ status: 'UNDONE', canUndo: false });
    expect((await db.query("SELECT 1 FROM audit_outbox WHERE entity_id=$1 AND action='RELATIVE_INVITE_UNDONE'", [issued.id])).rows).toHaveLength(1);
    // The right person can now be invited.
    expect((await service.mine(f.hari)).relatives.map(r => r.personId)).toContain(f.sitaPerson);
  });

  it('works over HTTP with the token in the body only, is never cached or logged, and does not exist while switched off', async () => {
    const logged: string[] = [];
    const spies = (['log', 'warn', 'error', 'debug', 'verbose'] as const).map(level => jest.spyOn(Logger.prototype, level).mockImplementation((...args) => { logged.push(JSON.stringify(args)); }));
    const f = await family(), sita = await account();
    const call = (method: string, path: string, token?: string, body?: unknown) => fetch(url + path, { method,
      headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) }, ...(body ? { body: JSON.stringify(body) } : {}) });
    expect((await call('GET', '/relative-invitations')).status).toBe(401);
    const made = await call('POST', '/relative-invitations', f.hari.token, { personId: f.sitaPerson });
    expect(made.status).toBe(201); expect(made.headers.get('cache-control')).toBe('private, no-store');
    const issued = await made.json() as RelativeInvitationIssuedDto, token = tokenOf(issued);
    expect((await call('POST', '/relative-invitations/open', undefined, { token })).status).toBe(401);
    expect((await call('GET', `/relative-invitations/open?token=${token}`, sita.token)).status).toBe(404);
    expect((await call('POST', '/relative-invitations/open', sita.token, { token, extra: 1 })).status).toBe(400);
    expect((await call('POST', '/relative-invitations/open', sita.token, { token })).status).toBe(200);
    expect((await call('POST', '/relative-invitations/answer', sita.token, { token, isMe: true })).status).toBe(200);
    // Waiting opens nothing.
    expect((await call('GET', `/genealogy/persons/${f.sitaPerson}`, sita.token)).status).not.toBe(200);
    process.env.RELATIVE_INVITES_ENABLED = 'false';
    for (const [method, path] of [['GET', ''], ['POST', ''], ['POST', '/open'], ['POST', '/answer'], ['GET', '/progress'], ['POST', '/withdraw'], ['POST', `/${issued.id}/confirm`], ['POST', `/${issued.id}/cancel`]]) {
      expect((await call(method, `/relative-invitations${path}`, f.hari.token, method === 'POST' ? { isThem: true } : undefined)).status).toBe(404);
    }
    // Admin list stays reachable while the switch is off, so existing joins can still be inspected and undone.
    const adminToken = (await account({ role: Role.SUPER_ADMIN })).token;
    expect((await call('GET', '/admin/relative-invitations', adminToken)).status).toBe(200);
    expect((await call('GET', '/admin/relative-invitations', f.hari.token)).status).toBe(403);
    expect(await statusOf(issued.id)).toBe('WAITING');
    spies.forEach(spy => spy.mockRestore());
    expect(logged.join('\n')).not.toContain(token);
  });
});
