import { randomUUID } from 'crypto';
import { INestApplication } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import request = require('supertest');
import { Role } from '@kashyap/contracts';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { UserRepository } from '../src/database/repositories/user.repository';
import { AuthService } from '../src/modules/auth/auth.service';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

describe('Members: accounts as a Super Admin manages them (PostgreSQL/HTTP)', () => {
  let iso: DisposableDatabase, app: INestApplication, db: DatabaseService, users: UserRepository, auth: AuthService;

  beforeAll(async () => {
    iso = await createDisposableDatabase('members');
    process.env.DB_NAME = iso.dbName;
    const module = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = module.createNestApplication();
    await app.init();
    db = module.get(DatabaseService);
    users = module.get(UserRepository);
    auth = module.get(AuthService);
    await assertDatabaseIsolation(db, iso.dbName);
  });
  afterAll(async () => { await app?.close(); await iso?.drop(); });

  async function member(fullName: string, ...roles: Role[]) {
    const phone = `+97798${Math.floor(10000000 + Math.random() * 90000000)}`;
    const id = (await db.query(
      'INSERT INTO user_accounts (phone_number, is_phone_verified, unlinked_profile) VALUES ($1, TRUE, $2) RETURNING id',
      [phone, JSON.stringify({ personalProfile: { fullName } })])).rows[0].id as string;
    for (const role of roles) await users.assignRole(id, role);
    const session = await auth.createVerifiedSession(
      (await users.findById(id))!, { deviceInfo: { platform: 'web' } } as never, '127.0.0.1', 'test', randomUUID());
    return { id, phone, token: session.accessToken, refresh: session.refreshToken! };
  }
  const call = (token: string, method: 'get' | 'post', path: string, body?: object) =>
    request(app.getHttpServer())[method](path).set('Authorization', `Bearer ${token}`).send(body);
  const superCount = async () => (await db.query(
    `SELECT count(*)::int AS n FROM user_roles r JOIN user_accounts u ON u.id = r.user_id
     WHERE r.role = 'SUPER_ADMIN' AND NOT u.is_suspended`)).rows[0].n as number;

  it('lists and searches accounts for Super Admins only, with contact details partly hidden', async () => {
    const admin = await member('Fictional Head Admin', Role.SUPER_ADMIN);
    const asked = await member('Fictional Searchable Cousin', Role.REGISTERED_USER);
    await db.query('INSERT INTO account_email_identities (email, user_id) VALUES ($1, $2)', ['searchable.cousin@example.test', asked.id]);
    const found = await call(admin.token, 'get', '/admin/members?q=Searchable').expect(200);
    expect(found.body.total).toBe(1);
    expect(found.body.items[0]).toMatchObject({ id: asked.id, name: 'Fictional Searchable Cousin', email: 'se***@example.test', status: 'ACTIVE' });
    expect(found.body.items[0].phone).toBe(`${asked.phone.slice(0, 4)}******${asked.phone.slice(-2)}`);
    expect(JSON.stringify(found.body)).not.toContain(asked.phone);
    expect(found.body.items[0].lastSeenAt).toBeTruthy();
    // A percent sign is text, not a wildcard.
    expect((await call(admin.token, 'get', '/admin/members?q=%25').expect(200)).body.total).toBe(0);
    for (const other of [await member('Fictional Branch Helper', Role.BRANCH_ADMIN), await member('Fictional Central', Role.CENTRAL_ADMIN), asked]) {
      await call(other.token, 'get', '/admin/members').expect(403);
      await call(other.token, 'get', `/admin/members/${admin.id}`).expect(403);
      await call(other.token, 'post', `/admin/members/${admin.id}/suspend`, { reason: 'Not permitted' }).expect(403);
    }
  });

  it('suspends with a reason, ends every session at once, and restores', async () => {
    const admin = await member('Fictional Suspending Admin', Role.SUPER_ADMIN);
    const target = await member('Fictional Lost Phone', Role.REGISTERED_USER);
    await call(target.token, 'get', '/auth/me').expect(200);
    await call(admin.token, 'post', `/admin/members/${target.id}/suspend`, { reason: ' ' }).expect(400);
    await call(admin.token, 'post', `/admin/members/${admin.id}/suspend`, { reason: 'Fictional self suspension' }).expect(403);
    const done = await call(admin.token, 'post', `/admin/members/${target.id}/suspend`, { reason: 'Fictional lost phone' }).expect(200);
    expect(done.body).toMatchObject({ status: 'SUSPENDED', suspensionReason: 'Fictional lost phone', signedInDevices: 0 });
    await call(target.token, 'get', '/auth/me').expect(403);
    const restored = await call(admin.token, 'post', `/admin/members/${target.id}/restore`, { reason: 'Fictional phone found' }).expect(200);
    expect(restored.body).toMatchObject({ status: 'ACTIVE', suspensionReason: null });
    // Restoring does not bring the ended sessions back.
    await call(target.token, 'get', '/auth/me').expect(401);
    await request(app.getHttpServer()).post('/auth/refresh').send({ refreshToken: target.refresh }).expect(401);
    const events = await db.query(
      "SELECT action, new_value FROM audit_outbox WHERE entity_id = $1 AND action LIKE 'ACCOUNT_%' ORDER BY created_at", [target.id]);
    expect(events.rows.map((r) => r.action)).toEqual(['ACCOUNT_SUSPEND', 'ACCOUNT_RESTORE']);
  });

  it('keeps one Super Admin when two remove each other at the same moment', async () => {
    await db.query("DELETE FROM user_roles WHERE role = 'SUPER_ADMIN'");
    for (let round = 0; round < 3; round++) {
      const a = await member(`Fictional Admin A${round}`, Role.SUPER_ADMIN);
      const b = await member(`Fictional Admin B${round}`, Role.SUPER_ADMIN);
      const suspend = (from: typeof a, to: typeof a) => call(from.token, 'post', `/admin/members/${to.id}/suspend`, { reason: 'Fictional race' });
      const statuses = (await Promise.all([suspend(a, b), suspend(b, a)])).map((r) => r.status);
      expect(statuses.filter((s) => s === 200)).toHaveLength(1);
      expect(await superCount()).toBe(1);
      await db.query("DELETE FROM user_roles WHERE role = 'SUPER_ADMIN'");

      const c = await member(`Fictional Admin C${round}`, Role.SUPER_ADMIN);
      const d = await member(`Fictional Admin D${round}`, Role.SUPER_ADMIN);
      const remove = (from: typeof c, to: typeof c) => call(from.token, 'post', '/auth/roles/revoke', { userId: to.id, role: Role.SUPER_ADMIN });
      await Promise.all([remove(c, d), remove(d, c)]);
      expect(await superCount()).toBe(1);
      await db.query("DELETE FROM user_roles WHERE role = 'SUPER_ADMIN'");
    }
  });
});
