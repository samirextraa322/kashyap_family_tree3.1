import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import * as request from 'supertest';
import { randomUUID } from 'crypto';
import { Role } from '@kashyap/contracts';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { UserRepository } from '../src/database/repositories/user.repository';
import { SessionRepository } from '../src/database/repositories/session.repository';
import { APP_CONFIG, AppConfig, loadAppConfig } from '../src/platform/config/app-config';
import { getJwtSecret, JWT_ALGORITHM, JWT_AUDIENCE, JWT_ISSUER } from '../src/modules/auth/auth.constants';
import { createDisposableDatabase, DisposableDatabase, assertDatabaseIsolation } from './helpers/disposable-db';

describe('FAMILY-IMPORT-2 full rules (BS dates, minor protection, spouse links, notes, SAME/DIFFERENT, branch scoping, undo)', () => {
  let iso: DisposableDatabase;
  let app: INestApplication;
  let db: DatabaseService;
  let config: AppConfig;
  let branchA: string;
  let branchB: string;
  interface Fixture { id: string; token: string }
  let admin1: Fixture;
  let admin2: Fixture;
  let branchAdminA: Fixture;
  let branchAdminB: Fixture;
  let member: Fixture;
  const base = '/admin/genealogy-imports';
  const auth = (u: Fixture) => ({ Authorization: `Bearer ${u.token}` });

  const makePerson = (sourceId: string, nameNepali: string, extra: Record<string, unknown> = {}) => ({
    sourceId,
    nameNepali,
    gender: 'UNKNOWN',
    livingStatus: 'LIVING',
    generation: 1,
    sourceRef: 'SHEET-1',
    consent: 'GRANTED',
    verification: 'VERIFIED',
    visibility: 'PRIVATE',
    ...extra,
  });

  const stageAndCheck = async (datasetKey: string, branchId: string, body: Record<string, unknown>) => {
    const staged = await request(app.getHttpServer())
      .post(base)
      .set(auth(admin1))
      .send({
        schemaVersion: 1,
        datasetKey,
        branchId,
        sourceDescription: 'Fictional FAMILY-IMPORT-2 test batch',
        parentLinks: [],
        ...body,
      })
      .expect(201);
    const run = await request(app.getHttpServer())
      .post(`${base}/${staged.body.id}/dry-runs`)
      .set(auth(admin1))
      .send({ sourceHash: staged.body.sourceHash, requestKey: randomUUID(), reason: 'Initial check for test' })
      .expect(201);
    return { batch: staged.body as { id: string; sourceHash: string }, run: run.body };
  };

  const reviewApprovePromote = async (batch: { id: string; sourceHash: string }, reviewer: Fixture, approver: Fixture) => {
    await request(app.getHttpServer())
      .post(`${base}/${batch.id}/promotion/review`)
      .set(auth(reviewer))
      .send({ sourceHash: batch.sourceHash })
      .expect(201);
    await request(app.getHttpServer())
      .post(`${base}/${batch.id}/promotion/approve`)
      .set(auth(approver))
      .send({ sourceHash: batch.sourceHash })
      .expect(201);
    return request(app.getHttpServer())
      .post(`${base}/${batch.id}/promote`)
      .set(auth(approver))
      .send({ sourceHash: batch.sourceHash })
      .expect(201);
  };

  beforeAll(async () => {
    iso = await createDisposableDatabase('family_import_v2');
    await assertDatabaseIsolation(iso.client, iso.dbName);
    config = { ...loadAppConfig({ NODE_ENV: 'test' } as NodeJS.ProcessEnv), importPromotion: { enabled: true } };
    const module = await Test.createTestingModule({ imports: [AppModule] })
      .overrideProvider(APP_CONFIG)
      .useValue(config)
      .compile();
    app = module.createNestApplication();
    await app.init();
    db = module.get(DatabaseService);
    await assertDatabaseIsolation(db, iso.dbName);

    const users = module.get(UserRepository);
    const sessions = module.get(SessionRepository);
    const jwt = module.get(JwtService);

    branchA = (await db.query("INSERT INTO branches(code,name_nepali,name_english) VALUES('V2_A','शाखा क','Branch Alpha') RETURNING id")).rows[0].id;
    branchB = (await db.query("INSERT INTO branches(code,name_nepali,name_english) VALUES('V2_B','शाखा ख','Branch Beta') RETURNING id")).rows[0].id;

    const fixture = async (phone: string, roles: Array<[Role, string | null]>): Promise<Fixture> => {
      const u = await users.findOrCreateByPhone(phone);
      await users.setPhoneVerified(u.id, true);
      for (const [role, branch] of roles) await users.assignRole(u.id, role, branch);
      const session = await sessions.createSession({
        userId: u.id,
        refreshTokenHash: randomUUID(),
        devicePlatform: 'WEB',
        ipAddress: '127.0.0.1',
        userAgent: 'family-import-v2',
        expiresAt: new Date(Date.now() + 3600000),
      });
      const token = jwt.sign(
        { sub: u.id, sid: session.id, tokenType: 'access' },
        { secret: getJwtSecret(), issuer: JWT_ISSUER, audience: JWT_AUDIENCE, algorithm: JWT_ALGORITHM },
      );
      return { id: u.id, token };
    };

    admin1 = await fixture('+9779847600001', [[Role.SUPER_ADMIN, null]]);
    admin2 = await fixture('+9779847600002', [[Role.SUPER_ADMIN, null]]);
    branchAdminA = await fixture('+9779847600003', [[Role.BRANCH_ADMIN, branchA]]);
    branchAdminB = await fixture('+9779847600004', [[Role.BRANCH_ADMIN, branchB]]);
    member = await fixture('+9779847600005', [[Role.VERIFIED_MEMBER, null]]);
  }, 90000);

  afterAll(async () => {
    if (app) await app.close();
    if (iso) await iso.drop();
  });

  it('stores BS year-only and full BS dates verbatim as self_reported, never fills AD, applies minor protection, promotes spouse links, keeps notes private and erases them with payload', async () => {
    const privateNote = 'CONFIDENTIAL_REGISTER_NOTE_42';
    const { batch, run } = await stageAndCheck('V2_CORE_FEATURES', branchA, {
      persons: [
        makePerson('R-1', 'काल्पनिक जेठा बुबा', {
          gender: 'MALE',
          livingStatus: 'DECEASED',
          consent: 'NOT_REQUIRED',
          birth: { value: '1990', calendar: 'BS', precision: 'YEAR' },
          death: { value: '2055-06-10', calendar: 'BS', precision: 'EXACT' },
          sourceMetadata: { lineageNotes: privateNote },
        }),
        makePerson('R-2', 'काल्पनिक जेठी आमा', {
          gender: 'FEMALE',
          livingStatus: 'LIVING',
          birth: { value: '2000-02-15', calendar: 'BS', precision: 'EXACT' },
        }),
        makePerson('R-3', 'काल्पनिक सानी नानी', {
          gender: 'FEMALE',
          livingStatus: 'LIVING',
          generation: 2,
          birth: { value: '2075', calendar: 'BS', precision: 'YEAR' },
        }),
        makePerson('R-4', 'काल्पनिक अज्ञात उमेर', {
          gender: 'UNKNOWN',
          livingStatus: 'LIVING',
          generation: 2,
        }),
      ],
      parentLinks: [
        { sourceId: 'PL-3-F', parentSourceId: 'R-1', childSourceId: 'R-3', type: 'BIOLOGICAL', sourceRef: 'SHEET-1', verification: 'VERIFIED' },
      ],
      unions: [
        { sourceId: 'U-1-2', partner1SourceId: 'R-1', partner2SourceId: 'R-2', unionType: 'MARRIAGE', status: 'CURRENT', sourceRef: 'SHEET-1', visibility: 'PRIVATE' },
      ],
    });
    expect(run.report.validationPassed).toBe(true);

    // Note is visible to reviewer in batch detail before erasure.
    const detailBefore = await request(app.getHttpServer()).get(`${base}/${batch.id}`).set(auth(branchAdminA)).expect(200);
    expect(detailBefore.body.payload.persons[0].sourceMetadata.lineageNotes).toBe(privateNote);

    const promoted = await reviewApprovePromote(batch, branchAdminA, admin2);
    expect(promoted.body).toMatchObject({
      state: 'PROMOTED',
      createdPersons: 4,
      createdParentLinks: 1,
      createdSpouseLinks: 1,
    });

    const persons = (
      await db.query(
        `SELECT p.birth_year_bs, p.birth_date_bs, p.birth_date_ad, p.death_year_bs, p.death_date_bs, p.death_date_ad,
                p.birth_source, p.is_minor_protected, p.biography, n.full_name
           FROM persons p
           JOIN person_names n ON n.person_id = p.id AND n.language = 'ne'
          WHERE p.id IN (SELECT entity_id FROM genealogy_import_entities WHERE batch_id = $1 AND kind = 'PERSON' AND created)
          ORDER BY p.birth_year_bs NULLS LAST`,
        [batch.id],
      )
    ).rows;
    const byName = new Map(persons.map((p) => [p.full_name, p]));

    // Deceased with BS year birth + exact BS death: never converted to AD, never minor-protected, no note published.
    expect(byName.get('काल्पनिक जेठा बुबा')).toMatchObject({
      birth_year_bs: 1990,
      birth_date_bs: null,
      birth_date_ad: null,
      death_year_bs: 2055,
      death_date_bs: '2055-06-10',
      death_date_ad: null,
      birth_source: 'self_reported',
      is_minor_protected: false,
      biography: null,
    });
    // Adult with exact BS birth date: never converted to AD, not minor-protected.
    expect(byName.get('काल्पनिक जेठी आमा')).toMatchObject({
      birth_year_bs: 2000,
      birth_date_bs: '2000-02-15',
      birth_date_ad: null,
      birth_source: 'self_reported',
      is_minor_protected: false,
    });
    // Minor under 18 (BS 2075): protected!
    expect(byName.get('काल्पनिक सानी नानी')).toMatchObject({
      birth_year_bs: 2075,
      birth_date_ad: null,
      birth_source: 'self_reported',
      is_minor_protected: true,
    });
    // Living with NO birth date: protected!
    expect(byName.get('काल्पनिक अज्ञात उमेर')).toMatchObject({
      birth_year_bs: null,
      birth_date_ad: null,
      birth_source: 'self_reported',
      is_minor_protected: true,
    });

    // Spouse link promoted with CURRENT / VERIFIED / import and no ceremony claims.
    const spouseLinks = (
      await db.query(
        `SELECT status, confidence, trust, marriage_date_bs, marriage_date_ad, notes
           FROM spouse_links
          WHERE id IN (SELECT entity_id FROM genealogy_import_entities WHERE batch_id = $1 AND kind = 'SPOUSE_LINK' AND created)`,
        [batch.id],
      )
    ).rows;
    expect(spouseLinks).toEqual([
      { status: 'CURRENT', confidence: 'VERIFIED', trust: 'import', marriage_date_bs: null, marriage_date_ad: null, notes: null },
    ]);

    // Audit records never contain the note or any name.
    const audits = (await db.query('SELECT new_value FROM audit_outbox WHERE entity_id = $1', [batch.id])).rows;
    expect(JSON.stringify(audits)).not.toContain(privateNote);
    expect(JSON.stringify(audits)).not.toContain('काल्पनिक जेठा बुबा');

    // Erase payload removes the note completely.
    await request(app.getHttpServer())
      .post(`${base}/${batch.id}/erase-payload`)
      .set(auth(admin1))
      .send({ sourceHash: batch.sourceHash, reason: 'Remove payload and notes after import' })
      .expect(201);
    expect((await db.query('SELECT payload FROM genealogy_import_batches WHERE id = $1', [batch.id])).rows[0].payload).toBeNull();

    // Undo removes spouse link, parent link, and archives all 4 created people.
    const undone = await request(app.getHttpServer())
      .post(`${base}/${batch.id}/rollback`)
      .set(auth(admin2))
      .send({ sourceHash: batch.sourceHash, reason: 'Undo v2 core features test batch' })
      .expect(201);
    expect(undone.body).toMatchObject({
      state: 'ROLLED_BACK',
      archivedPersons: 4,
      removedParentLinks: 1,
      removedSpouseLinks: 1,
    });
  });

  it('keeps UNION_SOURCE_REVIEW_REQUIRED for unions carrying ceremony or type claims', async () => {
    const { run } = await stageAndCheck('V2_UNION_CLAIMS', branchA, {
      persons: [makePerson('R-1', 'काल्पनिक वर'), makePerson('R-2', 'काल्पनिक वधु')],
      unions: [
        {
          sourceId: 'U-CLAIM',
          partner1SourceId: 'R-1',
          partner2SourceId: 'R-2',
          unionType: 'MARRIAGE',
          status: 'CURRENT',
          sourceRef: 'SHEET-1',
          visibility: 'PRIVATE',
          ceremonyPlace: 'Old Temple',
        },
      ],
    });
    expect(run.report.validationPassed).toBe(false);
    expect(run.report.issues.map((i: { code: string }) => i.code)).toContain('UNION_SOURCE_REVIEW_REQUIRED');
  });

  it('supports SAME / DIFFERENT decisions with side-by-side parent names, enforces branch scoping (404), checks claimed/age-gap/second-parent/spouse rules, and undoes cleanly after SAME', async () => {
    // Seed existing family in Branch A: Grandparent -> Existing Parent (MALE, b. 2010 BS)
    const grandParentId = (
      await db.query("INSERT INTO persons(branch_id,generation,gender,living_status,birth_year_bs) VALUES($1,1,'MALE','DECEASED',1980) RETURNING id", [branchA])
    ).rows[0].id;
    await db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name) VALUES($1,'ne','काल्पनिक हजुरबुबा','','काल्पनिक हजुरबुबा')", [grandParentId]);

    const existingParentId = (
      await db.query("INSERT INTO persons(branch_id,generation,gender,living_status,birth_year_bs) VALUES($1,2,'MALE','LIVING',2010) RETURNING id", [branchA])
    ).rows[0].id;
    await db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name) VALUES($1,'ne','काल्पनिक समान व्यक्ति','','काल्पनिक समान व्यक्ति')", [existingParentId]);
    await db.query("INSERT INTO parent_links(parent_id,child_id,parent_type,confidence,trust) VALUES($1,$2,'BIOLOGICAL','VERIFIED','verifier')", [grandParentId, existingParentId]);

    // Seed a claimed person in Branch A with same name as another row.
    const claimedId = (
      await db.query(
        "INSERT INTO persons(branch_id,generation,gender,living_status,is_claimed,claimed_user_id) VALUES($1,2,'FEMALE','LIVING',TRUE,$2) RETURNING id",
        [branchA, member.id],
      )
    ).rows[0].id;
    await db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name) VALUES($1,'ne','काल्पनिक दाबी व्यक्ति','','काल्पनिक दाबी व्यक्ति')", [claimedId]);

    // Seed a same-name person in Branch B (must NEVER appear in Branch A duplicate candidates!).
    const otherBranchId = (
      await db.query("INSERT INTO persons(branch_id,generation,gender,living_status) VALUES($1,2,'MALE','LIVING') RETURNING id", [branchB])
    ).rows[0].id;
    await db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name) VALUES($1,'ne','काल्पनिक समान व्यक्ति','','काल्पनिक समान व्यक्ति')", [otherBranchId]);

    // Stage batch in Branch A: R-1 matches existingParentId; R-2 is new spouse; R-3 is new child.
    const { batch, run } = await stageAndCheck('V2_SAME_DECISION', branchA, {
      persons: [
        makePerson('R-1', 'काल्पनिक समान व्यक्ति', { gender: 'MALE', birth: { value: '2010', calendar: 'BS', precision: 'YEAR' } }),
        makePerson('R-2', 'काल्पनिक नयाँ जीवनसाथी', { gender: 'FEMALE', birth: { value: '2012', calendar: 'BS', precision: 'YEAR' } }),
        makePerson('R-3', 'काल्पनिक नयाँ सन्तान', { gender: 'MALE', generation: 2, birth: { value: '2040', calendar: 'BS', precision: 'YEAR' } }),
      ],
      parentLinks: [
        { sourceId: 'PL-3-F', parentSourceId: 'R-1', childSourceId: 'R-3', type: 'BIOLOGICAL', sourceRef: 'SHEET-1', verification: 'VERIFIED' },
      ],
      unions: [
        { sourceId: 'U-1-2', partner1SourceId: 'R-1', partner2SourceId: 'R-2', unionType: 'MARRIAGE', status: 'CURRENT', sourceRef: 'SHEET-1', visibility: 'PRIVATE' },
      ],
    });

    // Duplicate check blocks until decision is made.
    expect(run.report.validationPassed).toBe(false);
    expect(run.report.issues.map((i: { code: string }) => i.code)).toContain('TARGET_NAME_DUPLICATE_CANDIDATE');

    // Branch A admin sees ONLY Branch A candidate (with parent name!).
    const dups = await request(app.getHttpServer()).get(`${base}/${batch.id}/duplicates`).set(auth(branchAdminA)).expect(200);
    expect(dups.body.items).toHaveLength(1);
    expect(dups.body.items[0].candidates.map((c: { personId: string }) => c.personId)).toEqual([existingParentId]);
    expect(dups.body.items[0].candidates[0].parentNames).toEqual(['काल्पनिक हजुरबुबा']);

    // Branch B admin sees empty list and exact same 404 as unknown batch ID.
    const listB = await request(app.getHttpServer()).get(base).set(auth(branchAdminB)).expect(200);
    expect(listB.body.items).toEqual([]);
    const missing404 = await request(app.getHttpServer()).get(`${base}/${randomUUID()}`).set(auth(branchAdminB)).expect(404);
    const cross404 = await request(app.getHttpServer()).get(`${base}/${batch.id}`).set(auth(branchAdminB)).expect(404);
    expect(cross404.body.message).toBe(missing404.body.message);
    await request(app.getHttpServer()).get(`${base}/${batch.id}/duplicates`).set(auth(branchAdminB)).expect(404);
    await request(app.getHttpServer()).post(`${base}/${batch.id}/match-decisions`).set(auth(branchAdminB)).send({ sourceHash: batch.sourceHash, decisions: [{ sourceId: 'R-1', decision: 'DIFFERENT' }] }).expect(404);

    // Branch A admin lists their own batch.
    const listA = await request(app.getHttpServer()).get(base).set(auth(branchAdminA)).expect(200);
    expect(listA.body.items.map((b: { id: string }) => b.id)).toContain(batch.id);

    // Refuses saving SAME for a claimed person.
    const claimedRefusal = await request(app.getHttpServer())
      .post(`${base}/${batch.id}/match-decisions`)
      .set(auth(branchAdminA))
      .send({ sourceHash: batch.sourceHash, decisions: [{ sourceId: 'R-1', decision: 'SAME', targetPersonId: claimedId }] })
      .expect(409);
    expect(claimedRefusal.body.message).toContain('already claimed their own record');

    // Save SAME for existingParentId; decision is audited without names.
    await request(app.getHttpServer())
      .post(`${base}/${batch.id}/match-decisions`)
      .set(auth(branchAdminA))
      .send({ sourceHash: batch.sourceHash, decisions: [{ sourceId: 'R-1', decision: 'SAME', targetPersonId: existingParentId }] })
      .expect(201);
    const decisionAudits = (await db.query("SELECT new_value FROM audit_outbox WHERE action = 'GENEALOGY_IMPORT_MATCH_DECISIONS_SAVED' AND entity_id = $1", [batch.id])).rows;
    expect(decisionAudits).toHaveLength(1);
    expect(JSON.stringify(decisionAudits)).not.toContain('काल्पनिक समान व्यक्ति');

    // Re-check now passes!
    const recheck = await request(app.getHttpServer())
      .post(`${base}/${batch.id}/dry-runs`)
      .set(auth(branchAdminA))
      .send({ sourceHash: batch.sourceHash, requestKey: randomUUID(), reason: 'Re-check after SAME decision' })
      .expect(201);
    expect(recheck.body.report.validationPassed).toBe(true);
    expect(recheck.body.report.mappedTargets).toBe(1);
    expect(recheck.body.report.unmappedPersons).toBe(2);

    // Promote: existing parent NOT duplicated; spouse & child added and linked to existingParentId.
    const promoted = await reviewApprovePromote(batch, branchAdminA, admin2);
    expect(promoted.body).toMatchObject({
      state: 'PROMOTED',
      createdPersons: 2,
      mappedTargets: 1,
      createdParentLinks: 1,
      createdSpouseLinks: 1,
    });
    expect(
      (await db.query('SELECT count(*)::int AS n FROM parent_links WHERE parent_id = $1', [existingParentId])).rows[0].n,
    ).toBe(1);
    expect(
      (await db.query('SELECT count(*)::int AS n FROM spouse_links WHERE person_id = $1 OR spouse_id = $1', [existingParentId])).rows[0].n,
    ).toBe(1);

    // Undo after SAME removes the added links and archives the 2 new people, leaving existingParentId untouched!
    const undone = await request(app.getHttpServer())
      .post(`${base}/${batch.id}/rollback`)
      .set(auth(admin2))
      .send({ sourceHash: batch.sourceHash, reason: 'Undo after SAME match decision' })
      .expect(201);
    expect(undone.body).toMatchObject({
      state: 'ROLLED_BACK',
      archivedPersons: 2,
      removedParentLinks: 1,
      removedSpouseLinks: 1,
    });
    const stillActive = (await db.query('SELECT is_archived FROM persons WHERE id = $1', [existingParentId])).rows[0];
    expect(stillActive.is_archived).toBe(false);
    expect((await db.query('SELECT count(*)::int AS n FROM parent_links WHERE parent_id = $1', [existingParentId])).rows[0].n).toBe(0);
    expect((await db.query('SELECT count(*)::int AS n FROM spouse_links WHERE person_id = $1 OR spouse_id = $1', [existingParentId])).rows[0].n).toBe(0);

    // SAME still checks cycle, second birth parent of same kind, and age gap!
    const { batch: badSameBatch } = await stageAndCheck('V2_SAME_RULES_REFUSED', branchA, {
      persons: [
        makePerson('R-1', 'काल्पनिक समान व्यक्ति', { gender: 'MALE', birth: { value: '2010', calendar: 'BS', precision: 'YEAR' } }),
        makePerson('R-2', 'काल्पनिक दोस्रो पिता', { gender: 'MALE', birth: { value: '2005', calendar: 'BS', precision: 'YEAR' } }),
      ],
      parentLinks: [
        { sourceId: 'PL-GAP', parentSourceId: 'R-2', childSourceId: 'R-1', type: 'BIOLOGICAL', sourceRef: 'SHEET-1', verification: 'VERIFIED' },
      ],
    });
    await request(app.getHttpServer())
      .post(`${base}/${badSameBatch.id}/match-decisions`)
      .set(auth(branchAdminA))
      .send({ sourceHash: badSameBatch.sourceHash, decisions: [{ sourceId: 'R-1', decision: 'SAME', targetPersonId: existingParentId }] })
      .expect(201);
    const badCheck = await request(app.getHttpServer())
      .post(`${base}/${badSameBatch.id}/dry-runs`)
      .set(auth(branchAdminA))
      .send({ sourceHash: badSameBatch.sourceHash, requestKey: randomUUID(), reason: 'Verify SAME rule refusals' })
      .expect(201);
    const badCodes = badCheck.body.report.issues.map((i: { code: string }) => i.code);
    expect(badCodes).toEqual(expect.arrayContaining(['PARENT_CHILD_AGE_GAP', 'SAME_SEX_BIOLOGICAL_PARENT']));

    // Super Admin of a single-branch family can do step 1, NEVER step 2 on the same batch.
    const { batch: singleAdminBatch } = await stageAndCheck('V2_SINGLE_ADMIN', branchA, {
      persons: [makePerson('R-1', 'काल्पनिक एकल प्रशासक परीक्षण')],
    });
    await request(app.getHttpServer())
      .post(`${base}/${singleAdminBatch.id}/promotion/review`)
      .set(auth(admin1))
      .send({ sourceHash: singleAdminBatch.sourceHash })
      .expect(201);
    await request(app.getHttpServer())
      .post(`${base}/${singleAdminBatch.id}/promotion/approve`)
      .set(auth(admin1))
      .send({ sourceHash: singleAdminBatch.sourceHash })
      .expect(403);
    await request(app.getHttpServer())
      .post(`${base}/${singleAdminBatch.id}/promotion/approve`)
      .set(auth(admin2))
      .send({ sourceHash: singleAdminBatch.sourceHash })
      .expect(201);
  });

  it('lets an admin correct two SAME answers that were given the wrong way round, in one save', async () => {
    const seed = async (): Promise<string> =>
      (await db.query("INSERT INTO persons(branch_id,generation,gender,living_status) VALUES($1,2,'MALE','LIVING') RETURNING id", [branchA])).rows[0].id;
    const [first, second] = [await seed(), await seed()];
    const { batch } = await stageAndCheck('V2_SWAP', branchA, {
      persons: [makePerson('R-1', 'काल्पनिक दाजु'), makePerson('R-2', 'काल्पनिक भाइ')],
    });
    const save = (decisions: unknown[]) =>
      request(app.getHttpServer()).post(`${base}/${batch.id}/match-decisions`).set(auth(admin1)).send({ sourceHash: batch.sourceHash, decisions });
    const same = (sourceId: string, targetPersonId: string) => ({ sourceId, decision: 'SAME', targetPersonId });
    await save([same('R-1', first), same('R-2', second)]).expect(201);

    const swapped = await save([same('R-1', second), same('R-2', first)]).expect(201);
    const targets = (body: { decisions: Array<{ sourceId: string; targetPersonId: string | null }> }) =>
      Object.fromEntries(body.decisions.map((d) => [d.sourceId, d.targetPersonId]));
    expect(targets(swapped.body)).toEqual({ 'R-1': second, 'R-2': first });

    // One row lets go of the person that the other row takes.
    const handedOver = await save([same('R-1', first), { sourceId: 'R-2', decision: 'DIFFERENT' }]).expect(201);
    expect(targets(handedOver.body)).toEqual({ 'R-1': first, 'R-2': null });
  });
});
