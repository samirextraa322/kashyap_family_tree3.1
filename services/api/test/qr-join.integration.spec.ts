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
import { ProfileService } from '../src/modules/profile/profile.service';
import { APP_CONFIG, AppConfig } from '../src/platform/config/app-config';
import { qrJoinEnabled } from '../src/platform/config/qr-join';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

type Account = AuthenticatedUser & { token: string; email: string };
const GONE = { status: 404, response: { errorCode: 'QR_CODE_UNAVAILABLE' } };
const FROM = { ip: '127.0.0.1', userAgent: 'test-phone' };

describe('QR-JOIN: a relative shows a code and the person beside them is in', () => {
  let app: INestApplication, isolated: DisposableDatabase, db: DatabaseService, service: QrJoinService, url: string;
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
    const session = await app.get(SessionRepository).createSession({ userId: user.id, refreshTokenHash: randomUUID(), devicePlatform: 'web', expiresAt: new Date(Date.now() + 3600000) });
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
  const scan = (token: string) => service.accept({ token }, FROM);
  const accountsMade = async () => (await one<{ n: number }>('SELECT count(*)::int AS n FROM user_accounts WHERE created_by_qr_at IS NOT NULL')).n;
  const http = async (method: string, path: string, body?: unknown, token?: string, headers: Record<string, string> = {}) => {
    const response = await fetch(url + path, { method, headers: { 'content-type': 'application/json', ...(token ? { authorization: `Bearer ${token}` } : {}), ...headers },
      ...(body === undefined ? {} : { body: JSON.stringify(body) }) });
    return { status: response.status, body: await response.json().catch(() => null) as any };
  };

  beforeAll(async () => {
    process.env.RELATIVE_INVITES_ENABLED = 'true';
    process.env.EMAIL_OTP_HASH_KEY = 'isolated-email-test-key-at-least-32-characters';
    isolated = await createDisposableDatabase('qr_join');
    process.env.DB_NAME = isolated.dbName;
    const module = await Test.createTestingModule({ imports: [AppModule] }).overrideProvider(EmailProvider).useValue(capture).compile();
    app = module.createNestApplication();
    app.useGlobalPipes(new ValidationPipe({ whitelist: true, transform: true, forbidNonWhitelisted: true }));
    await app.init(); await app.listen(0, '127.0.0.1'); url = await app.getUrl();
    db = app.get(DatabaseService); service = app.get(QrJoinService);
    await assertDatabaseIsolation(db, isolated.dbName);
    branch = (await one<{ id: string }>("INSERT INTO branches(code,name_nepali,name_english) VALUES('QR_A','काल्पनिक','Fictional') RETURNING id")).id;
  }, 60000);
  afterEach(() => { process.env.RELATIVE_INVITES_ENABLED = 'true'; delete process.env.QR_JOIN_ENABLED; });
  afterAll(async () => { delete process.env.RELATIVE_INVITES_ENABLED; if (app) await app.close(); if (isolated) await isolated.drop(); });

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
    expect(preview).toEqual({ status: 200, body: { person: { nameNe: null, nameEn: 'Hari Fictional' }, inviter: { nameNe: null, nameEn: 'Sita Fictional' }, minimumAge: null } });
    expect((await service.status(sita, code.id)).status).toBe('OPEN');

    const joined = await http('POST', '/qr-join/accept', { token, deviceInfo: { platform: 'android', appVersion: '1.0.0' } });
    expect(joined.status).toBe(200);
    expect(joined.body.user).toMatchObject({ personId: hari, isClaimed: true, roles: ['REGISTERED_USER', 'VERIFIED_MEMBER'], phoneNumber: '' });
    const me = await http('GET', '/profile/me', undefined, joined.body.accessToken);
    expect(me.status).toBe(200);
    expect(me.body.onboarding).toMatchObject({ required: false, completed: true, familyStatus: 'LINKED' });
    expect((await http('GET', '/qr-join/me', undefined, joined.body.accessToken)).body).toEqual({ needsEmail: true });
    expect((await http('POST', '/auth/native/refresh', { refreshToken: joined.body.refreshToken })).status).toBe(200);

    const id = joined.body.user.id;
    expect(await one('SELECT phone_number, is_phone_verified, person_id FROM user_accounts WHERE id=$1', [id])).toEqual({ phone_number: null, is_phone_verified: false, person_id: hari });
    expect(await one('SELECT via, status FROM profile_claims WHERE claimant_user_id=$1', [id])).toEqual({ via: 'invitation', status: 'APPROVED' });
    expect((await service.status(sita, code.id))).toMatchObject({ status: 'JOINED', joined: { account: null } });
    const audit = JSON.stringify((await db.query('SELECT * FROM audit_outbox WHERE entity_id=$1 OR actor_id=$2', [code.id, id])).rows);
    expect(audit).toContain('QR_JOIN_ACCEPTED'); expect(audit).toContain('QR_JOIN_SHOWN'); expect(audit).not.toContain(token);
    // Told in the app to the close family, the one who showed it included.
    expect((await db.query("SELECT recipient_user_id FROM notification_inbox WHERE action='RELATIVE_JOINED' AND recipient_user_id=$1", [sita.id])).rows).toHaveLength(1);
  });

  it('counts such a member as verified: they can invite their own close relatives', async () => {
    const { sita, hari } = await family();
    const session = await scan((await show(sita, hari)).token);
    const sibling = await person('Gita');
    await parentOf(hari, sibling);
    const row = await one<{ id: string }>('SELECT id FROM user_sessions WHERE user_id=$1', [session.user.id]);
    const parent = { ...sita, id: session.user.id, sessionId: row.id, roles: [Role.VERIFIED_MEMBER] } as Account;
    await expect(service.show(parent, { personId: sibling })).resolves.toHaveProperty('link');
  });

  it('lets only one of two phones that scan at once in', async () => {
    const { sita, hari } = await family();
    const { token } = await show(sita, hari);
    const before = await accountsMade();
    const both = await Promise.allSettled([scan(token), scan(token)]);
    expect(both.map((r) => r.status).sort()).toEqual(['fulfilled', 'rejected']);
    expect((both.find((r) => r.status === 'rejected') as PromiseRejectedResult).reason).toMatchObject(GONE);
    expect(await accountsMade()).toBe(before + 1);
  });

  it('gives one and the same answer for a used, expired, replaced, cancelled or unknown code', async () => {
    const answers = new Set<string>();
    const refused = async (token: string) => {
      for (const path of ['/qr-join/open', '/qr-join/accept']) {
        const answer = await http('POST', path, { token }, undefined, {});
        expect(answer.status).toBe(404);
        const { correlationId: _c, timestamp: _t, path: _p, ...rest } = answer.body;
        answers.add(JSON.stringify(rest));
      }
    };
    const before = async () => accountsMade();
    const used = await family(); const usedCode = await show(used.sita, used.hari); await scan(usedCode.token);
    const expired = await family(); const old = await show(expired.sita, expired.hari);
    await db.query("UPDATE qr_join_codes SET created_at=NOW()-INTERVAL '6 minutes', expires_at=NOW()-INTERVAL '1 second' WHERE id=$1", [old.id]);
    expect((await service.status(expired.sita, old.id)).status).toBe('EXPIRED');
    const replaced = await family(); const first = await show(replaced.sita, replaced.hari); await show(replaced.sita, replaced.hari);
    const cancelled = await family(); const gone = await show(cancelled.sita, cancelled.hari); await service.cancel(cancelled.sita, gone.id);
    const made = await before();
    for (const token of [usedCode.token, old.token, first.token, gone.token, 'A'.repeat(43), 'short']) await service.preview({ token }).then(() => { throw new Error('opened'); }, (e) => expect(e).toMatchObject(GONE));
    await refused(usedCode.token); await refused(old.token);
    expect(answers.size).toBe(1);
    for (const token of [first.token, gone.token, 'A'.repeat(43)]) await expect(scan(token)).rejects.toMatchObject(GONE);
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
      const { token } = await show(f.sita, f.hari);
      await change(f);
      const made = await accountsMade();
      await expect(service.preview({ token }).then(() => `${what}: opened`)).rejects.toMatchObject(GONE);
      await expect(scan(token).then(() => `${what}: joined`)).rejects.toMatchObject(GONE);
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
    await scan((await show(far.sita, far.hari)).token);
    await expect(service.show(far.sita, { personId: far.hari })).rejects.toMatchObject({ response: { errorCode: 'RELATIVE_INVITE_ALREADY_JOINED' } });
    const withEmail = await family();
    await account({ personId: withEmail.hari, name: 'Hari Fictional' });
    await expect(service.show(withEmail.sita, { personId: withEmail.hari })).rejects.toMatchObject({ response: { errorCode: 'RELATIVE_INVITE_ALREADY_JOINED' } });
  });

  it('joins a signed-in newcomer to their own account, and refuses a placed or an admin account', async () => {
    const f = await family();
    const hari = await account({ name: 'Hari Fictional' });
    const { token, id } = await show(f.sita, f.hari);
    await expect(service.acceptForMember(f.sita, { token })).rejects.toMatchObject({ response: { errorCode: 'ALREADY_IN_FAMILY' } });
    for (const role of [Role.SUPER_ADMIN, Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER]) {
      const admin = await account({ role });
      await expect(service.previewForMember(admin, { token })).rejects.toMatchObject({ response: { errorCode: 'QR_JOIN_ACCOUNT_NOT_ALLOWED' } });
      await expect(service.acceptForMember(admin, { token })).rejects.toMatchObject({ response: { errorCode: 'QR_JOIN_ACCOUNT_NOT_ALLOWED' } });
    }
    await expect(service.acceptForMember(await account({ profile: false }), { token })).rejects.toMatchObject({ status: 409 });
    expect((await http('POST', '/qr-join/member/open', { token }, hari.token)).body.person.nameEn).toBe('Hari Fictional');
    expect((await http('POST', '/qr-join/member/accept', { token }, hari.token))).toEqual({ status: 200, body: { status: 'JOINED' } });
    expect(await one('SELECT person_id, created_by_qr_at FROM user_accounts WHERE id=$1', [hari.id])).toEqual({ person_id: f.hari, created_by_qr_at: null });
    const status = await service.status(f.sita, id);
    expect(status.joined?.account).toEqual({ name: 'Hari Fictional', contact: expect.stringContaining('…') });
    // Undone: the place is free again and their own sign-in stays.
    await service.undo(f.sita, id);
    expect(await one('SELECT person_id FROM user_accounts WHERE id=$1', [hari.id])).toEqual({ person_id: null });
    expect((await http('GET', '/profile/me', undefined, hari.token)).status).toBe(200);
  });

  it('lets the inviter undo at once, ending the sign-in the code made', async () => {
    const f = await family();
    const { token, id } = await show(f.sita, f.hari);
    const session = await scan(token);
    const other = await family();
    await expect(service.undo(other.sita, id)).rejects.toMatchObject({ status: 404 });
    await expect(service.status(other.sita, id)).rejects.toMatchObject({ status: 404 });
    expect((await http('POST', `/qr-join/codes/${id}/undo`, {}, f.sita.token)).status).toBe(200);
    expect((await http('POST', `/qr-join/codes/${id}/undo`, {}, f.sita.token)).status).toBe(200); // double tap
    expect((await http('GET', '/profile/me', undefined, session.accessToken)).status).toBe(401);
    expect((await http('POST', '/auth/native/refresh', { refreshToken: session.refreshToken })).status).toBe(401);
    expect(await one('SELECT is_claimed, claimed_user_id FROM persons WHERE id=$1', [f.hari])).toEqual({ is_claimed: false, claimed_user_id: null });
    expect(await one('SELECT person_id, created_by_qr_at FROM user_accounts WHERE id=$1', [session.user.id])).toEqual({ person_id: null, created_by_qr_at: null });
    expect((await db.query("SELECT 1 FROM user_roles WHERE user_id=$1 AND role='VERIFIED_MEMBER'", [session.user.id])).rows).toHaveLength(0);
    expect((await service.status(f.sita, id)).status).toBe('UNDONE');
    // The place can be shown again.
    await expect(service.show(f.sita, { personId: f.hari })).resolves.toHaveProperty('link');
  });

  it('ends the inviter\'s own undo after ten minutes, and leaves a disputed join to an administrator', async () => {
    const late = await family();
    const a = await show(late.sita, late.hari); await scan(a.token);
    await db.query("UPDATE qr_join_codes SET used_at=NOW()-INTERVAL '11 minutes' WHERE id=$1", [a.id]);
    await expect(service.undo(late.sita, a.id)).rejects.toMatchObject({ response: { errorCode: 'QR_JOIN_UNDO_OVER' } });
    expect((await service.status(late.sita, a.id)).joined?.undoSecondsLeft).toBe(0);

    // The existing dispute path's undo clears it too.
    const claim = await one<any>('SELECT * FROM profile_claims WHERE id=(SELECT claim_id FROM qr_join_codes WHERE id=$1)', [a.id]);
    await db.transaction(async (tx) => app.get(ClaimsService).undoApprovedJoin(tx, claim, late.sita.id, 'fictional dispute upheld'));
    expect(await one('SELECT status FROM qr_join_codes WHERE id=$1', [a.id])).toEqual({ status: 'UNDONE' });
    expect((await db.query("SELECT 1 FROM user_roles WHERE user_id=$1 AND role='VERIFIED_MEMBER'", [claim.claimant_user_id])).rows).toHaveLength(0);

    const disputed = await family();
    const b = await show(disputed.sita, disputed.hari); await scan(b.token);
    await db.query("UPDATE profile_claims SET status='DISPUTED' WHERE id=(SELECT claim_id FROM qr_join_codes WHERE id=$1)", [b.id]);
    await expect(service.undo(disputed.sita, b.id)).rejects.toMatchObject({ response: { errorCode: 'QR_JOIN_UNDER_REVIEW' } });
  });

  it('does not exist while switched off, and is off by itself anywhere but development and tests', async () => {
    const f = await family();
    const { token } = await show(f.sita, f.hari);
    expect((await http('GET', '/qr-join')).body).toEqual({ on: true });
    for (const off of [() => { process.env.QR_JOIN_ENABLED = 'false'; }, () => { delete process.env.RELATIVE_INVITES_ENABLED; }]) {
      off();
      for (const [method, path] of [['GET', '/qr-join'], ['POST', '/qr-join/open'], ['POST', '/qr-join/accept'], ['POST', '/qr-join/codes'], ['GET', '/qr-join/me']]) {
        expect((await http(method, path, method === 'POST' ? { token } : undefined, f.sita.token)).status).toBe(404);
      }
      delete process.env.QR_JOIN_ENABLED; process.env.RELATIVE_INVITES_ENABLED = 'true';
    }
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
      const session = await scan(code.token);
      // Count these joins as the busy inviter's.
      await db.query('UPDATE qr_join_codes SET inviter_user_id=$1 WHERE id=$2 AND used_by=$3', [busy.sita.id, code.id, session.user.id]);
    }
    await expect(scan(token)).rejects.toMatchObject(GONE);

    const statuses: number[] = [];
    for (let i = 0; i < 12; i++) statuses.push((await http('POST', '/qr-join/open', { token: 'B'.repeat(43) })).status);
    expect(statuses).toContain(429);
    expect(statuses.filter((s) => s === 404).length).toBeLessThanOrEqual(10);
  });

  it('asks for the minimum age while one applies', async () => {
    const config = app.get<AppConfig>(APP_CONFIG);
    const minAge = config.minAge as { enforcementEnabled: boolean; years: number };
    minAge.enforcementEnabled = true;
    try {
      const f = await family();
      const { token } = await show(f.sita, f.hari);
      expect((await service.preview({ token })).minimumAge).toBe(minAge.years);
      await expect(scan(token)).rejects.toMatchObject({ response: { errorCode: 'QR_JOIN_AGE_NEEDED' } });
      const session = await service.accept({ token, ofAge: true }, FROM);
      expect((await one<{ at: Date | null }>('SELECT min_age_attested_at AS at FROM user_accounts WHERE id=$1', [session.user.id])).at).not.toBeNull();
    } finally { minAge.enforcementEnabled = false; }
  });

  it('lets such a member add a first email long after joining, and only the first', async () => {
    const f = await family();
    const session = await scan((await show(f.sita, f.hari)).token);
    await db.query("UPDATE user_sessions SET authenticated_at=NOW()-INTERVAL '1 day' WHERE user_id=$1", [session.user.id]);
    const email = `parent-${randomUUID()}@example.test`;
    const asked = await http('POST', '/auth/email/link/request', { email }, session.accessToken);
    expect(asked.status).toBe(200);
    let code: string | undefined;
    for (let i = 0; i < 50 && !code; i++) { code = capture.takeCode(email); if (!code) await new Promise((r) => setTimeout(r, 20)); }
    await new Promise((r) => setTimeout(r, 100));
    expect(await http('POST', '/auth/email/link/verify', { otpSessionId: asked.body.otpSessionId, code }, session.accessToken)).toMatchObject({ status: 200, body: { linked: true } });
    expect((await http('GET', '/qr-join/me', undefined, session.accessToken)).body).toEqual({ needsEmail: false });
    // With a way back in, the usual rule is back.
    expect((await http('POST', '/auth/email/link/request', { email: `again-${randomUUID()}@example.test` }, session.accessToken)).status).toBe(403);
  });

  it('lets such a member delete the account, which has nowhere to send a code', async () => {
    const f = await family();
    const session = await scan((await show(f.sita, f.hari)).token);
    const challenge = await http('POST', '/me/delete-challenge', {}, session.accessToken);
    expect(challenge.body.confirmCode).toMatch(/^\d{6}$/);
    const done = await http('POST', '/me/delete', { challengeId: challenge.body.challengeId, otp: challenge.body.confirmCode }, session.accessToken);
    expect(done.status).toBeLessThan(300);
    expect((await one<{ at: Date | null }>('SELECT deletion_effective_at AS at FROM user_accounts WHERE id=$1', [session.user.id])).at).not.toBeNull();
    // Nobody else gets the code handed to them.
    await expect(app.get(ProfileService).requestAccountDeletionChallenge(f.sita.id)).resolves.not.toHaveProperty('confirmCode');
  });
});
