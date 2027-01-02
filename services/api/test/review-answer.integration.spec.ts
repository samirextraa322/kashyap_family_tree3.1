import { Test, TestingModule } from '@nestjs/testing';
import { Role } from '@kashyap/contracts';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { UserRepository } from '../src/database/repositories/user.repository';
import { FamilyCirclesService, PrivacyEngineService, type ViewerContext } from '../src/modules/genealogy';
import { reviewAnswerSummary } from '../src/common/names/review-answer';
import { createDisposableDatabase, DisposableDatabase, assertDatabaseIsolation } from './helpers/disposable-db';

describe('F1 reviewer names (PostgreSQL)', () => {
  let iso: DisposableDatabase, module: TestingModule, db: DatabaseService;
  beforeAll(async () => {
    iso = await createDisposableDatabase('fix102_names');
    process.env.DB_NAME = iso.dbName;
    module = await Test.createTestingModule({imports: [AppModule]}).compile();
    await module.init();
    db = module.get(DatabaseService);
    await assertDatabaseIsolation(db, iso.dbName);
  }, 60000);
  afterAll(async () => { if (module) await module.close(); if (iso) await iso.drop(); });
  it('F1 hides a relatives-only reviewer from another branch admin, shows a relative, and hides a public minor', async () => {
    const branches: string[] = [];
    for (const code of ['FIX102A', 'FIX102B']) branches.push((await db.query<{id: string}>(
      "INSERT INTO branches(code,name_nepali,name_english) VALUES($1,'परीक्षण','Fictional branch') RETURNING id", [code])).rows[0].id);
    const accounts: string[] = [], people: string[] = [];
    for (const [index, phone] of ['+9779800102101', '+9779800102102'].entries()) {
      const user = await module.get(UserRepository).findOrCreateByPhone(phone);
      accounts.push(user.id);
      const person = (await db.query<{id: string}>(`INSERT INTO persons(branch_id,gender,living_status,is_claimed,claimed_user_id,
        profile_visibility,birth_date_ad,is_minor_protected) VALUES($1,'OTHER','LIVING',TRUE,$2,'RELATIVES','1980-01-01',FALSE) RETURNING id`,
      [branches[index], user.id])).rows[0].id;
      people.push(person);
      await db.query('UPDATE user_accounts SET person_id=$1 WHERE id=$2', [person, user.id]);
      await db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'en','Fictional','Hari','Fictional Hari',TRUE)", [person]);
    }
    const viewer: ViewerContext = {userId: accounts[0], personId: people[0], roles: [Role.BRANCH_ADMIN],
      roleAssignments: [{role: Role.BRANCH_ADMIN, branchId: branches[0]}], branchIds: [branches[0]]};
    const read = () => reviewAnswerSummary(db, accounts[0], accounts[1], 'YES', undefined, async () => {
      const context = await module.get(FamilyCirclesService).withCircles(viewer);
      return person => module.get(PrivacyEngineService).isRecordVisible(person, context) ? 'NAME' : false;
    });
    expect(await read()).toBeUndefined();
    await db.query("INSERT INTO parent_links(parent_id,child_id,parent_type,confidence) VALUES($1,$2,'BIOLOGICAL','VERIFIED')", people);
    expect(await read()).toEqual({answer: 'YES', name: {en: 'Fictional Hari'}});
    await db.query('DELETE FROM parent_links WHERE parent_id=$1 AND child_id=$2', people);
    await db.query("UPDATE persons SET profile_visibility='PUBLIC',birth_date_ad='2015-01-01' WHERE id=$1", [people[1]]);
    expect(await read()).toBeUndefined();
  });
});
