import { freezeDate, yearsBefore } from './helpers/date-fixture';
import { Test } from '@nestjs/testing';
import { INestApplication, ValidationPipe } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import { createHash, randomUUID } from 'crypto';
import { QrJoinCodeDto, Role } from '@kashyap/contracts';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { SessionRepository } from '../src/database/repositories/session.repository';
import { UserRepository } from '../src/database/repositories/user.repository';
import { getJwtSecret, JWT_ALGORITHM, JWT_AUDIENCE, JWT_ISSUER } from '../src/modules/auth/auth.constants';
import { AuthenticatedUser } from '../src/modules/auth/decorators/current-user.decorator';
import { CaptureEmailProvider, EmailProvider } from '../src/modules/auth/email/email-provider';
import { ClaimsService } from '../src/modules/claims/claims.service';
import { QrJoinService } from '../src/modules/claims/qr-join.service';
import { QrJoinedService } from '../src/modules/claims/qr-joined.service';
import { NotificationInboxService } from '../src/modules/notifications/notification-inbox.service';
import { ProfileService } from '../src/modules/profile/profile.service';
import { RedisService } from '../src/redis/redis.service';
import { AccessInvitesService } from '../src/modules/auth/access-invites/access-invites.service';
import { FamilyAddService } from '../src/modules/change-requests/family-add.service';
import { RelativeInvitationsService } from '../src/modules/claims/relative-invitations.service';
import { standings } from '../src/modules/cultural-rules/cultural-people';
import { FamilyCodesService } from '../src/modules/genealogy/family-codes.service';
import { GuardianService } from '../src/modules/genealogy/guardian.service';
import { LinkService } from '../src/modules/genealogy/link.service';
import { NewcomersService } from '../src/modules/newcomers/newcomers.service';
import { laterThrough } from '../src/database/repositories/later-joins';
import { qrJoinEnabled } from '../src/platform/config/qr-join';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';
import { duringTreeChange } from './helpers/tree-change';

type Account = AuthenticatedUser & { token: string; email: string };
const GONE = { status: 404, response: { errorCode: 'QR_CODE_UNAVAILABLE' } };
// Session expiry is checked by PostgreSQL's real clock, even when an age-policy test freezes Date.
const sessionClock = Date.now.bind(Date);
const FROM = { ip: '127.0.0.1', userAgent: 'test-phone' };

describe('QR-JOIN: a relative shows a code, both phones show one number, and the person beside them is in', () => {
  let app: INestApplication, isolated: DisposableDatabase, db: DatabaseService, service: QrJoinService, after: QrJoinedService, url: string;
  let branch: string;
  const capture = new CaptureEmailProvider();

  const one = async <T = Record<string, unknown>>(sql: string, params: unknown[] = []) => (await db.query(sql, params)).rows[0] as T;
  async function person(name: string, columns: Record<string, unknown> = {}): Promise<string> {
    const keys = ['branch_id', ...Object.keys(columns)], values = [branch, ...Object.values(columns)];
    const { id } = await one<{ id: string }>(`INSERT INTO persons(${keys.join(',')}) VALUES(${keys.map((_, i) => `$${i + 1}`).join(',')}) RETURNING id`, values);
    await db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'en',$2,'Fictional',$3,TRUE)", [id, name, `${name} Fictional`]);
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
    const session = await app.get(SessionRepository).createSession({ userId: user.id, refreshTokenHash: randomUUID(), devicePlatform: 'web', expiresAt: new Date(sessionClock() + 3600000) });
    const token = app.get(JwtService).sign({ sub: user.id, sid: session.id, tokenType: 'access' },
      { secret: getJwtSecret(), issuer: JWT_ISSUER, audience: JWT_AUDIENCE, algorithm: JWT_ALGORITHM, expiresIn: '15m' });
    return { id: user.id, email, token, personId: options.personId, roles: [role], roleAssignments: [{ role, branchId: branch }], branchIds: [branch], sessionId: session.id, phoneNumber: phone } as unknown as Account;
  }
  const parentOf = (parent: string, child: string) =>
    db.query("INSERT INTO parent_links(parent_id,child_id,parent_type,confidence) VALUES($1,$2,'BIOLOGICAL','VERIFIED')", [parent, child]);

  /** Sita, joined, beside her parent Hari who is in the tree and has not joined. */
  async function family(columns: Record<string, unknown> = {}) {
    const hari = await person('Hari', columns);
    const sitaPerson = await person('Sita');
    await parentOf(hari, sitaPerson);
    const sita = await account({ personId: sitaPerson, name: 'Sita Fictional' });
    return { sita, sitaPerson, hari };
  }
  const tokenOf = (code: QrJoinCodeDto) => code.link.split('#')[1];
  const show = async (who: Account, personId: string) => { const code = await service.show(who, { personId }); return { ...code, token: tokenOf(code) }; };
  type Shown = Awaited<ReturnType<typeof show>>;
  const ask = (token: string) => service.ask({ token, ofAge: true });
  const yes = async (who: Account, id: string) => service.answer(who, id, { matches: true, matchNumber: (await service.status(who, id)).waiting!.matchNumber });
  /** Everything: scanned, both numbers looked at, joined and signed in. */
  const join = async (who: Account, code: Shown) => {
    const { requestToken } = await ask(code.token);
    await yes(who, code.id);
    const done = await service.finish({ requestToken }, FROM);
    if (done.status !== 'JOINED') throw new Error('not joined');
    return done.session!;
  };
  const daysAgo = (id: string, days: number) => db.query("UPDATE qr_join_codes SET used_at=used_at-make_interval(days=>$2::int), requested_at=requested_at-make_interval(days=>$2::int) WHERE id=$1", [id, days]);
  /** The newcomer as an actor for calling services directly. */
  const actorOf = async (session: { user: { id: string } }, base: Account) => {
    const row = await one<{ id: string; person_id: string | null }>('SELECT s.id, u.person_id FROM user_sessions s JOIN user_accounts u ON u.id=s.user_id WHERE s.user_id=$1 LIMIT 1', [session.user.id]);
    return { ...base, id: session.user.id, sessionId: row.id, personId: row.person_id, roles: [Role.VERIFIED_MEMBER], roleAssignments: [{ role: Role.VERIFIED_MEMBER, branchId: branch }] } as unknown as Account;
  };
  const accountsMade = async () => (await one<{ n: number }>('SELECT count(*)::int AS n FROM user_accounts WHERE created_by_qr_at IS NOT NULL')).n;
  const http = async (method: string, path: string, body?: unknown, token?: string, headers: Record<string, string> = {}) => {
    const response = await fetch(url + path, { method, headers: { 'content-type': 'application/json', ...(token ? { authorization: `Bearer ${token}` } : {}), ...headers },
      ...(body === undefined ? {} : { body: JSON.stringify(body) }) });
    return { status: response.status, body: await response.json().catch(() => null) as any };
  };

  beforeAll(async () => {
    process.env.RELATIVE_INVITES_ENABLED = 'true';
    process.env.EMAIL_OTP_HASH_KEY = 'isolated-email-test-key-at-least-32-characters';
    process.env.ACCESS_INVITE_HASH_KEY = 'isolated-qr-invite-key-at-least-32-characters';
    isolated = await createDisposableDatabase('qr_join');
    process.env.DB_NAME = isolated.dbName;
    const module = await Test.createTestingModule({ imports: [AppModule] }).overrideProvider(EmailProvider).useValue(capture).compile();
    app = module.createNestApplication();
    app.useGlobalPipes(new ValidationPipe({ whitelist: true, transform: true, forbidNonWhitelisted: true }));
    await app.init(); await app.listen(0, '127.0.0.1'); url = await app.getUrl();
    db = app.get(DatabaseService); service = app.get(QrJoinService); after = app.get(QrJoinedService);
    await assertDatabaseIsolation(db, isolated.dbName);
    branch = (await one<{ id: string }>("INSERT INTO branches(code,name_nepali,name_english) VALUES('QR_A','काल्पनिक','Fictional') RETURNING id")).id;
  }, 60000);
  afterEach(() => { process.env.RELATIVE_INVITES_ENABLED = 'true'; delete process.env.QR_JOIN_ENABLED; });
  afterAll(async () => { delete process.env.RELATIVE_INVITES_ENABLED; if (app) await app.close(); if (isolated) await isolated.drop(); });

  // What a merge of two records does to a code, and what a change of the tree does to the person.
  const CODE_ROW = 'UPDATE qr_join_codes SET status=status WHERE id=$1';

  it('asking with a code holds the tree before the code, so a change of the tree makes no circle', async () => {
    const { sita, hari } = await family();
    const code = await show(sita, hari);
    await expect(duringTreeChange(db, CODE_ROW, [code.id], () => ask(code.token))).resolves.toHaveProperty('requestToken');
  });

  it('the inviter’s yes holds the tree before the code', async () => {
    const { sita, hari } = await family();
    const code = await show(sita, hari);
    await ask(code.token);
    await expect(duringTreeChange(db, CODE_ROW, [code.id], () => yes(sita, code.id))).resolves.toMatchObject({ status: 'MATCHED' });
  });

  it('the join holds the tree before the person', async () => {
    const { sita, hari } = await family();
    const code = await show(sita, hari);
    const { requestToken } = await ask(code.token);
    await yes(sita, code.id);
    await expect(duringTreeChange(db, 'SELECT 1 FROM persons WHERE id=$1 FOR UPDATE', [hari],
      () => service.finish({ requestToken }, FROM))).resolves.toMatchObject({ status: 'JOINED' });
  });

  it('signs a signed-out phone in as that person, with a member account like an invited one and no email or phone', async () => {
    const { sita, hari } = await family();
    const code = await service.show(sita, { personId: hari });
    expect(code.link).toMatch(/^kashyapfamily:\/\/qr#[A-Za-z0-9_-]{43}$/);
    expect(code.expiresInSeconds).toBe(300);
    const token = tokenOf(code);
    const stored = await one<{ token_hash: string; seconds: number }>('SELECT *, EXTRACT(EPOCH FROM expires_at-created_at)::int AS seconds FROM qr_join_codes WHERE id=$1', [code.id]);
    expect(stored.seconds).toBe(300);
    expect(stored.token_hash).toBe(createHash('sha256').update(token).digest('hex'));
    expect(JSON.stringify(stored)).not.toContain(token);

    const preview = await http('POST', '/qr-join/open', { token });
    expect(preview).toEqual({ status: 200, body: { person: { nameNe: null, nameEn: 'Hari Fictional' }, inviter: { nameNe: null, nameEn: 'Sita Fictional' }, minimumAge: 18 } });
    expect((await service.status(sita, code.id)).status).toBe('OPEN');

    // The scan makes nothing: it waits, with the same number on both phones.
    const before = await accountsMade();
    const asked = await http('POST', '/qr-join/ask', { token, ofAge: true });
    expect(asked).toEqual({ status: 200, body: { requestToken: expect.stringMatching(/^[A-Za-z0-9_-]{43}$/), matchNumber: expect.stringMatching(/^[1-9][0-9]{3}$/), expiresInSeconds: expect.any(Number) } });
    expect((await http('GET', `/qr-join/codes/${code.id}`, undefined, sita.token)).body).toEqual({ status: 'WAITING', waiting: { matchNumber: asked.body.matchNumber, account: null, secondsLeft: expect.any(Number) } });
    const requestToken = asked.body.requestToken;
    expect((await http('POST', '/qr-join/finish', { requestToken })).body).toEqual({ status: 'WAITING', secondsLeft: expect.any(Number) });
    expect(await accountsMade()).toBe(before);
    expect((await http('POST', `/qr-join/codes/${code.id}/answer`, { matches: true, matchNumber: asked.body.matchNumber }, sita.token)).body).toEqual({ status: 'MATCHED' });
    expect(await accountsMade()).toBe(before);

    const finished = await http('POST', '/qr-join/finish', { requestToken, deviceInfo: { platform: 'android', appVersion: '1.0.0' } });
    expect(finished).toMatchObject({ status: 200, body: { status: 'JOINED' } });
    const joined = { body: finished.body.session };
    expect(joined.body.user).toMatchObject({ personId: hari, isClaimed: true, roles: ['REGISTERED_USER', 'VERIFIED_MEMBER'], phoneNumber: '' });
    const me = await http('GET', '/profile/me', undefined, joined.body.accessToken);
    expect(me.status).toBe(200);
    expect(me.body.onboarding).toMatchObject({ required: false, completed: true, familyStatus: 'LINKED' });
    expect((await http('GET', '/qr-join/me', undefined, joined.body.accessToken)).body).toEqual({ needsEmail: true, emailWaiting: null, deletionAt: null, trialUntil: expect.any(String) });
    expect((await http('POST', '/auth/native/refresh', { refreshToken: joined.body.refreshToken })).status).toBe(200);

    const id = joined.body.user.id;
    expect(await one('SELECT phone_number, is_phone_verified, person_id FROM user_accounts WHERE id=$1', [id])).toEqual({ phone_number: null, is_phone_verified: false, person_id: hari });
    expect(await one('SELECT via, status FROM profile_claims WHERE claimant_user_id=$1', [id])).toEqual({ via: 'invitation', status: 'APPROVED' });
    expect((await service.status(sita, code.id))).toMatchObject({ status: 'JOINED', joined: { account: null } });
    const audit = JSON.stringify((await db.query('SELECT * FROM audit_outbox WHERE entity_id=$1 OR actor_id=$2', [code.id, id])).rows);
    expect(audit).toContain('QR_JOIN_ACCEPTED'); expect(audit).toContain('QR_JOIN_SHOWN'); expect(audit).not.toContain(token); expect(audit).not.toContain(requestToken); expect(audit).not.toContain(asked.body.matchNumber + '"');
    // Told in the app to the close family, the one who showed it included.
    expect((await db.query("SELECT recipient_user_id FROM notification_inbox WHERE action='RELATIVE_JOINED' AND recipient_user_id=$1", [sita.id])).rows).toHaveLength(1);
    const notice = (await app.get(NotificationInboxService).list(sita.id)).items.find((item: any) => item.action === 'RELATIVE_JOINED') as any;
    expect(notice).toMatchObject({ personId: hari, messageEn: 'Hari Fictional joined the family. Invited by Sita Fictional.' });
  });

  it('makes nothing when the inviter says no, when the number differs, or when only a photo of the code is used', async () => {
    const { sita, hari } = await family();
    const code = await show(sita, hari);
    const before = await accountsMade();
    // Somebody elsewhere was faster with a photo. The parent's own phone gets nothing, and the numbers differ.
    const thief = await ask(code.token);
    await expect(ask(code.token)).rejects.toMatchObject(GONE);
    await expect(service.finish({ requestToken: 'A'.repeat(43) }, FROM)).rejects.toMatchObject(GONE);
    const other = String((Number(thief.matchNumber) % 9000) + 1000);
    await expect(service.answer(sita, code.id, { matches: true, matchNumber: other })).rejects.toMatchObject({ response: { errorCode: 'QR_JOIN_CHANGED' } });
    const stranger = await family();
    await expect(service.answer(stranger.sita, code.id, { matches: true, matchNumber: thief.matchNumber })).rejects.toMatchObject({ status: 404 });
    expect(await service.answer(sita, code.id, { matches: false, matchNumber: thief.matchNumber })).toEqual({ status: 'REFUSED' });
    await expect(service.finish({ requestToken: thief.requestToken }, FROM)).rejects.toMatchObject(GONE);
    expect(await accountsMade()).toBe(before);
    expect((await db.query('SELECT 1 FROM persons WHERE id=$1 AND is_claimed', [hari])).rows).toHaveLength(0);
    // A yes after the code ran out is no yes, and neither is a finish.
    const late = await show(sita, hari); const slow = await ask(late.token);
    const over = () => db.query("UPDATE qr_join_codes SET created_at=NOW()-INTERVAL '6 minutes', expires_at=NOW()-INTERVAL '1 second' WHERE id=$1", [late.id]);
    await over();
    expect(await service.answer(sita, late.id, { matches: true, matchNumber: slow.matchNumber })).toEqual({ status: 'EXPIRED' });
    await expect(service.finish({ requestToken: slow.requestToken }, FROM)).rejects.toMatchObject(GONE);
    const third = await show(sita, hari); const again = await ask(third.token); await yes(sita, third.id);
    await db.query("UPDATE qr_join_codes SET created_at=NOW()-INTERVAL '6 minutes', expires_at=NOW()-INTERVAL '1 second' WHERE id=$1", [third.id]);
    await expect(service.finish({ requestToken: again.requestToken }, FROM)).rejects.toMatchObject(GONE);
    expect(await accountsMade()).toBe(before);
  });

  it('gives a first week without a say for others, which ends with time or with a second relative who is independent of the inviter', async () => {
    const f = await family();
    const code = await show(f.sita, f.hari);
    const parent = await actorOf(await join(f.sita, code), f.sita);
    const gita = await person('Gita'); await parentOf(f.hari, gita);
    const child = await person('Kavi', { birth_date_ad: '2020-01-01' }); await parentOf(f.hari, child);
    const TRIAL = { status: 403, response: { errorCode: 'QR_TRIAL' } };
    const refused = async () => {
      await expect(service.show(parent, { personId: gita })).rejects.toMatchObject(TRIAL);
      await expect(app.get(RelativeInvitationsService).issue(parent, { personId: gita })).rejects.toMatchObject(TRIAL);
      await expect(app.get(FamilyCodesService).create(parent)).rejects.toMatchObject(TRIAL);
      await expect(app.get(GuardianService).addGuardian(child, parent as any)).rejects.toMatchObject(TRIAL);
      await expect(app.get(AccessInvitesService).issue(parent, { channel: 'email', destination: `new-${randomUUID()}@example.test` })).rejects.toMatchObject(TRIAL);
      expect(await db.transaction((tx) => standings(tx, [parent.id]))).toEqual(new Map([[parent.id, expect.objectContaining({ ready: true, onTrial: true })]]));
    };
    await refused();

    // Gita was invited by the same Sita: one person could hold all three phones, so her word does not count.
    const gitaAccount = await account({ personId: gita, name: 'Gita Fictional' });
    await db.query(`INSERT INTO relative_invitations(target_person_id,inviter_user_id,inviter_person_id,relation,token_hash,status,expires_at,opened_by,opened_at,decided_by,decided_at,claim_id)
      SELECT $1,$2,$3,'SIBLING',md5(random()::text)||md5(random()::text),'JOINED',NOW()+INTERVAL '1 day',$4,NOW(),$2,NOW(),(SELECT claim_id FROM qr_join_codes WHERE id=$5)`, [gita, f.sita.id, f.sitaPerson, gitaAccount.id, code.id]);
    await expect(after.confirm(gitaAccount, code.id)).rejects.toMatchObject({ response: { errorCode: 'QR_JOIN_OTHER_RELATIVE' } });
    await expect(after.confirm(f.sita, code.id)).rejects.toMatchObject({ response: { errorCode: 'QR_JOIN_OTHER_RELATIVE' } });
    expect((await after.recent(gitaAccount)).joins[0]).toMatchObject({ id: code.id, canConfirm: false, confirmed: false });
    await expect(after.confirm((await family()).sita, code.id)).rejects.toMatchObject({ status: 404 });
    await refused();

    const mohan = await person('Mohan'); await parentOf(f.hari, mohan);
    const mohanAccount = await account({ personId: mohan, name: 'Mohan Fictional' });
    expect((await after.recent(mohanAccount)).joins).toEqual([expect.objectContaining({ id: code.id, mine: false, canConfirm: true, undoSecondsLeft: 0,
      person: { id: f.hari, nameNe: null, nameEn: 'Hari Fictional' }, inviter: { nameNe: null, nameEn: 'Sita Fictional' } })]);
    expect((await http('POST', `/qr-join/joins/${code.id}/confirm`, {}, mohanAccount.token)).body).toEqual({ confirmed: true });
    expect(await after.confirm(mohanAccount, code.id)).toEqual({ confirmed: true }); // double tap
    expect((await after.me(parent)).trialUntil).toBeNull();
    const other = await person('Rita'); await parentOf(f.hari, other);
    await expect(service.show(parent, { personId: other })).resolves.toHaveProperty('link');
    // A guardian's own age must be on record.
    await db.query("UPDATE persons SET birth_date_ad='1985-01-01' WHERE id=$1", [f.hari]);
    await expect(app.get(GuardianService).addGuardian(child, parent as any)).resolves.toMatchObject({ guardianAccountId: parent.id });

    // Or simply after seven days.
    const g = await family(); const second = await show(g.sita, g.hari);
    const waited = await actorOf(await join(g.sita, second), g.sita);
    const sibling = await person('Nima'); await parentOf(g.hari, sibling);
    await daysAgo(second.id, 6); await expect(service.show(waited, { personId: sibling })).rejects.toMatchObject(TRIAL);
    await daysAgo(second.id, 1); await expect(service.show(waited, { personId: sibling })).resolves.toHaveProperty('link');
  });

  it('never lets the inviter and a second phone of their own confirm each other, however long ago it was', async () => {
    const f = await family();
    const code = await show(f.sita, f.hari);
    const parent = await actorOf(await join(f.sita, code), f.sita);
    await daysAgo(code.id, 400);
    const add = app.get(FamilyAddService) as any;
    expect(await add.independent(db, f.sita.id, parent.id)).toBe(false);
    expect(await add.independent(db, parent.id, f.sita.id)).toBe(false);
    // Somebody else is a second opinion, but not in the first week.
    const mohan = await person('Mohan'); await parentOf(f.hari, mohan);
    const mohanAccount = await account({ personId: mohan });
    expect(await add.independent(db, mohanAccount.id, parent.id)).toBe(true);
    await daysAgo(code.id, -400);
    expect(await add.independent(db, mohanAccount.id, parent.id)).toBe(false);
    expect(await add.independent(db, parent.id, mohanAccount.id)).toBe(true);
  });

  it('lets only one of two phones that scan at once in', async () => {
    const { sita, hari } = await family();
    const { token, id } = await show(sita, hari);
    const before = await accountsMade();
    const both = await Promise.allSettled([ask(token), ask(token)]);
    expect(both.map((r) => r.status).sort()).toEqual(['fulfilled', 'rejected']);
    expect((both.find((r) => r.status === 'rejected') as PromiseRejectedResult).reason).toMatchObject(GONE);
    // And a double finish makes one account.
    const first = (both.find((r) => r.status === 'fulfilled') as PromiseFulfilledResult<{ requestToken: string }>).value;
    await yes(sita, id);
    const twice = await Promise.allSettled([1, 2].map(() => service.finish({ requestToken: first.requestToken }, FROM)));
    expect(twice.filter((r) => r.status === 'fulfilled').length).toBeLessThanOrEqual(1);
    await service.finish({ requestToken: first.requestToken }, FROM).catch(() => undefined);
    expect(await accountsMade()).toBe(before + 1);
  });

  it('gives one and the same answer for a used, expired, replaced, cancelled or unknown code', async () => {
    const answers = new Set<string>();
    const refused = async (token: string) => {
      for (const path of ['/qr-join/open', '/qr-join/ask']) {
        const answer = await http('POST', path, { token }, undefined, {});
        expect(answer.status).toBe(404);
        const { correlationId: _c, timestamp: _t, path: _p, ...rest } = answer.body;
        answers.add(JSON.stringify(rest));
      }
    };
    const before = async () => accountsMade();
    const used = await family(); const usedCode = await show(used.sita, used.hari); await join(used.sita, usedCode);
    const expired = await family(); const old = await show(expired.sita, expired.hari);
    await db.query("UPDATE qr_join_codes SET created_at=NOW()-INTERVAL '6 minutes', expires_at=NOW()-INTERVAL '1 second' WHERE id=$1", [old.id]);
    expect((await service.status(expired.sita, old.id)).status).toBe('EXPIRED');
    const replaced = await family(); const first = await show(replaced.sita, replaced.hari); await show(replaced.sita, replaced.hari);
    const cancelled = await family(); const gone = await show(cancelled.sita, cancelled.hari); await service.cancel(cancelled.sita, gone.id);
    const made = await before();
    for (const token of [usedCode.token, old.token, first.token, gone.token, 'A'.repeat(43), 'short']) await service.preview({ token }).then(() => { throw new Error('opened'); }, (e) => expect(e).toMatchObject(GONE));
    await refused(usedCode.token); await refused(old.token);
    expect(answers.size).toBe(1);
    for (const token of [first.token, gone.token, 'A'.repeat(43)]) await expect(ask(token)).rejects.toMatchObject(GONE);
    expect(await accountsMade()).toBe(made);
  });

  it('checks every rule again when the code is used', async () => {
    const cases: Array<[string, (f: Awaited<ReturnType<typeof family>>) => Promise<unknown>]> = [
      ['the person joined meanwhile', async (f) => account({ personId: f.hari })],
      ['the person was recorded as having died', async (f) => db.query("UPDATE persons SET living_status='DECEASED' WHERE id=$1", [f.hari])],
      ['the record now says a child', async (f) => db.query("UPDATE persons SET birth_date_ad=CURRENT_DATE - INTERVAL '9 years' WHERE id=$1", [f.hari])],
      ['the record was archived', async (f) => db.query('UPDATE persons SET is_archived=TRUE WHERE id=$1', [f.hari])],
      ['they are no longer close family', async (f) => db.query('DELETE FROM parent_links WHERE child_id=$1', [f.sitaPerson])],
      ['the inviter was unlinked', async (f) => db.query('UPDATE user_accounts SET person_id=NULL WHERE id=$1', [f.sita.id])],
      ['the inviter was suspended', async (f) => db.query('UPDATE user_accounts SET is_suspended=TRUE WHERE id=$1', [f.sita.id])],
      ['the inviter signed out', async (f) => db.query('UPDATE user_sessions SET revoked_at=NOW() WHERE user_id=$1', [f.sita.id])],
      ['somebody claimed the place', async (f) => db.query(
        "INSERT INTO profile_claims(target_person_id,claimant_user_id,status,relationship_description,statement_of_truth) VALUES($1,$2,'PENDING_TIER1','fictional',TRUE)",
        [f.hari, (await account({})).id])],
    ];
    for (const [what, change] of cases) {
      const f = await family();
      // The change comes after the scan and the yes, and in a second family before the scan.
      const inTime = await show(f.sita, f.hari); const { requestToken } = await ask(inTime.token); await yes(f.sita, inTime.id);
      await change(f);
      const made = await accountsMade();
      await expect(service.finish({ requestToken }, FROM).then(() => `${what}: finished`)).rejects.toMatchObject(GONE);
      const g = await family(); const { token, id } = await show(g.sita, g.hari); const waiting = await family(); const w = await show(waiting.sita, waiting.hari);
      const n = await ask(w.token); await change(waiting); await change(g);
      await expect(service.answer(waiting.sita, w.id, { matches: true, matchNumber: n.matchNumber }).then(() => `${what}: yes`)).rejects.toMatchObject({ status: 409 });
      expect(id).toBeTruthy();
      await expect(service.preview({ token }).then(() => `${what}: opened`)).rejects.toMatchObject(GONE);
      await expect(ask(token).then(() => `${what}: asked`)).rejects.toMatchObject(GONE);
      expect([what, await accountsMade()]).toEqual([what, made]);
    }
  });

  it('shows no code for a child, someone who has died, a stranger or anybody already joined', async () => {
    const child = await family({ birth_date_ad: '2020-01-01' });
    await expect(service.show(child.sita, { personId: child.hari })).rejects.toMatchObject({ response: { errorCode: 'RELATIVE_INVITE_NOT_POSSIBLE' } });
    const dead = await family({ living_status: 'DECEASED' });
    await expect(service.show(dead.sita, { personId: dead.hari })).rejects.toMatchObject({ response: { errorCode: 'RELATIVE_INVITE_NOT_POSSIBLE' } });
    const far = await family();
    await expect(service.show(far.sita, { personId: await person('Stranger') })).rejects.toMatchObject({ response: { errorCode: 'RELATIVE_INVITE_NOT_ALLOWED' } });
    await expect(service.show(await account({}), { personId: far.hari })).rejects.toMatchObject({ status: 403 });
    // No way back in by code: neither for one who joined by a code, nor for one with an email.
    await join(far.sita, await show(far.sita, far.hari));
    await expect(service.show(far.sita, { personId: far.hari })).rejects.toMatchObject({ response: { errorCode: 'RELATIVE_INVITE_ALREADY_JOINED' } });
    const withEmail = await family();
    await account({ personId: withEmail.hari, name: 'Hari Fictional' });
    await expect(service.show(withEmail.sita, { personId: withEmail.hari })).rejects.toMatchObject({ response: { errorCode: 'RELATIVE_INVITE_ALREADY_JOINED' } });
  });

  it('joins a signed-in newcomer to their own account, and refuses a placed or an admin account', async () => {
    const f = await family();
    const hari = await account({ name: 'Hari Fictional' });
    const { token, id } = await show(f.sita, f.hari);
    await expect(service.askAsMember(f.sita, { token, ofAge: true })).rejects.toMatchObject({ response: { errorCode: 'ALREADY_IN_FAMILY' } });
    for (const role of [Role.SUPER_ADMIN, Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER]) {
      const admin = await account({ role });
      await expect(service.previewForMember(admin, { token })).rejects.toMatchObject({ response: { errorCode: 'QR_JOIN_ACCOUNT_NOT_ALLOWED' } });
      await expect(service.askAsMember(admin, { token, ofAge: true })).rejects.toMatchObject({ response: { errorCode: 'QR_JOIN_ACCOUNT_NOT_ALLOWED' } });
    }
    await expect(service.askAsMember(await account({ profile: false }), { token, ofAge: true })).rejects.toMatchObject({ status: 409 });
    expect((await http('POST', '/qr-join/member/open', { token }, hari.token)).body.person.nameEn).toBe('Hari Fictional');
    const { requestToken } = (await http('POST', '/qr-join/member/ask', { token, ofAge: true }, hari.token)).body;
    // The inviter sees whose account it is before saying yes. Another account cannot use this phone's secret.
    expect((await service.status(f.sita, id)).waiting?.account).toEqual({ name: 'Hari Fictional', contact: expect.stringContaining('…') });
    await expect(service.finish({ requestToken }, FROM)).rejects.toMatchObject(GONE);
    await expect(service.finishAsMember(await account({}), { requestToken })).rejects.toMatchObject(GONE);
    expect((await http('POST', '/qr-join/member/finish', { requestToken }, hari.token)).body.status).toBe('WAITING');
    expect(await one('SELECT person_id FROM user_accounts WHERE id=$1', [hari.id])).toEqual({ person_id: null });
    await yes(f.sita, id);
    expect((await http('POST', '/qr-join/member/finish', { requestToken }, hari.token))).toEqual({ status: 200, body: { status: 'JOINED' } });
    expect(await one('SELECT person_id, created_by_qr_at, min_age_attested_at IS NOT NULL AS attested FROM user_accounts WHERE id=$1', [hari.id])).toEqual({ person_id: f.hari, created_by_qr_at: null, attested: true });
    const status = await service.status(f.sita, id);
    expect(status.joined?.account).toEqual({ name: 'Hari Fictional', contact: expect.stringContaining('…') });
    // Undone: the place is free again and their own sign-in stays.
    await service.undo(f.sita, id);
    expect(await one('SELECT person_id FROM user_accounts WHERE id=$1', [hari.id])).toEqual({ person_id: null });
    expect((await http('GET', '/profile/me', undefined, hari.token)).status).toBe(200);
  });

  it('lets the inviter undo at once, ending the sign-in the code made', async () => {
    const f = await family();
    const code = await show(f.sita, f.hari); const { id } = code;
    const session = await join(f.sita, code);
    const other = await family();
    await expect(service.undo(other.sita, id)).rejects.toMatchObject({ status: 404 });
    await expect(service.status(other.sita, id)).rejects.toMatchObject({ status: 404 });
    expect((await http('POST', `/qr-join/codes/${id}/undo`, {}, f.sita.token)).status).toBe(200);
    expect((await http('POST', `/qr-join/codes/${id}/undo`, {}, f.sita.token)).status).toBe(200); // double tap
    expect((await http('GET', '/profile/me', undefined, session.accessToken)).status).toBe(401);
    expect((await http('POST', '/auth/native/refresh', { refreshToken: session.refreshToken })).status).toBe(401);
    expect(await one('SELECT is_claimed, claimed_user_id FROM persons WHERE id=$1', [f.hari])).toEqual({ is_claimed: false, claimed_user_id: null });
    expect(await one('SELECT person_id, created_by_qr_at, is_active FROM user_accounts WHERE id=$1', [session.user.id])).toEqual({ person_id: null, created_by_qr_at: null, is_active: false });
    expect((await db.query("SELECT 1 FROM user_roles WHERE user_id=$1 AND role='VERIFIED_MEMBER'", [session.user.id])).rows).toHaveLength(0);
    expect((await service.status(f.sita, id)).status).toBe('UNDONE');
    // The place can be shown again.
    await expect(service.show(f.sita, { personId: f.hari })).resolves.toHaveProperty('link');
  });

  it('ends the inviter\'s own undo after ten minutes, and leaves a disputed join to an administrator', async () => {
    const late = await family();
    const a = await show(late.sita, late.hari); const lateSession = await join(late.sita, a);
    await db.query("UPDATE qr_join_codes SET used_at=NOW()-INTERVAL '11 minutes' WHERE id=$1", [a.id]);
    await expect(service.undo(late.sita, a.id)).rejects.toMatchObject({ response: { errorCode: 'QR_JOIN_UNDO_OVER' } });
    expect((await service.status(late.sita, a.id)).joined?.undoSecondsLeft).toBe(0);

    // The existing dispute path's undo clears it too.
    const claim = await one<any>('SELECT * FROM profile_claims WHERE id=(SELECT claim_id FROM qr_join_codes WHERE id=$1)', [a.id]);
    await db.transaction(async (tx) => app.get(ClaimsService).undoApprovedJoin(tx, claim, late.sita.id, 'fictional dispute upheld'));
    expect(await one('SELECT status FROM qr_join_codes WHERE id=$1', [a.id])).toEqual({ status: 'UNDONE' });
    expect((await db.query("SELECT 1 FROM user_roles WHERE user_id=$1 AND role='VERIFIED_MEMBER'", [claim.claimant_user_id])).rows).toHaveLength(0);

    // And ends the sign-in the code made, so nobody is left holding an account without a place.
    expect((await http('GET', '/profile/me', undefined, lateSession.accessToken)).status).toBe(401);
    expect((await http('POST', '/auth/native/refresh', { refreshToken: lateSession.refreshToken })).status).toBe(401);

    const disputed = await family();
    const b = await show(disputed.sita, disputed.hari); await join(disputed.sita, b);
    await db.query("UPDATE profile_claims SET status='DISPUTED' WHERE id=(SELECT claim_id FROM qr_join_codes WHERE id=$1)", [b.id]);
    await expect(service.undo(disputed.sita, b.id)).rejects.toMatchObject({ response: { errorCode: 'QR_JOIN_UNDER_REVIEW' } });
  });

  it('lets nobody new in while switched off, and is off by itself anywhere but development and tests', async () => {
    const f = await family();
    const joinedCode = await show(f.sita, f.hari); const parent = await join(f.sita, joinedCode);
    const g = await family(); const { token, id } = await show(g.sita, g.hari); const { requestToken } = await ask(token);
    expect((await http('GET', '/qr-join')).body).toEqual({ on: true });
    process.env.QR_JOIN_ENABLED = 'false';
    for (const [method, path, body] of [['GET', '/qr-join'], ['POST', '/qr-join/open', { token }], ['POST', '/qr-join/ask', { token }], ['POST', '/qr-join/finish', { requestToken }],
      ['POST', '/qr-join/member/open', { token }], ['POST', '/qr-join/member/ask', { token }], ['POST', '/qr-join/member/finish', { requestToken }],
      ['POST', '/qr-join/codes', { personId: g.hari }], ['POST', `/qr-join/codes/${id}/answer`, { matches: true, matchNumber: '1234' }]] as Array<[string, string, unknown?]>) {
      expect([path, (await http(method, path, body, g.sita.token)).status]).toEqual([path, 404]);
    }
    // What was already joined can still be seen and undone, and a code on screen put away.
    expect((await http('GET', '/qr-join/me', undefined, parent.accessToken)).body.needsEmail).toBe(true);
    expect((await http('GET', '/qr-join/joins', undefined, f.sita.token)).body.joins).toHaveLength(1);
    expect((await http('POST', `/qr-join/codes/${id}/cancel`, {}, g.sita.token)).body).toEqual({ status: 'CLOSED' });
    expect((await http('POST', `/qr-join/codes/${joinedCode.id}/undo`, {}, f.sita.token)).body).toEqual({ undone: true });
    expect((await http('GET', '/profile/me', undefined, parent.accessToken)).status).toBe(401);
    delete process.env.QR_JOIN_ENABLED;
    const on = { RELATIVE_INVITES_ENABLED: 'true' };
    for (const NODE_ENV of ['development', 'test']) expect(qrJoinEnabled({ ...on, NODE_ENV })).toBe(true);
    for (const NODE_ENV of ['production', 'staging', undefined]) expect(qrJoinEnabled({ ...on, NODE_ENV })).toBe(false);
    expect(qrJoinEnabled({ ...on, NODE_ENV: 'production', QR_JOIN_ENABLED: 'true' })).toBe(true);
    expect(qrJoinEnabled({ NODE_ENV: 'production', QR_JOIN_ENABLED: 'true' })).toBe(false);
  });

  it('is for the app alone and refuses a web page', async () => {
    const f = await family();
    const { token } = await show(f.sita, f.hari);
    expect((await http('POST', '/qr-join/open', { token }, undefined, { origin: 'https://example.test' })).status).toBe(403);
    expect((await http('GET', '/qr-join/codes/' + randomUUID())).status).toBe(401);
  });

  it('limits codes per inviter and per person, joins per inviter, and tries per network address', async () => {
    const mine = await family();
    const stock = (inviter: Account, inviterPerson: string, target: string, count: number) => db.query(
      `INSERT INTO qr_join_codes(target_person_id,inviter_user_id,inviter_person_id,inviter_session_id,token_hash,status,expires_at)
       SELECT $1,$2,$3,$4,md5(random()::text)||md5(random()::text),'REPLACED',NOW()+INTERVAL '5 minutes' FROM generate_series(1,$5::int)`,
      [target, inviter.id, inviterPerson, inviter.sessionId, count]);
    await stock(mine.sita, mine.sitaPerson, await person('Elsewhere'), 30);
    await expect(service.show(mine.sita, { personId: mine.hari })).rejects.toMatchObject({ status: 429 });

    const wanted = await family();
    const other = await family();
    await stock(other.sita, other.sitaPerson, wanted.hari, 30);
    await expect(service.show(wanted.sita, { personId: wanted.hari })).rejects.toMatchObject({ status: 429 });

    const busy = await family();
    const { token } = await show(busy.sita, busy.hari);
    for (let i = 0; i < 10; i++) {
      const elsewhere = await family();
      const code = await show(elsewhere.sita, elsewhere.hari);
      const session = await join(elsewhere.sita, code);
      // Count these joins as the busy inviter's.
      await db.query('UPDATE qr_join_codes SET inviter_user_id=$1 WHERE id=$2 AND used_by=$3', [busy.sita.id, code.id, session.user.id]);
    }
    await expect(ask(token)).rejects.toMatchObject(GONE);

    const statuses: number[] = [];
    for (let i = 0; i < 12; i++) statuses.push((await http('POST', '/qr-join/open', { token: 'B'.repeat(43) })).status);
    expect(statuses).toContain(429);
    expect(statuses.filter((s) => s === 404).length).toBeLessThanOrEqual(10);
  });

  it('says what is true when the page is left: a used code stays used, and the join and its undo are found again', async () => {
    const f = await family();
    const code = await show(f.sita, f.hari);
    const { requestToken } = await ask(code.token);
    await yes(f.sita, code.id);
    // The yes stands though the page was left before the other phone was done.
    expect(await service.cancel(f.sita, code.id)).toEqual({ status: 'MATCHED' });
    expect((await service.finish({ requestToken }, FROM)).status).toBe('JOINED');
    expect((await http('POST', `/qr-join/codes/${code.id}/cancel`, {}, f.sita.token)).body).toMatchObject({ status: 'JOINED', joined: { undoSecondsLeft: expect.any(Number) } });
    const { joins } = (await http('GET', '/qr-join/joins', undefined, f.sita.token)).body;
    expect(joins).toEqual([expect.objectContaining({ id: code.id, mine: true, confirmed: false, canConfirm: false, email: null, deletionAt: null })]);
    expect(joins[0].undoSecondsLeft).toBeGreaterThan(500);
    expect((await http('POST', `/qr-join/codes/${joins[0].id}/undo`, {}, f.sita.token)).status).toBe(200);
    expect((await after.recent(f.sita)).joins).toEqual([]);
    const left = await family(); const open = await show(left.sita, left.hari);
    expect(await service.cancel(left.sita, open.id)).toEqual({ status: 'CLOSED' });
    // Nobody but close family sees a join.
    const g = await family(); await join(g.sita, await show(g.sita, g.hari));
    expect((await after.recent(f.sita)).joins).toEqual([]);
  });

  it('is for adults: refuses anybody who may be under 18, and asks whenever the birth date is unknown', async () => {
    // Nepal is already in 2027 while UTC is still in 2026. Timers remain real for PostgreSQL.
    freezeDate('2026-12-31T20:45:00Z');
    const years = (n: number) => yearsBefore(n, new Date('2027-01-01T00:00:00Z'));
    const teen = await family({ birth_date_ad: years(17) });
    await expect(service.show(teen.sita, { personId: teen.hari })).rejects.toMatchObject({ response: { errorCode: 'RELATIVE_INVITE_NOT_POSSIBLE' } });
    const adult = await family({ birth_date_ad: years(50) });
    const known = await show(adult.sita, adult.hari);
    expect((await service.preview({ token: known.token })).minimumAge).toBe(18);
    await expect(service.ask({ token: known.token })).rejects.toMatchObject({ response: { errorCode: 'QR_JOIN_AGE_NEEDED' } });
    await expect(service.ask({ token: known.token, ofAge: true })).resolves.toHaveProperty('matchNumber');
    const f = await family();
    const code = await show(f.sita, f.hari);
    expect((await service.preview({ token: code.token })).minimumAge).toBe(18);
    await expect(service.ask({ token: code.token })).rejects.toMatchObject({ response: { errorCode: 'QR_JOIN_AGE_NEEDED' } });
    const session = await join(f.sita, code);
    expect((await one<{ at: Date | null }>('SELECT min_age_attested_at AS at FROM user_accounts WHERE id=$1', [session.user.id])).at).not.toBeNull();
    // A signed-in newcomer whose own date says 17.
    const g = await family(); const own = await show(g.sita, g.hari);
    const young = await account({ name: 'Hari Fictional' });
    await db.query("UPDATE user_accounts SET unlinked_profile=jsonb_set(unlinked_profile,'{personalProfile,birthDate}',$2::jsonb) WHERE id=$1", [young.id, JSON.stringify({ calendar: 'AD', value: years(17) })]);
    await expect(service.askAsMember(young, { token: own.token, ofAge: true })).rejects.toMatchObject({ status: 403, response: { code: 'MINOR_NOT_ALLOWED' } });
  });

  afterEach(() => jest.useRealTimers());

  /** Asks for the email on this session, reads the captured code and sends it back. */
  async function addEmail(email: string, token: string) {
    const asked = await http('POST', '/auth/email/link/request', { email }, token);
    if (asked.status !== 200) return asked;
    return http('POST', '/auth/email/link/verify', { otpSessionId: asked.body.otpSessionId, code: await codeFor(email) }, token);
  }
  async function codeFor(email: string) {
    let code: string | undefined;
    for (let i = 0; i < 50 && !code; i++) { code = capture.takeCode(email); if (!code) await new Promise((r) => setTimeout(r, 20)); }
    await new Promise((r) => setTimeout(r, 100));
    return code;
  }
  const signInWith = async (email: string) => {
    const asked = await http('POST', '/auth/email/request', { email });
    return http('POST', '/auth/email/native/verify', { otpSessionId: asked.body.otpSessionId, code: await codeFor(email), deviceInfo: { platform: 'android', deviceId: 'other', appVersion: '1.0.0' } });
  };
  const safetyNotices = async (action: string, userId: string) => (await db.query('SELECT 1 FROM audit_outbox WHERE action=$1 AND new_value->\'recipientIds\' ? $2', [action, userId])).rows.length;

  it('adds a first email at once right after joining, and two days later when it is asked for long after', async () => {
    const quick = await family();
    const fresh = await join(quick.sita, await show(quick.sita, quick.hari));
    expect((await addEmail(`quick-${randomUUID()}@example.test`, fresh.accessToken)).body).toEqual({ linked: true });
    expect((await after.me({ id: fresh.user.id } as Account)).needsEmail).toBe(false);

    const f = await family(); const code = await show(f.sita, f.hari);
    const session = await join(f.sita, code);
    const mohan = await person('Mohan'); await parentOf(f.hari, mohan); const mohanAccount = await account({ personId: mohan });
    const later = () => db.query("UPDATE user_sessions SET authenticated_at=NOW()-INTERVAL '1 day' WHERE user_id=$1", [session.user.id]);
    await later();
    const email = `parent-${randomUUID()}@example.test`;
    const waiting = await addEmail(email, session.accessToken);
    expect(waiting).toEqual({ status: 200, body: { linked: false, waitingUntil: expect.any(String) } });
    expect((Date.parse(waiting.body.waitingUntil) - Date.now()) / 3600000).toBeCloseTo(48, 0);
    expect((await db.query('SELECT 1 FROM account_email_identities WHERE email=$1', [email])).rows).toHaveLength(0);
    // The inviter and close family are told, and see it where they can stop it.
    for (const who of [f.sita, mohanAccount]) {
      expect(await safetyNotices('FAMILY_SAFETY_EMAIL', who.id)).toBe(1);
      expect((await after.recent(who)).joins[0].email).toEqual({ id: expect.any(String), waitingUntil: waiting.body.waitingUntil });
    }
    expect(await safetyNotices('FAMILY_SAFETY_EMAIL', session.user.id)).toBe(0);
    // Not a way in yet, and no second account either.
    const accounts = async () => (await one<{ n: number }>('SELECT count(*)::int AS n FROM user_accounts')).n;
    const before = await accounts();
    const redis = app.get(RedisService); await redis.eval("return redis.call('FLUSHDB')", 0);
    expect((await signInWith(email)).body).toMatchObject({ errorCode: 'EMAIL_STILL_WAITING' });
    expect(await accounts()).toBe(before);
    const { id } = (await after.me({ id: session.user.id } as Account)).emailWaiting!;
    await expect(after.stopEmail((await family()).sita, id)).rejects.toMatchObject({ status: 404 });

    // After two days it counts, by itself.
    await db.query("UPDATE qr_first_emails SET requested_at=requested_at-INTERVAL '49 hours', effective_at=effective_at-INTERVAL '49 hours' WHERE id=$1", [id]);
    await redis.eval("return redis.call('FLUSHDB')", 0);
    const entered = await signInWith(email);
    expect(entered.body.user).toMatchObject({ id: session.user.id, personId: f.hari });
    expect((await http('GET', '/qr-join/me', undefined, session.accessToken)).body).toMatchObject({ needsEmail: false, emailWaiting: null });

    // Still wrong? For seven days a close relative takes it back: that email's sign-ins end, the parent's phone stays in.
    expect((await http('POST', `/qr-join/emails/${id}/stop`, {}, mohanAccount.token)).body).toEqual({ stopped: true });
    expect((await http('GET', '/profile/me', undefined, entered.body.accessToken)).status).toBe(401);
    expect((await http('GET', '/profile/me', undefined, session.accessToken)).status).toBe(200);
    expect((await http('GET', '/qr-join/me', undefined, session.accessToken)).body.needsEmail).toBe(true);
    expect(await one('SELECT status, email FROM qr_first_emails WHERE id=$1', [id])).toEqual({ status: 'REVERSED', email: null });
  });

  it('lets the account itself or the inviter stop a waiting email, and ends the family\'s say after seven days', async () => {
    const f = await family(); const session = await join(f.sita, await show(f.sita, f.hari));
    await db.query("UPDATE user_sessions SET authenticated_at=NOW()-INTERVAL '1 day' WHERE user_id=$1", [session.user.id]);
    const waitingId = async () => (await after.me({ id: session.user.id } as Account)).emailWaiting?.id;
    await app.get(RedisService).eval("return redis.call('FLUSHDB')", 0);
    await addEmail(`one-${randomUUID()}@example.test`, session.accessToken);
    expect((await http('POST', `/qr-join/emails/${await waitingId()}/stop`, {}, f.sita.token)).status).toBe(200);
    expect(await waitingId()).toBeUndefined();
    await addEmail(`two-${randomUUID()}@example.test`, session.accessToken);
    expect((await http('POST', `/qr-join/emails/${await waitingId()}/stop`, {}, session.accessToken)).status).toBe(200);
    await addEmail(`three-${randomUUID()}@example.test`, session.accessToken);
    const id = (await waitingId())!;
    await db.query("UPDATE qr_first_emails SET requested_at=requested_at-INTERVAL '8 days', effective_at=effective_at-INTERVAL '8 days' WHERE id=$1", [id]);
    expect((await after.me({ id: session.user.id } as Account)).needsEmail).toBe(false);
    await expect(after.stopEmail(f.sita, id)).rejects.toMatchObject({ response: { errorCode: 'QR_EMAIL_TOO_LATE' } });
    // With a way back in, the usual rule is back.
    expect((await http('POST', '/auth/email/link/request', { email: `again-${randomUUID()}@example.test` }, session.accessToken)).status).toBe(403);
  });

  it('keeps the phone signed in when such an account asks to be deleted, tells the family, and lets it be kept', async () => {
    const f = await family();
    const session = await join(f.sita, await show(f.sita, f.hari));
    const remove = async () => {
      const challenge = await http('POST', '/me/delete-challenge', {}, session.accessToken);
      expect(challenge.body.confirmCode).toMatch(/^\d{6}$/);
      return http('POST', '/me/delete', { challengeId: challenge.body.challengeId, otp: challenge.body.confirmCode }, session.accessToken);
    };
    expect((await remove()).body).toMatchObject({ success: true, staySignedIn: true });
    expect((await http('GET', '/qr-join/me', undefined, session.accessToken)).body.deletionAt).toEqual(expect.any(String));
    expect(await safetyNotices('FAMILY_SAFETY_DELETION', f.sita.id)).toBe(1);
    expect((await after.recent(f.sita)).joins[0].deletionAt).toEqual(expect.any(String));
    expect((await http('POST', '/me/delete/keep', {}, session.accessToken)).body).toEqual({ kept: true });
    expect((await one<{ at: Date | null }>('SELECT deletion_effective_at AS at FROM user_accounts WHERE id=$1', [session.user.id])).at).toBeNull();
    // Nobody else gets the code handed to them, and everybody else is signed out as before.
    await expect(app.get(ProfileService).requestAccountDeletionChallenge(f.sita.id)).resolves.not.toHaveProperty('confirmCode');
  });

  it('closes the account when its join is undone, with any email added since', async () => {
    const f = await family(); const code = await show(f.sita, f.hari); const session = await join(f.sita, code);
    const email = `added-${randomUUID()}@example.test`;
    await app.get(RedisService).eval("return redis.call('FLUSHDB')", 0);
    expect((await addEmail(email, session.accessToken)).body).toEqual({ linked: true });
    await service.undo(f.sita, code.id);
    expect(await one('SELECT is_active FROM user_accounts WHERE id=$1', [session.user.id])).toEqual({ is_active: false });
    expect((await db.query('SELECT 1 FROM account_email_identities WHERE email=$1', [email])).rows).toHaveLength(0);
    expect((await db.query('SELECT 1 FROM qr_first_emails WHERE user_id=$1 AND email IS NOT NULL', [session.user.id])).rows).toHaveLength(0);
  });

  it('shows joins by code to a super administrator, who can undo them and then sees whom that account let in', async () => {
    const admin = await account({ role: Role.SUPER_ADMIN });
    const f = await family(); const code = await show(f.sita, f.hari);
    const thief = await actorOf(await join(f.sita, code), f.sita);
    await daysAgo(code.id, 8);
    // After the first week the wrong account brings in a second one.
    const gita = await person('Gita'); await parentOf(f.hari, gita);
    const second = await show(thief, gita); const accomplice = await join(thief, second);
    const listed = (await http('GET', '/admin/relative-invitations?status=JOINED', undefined, admin.token)).body.items;
    expect(listed.find((item: any) => item.id === code.id)).toMatchObject({ way: 'QR', status: 'JOINED', relation: 'PARENT', canUndo: true, later: [], person: { id: f.hari }, inviter: { nameEn: 'Sita Fictional' } });
    expect((await http('POST', `/admin/relative-invitations/${code.id}/undo`, { reason: 'Wrong person' }, admin.token)).body).toEqual({ id: code.id, undone: true });
    const undone = (await http('GET', '/admin/relative-invitations?status=UNDONE', undefined, admin.token)).body.items.find((item: any) => item.id === code.id);
    expect(undone.later).toEqual([{ kind: 'JOIN', at: expect.any(String), standing: true, person: { id: gita, nameNe: null, nameEn: 'Gita Fictional' } }]);
    // The second account is left for a person to decide, and the other main admins are told.
    expect((await http('GET', '/profile/me', undefined, accomplice.accessToken)).status).toBe(200);
    const otherAdmin = await account({ role: Role.SUPER_ADMIN });
    expect(await safetyNotices('FAMILY_SAFETY_LATER_JOINS', admin.id)).toBe(0);
    const g = await family(); const again = await show(g.sita, g.hari); const bad = await actorOf(await join(g.sita, again), g.sita);
    await daysAgo(again.id, 8);
    const nima = await person('Nima'); await parentOf(g.hari, nima); await join(bad, await show(bad, nima));
    await http('POST', `/admin/relative-invitations/${again.id}/undo`, { reason: 'Wrong person' }, admin.token);
    expect(await safetyNotices('FAMILY_SAFETY_LATER_JOINS', otherAdmin.id)).toBe(1);
    // Not by the one who showed the code.
    expect((await http('POST', `/admin/relative-invitations/${second.id}/undo`, { reason: 'Wrong person too' }, admin.token)).status).toBe(200);
    expect((await http('GET', '/profile/me', undefined, accomplice.accessToken)).status).toBe(401);
  });

  it('blocks proposing and committing a link request while on trial', async () => {
    const f = await family({ birth_date_ad: '1960-01-01' });
    await db.query("UPDATE persons SET birth_date_ad='1990-01-01' WHERE id=$1", [f.sitaPerson]);
    const code = await show(f.sita, f.hari);
    const parent = await actorOf(await join(f.sita, code), f.sita);
    const outsider = await person('Bina', { birth_date_ad: '1995-01-01', profile_visibility: 'PUBLIC' });
    const outsiderAcc = await account({ personId: outsider, name: 'Bina Fictional' });
    await db.query("UPDATE user_accounts SET unlinked_profile=jsonb_set(unlinked_profile,'{personalProfile,birthDate}',$2::jsonb) WHERE id=$1", [outsiderAcc.id, JSON.stringify({ calendar: 'AD', value: '1995-01-01' })]);
    await db.query("UPDATE user_accounts SET unlinked_profile=jsonb_build_object('personalProfile',jsonb_build_object('fullName','Hari Fictional','nameLanguage','en','birthDate',$2::jsonb)) WHERE id=$1", [parent.id, JSON.stringify({ calendar: 'AD', value: '1960-01-01' })]);
    const links = app.get(LinkService);
    await expect(links.propose(parent, { targetPersonId: outsider, relation: 'CHILD_OF_ME' })).rejects.toMatchObject({ status: 403, response: { errorCode: 'QR_TRIAL' } });

    // Even if proposed before being on trial, commit refuses while either side is on trial.
    await daysAgo(code.id, 8);
    const proposed = await links.propose(parent, { targetPersonId: outsider, relation: 'CHILD_OF_ME' });
    expect(await links.accept(parent, proposed.id)).toMatchObject({ status: 'half_accepted' });
    await daysAgo(code.id, -8);
    const afterAccept = await links.accept(outsiderAcc, proposed.id);
    expect(afterAccept).toMatchObject({ status: 'needs_review', reviewReason: 'QR_TRIAL' });
    expect((await db.query('SELECT 1 FROM parent_links WHERE parent_id=$1 AND child_id=$2', [f.hari, outsider])).rows).toHaveLength(0);
  });

  it('keeps admin list and undo working when RELATIVE_INVITES_ENABLED and QR_JOIN_ENABLED are off', async () => {
    const admin = await account({ role: Role.SUPER_ADMIN });
    const f = await family(); const code = await show(f.sita, f.hari); const joined = await join(f.sita, code);
    process.env.RELATIVE_INVITES_ENABLED = 'false';
    process.env.QR_JOIN_ENABLED = 'false';
    expect((await http('GET', '/admin/relative-invitations?status=JOINED', undefined, f.sita.token)).status).toBe(403);
    const listed = await http('GET', '/admin/relative-invitations?status=JOINED', undefined, admin.token);
    expect(listed.status).toBe(200);
    expect(listed.body.items.find((item: any) => item.id === code.id)).toMatchObject({ status: 'JOINED', way: 'QR', canUndo: true });
    expect(await http('POST', `/admin/relative-invitations/${code.id}/undo`, { reason: 'Emergency undo while off' }, admin.token)).toEqual({ status: 200, body: { id: code.id, undone: true } });
    expect((await http('GET', '/profile/me', undefined, joined.accessToken)).status).toBe(401);
  });

  it('applies a due first email before anything can replace it', async () => {
    const f = await family(); const session = await join(f.sita, await show(f.sita, f.hari));
    await db.query("UPDATE user_sessions SET authenticated_at=NOW()-INTERVAL '1 day' WHERE user_id=$1", [session.user.id]);
    const redis = app.get(RedisService); await redis.eval("return redis.call('FLUSHDB')", 0);
    const original = `owner-${randomUUID()}@example.test`;
    const replacement = `other-${randomUUID()}@example.test`;
    expect((await addEmail(original, session.accessToken)).body).toMatchObject({ linked: false, waitingUntil: expect.any(String) });
    const { id } = (await after.me({ id: session.user.id } as Account)).emailWaiting!;
    await db.query("UPDATE qr_first_emails SET requested_at=requested_at-INTERVAL '49 hours', effective_at=effective_at-INTERVAL '49 hours' WHERE id=$1", [id]);

    // Non-fresh session: promoting the due email ends hasNoWayBack, so link/request refuses cleanly.
    const refused = await http('POST', '/auth/email/link/request', { email: replacement }, session.accessToken);
    expect(refused.status).toBe(403);
    expect(await one('SELECT status, email FROM qr_first_emails WHERE id=$1', [id])).toEqual({ status: 'ADDED', email: original });
    expect((await db.query('SELECT 1 FROM account_email_identities WHERE user_id=$1 AND email=$2', [session.user.id, original])).rows).toHaveLength(1);
    expect((await db.query('SELECT 1 FROM account_email_identities WHERE email=$1', [replacement])).rows).toHaveLength(0);

    // Fresh session too: link/verify sees the promoted email and refuses replacing it.
    const f2 = await family(); const s2 = await join(f2.sita, await show(f2.sita, f2.hari));
    await db.query("UPDATE user_sessions SET authenticated_at=NOW()-INTERVAL '1 day' WHERE user_id=$1", [s2.user.id]);
    const orig2 = `owner2-${randomUUID()}@example.test`;
    const rep2 = `other2-${randomUUID()}@example.test`;
    expect((await addEmail(orig2, s2.accessToken)).body).toMatchObject({ linked: false });
    const id2 = (await after.me({ id: s2.user.id } as Account)).emailWaiting!.id;
    await db.query("UPDATE qr_first_emails SET requested_at=requested_at-INTERVAL '49 hours', effective_at=effective_at-INTERVAL '49 hours' WHERE id=$1", [id2]);
    await db.query('UPDATE user_sessions SET authenticated_at=NOW() WHERE user_id=$1', [s2.user.id]);
    const attempt = await addEmail(rep2, s2.accessToken);
    expect(attempt.status).toBe(403);
    expect(await one('SELECT status, email FROM qr_first_emails WHERE id=$1', [id2])).toEqual({ status: 'ADDED', email: orig2 });
  });

  it('revokes unused access invites on undo, lists access invites and touched link requests in laterThrough, and reports truncation', async () => {
    const admin = await account({ role: Role.SUPER_ADMIN });
    const f = await family(); const code = await show(f.sita, f.hari);
    const bad = await actorOf(await join(f.sita, code), f.sita);
    await daysAgo(code.id, 8);
    const invites = app.get(AccessInvitesService);
    const unusedEmail = `unused-${randomUUID()}@example.test`;
    const usedEmail = `used-${randomUUID()}@example.test`;
    const unused = await invites.issue(bad, { channel: 'email', destination: unusedEmail });
    const used = await invites.issue(bad, { channel: 'email', destination: usedEmail });
    const invitedPerson = await person('Invited');
    const invitedUser = await account({ personId: invitedPerson, name: 'Invited Fictional' });
    await db.query("UPDATE access_invites SET status='used', used_by=$2, used_at=NOW() WHERE id=$1", [used.id, invitedUser.id]);

    // A committed link request whose updated_at is later touched past undone_at stays visible.
    const childPerson = await person('Linked');
    const childAcc = await account({ personId: childPerson, name: 'Linked Fictional' });
    const lrId = (await one<{ id: string }>(
      `INSERT INTO link_requests(parent_person_id,parent_account_id,child_account_id,proposer_account_id,proposer_relation,status,expires_at,created_person_id,parent_accepted_at,child_accepted_at)
       VALUES($1,$2,$3,$2,'CHILD_OF_ME','committed',NOW()+INTERVAL '1 day',$4,NOW()-INTERVAL '2 days',NOW()-INTERVAL '2 days') RETURNING id`,
      [f.hari, bad.id, childAcc.id, childPerson])).id;

    expect((await http('POST', `/admin/relative-invitations/${code.id}/undo`, { reason: 'Wrong person' }, admin.token)).status).toBe(200);
    await db.query("UPDATE link_requests SET updated_at=NOW()+INTERVAL '1 day' WHERE id=$1", [lrId]);
    expect(await one('SELECT status FROM access_invites WHERE id=$1', [unused.id])).toEqual({ status: 'revoked' });
    expect(await invites.destinationAllowed('email', unusedEmail)).toBe(false);
    expect(await one('SELECT status FROM access_invites WHERE id=$1', [used.id])).toEqual({ status: 'used' });

    const undone = (await http('GET', '/admin/relative-invitations?status=UNDONE', undefined, admin.token)).body.items.find((item: any) => item.id === code.id);
    expect(undone.laterTruncated).toBe(false);
    expect(undone.later).toEqual(expect.arrayContaining([
      expect.objectContaining({ kind: 'ACCESS_INVITE', standing: false, person: null }),
      expect.objectContaining({ kind: 'ACCESS_INVITE', standing: true, person: expect.objectContaining({ id: invitedPerson }) }),
      expect.objectContaining({ kind: 'JOIN', person: expect.objectContaining({ id: childPerson }) }),
    ]));

    // Over 100 entries: capped at 100 and flagged as truncated.
    const f2 = await family(); const c2 = await show(f2.sita, f2.hari); const busy = await actorOf(await join(f2.sita, c2), f2.sita);
    await daysAgo(c2.id, 1);
    const since = new Date(Date.now() - 2 * 86400000);
    await db.query(
      `INSERT INTO access_invites(destination_hash,destination_hint,channel,issuer_kind,issuer_account_id,status,expires_at,created_at)
       SELECT md5(random()::text)||md5(random()::text),'t…@e…test','email','member',$1,'issued',NOW()+INTERVAL '30 days',NOW()-INTERVAL '1 hour'
         FROM generate_series(1,105)`, [busy.id]);
    const cut = await laterThrough(db, busy.id, since, new Date());
    expect(cut.items).toHaveLength(100);
    expect(cut.truncated).toBe(true);
  });

  it('refuses moveJoin when the same super admin showed the QR code', async () => {
    const f = await family();
    await app.get(UserRepository).assignRole(f.sita.id, Role.SUPER_ADMIN, null);
    const sitaAdmin = { ...f.sita, roles: [Role.SUPER_ADMIN, Role.VERIFIED_MEMBER] } as Account;
    const otherAdmin = await account({ role: Role.SUPER_ADMIN });
    const code = await show(sitaAdmin, f.hari);
    await join(sitaAdmin, code);
    // Remove the family link so only qr_join_codes ties sitaAdmin to this join.
    await db.query('DELETE FROM parent_links WHERE child_id=$1', [f.sitaPerson]);
    const newcomer = await account({ name: 'Hari Fictional' });
    const reqId = (await one<{ id: string }>(
      `INSERT INTO genealogy_change_requests(requester_user_id,request_type,proposed_changes,reason,status)
       VALUES($1,'ADD_ME','{"usedBefore":true}'::jsonb,'Fictional lost phone','PENDING') RETURNING id`, [newcomer.id])).id;
    const newcomers = app.get(NewcomersService);
    await expect(newcomers.moveJoin(sitaAdmin, reqId, { personId: f.hari, reason: 'Same person moved by inviter' })).rejects.toMatchObject({ status: 403 });
    await expect(newcomers.moveJoin(otherAdmin, reqId, { personId: f.hari, reason: 'Same person moved by other admin' })).resolves.toEqual({ status: 'MOVED', personId: f.hari });
  });

  it('lets the scanning phone stop a waiting request with its own request token', async () => {
    const f = await family();
    const code = await show(f.sita, f.hari);
    const { requestToken } = await ask(code.token);
    const otherMember = await account({ name: 'Other Fictional' });
    expect((await http('POST', '/qr-join/stop', { requestToken: 'Z'.repeat(43) })).status).toBe(404);
    expect((await http('POST', '/qr-join/member/stop', { requestToken }, otherMember.token)).status).toBe(404);
    expect((await service.status(f.sita, code.id)).status).toBe('WAITING');
    expect(await http('POST', '/qr-join/stop', { requestToken })).toEqual({ status: 200, body: { stopped: true } });
    expect(await http('POST', '/qr-join/stop', { requestToken })).toEqual({ status: 200, body: { stopped: true } });
    expect((await service.status(f.sita, code.id)).status).toBe('CLOSED');
    await expect(service.finish({ requestToken }, FROM)).rejects.toMatchObject(GONE);

    // Member flow: wrong account cannot stop, owning member can.
    const g = await family(); const gCode = await show(g.sita, g.hari);
    const member = await account({ name: 'Member Fictional' });
    const gReq = (await http('POST', '/qr-join/member/ask', { token: gCode.token, ofAge: true }, member.token)).body.requestToken;
    expect((await http('POST', '/qr-join/stop', { requestToken: gReq })).status).toBe(404);
    expect((await http('POST', '/qr-join/member/stop', { requestToken: gReq }, otherMember.token)).status).toBe(404);
    expect(await http('POST', '/qr-join/member/stop', { requestToken: gReq }, member.token)).toEqual({ status: 200, body: { stopped: true } });
    expect((await service.status(g.sita, gCode.id)).status).toBe('CLOSED');

    // Once matched, stop does not cancel the inviter's yes.
    const h = await family(); const hCode = await show(h.sita, h.hari);
    const hReq = (await ask(hCode.token)).requestToken;
    await yes(h.sita, hCode.id);
    expect(await http('POST', '/qr-join/stop', { requestToken: hReq })).toEqual({ status: 200, body: { stopped: false } });
    expect((await service.status(h.sita, hCode.id)).status).toBe('MATCHED');
  });
});
