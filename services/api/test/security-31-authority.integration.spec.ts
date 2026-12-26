import * as supertest from 'supertest';
import { ChangeRequestStatus, ChangeRequestType, Role } from '@kashyap/contracts';
import { ChangeRequestsService } from '../src/modules/change-requests/change-requests.service';
import { GenealogyService } from '../src/modules/genealogy/genealogy.service';
import { LinkService } from '../src/modules/genealogy/link.service';
import { familyFixture, FamilyFixture } from './helpers/family-fixture';

// SECURITY-31 H1–H5: an admin of one branch has no say over another branch, or over a record with no branch.
// Fictional people only.
describe('SECURITY-31 branch authority (PostgreSQL)', () => {
  let f: FamilyFixture;
  let cr: ChangeRequestsService;
  let genealogy: GenealogyService;
  let links: LinkService;
  let otherBranch: string;

  beforeAll(async () => {
    f = await familyFixture('security_31_authority');
    cr = f.moduleRef.get(ChangeRequestsService);
    genealogy = f.moduleRef.get(GenealogyService, { strict: false });
    links = f.moduleRef.get(LinkService, { strict: false });
    otherBranch = (await f.db.query(
      "INSERT INTO branches (code, name_nepali, name_english) VALUES ('B-SEC2','परीक्षण दुई','Second Fictional Branch') RETURNING id",
    )).rows[0].id;
  }, 120000);
  afterAll(async () => { if (f) await f.close(); });

  const actor = async (assignments: Array<[Role, string | null]>) => {
    const id = await f.account(null, Role.REGISTERED_USER);
    for (const [role, branchId] of assignments) {
      await f.db.query('INSERT INTO user_roles (user_id, role, branch_id) VALUES ($1, $2, $3)', [id, role, branchId]);
    }
    return {
      id,
      roles: assignments.map(([role]) => role),
      roleAssignments: assignments.map(([role, branchId]) => ({ role, branchId })),
      branchIds: assignments.map(([, branchId]) => branchId).filter((b): b is string => !!b),
    } as never as Parameters<ChangeRequestsService['reviewRequest']>[1];
  };
  const branchAdmin = () => actor([[Role.BRANCH_ADMIN, f.branchId]]);
  const superAdmin = () => actor([[Role.SUPER_ADMIN, null]]);
  const centralAdmin = () => actor([[Role.CENTRAL_ADMIN, null]]);

  const personIn = async (branchId: string | null, name: string, extra = '') => {
    const id = await f.person(name);
    await f.db.query(`UPDATE persons SET branch_id = $2 ${extra} WHERE id = $1`, [id, branchId]);
    return id;
  };
  const request = async (type: ChangeRequestType, target: string | null, changes: Record<string, unknown>) =>
    (await f.db.query(
      `INSERT INTO genealogy_change_requests (request_type, status, target_person_id, requester_user_id, proposed_changes, base_version, reason)
       VALUES ($1, 'PENDING', $2, $3, $4, 1, 'Fictional') RETURNING id`,
      [type, target, await f.account(), JSON.stringify(changes)],
    )).rows[0].id as string;
  const approve = (id: string, who: Parameters<ChangeRequestsService['reviewRequest']>[1]) =>
    cr.reviewRequest(id, who, { status: ChangeRequestStatus.APPROVED, reviewNotes: 'Fictional' });
  const linked = async (table: 'parent_links' | 'spouse_links', a: string, b: string) =>
    ((await f.db.query(
      table === 'parent_links'
        ? 'SELECT 1 FROM parent_links WHERE parent_id = $1 AND child_id = $2'
        : 'SELECT 1 FROM spouse_links WHERE person_id = $1 AND spouse_id = $2', [a, b],
    )).rowCount ?? 0) > 0;

  it('H1: a new person is approved only by an admin of its branch; with no branch, only by a main admin', async () => {
    const admin = await branchAdmin();
    for (const [branchId, tag] of [[otherBranch, 'Otherbranch'], [null, 'Nobranch']] as const) {
      const id = await request(ChangeRequestType.NEW_PERSON, null, { primaryNameEnglish: `${tag} Zed`, ...(branchId ? { branchId } : {}) });
      await expect(approve(id, admin)).rejects.toMatchObject({ status: 403 });
      await expect(cr.requestCorrection(id, admin, 'Fictional note')).rejects.toMatchObject({ status: 403 });
      await expect(cr.escalate(id, admin, 'Fictional note')).rejects.toMatchObject({ status: 403 });
      await expect(cr.getRequestById(id, admin)).rejects.toMatchObject({ status: 403 });
      expect((await cr.listRequests(admin)).map((r) => r.id)).not.toContain(id);
      expect((await approve(id, await superAdmin())).status).toBe('APPROVED');
    }
    const own = await request(ChangeRequestType.NEW_PERSON, null, { primaryNameEnglish: 'Ownbranch Quill', branchId: f.branchId });
    expect((await cr.listRequests(admin)).map((r) => r.id)).toContain(own);
    expect((await approve(own, admin)).status).toBe('APPROVED');
  });

  it('H2: removing a link needs authority over both people', async () => {
    const admin = await branchAdmin();
    for (const otherSide of [otherBranch, null]) {
      const child = await personIn(f.branchId, 'Kid Removal');
      const parent = await personIn(otherSide, 'Far Parent');
      const spouse = await personIn(otherSide, 'Far Spouse');
      await f.parent(parent, child);
      await f.spouses(child, spouse);
      await expect(approve(await request(ChangeRequestType.REMOVE_PARENT_LINK, child, { parentPersonId: parent }), admin))
        .rejects.toMatchObject({ status: 403 });
      await expect(approve(await request(ChangeRequestType.REMOVE_SPOUSE_LINK, child, { spousePersonId: spouse }), admin))
        .rejects.toMatchObject({ status: 403 });
      expect(await linked('parent_links', parent, child)).toBe(true);
      expect(await linked('spouse_links', child, spouse)).toBe(true);
      const main = await superAdmin();
      await approve(await request(ChangeRequestType.REMOVE_PARENT_LINK, child, { parentPersonId: parent }), main);
      expect(await linked('parent_links', parent, child)).toBe(false);
    }
    const child = await personIn(f.branchId, 'Kid Nearby');
    const parent = await personIn(f.branchId, 'Near Parent');
    await f.parent(parent, child);
    await approve(await request(ChangeRequestType.REMOVE_PARENT_LINK, child, { parentPersonId: parent }), admin);
    expect(await linked('parent_links', parent, child)).toBe(false);
  });

  it('H3: a record with no branch is the main admin\'s', async () => {
    const admin = await branchAdmin();
    const branchless = await personIn(null, 'Loose Record');
    await expect(approve(await request(ChangeRequestType.EDIT_PERSON, branchless, { occupation: 'Farmer' }), admin))
      .rejects.toMatchObject({ status: 403 });
    const local = await personIn(f.branchId, 'Local Record');
    await expect(approve(await request(ChangeRequestType.ADD_CHILD, local, { childPersonId: branchless }), admin))
      .rejects.toMatchObject({ status: 403 });
    expect(await linked('parent_links', local, branchless)).toBe(false);
    const service = genealogy as never as Record<'addParentLink' | 'removeParentLink' | 'removeSpouseLink', (...a: unknown[]) => Promise<void>>;
    const context = { ...admin, ipAddress: '127.0.0.1' };
    await f.parent(branchless, local);
    await expect(service.removeParentLink(branchless, local, context)).rejects.toMatchObject({ status: 403 });
    await expect(approve(await request(ChangeRequestType.EDIT_PERSON, branchless, { occupation: 'Farmer' }), await centralAdmin()))
      .resolves.toMatchObject({ status: 'APPROVED' });
  });

  it('H3: an archived relative of another branch does not open the door to removing the link', async () => {
    const admin = await branchAdmin();
    const local = await personIn(f.branchId, 'Local Child');
    const gone = await personIn(otherBranch, 'Archived Parent', ', is_archived = TRUE');
    const goneSpouse = await personIn(otherBranch, 'Archived Spouse', ', is_archived = TRUE');
    await f.parent(gone, local);
    await f.spouses(local, goneSpouse);
    const context = { ...admin, ipAddress: '127.0.0.1' } as never;
    await expect(genealogy.removeParentLink(gone, local, context)).rejects.toMatchObject({ status: 403 });
    await expect(genealogy.removeSpouseLink(local, goneSpouse, context)).rejects.toMatchObject({ status: 403 });
    expect(await linked('parent_links', gone, local)).toBe(true);
    expect(await linked('spouse_links', local, goneSpouse)).toBe(true);
    await genealogy.removeParentLink(gone, local, { ...await superAdmin(), ipAddress: '127.0.0.1' } as never);
    expect(await linked('parent_links', gone, local)).toBe(false);
  });

  it('H3: the route guard refuses a branchless or other-branch end of a link', async () => {
    const userId = await f.account(null, Role.BRANCH_ADMIN);
    const token = await f.token(userId);
    const http = () => supertest(f.app.getHttpServer());
    const local = await personIn(f.branchId, 'Guarded Child');
    const loose = await personIn(null, 'Guarded Loose');
    await f.parent(loose, local);
    await http().delete(`/genealogy/people/${local}/parents/${loose}`).set('Authorization', `Bearer ${token}`).expect(403);
    const created = await http().post('/genealogy/people').set('Authorization', `Bearer ${token}`).send({
      branchId: f.branchId, gender: 'MALE', livingStatus: 'LIVING', justificationReason: 'Fictional record',
      names: [{ language: 'en', firstName: 'Fresh', lastName: 'Person', fullName: 'Fresh Person', isPrimary: true }],
      parentPersonIds: [loose],
    });
    expect(created.status).toBe(403);
    expect(await linked('parent_links', loose, local)).toBe(true);
  });

  it('H4: the answer to an update does not treat a member of another branch as its admin', async () => {
    const mixed = await actor([[Role.BRANCH_ADMIN, f.branchId], [Role.VERIFIED_MEMBER, otherBranch]]);
    const local = await personIn(f.branchId, 'Updated Local');
    const hidden = await personIn(otherBranch, 'Secret Relative', ", profile_visibility = 'PRIVATE'");
    await f.parent(hidden, local);
    const version = (await f.db.query('SELECT version FROM persons WHERE id = $1', [local])).rows[0].version;
    const detail = await genealogy.updatePerson(local, { version, occupation: 'Teacher', justificationReason: 'Fictional edit' } as never,
      { ...mixed, ipAddress: '127.0.0.1' } as never);
    expect(JSON.stringify(detail.parents)).not.toContain('Secret Relative');
  });

  it('H5: review candidates are for an independent reviewer and never show an archived record', async () => {
    const parent = await f.member('Elder Linking', { birth: '1960-01-01' });
    const child = await f.account();
    const shown = await personIn(f.branchId, 'Candidate Shown');
    const archived = await personIn(f.branchId, 'Candidate Archived', ', is_archived = TRUE');
    const id = (await f.db.query(
      `INSERT INTO link_requests (parent_person_id, parent_account_id, child_account_id, proposer_account_id, proposer_relation, parent_role, status, review_reason, review_candidates, expires_at)
       VALUES ($1, $2, $3, $3, 'PARENT_OF_ME', 'BIOLOGICAL', 'needs_review', 'DUPLICATE_CANDIDATE_FOUND', $4, NOW() + INTERVAL '1 day') RETURNING id`,
      [parent.personId, parent.userId, child, JSON.stringify([{ personId: shown, score: 0.9 }, { personId: archived, score: 0.9 }])],
    )).rows[0].id;
    await f.db.query("INSERT INTO user_roles (user_id, role, branch_id) VALUES ($1, 'BRANCH_ADMIN', $2)", [parent.userId, f.branchId]);
    const asParty = { id: parent.userId, roles: [Role.BRANCH_ADMIN], roleAssignments: [{ role: Role.BRANCH_ADMIN, branchId: f.branchId }], branchIds: [f.branchId] };
    await expect(links.getReviewCandidates(asParty as never, id))
      .rejects.toMatchObject({ status: 403, response: { errorCode: 'REVIEWER_INDEPENDENCE_VIOLATION' } });
    const answer = await links.getReviewCandidates(await branchAdmin() as never, id);
    expect(answer.candidates.map((c) => c.personId)).toEqual([shown]);
  });
});
