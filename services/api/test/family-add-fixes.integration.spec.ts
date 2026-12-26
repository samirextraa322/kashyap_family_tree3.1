import { ChangeRequestStatus, ChangeRequestType, Role } from '@kashyap/contracts';
import { ChangeRequestsService } from '../src/modules/change-requests/change-requests.service';
import { ClaimsService } from '../src/modules/claims/claims.service';
import { LinkService } from '../src/modules/genealogy';
import { ProfileService } from '../src/modules/profile/profile.service';
import { familyFixture, FamilyFixture, Member } from './helpers/family-fixture';

// FAMILY-ADD part 1. Fictional people only.
describe('FAMILY-ADD fixes (PostgreSQL)', () => {
  let f: FamilyFixture;
  let cr: ChangeRequestsService;
  let links: LinkService;

  beforeAll(async () => {
    f = await familyFixture('family_add_fixes');
    cr = f.moduleRef.get(ChangeRequestsService);
    links = f.moduleRef.get(LinkService, { strict: false });
  }, 120000);
  afterAll(async () => { if (f) await f.close(); });

  const actor = (userId: string) => ({ id: userId, roles: [Role.VERIFIED_MEMBER], roleAssignments: [] } as any);
  const submit = (
    who: Member, type: ChangeRequestType, targetPersonId: string, proposedChanges: Record<string, unknown>,
  ) => cr.submitRequest(who.userId, { type, targetPersonId, proposedChanges, reason: 'Fictional family record' });
  const admin = async () => {
    const id = await f.account(null, Role.SUPER_ADMIN);
    return { id, roles: [Role.SUPER_ADMIN], roleAssignments: [{ role: Role.SUPER_ADMIN, branchId: f.branchId }] } as any;
  };

  it('an unrelated open request does not send a link request to review; one about the same pair does', async () => {
    const father = await f.member('Hari Father', { birth: '1955-01-01' });
    const child = await f.member('Sita Child', { gender: 'FEMALE', birth: '1985-01-01' });
    // The child has asked to add their mother: a different parent, of the other kind.
    await submit(child, ChangeRequestType.ADD_PARENT, child.personId, { primaryNameEnglish: 'Maya Mother', gender: 'FEMALE' });
    // Two trees that are not joined yet: a parent is found this way only when their page is open.
    const openPage = (id: string) => f.db.query("UPDATE persons SET profile_visibility='PUBLIC' WHERE id=$1", [id]);
    await expect(links.propose(actor(child.userId), { targetPersonId: father.personId, relation: 'PARENT_OF_ME' })).rejects.toMatchObject({ status: 404 });
    await openPage(father.personId);
    const open = await links.propose(actor(child.userId), { targetPersonId: father.personId, relation: 'PARENT_OF_ME' });
    expect(open.status).toBe('proposed');

    const other = await f.member('Gopal Father', { birth: '1955-01-01' });
    await openPage(other.personId);
    const second = await f.member('Nabin Child', { birth: '1985-01-01' });
    await submit(second, ChangeRequestType.ADD_PARENT, second.personId, { primaryNameEnglish: 'Rival Father', gender: 'MALE' });
    const review = await links.propose(actor(second.userId), { targetPersonId: other.personId, relation: 'PARENT_OF_ME' });
    expect(review.status).toBe('needs_review');

    // A request waiting for review cannot be sent twice, and its sender can take it back.
    await expect(links.propose(actor(second.userId), { targetPersonId: other.personId, relation: 'PARENT_OF_ME' }))
      .rejects.toMatchObject({ response: { errorCode: 'LINK_REQUEST_ALREADY_OPEN' } });
    await expect(links.withdraw(actor(second.userId), review.id)).resolves.toMatchObject({ status: 'withdrawn' });
  });

  it('keeps the BS birth date the newcomer typed', async () => {
    const elder = await f.member('Elder Parent', { birth: '1960-01-01' });
    const userId = await f.account(
      { personalProfile: { fullName: 'Newa Fictional', nameLanguage: 'en', gender: 'FEMALE', birthDate: { calendar: 'BS', value: '2050-04-12' } } },
      Role.REGISTERED_USER,
    );
    await f.db.query(
      `INSERT INTO access_invites (destination_hash, destination_hint, channel, issuer_account_id, issuer_person_id, status, used_by, used_at, expires_at)
       VALUES (repeat('a', 64), 'fictional', 'sms', $1, $2, 'used', $3, now(), now() + interval '1 day')`,
      [elder.userId, elder.personId, userId],
    );
    const request = await links.propose(actor(userId), { targetPersonId: elder.personId, relation: 'PARENT_OF_ME' });
    await links.accept(actor(userId), request.id);
    const done = await links.accept(actor(elder.userId), request.id);
    expect(done.status).toBe('committed');
    const row = (await f.db.query('SELECT gender, birth_date_bs, birth_year_bs FROM persons WHERE id = $1', [done.createdPersonId])).rows[0];
    expect(row).toEqual({ gender: 'FEMALE', birth_date_bs: '2050-04-12', birth_year_bs: 2050 });
  });

  it('only the sender can withdraw a change request, and twice changes nothing', async () => {
    const me = await f.member('Ramesh Sender');
    const other = await f.member('Other Member');
    const req = await submit(me, ChangeRequestType.EDIT_PERSON, me.personId, { occupation: 'Fictional farmer' });
    await expect(cr.withdraw(req.id, other.userId)).rejects.toMatchObject({ status: 404 });
    await expect(cr.withdraw('not-an-id', me.userId)).rejects.toMatchObject({ status: 404 });
    await expect(cr.withdraw(req.id, me.userId)).resolves.toMatchObject({ status: ChangeRequestStatus.WITHDRAWN });
    await expect(cr.withdraw(req.id, me.userId)).resolves.toMatchObject({ status: ChangeRequestStatus.WITHDRAWN });
    const audits = await f.db.query(
      "SELECT 1 FROM audit_outbox WHERE action = 'CHANGE_REQUEST_WITHDRAWN' AND entity_id = $1", [req.id]);
    expect(audits.rowCount).toBe(1);
  });

  it('refuses a malformed proposal with 400 and a hidden person like an unknown one', async () => {
    const me = await f.member('Careful Sender');
    const hidden = await f.person('Hidden Person', { visibility: 'PRIVATE' });
    const unknown = '00000000-0000-4000-8000-000000000000';
    const bad = { status: 400 };
    await expect(submit(me, 'DROP_TABLE' as ChangeRequestType, me.personId, {})).rejects.toMatchObject(bad);
    await expect(submit(me, ChangeRequestType.EDIT_PERSON, 'abc', { occupation: 'x' })).rejects.toMatchObject(bad);
    await expect(submit(me, ChangeRequestType.ADD_CHILD, me.personId, { gender: 'MALE' })).rejects.toMatchObject(bad);
    await expect(submit(me, ChangeRequestType.EDIT_PERSON, me.personId, { occupation: 'x'.repeat(151) })).rejects.toMatchObject(bad);
    for (const target of [hidden, unknown]) {
      await expect(submit(me, ChangeRequestType.EDIT_PERSON, target, { occupation: 'x' })).rejects.toMatchObject({
        status: 404, response: { errorCode: 'GEN_3001', message: `Target person record not found: ${target}` },
      });
    }
    const unlinked = await f.account(null, Role.REGISTERED_USER);
    const open = await f.person('Public Person', { visibility: 'PUBLIC' });
    await expect(submit({ userId: unlinked, personId: '' }, ChangeRequestType.ADD_CHILD, open, { primaryNameEnglish: 'A B' }))
      .rejects.toMatchObject({ status: 403 });
  });

  it('applies a corrected name, gender and birth date', async () => {
    const me = await f.member('Wrong Name', { birth: null, birthYearBs: 2030 });
    const req = await submit(me, ChangeRequestType.EDIT_PERSON, me.personId, {
      primaryNameEnglish: 'Right Name', gender: 'FEMALE', birthDateAd: '1980-05-06',
    });
    await cr.reviewRequest(req.id, await admin(), { status: ChangeRequestStatus.APPROVED, reviewNotes: 'ok' });
    const row = (await f.db.query(
      `SELECT p.gender, p.birth_date_ad::text AS dob, p.birth_date_bs, p.birth_year_bs, n.full_name
         FROM persons p JOIN person_names n ON n.person_id = p.id AND n.language = 'en' WHERE p.id = $1`, [me.personId])).rows[0];
    expect(row).toEqual({ gender: 'FEMALE', dob: '1980-05-06', birth_date_bs: null, birth_year_bs: null, full_name: 'Right Name' });
  });

  it('claims refuse a bad id and a person who has died; an over-long profile is a 400', async () => {
    const claims = f.moduleRef.get(ClaimsService, { strict: false });
    const profile = f.moduleRef.get(ProfileService, { strict: false });
    const userId = await f.account(null, Role.REGISTERED_USER);
    const dead = await f.person('Late Elder', { living: 'DECEASED', visibility: 'PUBLIC' });
    const claim = (targetPersonId: string) => claims.submitClaim(userId, {
      targetPersonId, relationshipDescription: 'Fictional', statementOfTruth: true,
    });
    await expect(claim('abc')).rejects.toMatchObject({ status: 400 });
    await expect(claim(dead)).rejects.toMatchObject({ status: 409, response: { errorCode: 'PERSON_DECEASED' } });
    await expect(profile.updateProfile(userId, { occupation: 'x'.repeat(151) })).rejects.toMatchObject({ status: 400 });
  });
});
