import { ChangeRequestStatus, ChangeRequestType, Role } from '@kashyap/contracts';
import { ChangeRequestsService } from '../src/modules/change-requests/change-requests.service';
import { SearchService } from '../src/modules/genealogy/search.service';
import { splitFullNameParts } from '../src/modules/genealogy/link-eligibility';
import { familyFixture, FamilyFixture, Member } from './helpers/family-fixture';

// CLOSED-DOORS 5: a one-word name is stored as typed; no surname is made up. Fictional people only.
describe('one-word names (PostgreSQL)', () => {
  let f: FamilyFixture;
  let cr: ChangeRequestsService;
  let me: Member;

  beforeAll(async () => {
    f = await familyFixture('one_word_names');
    cr = f.moduleRef.get(ChangeRequestsService);
    me = await f.member('Careful Sender', { birth: '1970-01-01' });
  }, 120000);
  afterAll(async () => { if (f) await f.close(); });

  async function approve(type: ChangeRequestType, targetPersonId: string, proposedChanges: Record<string, unknown>) {
    const id = await f.account(null, Role.SUPER_ADMIN);
    const admin = { id, roles: [Role.SUPER_ADMIN], roleAssignments: [{ role: Role.SUPER_ADMIN, branchId: f.branchId }] } as any;
    const request = await cr.submitRequest(me.userId, { type, targetPersonId, proposedChanges, reason: 'Fictional family record' });
    await cr.reviewRequest(request.id, admin, { status: ChangeRequestStatus.APPROVED, reviewNotes: 'ok' });
  }
  const stored = async (name: string) => (await f.db.query(
    'SELECT language, first_name, last_name, full_name FROM person_names WHERE full_name = $1', [name])).rows;

  it.each([
    [ChangeRequestType.ADD_CHILD, 'काल्पनिक', 'Kalpana'],
    [ChangeRequestType.ADD_PARENT, 'नमुना', 'Namuna'],
    [ChangeRequestType.ADD_SPOUSE, 'परीक्षा', 'Pariksha'],
  ])('%s keeps one word as the whole name', async (type, nepali, english) => {
    await approve(type, me.personId, { primaryNameNepali: nepali, primaryNameEnglish: english, gender: 'FEMALE' });
    expect(await stored(nepali)).toEqual([{ language: 'ne', first_name: nepali, last_name: '', full_name: nepali }]);
    expect(await stored(english)).toEqual([{ language: 'en', first_name: english, last_name: '', full_name: english }]);
  });

  it('a corrected one-word name gets no surname either', async () => {
    await approve(ChangeRequestType.EDIT_PERSON, me.personId, { primaryNameNepali: 'एक्लो', primaryNameEnglish: 'Eklo' });
    expect((await stored('एक्लो'))[0].last_name).toBe('');
    expect((await stored('Eklo'))[0].last_name).toBe('');
  });

  it('a new person who is nobody\'s relative yet gets no surname', async () => {
    await approve(ChangeRequestType.NEW_PERSON, undefined as never, { primaryNameNepali: 'नयाँ', primaryNameEnglish: 'Naya', branchId: f.branchId });
    expect((await stored('नयाँ'))[0].last_name).toBe('');
    expect((await stored('Naya'))[0].last_name).toBe('');
  });

  it('a surname that was typed is kept', async () => {
    await approve(ChangeRequestType.ADD_CHILD, me.personId, { primaryNameEnglish: 'Maya Thapa Magar', gender: 'FEMALE' });
    expect((await stored('Maya Thapa Magar'))[0]).toMatchObject({ first_name: 'Maya', last_name: 'Thapa Magar' });
    expect(splitFullNameParts('  Mina  ')).toEqual({ firstName: 'Mina', middleName: null, lastName: '', fullName: 'Mina' });
  });

  it('search and the person page show the one word', async () => {
    const found = await f.moduleRef.get(SearchService, { strict: false })
      .searchPersons({ query: 'Kalpana' }, { userId: me.userId, personId: me.personId, roles: [Role.VERIFIED_MEMBER], isVerifiedMember: true });
    expect(found.items.map((p) => [p.primaryNameNepali, p.primaryNameEnglish])).toEqual([['काल्पनिक', 'Kalpana']]);
  });
});
