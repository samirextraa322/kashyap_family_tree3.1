import { ChangeRequestType } from '@kashyap/contracts';
import { ChangeRequestsService } from '../src/modules/change-requests/change-requests.service';
import { FamilyAddService } from '../src/modules/change-requests/family-add.service';
import { MinorPolicyService } from '../src/modules/profile';
import { ProfileService } from '../src/modules/profile/profile.service';
import { familyFixture, FamilyFixture, Member } from './helpers/family-fixture';

// A member adds their own first birth date. Fictional people only.
describe('My birth date (PostgreSQL)', () => {
  let f: FamilyFixture;
  let cr: ChangeRequestsService;
  let fam: FamilyAddService;

  beforeAll(async () => {
    f = await familyFixture('own_birth_date');
    cr = f.moduleRef.get(ChangeRequestsService);
    fam = f.moduleRef.get(FamilyAddService, { strict: false });
  }, 120000);
  afterAll(async () => { if (f) await f.close(); });

  let n = 0;
  const family = async () => {
    const tag = `B${++n}${'abcdefghijklmnopqrstuvwxyz'[n % 26]}`;
    const father = await f.member(`Dad${tag} Test`, { birth: '1960-01-01' });
    const son = await f.member(`Son${tag} Test`, { birth: null });
    const daughter = await f.member(`Daughter${tag} Test`, { gender: 'FEMALE', birth: '1990-01-01' });
    await f.parent(father.personId, son.personId);
    await f.parent(father.personId, daughter.personId);
    return { father, son, daughter };
  };
  const grandmother = (who: Member, father: Member, name: string) => cr.submitRequest(who.userId, {
    type: ChangeRequestType.ADD_PARENT, targetPersonId: father.personId, reason: 'Fictional family record',
    proposedChanges: { primaryNameEnglish: name, gender: 'FEMALE', livingStatus: 'DECEASED', birthYearBs: 1995 },
  });
  const record = async (m: Member) => (await f.db.query(
    `SELECT birth_date_ad::text AS ad, birth_date_bs AS bs, birth_year_bs AS year, birth_source, is_minor_protected AS protected
       FROM persons WHERE id = $1`, [m.personId])).rows[0];
  const add = (who: Member, calendar: string, value: string) => fam.addMyBirthDate(who.userId, { calendar, value });

  it('says the one fixable reason, then saves the year and hands the waiting addition to relatives', async () => {
    const { father, son, daughter } = await family();
    const request = await grandmother(son, father, 'Parvati Elder');
    expect(request).toMatchObject({ confirmation: 'ADMIN', confirmationReason: 'REQUESTER_BIRTH_DATE_MISSING' });
    expect((await fam.toConfirm(daughter.userId)).map((i) => i.id)).not.toContain(request.id);

    await expect(add(son, 'BS', '2040')).resolves.toEqual({ status: 'SAVED', sentToRelatives: 1 });
    expect(await record(son)).toEqual({ ad: null, bs: null, year: 2040, birth_source: 'self_reported', protected: false });
    const audit = (await f.db.query(
      "SELECT old_value, new_value FROM audit_outbox WHERE action = 'SELF_BIRTH_DATE_ADDED' AND entity_id = $1", [son.personId])).rows;
    expect(audit).toHaveLength(1);
    expect(JSON.stringify(audit)).not.toContain('2040');
    // The retry of the same save changes nothing.
    await expect(add(son, 'BS', '2040')).resolves.toEqual({ status: 'SAVED', sentToRelatives: 0 });
    await expect(fam.confirm(request.id, daughter.userId)).resolves.toEqual({ status: 'CONFIRMED' });
  });

  it('keeps the person’s own waiting addition current after the save', async () => {
    const { son, daughter, father } = await family();
    const request = await cr.submitRequest(son.userId, {
      type: ChangeRequestType.ADD_PARENT, targetPersonId: son.personId, reason: 'Fictional family record',
      proposedChanges: { primaryNameEnglish: 'Second Mother', gender: 'FEMALE', livingStatus: 'LIVING' },
    });
    await add(son, 'AD', '1988-02-03');
    expect(await record(son)).toMatchObject({ ad: '1988-02-03', bs: null, year: null });
    await expect(fam.confirm(request.id, father.userId)).resolves.toEqual({ status: 'CONFIRMED' });
    expect(daughter).toBeTruthy();
  });

  it('gives no reason when something else would still keep it with an admin', async () => {
    const { father, son } = await family();
    const stranger = await f.member('Undated Stranger', { birth: null });
    // Someone outside the family is told nothing at all, as for a person who does not exist.
    await expect(grandmother(stranger, father, 'Laxmi Elder')).rejects.toMatchObject({ status: 404 });
    const second = await cr.submitRequest(son.userId, {
      type: ChangeRequestType.ADD_PARENT, targetPersonId: son.personId, reason: 'Fictional family record',
      proposedChanges: { primaryNameEnglish: 'Rival Father', gender: 'MALE' },
    });
    expect(second).toMatchObject({ confirmation: 'ADMIN' });
    expect(second).not.toHaveProperty('confirmationReason');
  });

  it('a date under 18 protects the record, and a self-edit can never lift that', async () => {
    const { son, father } = await family();
    await grandmother(son, father, 'Ganga Elder');
    await expect(add(son, 'BS', '2072-04-05')).resolves.toEqual({ status: 'SAVED', sentToRelatives: 0 });
    expect(await record(son)).toMatchObject({ bs: '2072-04-05', year: 2072, protected: true });
    await expect(f.moduleRef.get(MinorPolicyService, { strict: false }).isKnownMinor(son.userId)).resolves.toBe(true);
    await expect(add(son, 'BS', '2040')).rejects.toMatchObject({ response: { errorCode: 'BIRTH_DATE_ALREADY_SET' } });
    await expect(add(son, 'AD', '1980-01-01')).rejects.toMatchObject({ response: { errorCode: 'BIRTH_DATE_ALREADY_SET' } });

    const { son: flagged } = await family();
    await f.db.query('UPDATE persons SET is_minor_protected = TRUE WHERE id = $1', [flagged.personId]);
    await expect(add(flagged, 'BS', '2040')).rejects.toMatchObject({ response: { errorCode: 'BIRTH_DATE_NEEDS_REVIEW' } });
    expect(await record(flagged)).toMatchObject({ year: null, protected: true });

    const { son: saidYoung } = await family();
    await f.db.query('UPDATE user_accounts SET unlinked_profile = $2 WHERE id = $1', [saidYoung.userId,
      JSON.stringify({ personalProfile: { fullName: 'Young Said', nameLanguage: 'en', birthDate: { calendar: 'AD', value: '2015-01-01' } } })]);
    await expect(add(saidYoung, 'BS', '2040')).rejects.toMatchObject({ response: { errorCode: 'BIRTH_DATE_NEEDS_REVIEW' } });
  });

  it('refuses unreal dates, an AD year alone, and accounts outside the tree', async () => {
    const { son } = await family();
    for (const [calendar, value] of [['AD', '1980'], ['AD', '2999-01-01'], ['AD', '1981-02-30'], ['BS', '1800'],
      ['BS', '2999'], ['BS', '2040-13-01'], ['XX', '2040']]) {
      await expect(add(son, calendar, value)).rejects.toMatchObject({ status: 400 });
    }
    const outside = await f.account(null);
    await expect(fam.addMyBirthDate(outside, { calendar: 'BS', value: '2040' }))
      .rejects.toMatchObject({ response: { errorCode: 'NOT_IN_TREE' } });
  });

  it('the profile answer carries the recorded AD day', async () => {
    const { daughter } = await family();
    const me = await f.moduleRef.get(ProfileService, { strict: false }).getMe(daughter.userId);
    expect((me.person as { birthDateAd?: string }).birthDateAd).toBe('1990-01-01');
  });
});
