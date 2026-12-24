import * as fs from 'fs';
import * as path from 'path';
import * as request from 'supertest';
import { randomUUID } from 'crypto';
import { Role } from '@kashyap/contracts';
import { FamilyFixture, familyFixture } from './helpers/family-fixture';

/** TREE-CIRCLES: a marriage an admin adds is verified, the older ones wait in the portal, a disputed one never is. */
describe('Marriages: verified by an admin (PostgreSQL/HTTP)', () => {
  let f: FamilyFixture;
  let admin: { id: string; token: string };
  const http = () => request(f.app.getHttpServer());
  const migration = (file: string) => fs.readFileSync(path.resolve(__dirname, '../../../database/migrations', file), 'utf8');

  const adminOf = async (branchId: string, role = Role.BRANCH_ADMIN) => {
    const id = await f.account();
    await f.db.query('DELETE FROM user_roles WHERE user_id = $1', [id]);
    await f.db.query('INSERT INTO user_roles (user_id, role, branch_id) VALUES ($1, $2, $3)', [id, role, branchId]);
    return { id, token: await f.token(id) };
  };
  const couple = async (name: string) => [await f.person(`${name} One`), await f.person(`${name} Two`)] as const;
  const old = async (a: string, b: string, more: { createdBy?: string; at?: string } = {}) => {
    for (const [x, y] of [[a, b], [b, a]]) {
      await f.db.query('INSERT INTO spouse_links (person_id, spouse_id, created_by, created_at) VALUES ($1, $2, $3, COALESCE($4::timestamptz, NOW()))',
        [x, y, more.createdBy ?? null, more.at ?? null]);
    }
  };
  const confidence = async (a: string, b: string) =>
    (await f.db.query('SELECT confidence FROM spouse_links WHERE (person_id, spouse_id) IN (($1, $2), ($2, $1)) ORDER BY 1', [a, b])).rows.map((r) => r.confidence);
  const askToRemove = async (a: string, b: string) => f.db.query(
    `INSERT INTO genealogy_change_requests (target_person_id, requester_user_id, request_type, proposed_changes, reason)
     VALUES ($1, $2, 'REMOVE_SPOUSE_LINK', $3, 'Made-up reason')`, [a, admin.id, JSON.stringify({ spousePersonId: b })]);
  const waiting = async (token: string) => (await http().get('/admin/marriages/waiting').set('Authorization', `Bearer ${token}`).expect(200)).body;
  const verify = (token: string, a: string, b: string) => http().post(`/admin/marriages/${a}/${b}/verify`).set('Authorization', `Bearer ${token}`);
  const add = (a: string, b: string) => http().post(`/genealogy/people/${a}/spouses`).set('Authorization', `Bearer ${admin.token}`).send({ spouseId: b });

  beforeAll(async () => {
    f = await familyFixture('kashyap_marriages');
    admin = await adminOf(f.branchId);
  }, 180000);
  afterAll(async () => { await f?.close(); });

  it('a marriage an admin adds is verified at once, both ways, and opens the family', async () => {
    const [a, b] = await couple('Added');
    await add(a, b).expect(201);
    expect(await confidence(a, b)).toEqual(['VERIFIED', 'VERIFIED']);
    const row = (await f.db.query('SELECT created_by, provenance FROM spouse_links WHERE person_id = $1', [a])).rows[0];
    expect([row.created_by, row.provenance.verifiedBy]).toEqual([admin.id, admin.id]);
    const member = await f.account();
    await f.link(member, a);
    await http().get(`/genealogy/people/${b}`).set('Authorization', `Bearer ${await f.token(member)}`).expect(200);
  });

  it('a spouse named while adding a person is verified too', async () => {
    const other = await f.person('Known Spouse');
    const made = await http().post('/genealogy/people').set('Authorization', `Bearer ${admin.token}`).send({
      branchId: f.branchId, generation: 3, gender: 'FEMALE', livingStatus: 'LIVING', birthYearBs: 2040,
      names: [{ language: 'en', firstName: 'Brandnew', lastName: 'Madeup', fullName: 'Brandnew Madeup', isPrimary: true }],
      spousePersonIds: [{ personId: other, status: 'CURRENT' }], justificationReason: 'Made-up reason for the test',
    });
    expect(made.status).toBe(201);
    expect(await confidence(made.body.id, other)).toEqual(['VERIFIED', 'VERIFIED']);
  });

  it('adding again verifies an older row, but not one somebody disputes', async () => {
    const [a, b] = await couple('Older');
    await old(a, b);
    await add(a, b).expect(201);
    expect(await confidence(a, b)).toEqual(['VERIFIED', 'VERIFIED']);
    const [c, d] = await couple('Fought');
    await old(c, d);
    await askToRemove(d, c);
    await add(c, d).expect(201);
    expect(await confidence(c, d)).toEqual(['UNVERIFIED', 'UNVERIFIED']);
  });

  it('lists each waiting couple once; one press verifies it, with one audit record', async () => {
    const [a, b] = await couple('Waiting');
    await old(a, b);
    const has = (list: { items: { people: { id: string }[] }[] }) => list.items.filter((m) => m.people.some((p) => p.id === a)).length;
    expect(has(await waiting(admin.token))).toBe(1);
    const answers = await Promise.all([verify(admin.token, a, b), verify(admin.token, b, a)]);
    expect(answers.map((r) => r.status)).toEqual([200, 200]);
    expect(await confidence(a, b)).toEqual(['VERIFIED', 'VERIFIED']);
    expect(has(await waiting(admin.token))).toBe(0);
    const audits = await f.db.query("SELECT actor_id FROM audit_outbox WHERE action = 'GENEALOGY_VERIFY_SPOUSE_LINK' AND entity_id IN ($1, $2)", [`${a}_${b}`, `${b}_${a}`]);
    expect(audits.rows).toEqual([{ actor_id: admin.id }]);
  });

  it('a disputed marriage is shown as disputed and cannot be verified', async () => {
    const [a, b] = await couple('Disputed');
    await old(a, b);
    await askToRemove(a, b);
    expect((await waiting(admin.token)).items.find((m: { people: { id: string }[] }) => m.people.some((p) => p.id === a)).disputed).toBe(true);
    await verify(admin.token, a, b).expect(409);
    expect(await confidence(a, b)).toEqual(['UNVERIFIED', 'UNVERIFIED']);
  });

  it('another branch neither sees nor verifies it, and gets the same answer as for no marriage; members get nothing', async () => {
    const [a, b] = await couple('Elsewhere');
    await old(a, b);
    const branch = (await f.db.query("INSERT INTO branches (code, name_nepali, name_english) VALUES ('B-FAR', 'परीक्षण', 'Far Branch') RETURNING id")).rows[0].id;
    const far = await adminOf(branch);
    expect((await waiting(far.token)).items).toEqual([]);
    const plain = (body: object) => JSON.stringify(body).replace(/"(requestId|timestamp|path)":"[^"]*"/g, '');
    const refused = await verify(far.token, a, b).expect(404);
    const nobody = await verify(far.token, randomUUID(), randomUUID()).expect(404);
    expect(plain(refused.body)).toBe(plain(nobody.body));
    const member = await f.account();
    await f.link(member, a);
    const token = await f.token(member);
    await http().get('/admin/marriages/waiting').set('Authorization', `Bearer ${token}`).expect(403);
    await verify(token, a, b).expect(403);
  });

  it('migration 120 verifies what an admin added, and leaves the rest and every disputed one', async () => {
    const sql = migration('120_family_circles.sql');
    const backfill = sql.slice(sql.indexOf('WITH admins AS'));
    const undo = migration('120_family_circles.down.sql');
    const audit = (action: string, entityId: string, actorId: string, at: string) => f.db.query(
      "INSERT INTO audit_outbox (action, entity_type, entity_id, actor_id, actor_role, created_at) VALUES ($1, 'spouse_link', $2, $3, 'VERIFIED_MEMBER', $4)",
      [action, entityId, actorId, at]);
    const at = '2026-01-01T10:00:00.123456Z';
    const member = await f.account();
    const [byRow, byRecord, withPerson, untraced, byMember, removedBefore, disputed, claimed] = await Promise.all(
      ['Row', 'Record', 'Person', 'Untraced', 'Member', 'Before', 'Request', 'Claimed'].map((n) => couple(`Old ${n}`)));
    await old(...byRow, { createdBy: admin.id });
    await old(...byRecord, { at });
    await audit('GENEALOGY_ADD_SPOUSE_LINK', `${byRecord[1]}_${byRecord[0]}`, admin.id, at);
    await old(...withPerson, { at });
    await audit('GENEALOGY_CREATE_PERSON', withPerson[0], admin.id, at);
    await old(...untraced);
    await old(...byMember, { createdBy: member });
    await old(...removedBefore, { at });
    await audit('GENEALOGY_ADD_SPOUSE_LINK', `${removedBefore[0]}_${removedBefore[1]}`, admin.id, '2025-12-01T00:00:00Z');
    await old(...disputed, { createdBy: admin.id });
    await askToRemove(disputed[1], disputed[0]);
    await old(...claimed, { createdBy: admin.id });
    await f.db.query(
      `INSERT INTO profile_claims (target_person_id, claimant_user_id, status, relationship_description, statement_of_truth, version)
       VALUES ($1, $2, 'DISPUTED', 'Fictional', TRUE, 1)`, [claimed[0], member]);

    await f.db.query(backfill);
    for (const pair of [byRow, byRecord, withPerson]) expect(await confidence(...pair)).toEqual(['VERIFIED', 'VERIFIED']);
    for (const pair of [untraced, byMember, removedBefore, disputed, claimed]) expect(await confidence(...pair)).toEqual(['UNVERIFIED', 'UNVERIFIED']);

    await f.db.query(undo.slice(undo.indexOf('UPDATE spouse_links')));
    expect(await confidence(...byRow)).toEqual(['UNVERIFIED', 'UNVERIFIED']);
  });
});
