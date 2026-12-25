import { FamilyAddService } from '../src/modules/change-requests/family-add.service';
import { NewcomersService } from '../src/modules/newcomers/newcomers.service';
import { ProfileService } from '../src/modules/profile/profile.service';
import { familyFixture, FamilyFixture, Member } from './helpers/family-fixture';

// Man or woman, only as the person says it themself. Fictional people only.
describe('My own gender (PostgreSQL)', () => {
  let f: FamilyFixture;
  let fam: FamilyAddService;
  let profiles: ProfileService;

  beforeAll(async () => {
    f = await familyFixture('own_gender');
    fam = f.moduleRef.get(FamilyAddService, { strict: false });
    profiles = f.moduleRef.get(ProfileService, { strict: false });
  }, 120000);
  afterAll(async () => { if (f) await f.close(); });

  const gender = async (m: Member) => (await f.db.query('SELECT gender FROM persons WHERE id = $1', [m.personId])).rows[0].gender;
  const unsaid = async (name: string) => {
    const m = await f.member(name, { birth: '1980-01-01' });
    await f.db.query("UPDATE persons SET gender = 'UNKNOWN' WHERE id = $1", [m.personId]);
    return m;
  };

  it('a member says it once; changing it is asked for like any other record', async () => {
    const me = await unsaid('Kiran Gender');
    await expect(fam.addMyGender(me.userId, { gender: 'FEMALE' })).resolves.toEqual({ status: 'SAVED' });
    expect(await gender(me)).toBe('FEMALE');
    await expect(fam.addMyGender(me.userId, { gender: 'FEMALE' })).resolves.toEqual({ status: 'SAVED' });
    await expect(fam.addMyGender(me.userId, { gender: 'MALE' })).rejects.toMatchObject({ response: { errorCode: 'GENDER_ALREADY_SET' } });
    await expect(fam.addMyGender(me.userId, { gender: 'OTHER' })).rejects.toMatchObject({ status: 400 });
    await expect(fam.addMyGender(me.userId, { gender: 'MALE', personId: me.personId })).rejects.toMatchObject({ status: 400 });
    await expect(fam.addMyGender(await f.account(null), { gender: 'MALE' })).rejects.toMatchObject({ response: { errorCode: 'NOT_IN_TREE' } });
    expect((await f.db.query("SELECT 1 FROM audit_outbox WHERE action = 'SELF_GENDER_ADDED' AND entity_id = $1", [me.personId])).rows).toHaveLength(1);
  });

  it('two fathers for one child go to an admin', async () => {
    const father = await f.member('Hari Gender', { birth: '1950-01-01' });
    const me = await unsaid('Devi Gender');
    const child = await f.member('Mina Gender', { birth: '2000-01-01' });
    await f.parent(father.personId, child.personId);
    await f.parent(me.personId, child.personId);
    await expect(fam.addMyGender(me.userId, { gender: 'MALE' })).rejects.toMatchObject({ response: { errorCode: 'GENDER_NEEDS_REVIEW' } });
    expect(await gender(me)).toBe('UNKNOWN');
    await expect(fam.addMyGender(me.userId, { gender: 'FEMALE' })).resolves.toEqual({ status: 'SAVED' });
  });

  it('a newcomer’s answer is kept, travels with "add me", and leaving it out is allowed', async () => {
    const account = await f.account(null);
    const base = { fullName: 'Asha Newcomer', nameLanguage: 'en', birthDate: { calendar: 'AD', value: '1995-05-05' } };
    await expect(profiles.completePersonalProfile(account, base)).resolves.not.toHaveProperty('personalProfile.gender');
    await expect(profiles.completePersonalProfile(account, { ...base, gender: 'FEMALE' }))
      .resolves.toMatchObject({ personalProfile: { gender: 'FEMALE' } });
    // An older app saving the name again does not wipe it.
    await expect(profiles.completePersonalProfile(account, base)).resolves.toMatchObject({ personalProfile: { gender: 'FEMALE' } });
    const { id } = await f.moduleRef.get(NewcomersService, { strict: false }).ask(account, { fatherName: 'Ram Newcomer' });
    expect((await f.db.query('SELECT proposed_changes FROM genealogy_change_requests WHERE id = $1', [id])).rows[0].proposed_changes)
      .toMatchObject({ gender: 'FEMALE' });
  });
});
