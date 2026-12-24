import * as request from 'supertest';
import { Role } from '@kashyap/contracts';
import { FamilyFixture, familyFixture } from './helpers/family-fixture';

/** ADMIN-REAL: the portal lists gotras that may only be the old default, and never changes one by itself. */
describe('Gotra to check (PostgreSQL/HTTP)', () => {
  let f: FamilyFixture;
  const http = () => request(f.app.getHttpServer());
  const adminOf = async (branchId: string, role = Role.BRANCH_ADMIN) => {
    const id = await f.account();
    await f.db.query('DELETE FROM user_roles WHERE user_id = $1', [id]);
    await f.db.query('INSERT INTO user_roles (user_id, role, branch_id) VALUES ($1, $2, $3)', [id, role, branchId]);
    return f.token(id);
  };
  /** A person recorded before (or after) gotra could be left unknown. */
  const person = async (name: string, gotra: string | null, before = true) => {
    const id = await f.person(name);
    await f.db.query(
      `UPDATE persons SET gotra = $2, created_at = CASE WHEN $3 THEN (SELECT applied_at - INTERVAL '1 day' FROM schema_migrations WHERE version = '126')
                                                       ELSE CURRENT_TIMESTAMP + INTERVAL '1 minute' END WHERE id = $1`,
      [id, gotra, before]);
    return id;
  };
  const list = async (token: string) => (await http().get('/admin/gotra-check').set('Authorization', `Bearer ${token}`).expect(200)).body;
  const ids = async (token: string) => (await list(token)).items.map((i: { id: string }) => i.id);
  const confirm = (token: string, id: string) => http().post(`/admin/gotra-check/${id}/confirm`).set('Authorization', `Bearer ${token}`);
  const gotraOf = async (id: string) => (await f.db.query('SELECT gotra, version FROM persons WHERE id = $1', [id])).rows[0];

  beforeAll(async () => { f = await familyFixture('kashyap_gotra'); }, 180000);
  afterAll(async () => { await f?.close(); });

  it('lists only old default values, and confirming changes no value', async () => {
    const admin = await adminOf(f.branchId);
    const old = await person('Old Default', 'कश्यप');
    const other = await person('Another Gotra', 'वशिष्ठ');
    const unknown = await person('No Gotra', null);
    const newer = await person('Entered Since', 'कश्यप', false);
    const found = await ids(admin);
    expect(found).toContain(old);
    for (const id of [other, unknown, newer]) expect(found).not.toContain(id);

    const before = await gotraOf(old);
    await confirm(admin, old).expect(200);
    await confirm(admin, old).expect(200);
    expect(await ids(admin)).not.toContain(old);
    expect(await gotraOf(old)).toEqual(before);
    const audits = await f.db.query("SELECT 1 FROM audit_outbox WHERE action = 'GENEALOGY_CONFIRM_GOTRA' AND entity_id = $1", [old]);
    expect(audits.rowCount).toBe(1);
  });

  it('a gotra set or cleared by hand leaves the list; saving the same value does not', async () => {
    const admin = await adminOf(f.branchId);
    const edit = async (id: string, gotra: string | null) => http().patch(`/genealogy/people/${id}`)
      .set('Authorization', `Bearer ${admin}`)
      .send({ gotra, version: (await gotraOf(id)).version, justificationReason: 'Made-up reason for the test' }).expect(200);
    const same = await person('Saved Unchanged', 'कश्यप');
    await edit(same, 'कश्यप');
    expect(await ids(admin)).toContain(same);
    const cleared = await person('Cleared Then Set', 'कश्यप');
    await edit(cleared, null);
    expect((await gotraOf(cleared)).gotra).toBeNull();
    await edit(cleared, 'कश्यप');
    expect(await ids(admin)).not.toContain(cleared);
  });

  it('another branch is neither listed nor confirmable, and members have no access', async () => {
    const mine = await person('Branch Own', 'कश्यप');
    const elsewhere = (await f.db.query('SELECT id FROM branches WHERE id <> $1 LIMIT 1', [f.branchId])).rows[0].id;
    const outsider = await adminOf(elsewhere, Role.BRANCH_VERIFIER);
    expect(await ids(outsider)).not.toContain(mine);
    await confirm(outsider, mine).expect(404);
    const member = await f.token(await f.account());
    await http().get('/admin/gotra-check').set('Authorization', `Bearer ${member}`).expect(403);
    await confirm(member, mine).expect(403);
  });

  it('not joined yet: living grown-ups without an account, in my branches only', async () => {
    const admin = await adminOf(f.branchId);
    const invitable = await person('Still Invite', null);
    const joined = await person('Has Joined', null);
    await f.link(await f.account(), joined);
    const passed = await person('Passed Away', null);
    await f.db.query("UPDATE persons SET living_status = 'DECEASED' WHERE id = $1", [passed]);
    const child = await person('Small Child', null);
    await f.db.query('UPDATE persons SET is_minor_protected = TRUE WHERE id = $1', [child]);
    const get = async (token: string) => (await http().get('/admin/not-joined').set('Authorization', `Bearer ${token}`).expect(200))
      .body.items.map((i: { id: string }) => i.id);
    const found = await get(admin);
    expect(found).toContain(invitable);
    for (const id of [joined, passed, child]) expect(found).not.toContain(id);
    const elsewhere = (await f.db.query('SELECT id FROM branches WHERE id <> $1 LIMIT 1', [f.branchId])).rows[0].id;
    expect(await get(await adminOf(elsewhere))).not.toContain(invitable);
    await http().get('/admin/not-joined').set('Authorization', `Bearer ${await f.token(await f.account())}`).expect(403);
  });
});
