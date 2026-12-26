import { ChangeRequestStatus, ChangeRequestType, Role } from '@kashyap/contracts';
import { ChangeRequestsService } from '../src/modules/change-requests/change-requests.service';
import { ClaimsService } from '../src/modules/claims/claims.service';
import { GenealogyService } from '../src/modules/genealogy/genealogy.service';
import { GuardianService } from '../src/modules/genealogy/guardian.service';
import { ProfileService } from '../src/modules/profile/profile.service';
import { ProfileExportService } from '../src/modules/profile/profile-export.service';
import { familyFixture, FamilyFixture, Member } from './helpers/family-fixture';

// SECURITY-31 M3, M4, M5, M10, M11. Fictional people only.
describe('SECURITY-31 people (PostgreSQL)', () => {
  let f: FamilyFixture;
  let cr: ChangeRequestsService;
  let profile: ProfileService;
  let claims: ClaimsService;
  let guardians: GuardianService;
  let exporter: ProfileExportService;

  beforeAll(async () => {
    f = await familyFixture('security_31_people');
    cr = f.moduleRef.get(ChangeRequestsService);
    profile = f.moduleRef.get(ProfileService, { strict: false });
    claims = f.moduleRef.get(ClaimsService, { strict: false });
    guardians = f.moduleRef.get(GuardianService, { strict: false });
    exporter = f.moduleRef.get(ProfileExportService, { strict: false });
  }, 120000);
  afterAll(async () => { if (f) await f.close(); });

  const actor = async (role: Role) => {
    const id = await f.account(null, role);
    return { id, roles: [role], roleAssignments: [{ role, branchId: f.branchId }], branchIds: [f.branchId] } as never as
      Parameters<ChangeRequestsService['reviewRequest']>[1];
  };
  const approve = (id: string, who: Parameters<ChangeRequestsService['reviewRequest']>[1]) =>
    cr.reviewRequest(id, who, { status: ChangeRequestStatus.APPROVED, reviewNotes: 'Fictional' });
  const asAdmin = async (who: Member) => {
    await f.db.query("INSERT INTO user_roles (user_id, role, branch_id) VALUES ($1, 'BRANCH_ADMIN', $2)", [who.userId, f.branchId]);
    const roleAssignments = [{ role: Role.BRANCH_ADMIN, branchId: f.branchId }];
    return { id: who.userId, roles: [Role.BRANCH_ADMIN], roleAssignments, branchIds: [f.branchId] } as never as
      Parameters<ChangeRequestsService['reviewRequest']>[1];
  };

  it('M3: a date that says under 18 cannot be changed to an adult one by the same person', async () => {
    const userId = await f.account(null, Role.REGISTERED_USER);
    const save = (value: string, fullName = 'Young Fictional') =>
      profile.completePersonalProfile(userId, { fullName, nameLanguage: 'en', birthDate: { calendar: 'AD', value } });
    const young = `${new Date().getUTCFullYear() - 14}-01-01`;
    await save(young);
    await expect(save('1990-01-01')).rejects.toMatchObject({
      status: 403, response: { errorCode: 'MINOR_BIRTH_DATE_LOCKED', messageNepali: expect.any(String) },
    });
    // The rest of the profile, and another under-18 date, can still be corrected.
    await save(young, 'Young Renamed');
    await save(`${new Date().getUTCFullYear() - 13}-01-01`);
  });

  it('M4: a resubmitted proposal cannot name a hidden person', async () => {
    const child = await f.member('Asking Member', { birth: '1990-01-01' });
    const hidden = await f.person('Hidden Somebody', { visibility: 'PRIVATE' });
    await f.db.query('UPDATE persons SET branch_id = NULL WHERE id = $1', [hidden]);
    const sent = await cr.submitRequest(child.userId, {
      type: ChangeRequestType.EDIT_PERSON, targetPersonId: child.personId, proposedChanges: { occupation: 'Weaver' }, reason: 'Fictional record',
    });
    await f.db.query("UPDATE genealogy_change_requests SET status = 'CORRECTION_REQUESTED' WHERE id = $1", [sent.id]);
    await expect(cr.resubmit(sent.id, child.userId, { proposedChanges: { occupation: 'Weaver', parentPersonId: hidden } }))
      .rejects.toMatchObject({ status: 404 });
    await expect(cr.resubmit(sent.id, child.userId, { proposedChanges: { occupation: 'Potter' } })).resolves.toMatchObject({ status: 'PENDING' });
  });

  it('M4: a sibling, or family of the second person, does not decide the request', async () => {
    const father = await f.person('Common Father', { birth: '1950-01-01' });
    const reviewer = await f.member('Reviewing Sibling', { birth: '1980-01-01' });
    const sibling = await f.member('Other Sibling', { birth: '1982-01-01', visibility: 'PUBLIC' });
    await f.parent(father, reviewer.personId);
    await f.parent(father, sibling.personId);
    const stranger = await f.member('Unrelated Member', { birth: '1980-01-01' });
    const admin = await asAdmin(reviewer);
    const about = await cr.submitRequest(stranger.userId, {
      type: ChangeRequestType.EDIT_PERSON, targetPersonId: sibling.personId, proposedChanges: { occupation: 'Weaver' }, reason: 'Fictional record',
    });
    await expect(approve(about.id, admin)).rejects.toMatchObject({ status: 403 });
    const second = await cr.submitRequest(stranger.userId, {
      type: ChangeRequestType.ADD_SPOUSE, targetPersonId: stranger.personId, proposedChanges: { spousePersonId: sibling.personId }, reason: 'Fictional record',
    });
    await expect(approve(second.id, admin)).rejects.toMatchObject({ status: 403 });
    await expect(approve(about.id, await actor(Role.BRANCH_ADMIN))).resolves.toMatchObject({ status: 'APPROVED' });
  });

  it('M5: whoever approved a claim does not decide the dispute about it', async () => {
    const approver = await actor(Role.SUPER_ADMIN);
    const claimant = await f.account();
    const disputant = await f.account();
    const target = await f.person('Disputed Person');
    const claim = (await f.db.query(
      `INSERT INTO profile_claims (target_person_id, claimant_user_id, relationship_description, status, tier1_reviewed_by)
       VALUES ($1, $2, 'Fictional claim', 'DISPUTED', $3) RETURNING id`, [target, claimant, approver.id])).rows[0].id;
    const dispute = (await f.db.query(
      "INSERT INTO claim_disputes (claim_id, disputant_user_id, reason) VALUES ($1, $2, 'Fictional dispute') RETURNING id", [claim, disputant])).rows[0].id;
    await expect(claims.resolveDispute(dispute, approver, { decision: 'DISMISSED', notes: 'Fictional' } as never))
      .rejects.toMatchObject({ status: 403 });
    await expect(claims.resolveDispute(dispute, await actor(Role.SUPER_ADMIN), { decision: 'DISMISSED', notes: 'Fictional' } as never))
      .resolves.toMatchObject({ status: 'DISMISSED' });
  });

  it('M10: a guardian must be known to be adult, and loses the record once the child claims it', async () => {
    const year = new Date().getUTCFullYear();
    const unknown = await f.member('Undated Parent', { birth: null });
    const dated = await f.member('Dated Parent', { birth: '1985-01-01' });
    const child = await f.person('Small Child', { birth: `${year - 8}-01-01` });
    await f.parent(unknown.personId, child);
    await f.parent(dated.personId, child);
    await f.db.query("UPDATE user_accounts SET is_phone_verified = TRUE WHERE id = ANY($1::uuid[])", [[unknown.userId, dated.userId]]);
    const as = (m: Member) => ({ id: m.userId, personId: m.personId, roles: [Role.VERIFIED_MEMBER] });
    await expect(guardians.addGuardian(child, as(unknown))).rejects.toMatchObject({ status: 403, response: { errorCode: 'GUARDIAN_AGE_UNKNOWN' } });
    const row = await guardians.addGuardian(child, as(dated));
    await f.link(await f.account(), child);
    await expect(guardians.updateManagedPerson(child, { version: 1, education: 'Fictional school' }, as(dated)))
      .rejects.toMatchObject({ status: 403, response: { errorCode: 'GUARDIANSHIP_ENDED' } });
    expect((await f.db.query('SELECT ended_reason FROM person_guardians WHERE id = $1', [row.id])).rows[0].ended_reason).toBe('MINOR_CLAIMED');
  });

  it('M11: parallel export requests cannot all pass the limit', async () => {
    const userId = await f.account();
    const results = await Promise.allSettled(Array.from({ length: 4 }, () => exporter.exportAccount(userId)));
    expect(results.filter((r) => r.status === 'fulfilled')).toHaveLength(1);
    for (const r of results) if (r.status === 'rejected') expect(r.reason).toMatchObject({ status: 429 });
  });
  it('L1: the export leaves out a marriage date when either person is a child', async () => {
    const adult = await f.person('Exported Adult', { birth: '1980-01-01' });
    const child = await f.person('Exported Child', { birth: `${new Date().getUTCFullYear() - 14}-01-01` });
    await f.spouses(adult, child);
    await f.db.query("UPDATE spouse_links SET marriage_date_bs = '2082-01-01' WHERE person_id = $1 OR spouse_id = $1", [child]);
    const out = await f.moduleRef.get(GenealogyService, { strict: false }).exportGenealogy({ branchId: f.branchId } as never, await actor(Role.SUPER_ADMIN) as never);
    const link = out.spouseLinks.find((l: any) => l.person_id === child || l.spouse_id === child) as any;
    expect(link).toBeDefined();
    expect(link.marriage_date_bs).toBeNull();
  });
});
