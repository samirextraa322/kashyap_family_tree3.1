import { Role } from '@kashyap/contracts';
import { GenealogyImportService } from '../src/modules/genealogy-import/genealogy-import.service';
import { branchFamily, BranchFamily } from './helpers/branch-family';

/** A private branch and the ways into the family from the platform's side and from a connected family. */
describe('A private branch: admin import and connected families', () => {
  let t: BranchFamily;
  const NEPALI = 'काल्पनिक एक';

  const before = process.env.FAMILIES_CONNECT_ENABLED;

  beforeAll(async () => {
    process.env.FAMILIES_CONNECT_ENABLED = 'true';
    t = await branchFamily('family_branches_reach');
  }, 240000);
  afterAll(async () => {
    await t?.close();
    if (before === undefined) delete process.env.FAMILIES_CONNECT_ENABLED; else process.env.FAMILIES_CONNECT_ENABLED = before;
  });

  it('an import never offers somebody of a private branch as a match, nor names them as a parent', async () => {
    const service = t.f.moduleRef.get(GenealogyImportService, { strict: false });
    const { userId } = t.who.outsider;
    await t.db.query('INSERT INTO user_roles(user_id,role) VALUES($1,$2)', [userId, Role.SUPER_ADMIN]);
    await t.db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'ne',$2,$2,$2,TRUE)", [t.p.Prvcousin, NEPALI]);
    const payload = {
      schemaVersion: 1, datasetKey: 'MADEUP_IMPORT', branchId: t.branch, sourceDescription: 'Made-up source for a test', parentLinks: [],
      persons: [{ sourceId: 'PER-00000001', nameNepali: NEPALI, gender: 'UNKNOWN', livingStatus: 'LIVING', generation: 1, sourceRef: 'SRC-00000001', consent: 'GRANTED', verification: 'VERIFIED', visibility: 'PRIVATE' }],
    };
    const batch = await service.stage(userId, payload);
    const offered = async () => (await service.duplicates(userId, batch.id)).items.flatMap((i) => i.candidates.map((c) => c.personId));
    expect(await offered()).toEqual([t.p.Prvcousin]);
    const { dharan } = await t.branches();
    await t.db.query('UPDATE family_branches SET is_private = TRUE WHERE id = $1', [dharan]);
    expect(await offered()).toEqual([]);
    await t.db.query('UPDATE family_branches SET is_private = FALSE WHERE id = $1', [dharan]);
  });

  it('a household connected to another family still sees its own relatives of a private branch, and nobody else does', async () => {
    const { db, p, family, who } = t;
    const dharan = (await db.query("SELECT branch_id FROM family_branch_roots WHERE person_id = $1", [p.Dambar])).rows[0].branch_id;
    // Prvtwo and somebody of the other family are married; each family keeps its own record of the other spouse.
    const theirRecord = await t.person('Zalhusband');
    await t.marry('Prvtwo', 'Zalhusband');
    const otherFamily = (await db.query('SELECT family_id FROM persons WHERE id = $1', [who.outsider.personId])).rows[0].family_id as string;
    const ourRecord = await t.id(`INSERT INTO persons(gender,living_status,branch_id,family_id,birth_date_ad,profile_visibility,version)
      SELECT 'FEMALE','LIVING',branch_id,family_id,'1980-01-01','VERIFIED_COMMUNITY',1 FROM persons WHERE id = $1 RETURNING id`, [who.outsider.personId]);
    await db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'en','Zalwife','Madeup','Zalwife Madeup',TRUE)", [ourRecord]);
    await db.query("INSERT INTO spouse_links(person_id,spouse_id,status,confidence,family_id) VALUES($1,$2,'CURRENT','VERIFIED',$3)", [who.outsider.personId, ourRecord, otherFamily]);
    expect(theirRecord).toBeTruthy();
    expect(family).not.toBe(otherFamily);

    const { code, connectionId } = await t.must(who.outsider, 'post', '/family-connections', {});
    await t.must(who.Prvtwo, 'post', '/family-connections/answer', { code, accept: true });
    await t.must(who.outsider, 'post', `/family-connections/${connectionId}/confirm`, { same: true });
    await db.query("UPDATE family_connections SET opens_at = NOW() - INTERVAL '1 second'");
    const sees = async (viewer: { token: string }, name: string) => (await t.call(viewer, 'get', `/genealogy/people/${p[name]}`)).status;
    expect(await sees(who.outsider, 'Prvtwo')).toBe(200);
    expect(await sees(who.outsider, 'Prvadmin')).toBe(200);

    await db.query('UPDATE family_branches SET is_private = TRUE WHERE id = $1', [dharan]);
    expect(await sees(who.outsider, 'Prvtwo')).toBe(200);
    expect(await sees(who.outsider, 'Prvadmin')).toBe(200);
    // Never part of the door, private branch or not.
    expect(await sees(who.outsider, 'Prvcousin')).toBe(404);
    expect(await sees(who.Poksis, 'Prvtwo')).toBe(404);
    expect(await sees(who.Prvtwo, 'Zalhusband')).toBe(200);
    expect((await t.call(who.Prvtwo, 'get', `/genealogy/people/${who.outsider.personId}`)).status).toBe(200);
  });
});
