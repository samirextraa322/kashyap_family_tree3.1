import { Role } from '@kashyap/contracts';
import { GenealogyImportService } from '../src/modules/genealogy-import/genealogy-import.service';
import { branchFamily, BranchFamily, Who } from './helpers/branch-family';

/**
 * Item 4 of BRANCH-LAST-43:
 * A genealogy import matched while a branch was open must not be promoted to add
 * children or marriages inside it (nor to its first ancestor) after it becomes private.
 */
describe('Private branches: genealogy import matched while open', () => {
  const beforeImportPromotion = process.env.IMPORT_PROMOTION_ENABLED;
  let t: BranchFamily;
  let imports: GenealogyImportService;
  let dharan: string;
  let steward: Who;
  let approver: Who;
  let memberBatch: { id: string; sourceHash: string };
  let ancestorBatch: { id: string; sourceHash: string };
  let closed = false;

  const person = (sourceId: string, nameNepali: string, generation: number, extra: object = {}) => ({
    sourceId, nameNepali, gender: 'UNKNOWN', livingStatus: 'LIVING', generation,
    sourceRef: 'SRC-1', consent: 'GRANTED', verification: 'VERIFIED', visibility: 'PRIVATE', ...extra,
  });
  const link = (sourceId: string, parentSourceId: string, childSourceId: string) => ({
    sourceId, parentSourceId, childSourceId, type: 'BIOLOGICAL', sourceRef: 'SRC-1', verification: 'VERIFIED',
  });
  const union = (sourceId: string, partner1SourceId: string, partner2SourceId: string) => ({
    sourceId, partner1SourceId, partner2SourceId, unionType: 'MARRIAGE', status: 'CURRENT',
    sourceRef: 'SRC-1', visibility: 'PRIVATE',
  });
  const importedCount = async () =>
    Number((await t.db.query("SELECT count(*) FROM persons WHERE created_via = 'import'")).rows[0].count);
  const close = async () => {
    if (!closed) {
      await t.must(t.who.Prvadmin, 'post', `/family-branches/${dharan}/privacy`, { private: true });
      closed = true;
    }
  };

  beforeAll(async () => {
    process.env.IMPORT_PROMOTION_ENABLED = 'true';
    t = await branchFamily('family_branches_import');
    imports = t.f.app.get(GenealogyImportService);
    ({ dharan } = await t.branches());
    await t.must(t.who.Pokowner, 'post', `/family-branches/${dharan}/admins`, { personId: t.p.Prvadmin });

    // Two outside Super Admins (Dorvan's family, NOT inside Dharan).
    steward = t.who.Pokowner;
    await t.db.query('INSERT INTO user_roles(user_id, role, branch_id) VALUES($1, $2, NULL) ON CONFLICT DO NOTHING',
      [steward.userId, Role.SUPER_ADMIN]);
    approver = t.who.Poksis;
    await t.db.query('INSERT INTO user_roles(user_id, role, branch_id) VALUES($1, $2, NULL) ON CONFLICT DO NOTHING',
      [approver.userId, Role.SUPER_ADMIN]);

    // Give Prvuncle and Dambar Nepali names so duplicate matching / target field checks match cleanly while open.
    await t.db.query(
      "INSERT INTO person_names(person_id, language, first_name, last_name, full_name, is_primary) VALUES($1, 'ne', 'काल्पनिक काका', '', 'काल्पनिक काका', FALSE), ($2, 'ne', 'काल्पनिक पुर्खा', '', 'काल्पनिक पुर्खा', FALSE)",
      [t.p.Prvuncle, t.p.Dambar],
    );

    // Batch A: matched by SAME decision to Prvuncle (inside Dharan), adding a child and a spouse.
    const stagedMember = await imports.stage(steward.userId, {
      schemaVersion: 1,
      datasetKey: 'FICTIONAL_PRV_MEMBER',
      branchId: t.branch,
      sourceDescription: 'Fictional batch matched to Dharan member while open',
      persons: [
        person('P0', 'काल्पनिक काका', 3, { gender: 'MALE' }),
        person('P1', 'काल्पनिक नयाँ सन्तान', 4, { gender: 'MALE' }),
        person('P2', 'काल्पनिक नयाँ जीवनसाथी', 3, { gender: 'FEMALE' }),
      ],
      parentLinks: [link('E1', 'P0', 'P1')],
      unions: [union('U1', 'P0', 'P2')],
    });
    memberBatch = { id: stagedMember.id, sourceHash: stagedMember.sourceHash };
    await imports.saveMatchDecisions(steward.userId, memberBatch.id, {
      sourceHash: memberBatch.sourceHash,
      decisions: [{ sourceId: 'P0', decision: 'SAME', targetPersonId: t.p.Prvuncle }],
    });
    const runA = await imports.dryRun(steward.userId, memberBatch.id, {
      sourceHash: memberBatch.sourceHash, requestKey: t.randomUUID(), reason: 'Fictional dry run before closing',
    });
    expect(runA.report.validationPassed).toBe(true);
    await t.must(steward, 'post', `/admin/genealogy-imports/${memberBatch.id}/promotion/review`, { sourceHash: memberBatch.sourceHash });
    await t.must(approver, 'post', `/admin/genealogy-imports/${memberBatch.id}/promotion/approve`, { sourceHash: memberBatch.sourceHash });

    // Batch B: targeted at Dambar (first ancestor of Dharan), adding a child.
    const stagedAncestor = await imports.stage(steward.userId, {
      schemaVersion: 1,
      datasetKey: 'FICTIONAL_PRV_ANCESTOR',
      branchId: t.branch,
      sourceDescription: 'Fictional batch targeting Dharan first ancestor while open',
      persons: [
        person('A0', 'काल्पनिक पुर्खा', 3, { gender: 'MALE', livingStatus: 'DECEASED', targetPersonId: t.p.Dambar }),
        person('A1', 'काल्पनिक पुर्खाको सन्तान', 4, { gender: 'MALE' }),
      ],
      parentLinks: [link('AE1', 'A0', 'A1')],
    });
    ancestorBatch = { id: stagedAncestor.id, sourceHash: stagedAncestor.sourceHash };
    const runB = await imports.dryRun(steward.userId, ancestorBatch.id, {
      sourceHash: ancestorBatch.sourceHash, requestKey: t.randomUUID(), reason: 'Fictional dry run for first ancestor',
    });
    expect(runB.report.issues).toEqual([]);
    expect(runB.report.validationPassed).toBe(true);
    await t.must(steward, 'post', `/admin/genealogy-imports/${ancestorBatch.id}/promotion/review`, { sourceHash: ancestorBatch.sourceHash });
    await t.must(approver, 'post', `/admin/genealogy-imports/${ancestorBatch.id}/promotion/approve`, { sourceHash: ancestorBatch.sourceHash });
  }, 240000);

  afterAll(async () => {
    await t?.close();
    if (beforeImportPromotion === undefined) delete process.env.IMPORT_PROMOTION_ENABLED;
    else process.env.IMPORT_PROMOTION_ENABLED = beforeImportPromotion;
  });

  it('4a. refuses promoting a batch matched to a member who is now inside a private branch', async () => {
    await close();
    const res = await t.call(approver, 'post', `/admin/genealogy-imports/${memberBatch.id}/promote`, {
      sourceHash: memberBatch.sourceHash,
    });
    expect(res.status).toBe(409);
    expect(await importedCount()).toBe(0);
    expect(
      (await t.db.query("SELECT 1 FROM parent_links WHERE parent_id = $1 AND trust = 'import'", [t.p.Prvuncle])).rows,
    ).toHaveLength(0);
    expect(
      (await t.db.query("SELECT 1 FROM spouse_links WHERE (person_id = $1 OR spouse_id = $1) AND trust = 'import'", [t.p.Prvuncle])).rows,
    ).toHaveLength(0);
  });

  it('4b. refuses promoting a batch adding a child to the first ancestor of a now-private branch', async () => {
    await close();
    const res = await t.call(approver, 'post', `/admin/genealogy-imports/${ancestorBatch.id}/promote`, {
      sourceHash: ancestorBatch.sourceHash,
    });
    expect(res.status).toBe(409);
    expect(await importedCount()).toBe(0);
    expect(
      (await t.db.query("SELECT 1 FROM parent_links WHERE parent_id = $1 AND trust = 'import'", [t.p.Dambar])).rows,
    ).toHaveLength(0);
  });
});
