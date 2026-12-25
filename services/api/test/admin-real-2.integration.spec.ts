import * as request from 'supertest';
import { createHash, randomUUID } from 'crypto';
import { Role } from '@kashyap/contracts';
import { FamilyFixture, familyFixture } from './helpers/family-fixture';

describe('ADMIN-REAL-2 (PostgreSQL/HTTP)', () => {
  let f: FamilyFixture;
  const http = () => request(f.app.getHttpServer());

  const accountWithRoles = async (roles: Array<{ role: Role; branchId?: string | null }>, name?: string) => {
    const id = await f.account();
    await f.db.query('DELETE FROM user_roles WHERE user_id = $1', [id]);
    for (const r of roles) {
      await f.db.query('INSERT INTO user_roles (user_id, role, branch_id) VALUES ($1, $2, $3)', [id, r.role, r.branchId ?? null]);
    }
    if (name) {
      await f.db.query(
        `UPDATE user_accounts SET unlinked_profile = jsonb_build_object('personalProfile', jsonb_build_object('fullName', $2::text)) WHERE id = $1`,
        [id, name],
      );
    }
    return { id, token: await f.token(id) };
  };

  beforeAll(async () => {
    f = await familyFixture('kashyap_admin_real_2');
  }, 180000);

  afterAll(async () => {
    await f?.close();
  });

  it('migration 136 allows NULL generation for unknown imported people', async () => {
    const id = randomUUID();
    await f.db.query(
      `INSERT INTO persons (id, branch_id, generation, gender, living_status) VALUES ($1, $2, NULL, 'UNKNOWN', 'LIVING')`,
      [id, f.branchId],
    );
    const row = (await f.db.query('SELECT generation FROM persons WHERE id = $1', [id])).rows[0];
    expect(row.generation).toBeNull();
  });

  it('not-joined reports last invitation date, status, and count without leaking secrets', async () => {
    const admin = await accountWithRoles([{ role: Role.BRANCH_ADMIN, branchId: f.branchId }]);
    const invited = await f.person('Already Invited Person');
    const neverInvited = await f.person('Never Invited Person');

    const tokenHash = createHash('sha256').update(randomUUID()).digest('hex');
    const recipientHash = createHash('sha256').update('fictional@example.test').digest('hex');
    const payloadHash = createHash('sha256').update('payload').digest('hex');
    await f.db.query(
      `INSERT INTO person_link_invitations
         (target_person_id, issuer_user_id, recipient_channel, recipient_hash, token_hash, creation_key, payload_hash, reason, created_at, expires_at)
       VALUES ($1, $2, 'EMAIL', $3, $4, $5, $6, 'Fictional invite', NOW() - INTERVAL '2 days', NOW() - INTERVAL '1 day')`,
      [invited, admin.id, recipientHash, tokenHash, randomUUID(), payloadHash],
    );

    const res = await http().get('/admin/not-joined').set('Authorization', `Bearer ${admin.token}`).expect(200);
    const bodyText = JSON.stringify(res.body);
    expect(bodyText).not.toContain('fictional@example.test');
    expect(bodyText).not.toContain(tokenHash);
    expect(bodyText).not.toContain(recipientHash);

    const rowInvited = res.body.items.find((i: any) => i.id === invited);
    const rowFresh = res.body.items.find((i: any) => i.id === neverInvited);
    expect(rowInvited).toMatchObject({ inviteCount: 1, lastInvitedStatus: 'EXPIRED' });
    expect(typeof rowInvited.lastInvitedAt).toBe('string');
    expect(rowFresh).toMatchObject({ inviteCount: 0, lastInvitedAt: null, lastInvitedStatus: null });
  });

  it('missing-details lists birth, photo, and parent gaps scoped to the admin branch', async () => {
    const elsewhere = (await f.db.query('SELECT id FROM branches WHERE id <> $1 LIMIT 1', [f.branchId])).rows[0].id;
    const branchAdmin = await accountWithRoles([{ role: Role.BRANCH_ADMIN, branchId: f.branchId }]);
    const member = await accountWithRoles([{ role: Role.REGISTERED_USER }]);

    const parent = await f.person('Parent With Date');
    await f.db.query('UPDATE persons SET birth_year_bs = 2000 WHERE id = $1', [parent]);

    const childMissingPhoto = await f.person('Child Missing Photo');
    await f.db.query('UPDATE persons SET birth_year_bs = 2030 WHERE id = $1', [childMissingPhoto]);
    await f.db.query(
      `INSERT INTO parent_links (parent_id, child_id, parent_type, confidence) VALUES ($1, $2, 'BIOLOGICAL', 'VERIFIED')`,
      [parent, childMissingPhoto],
    );

    const otherBranchPerson = (
      await f.db.query(
        `INSERT INTO persons (branch_id, generation, gender, living_status) VALUES ($1, 1, 'UNKNOWN', 'LIVING') RETURNING id`,
        [elsewhere],
      )
    ).rows[0].id;

    // Member is refused
    await http().get('/admin/missing-details').set('Authorization', `Bearer ${member.token}`).expect(403);

    // Branch admin sees their own branch only, with accurate missing flags
    const res = await http().get('/admin/missing-details').set('Authorization', `Bearer ${branchAdmin.token}`).expect(200);
    const ids = res.body.items.map((i: any) => i.id);
    expect(ids).toContain(parent);
    expect(ids).toContain(childMissingPhoto);
    expect(ids).not.toContain(otherBranchPerson);

    const pRow = res.body.items.find((i: any) => i.id === parent);
    expect(pRow.missing).toContain('parents');
    expect(pRow.missing).toContain('photo');
    expect(pRow.missing).not.toContain('birth');

    const cRow = res.body.items.find((i: any) => i.id === childMissingPhoto);
    expect(cRow.missing).toEqual(['photo']);

    // Filter by missing=parents excludes the child who has a parent
    const filtered = await http().get('/admin/missing-details?missing=parents').set('Authorization', `Bearer ${branchAdmin.token}`).expect(200);
    expect(filtered.body.items.map((i: any) => i.id)).not.toContain(childMissingPhoto);
  });

  it('audit history shows the real actor name and SUPER_ADMIN role even when legacy role was REGISTERED_USER', async () => {
    const superAdmin = await accountWithRoles(
      [
        { role: Role.REGISTERED_USER },
        { role: Role.SUPER_ADMIN },
      ],
      'Fictional Super Volunteer',
    );
    const entityId = randomUUID();
    await f.db.query(
      `INSERT INTO audit_logs (action, entity_type, entity_id, actor_id, actor_role, prev_record_hash, current_record_hash)
       VALUES ('TEST_SUPER_ACTION', 'person', $1, $2, 'REGISTERED_USER', 'prev', $3)`,
      [entityId, superAdmin.id, createHash('sha256').update(entityId).digest('hex')],
    );

    const res = await http().get(`/audit?entityId=${entityId}`).set('Authorization', `Bearer ${superAdmin.token}`).expect(200);
    expect(res.body.items).toHaveLength(1);
    expect(res.body.items[0].actorName).toBe('Fictional Super Volunteer');
    expect(res.body.items[0].actorRole).toBe('SUPER_ADMIN');
  });

  it('duplicate candidates sort weak matches after strong ones', async () => {
    const superAdmin = await accountWithRoles([{ role: Role.SUPER_ADMIN }]);
    const p1 = await f.person('Strong One');
    const p2 = await f.person('Strong Two');
    const p3 = await f.person('Weak One');
    const p4 = await f.person('Weak Two');

    const [a1, b1] = [p1, p2].sort();
    const [a2, b2] = [p3, p4].sort();

    await f.db.query(
      `INSERT INTO duplicate_candidates (person_a_id, person_b_id, confidence_score, detection_signals, status)
       VALUES
         ($1, $2, 0.92, '{"nameSimilarity": 0.95, "sharedParentsCount": 1, "sameBranch": true}'::jsonb, 'DETECTED'),
         ($3, $4, 0.55, '{"nameSimilarity": 0.09, "sharedParentsCount": 0, "sameBranch": true}'::jsonb, 'DETECTED')`,
      [a1, b1, a2, b2],
    );

    const res = await http().get('/genealogy/duplicates/candidates?status=DETECTED').set('Authorization', `Bearer ${superAdmin.token}`).expect(200);
    const items: Array<{ personAId: string; personBId: string }> = res.body.items;
    const idxStrong = items.findIndex((i) => i.personAId === a1 && i.personBId === b1);
    const idxWeak = items.findIndex((i) => i.personAId === a2 && i.personBId === b2);
    expect(idxStrong).toBeGreaterThanOrEqual(0);
    expect(idxWeak).toBeGreaterThan(idxStrong);
  });
});
