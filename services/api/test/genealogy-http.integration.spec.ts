import { Test, TestingModule } from '@nestjs/testing';
import { INestApplication, ValidationPipe } from '@nestjs/common';
import * as request from 'supertest';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { AuditOutboxRepository } from '../src/database/repositories/audit-outbox.repository';
import { PersonRepository } from '../src/database/repositories/person.repository';
import { GenealogyLinkRepository } from '../src/database/repositories/genealogy-link.repository';
import { BranchRepository } from '../src/database/repositories/branch.repository';
import { UserRepository } from '../src/database/repositories/user.repository';
import { SessionRepository } from '../src/database/repositories/session.repository';
import { DuplicateRepository } from '../src/database/repositories/duplicate.repository';
import { JwtService } from '@nestjs/jwt';
import { Role, Gender, LivingStatus, PrivacyVisibility, ParentType, ErrorCode, DuplicateCandidateStatus } from '@kashyap/contracts';
import { getJwtSecret, JWT_ISSUER, JWT_AUDIENCE, JWT_ALGORITHM } from '../src/modules/auth/auth.constants';
import { createDisposableDatabase, DisposableDatabase, assertDatabaseIsolation } from './helpers/disposable-db';

describe('Genealogy HTTP API & Atomic Audit Enforcement (Real Nest AppModule / PostgreSQL)', () => {
  let app: INestApplication;
  let db: DatabaseService;
  let auditOutboxRepo: AuditOutboxRepository;
  let personRepo: PersonRepository;
  let linkRepo: GenealogyLinkRepository;
  let branchRepo: BranchRepository;
  let userRepo: UserRepository;
  let sessionRepo: SessionRepository;
  let duplicateRepo: DuplicateRepository;
  let jwtService: JwtService;
  let isoDb: DisposableDatabase;

  let superAdminToken: string;
  let branchAdminToken: string;
  let branchAdmin2Token: string;
  let branch1Id: string;
  let branch2Id: string;

  beforeAll(async () => {
    isoDb = await createDisposableDatabase('gen_http');
    await assertDatabaseIsolation(isoDb.client, isoDb.dbName);
    process.env.DB_NAME = isoDb.dbName;
    process.env.USE_REAL_POSTGRES = 'true';
    delete process.env.USE_PG_MEM;
    process.env.DB_HOST = process.env.DB_HOST || '127.0.0.1';
    process.env.DB_PORT = process.env.DB_PORT || '5434';
    process.env.DB_USER = process.env.DB_USER || 'kashyap_user';
    process.env.DB_PASSWORD = process.env.DB_PASSWORD || 'kashyap_secure_dev_password';
    process.env.REDIS_HOST = process.env.REDIS_HOST || '127.0.0.1';
    process.env.REDIS_PORT = process.env.REDIS_PORT || '6379';
    process.env.JWT_SECRET = process.env.JWT_SECRET || 'kashyap_jwt_secret_dev_key_super_secure';

    const moduleFixture: TestingModule = await Test.createTestingModule({
      imports: [AppModule],
    }).compile();

    app = moduleFixture.createNestApplication();
    app.useGlobalPipes(new ValidationPipe({ transform: true, whitelist: true }));
    await app.init();

    db = moduleFixture.get<DatabaseService>(DatabaseService);
    await assertDatabaseIsolation(db, isoDb.dbName);
    console.log(`[DISPOSABLE DB TARGET] Genealogy HTTP test verified running exclusively against target: ${isoDb.dbName}`);
    auditOutboxRepo = moduleFixture.get<AuditOutboxRepository>(AuditOutboxRepository);
    personRepo = moduleFixture.get<PersonRepository>(PersonRepository);
    linkRepo = moduleFixture.get<GenealogyLinkRepository>(GenealogyLinkRepository);
    branchRepo = moduleFixture.get<BranchRepository>(BranchRepository);
    userRepo = moduleFixture.get<UserRepository>(UserRepository);
    sessionRepo = moduleFixture.get<SessionRepository>(SessionRepository);
    duplicateRepo = moduleFixture.get<DuplicateRepository>(DuplicateRepository);
    jwtService = moduleFixture.get<JwtService>(JwtService);

    // Discover or seed test branches
    const bRes = await db.query('SELECT id FROM branches ORDER BY name_nepali LIMIT 2');
    if (bRes.rows.length >= 2) {
      branch1Id = bRes.rows[0].id;
      branch2Id = bRes.rows[1].id;
    } else {
      const code1 = 'KSK_' + Date.now().toString().slice(-4);
      const code2 = 'LMJ_' + Date.now().toString().slice(-4);
      const b1 = await db.query(
        "INSERT INTO branches (name_nepali, name_english, code) VALUES ('कास्की शाखा', 'Kaski Branch', $1) RETURNING id",
        [code1]
      );
      const b2 = await db.query(
        "INSERT INTO branches (name_nepali, name_english, code) VALUES ('लमजुङ शाखा', 'Lamjung Branch', $1) RETURNING id",
        [code2]
      );
      branch1Id = b1.rows[0].id;
      branch2Id = b2.rows[0].id;
    }

    // Isolated test phone numbers (avoiding collision with bootstrap users)
    const saPhone = '+9779849999001';
    const ba1Phone = '+9779849999002';
    const ba2Phone = '+9779849999003';

    // 1. Super Admin User & Session
    const saUser = await userRepo.findOrCreateByPhone(saPhone);
    await db.query('DELETE FROM user_roles WHERE user_id = $1', [saUser.id]);
    await userRepo.assignRole(saUser.id, Role.SUPER_ADMIN);
    const saSession = await sessionRepo.createSession({
      userId: saUser.id,
      refreshTokenHash: 'hash_sa_' + Date.now(),
      devicePlatform: 'WEB',
      ipAddress: '127.0.0.1',
      userAgent: 'test-runner',
      expiresAt: new Date(Date.now() + 86400000),
    });
    superAdminToken = jwtService.sign(
      {
        sub: saUser.id,
        sid: saSession.id,
        phoneNumber: saUser.phone_number,
        tokenType: 'access',
        roles: [Role.SUPER_ADMIN],
        branchIds: [],
      },
      {
        secret: getJwtSecret(),
        issuer: JWT_ISSUER,
        audience: JWT_AUDIENCE,
        algorithm: JWT_ALGORITHM,
      },
    );

    // 2. Branch Admin 1 User & Session (assigned EXCLUSIVELY to branch1Id)
    const ba1User = await userRepo.findOrCreateByPhone(ba1Phone);
    await db.query('DELETE FROM user_roles WHERE user_id = $1', [ba1User.id]);
    await userRepo.assignRole(ba1User.id, Role.BRANCH_ADMIN, branch1Id);
    const ba1Session = await sessionRepo.createSession({
      userId: ba1User.id,
      refreshTokenHash: 'hash_ba1_' + Date.now(),
      devicePlatform: 'WEB',
      ipAddress: '127.0.0.1',
      userAgent: 'test-runner',
      expiresAt: new Date(Date.now() + 86400000),
    });
    branchAdminToken = jwtService.sign(
      {
        sub: ba1User.id,
        sid: ba1Session.id,
        phoneNumber: ba1User.phone_number,
        tokenType: 'access',
        roles: [Role.BRANCH_ADMIN],
        branchIds: [branch1Id],
      },
      {
        secret: getJwtSecret(),
        issuer: JWT_ISSUER,
        audience: JWT_AUDIENCE,
        algorithm: JWT_ALGORITHM,
      },
    );

    // 3. Branch Admin 2 User & Session (assigned EXCLUSIVELY to branch2Id)
    const ba2User = await userRepo.findOrCreateByPhone(ba2Phone);
    await db.query('DELETE FROM user_roles WHERE user_id = $1', [ba2User.id]);
    await userRepo.assignRole(ba2User.id, Role.BRANCH_ADMIN, branch2Id);
    const ba2Session = await sessionRepo.createSession({
      userId: ba2User.id,
      refreshTokenHash: 'hash_ba2_' + Date.now(),
      devicePlatform: 'WEB',
      ipAddress: '127.0.0.1',
      userAgent: 'test-runner',
      expiresAt: new Date(Date.now() + 86400000),
    });
    branchAdmin2Token = jwtService.sign(
      {
        sub: ba2User.id,
        sid: ba2Session.id,
        phoneNumber: ba2User.phone_number,
        tokenType: 'access',
        roles: [Role.BRANCH_ADMIN],
        branchIds: [branch2Id],
      },
      {
        secret: getJwtSecret(),
        issuer: JWT_ISSUER,
        audience: JWT_AUDIENCE,
        algorithm: JWT_ALGORITHM,
      },
    );

    // Assert exact DB role assignments for test identities
    const [ba1DbRoles, ba2DbRoles] = await Promise.all([
      db.query('SELECT role, branch_id FROM user_roles WHERE user_id = $1', [ba1User.id]),
      db.query('SELECT role, branch_id FROM user_roles WHERE user_id = $1', [ba2User.id]),
    ]);
    expect(ba1DbRoles.rows).toHaveLength(1);
    expect(ba1DbRoles.rows[0].branch_id).toBe(branch1Id);
    expect(ba2DbRoles.rows).toHaveLength(1);
    expect(ba2DbRoles.rows[0].branch_id).toBe(branch2Id);

    // Clean up any test persons from previous runs (strictly on disposable DB)
    await assertDatabaseIsolation(db, isoDb.dbName);
    await db.query("DELETE FROM duplicate_candidates WHERE person_a_id IN (SELECT id FROM persons WHERE branch_id = ANY($1) AND generation >= 5) OR person_b_id IN (SELECT id FROM persons WHERE branch_id = ANY($1) AND generation >= 5)", [[branch1Id, branch2Id]]);
    await db.query("DELETE FROM parent_links WHERE parent_id IN (SELECT id FROM persons WHERE branch_id = ANY($1) AND generation >= 5) OR child_id IN (SELECT id FROM persons WHERE branch_id = ANY($1) AND generation >= 5)", [[branch1Id, branch2Id]]);
    await db.query("DELETE FROM spouse_links WHERE person_id IN (SELECT id FROM persons WHERE branch_id = ANY($1) AND generation >= 5) OR spouse_id IN (SELECT id FROM persons WHERE branch_id = ANY($1) AND generation >= 5)", [[branch1Id, branch2Id]]);
    await db.query("DELETE FROM person_names WHERE person_id IN (SELECT id FROM persons WHERE branch_id = ANY($1) AND generation >= 5)", [[branch1Id, branch2Id]]);
    await db.query("DELETE FROM persons WHERE branch_id = ANY($1) AND generation >= 5", [[branch1Id, branch2Id]]);
  }, 45000);

  afterAll(async () => {
    if (app) {
      await app.close();
    }
    if (isoDb) {
      await isoDb.drop();
    }
  });

  describe('1. Person Creation with Duplicate Prevention & Atomic Audit Outbox', () => {
    let createdPersonId: string;
    const testSeed = Math.floor(Math.random() * 900000 + 100000).toString();
    const uniqueFirstName = 'उज्ज्वल' + testSeed;
    const uniqueLastName = 'पोखरेल' + testSeed;

    it('should successfully create a new person and atomically persist audit_outbox entry', async () => {
      const res = await request(app.getHttpServer())
        .post('/genealogy/people')
        .set('Authorization', `Bearer ${superAdminToken}`)
        .send({
          branchId: branch1Id,
          generation: 5,
          gender: Gender.MALE,
          livingStatus: LivingStatus.LIVING,
          birthYearBs: 2040,
          names: [
            { language: 'ne', firstName: uniqueFirstName, lastName: uniqueLastName, fullName: `${uniqueFirstName} ${uniqueLastName}`, isPrimary: true },
            { language: 'en', firstName: 'Ujjwal' + testSeed, lastName: 'Pokharel' + testSeed, fullName: `Ujjwal Pokharel ${testSeed}`, isPrimary: false },
          ],
          justificationReason: 'Initial family lineage registration by Super Admin',
        });

      if (res.status !== 201) {
        console.error('TEST 1 FAILED STATUS:', res.status, 'BODY:', JSON.stringify(res.body));
      }
      expect(res.status).toBe(201);

      expect(res.body.id).toBeDefined();
      expect(res.body.primaryNameNepali).toBe(`${uniqueFirstName} ${uniqueLastName}`);
      createdPersonId = res.body.id;

      // Assert durable audit outbox record exists for this entity
      const outboxRes = await db.query(
        "SELECT * FROM audit_outbox WHERE entity_id = $1 AND action = 'GENEALOGY_CREATE_PERSON'",
        [createdPersonId],
      );
      expect(outboxRes.rows.length).toBeGreaterThanOrEqual(1);
      const outboxEntry = outboxRes.rows[0];
      expect(outboxEntry.status).toBe('PENDING');
      const newVal = typeof outboxEntry.new_value === 'string' ? JSON.parse(outboxEntry.new_value) : outboxEntry.new_value;
      expect(newVal.justificationReason).toBe('Initial family lineage registration by Super Admin');
    });

    it('should block creation of duplicate candidate without explicit allowDuplicateOverride (DUP-FR-001)', async () => {
      // Attempt to create another person with identical primary name in same branch
      const res = await request(app.getHttpServer())
        .post('/genealogy/people')
        .set('Authorization', `Bearer ${superAdminToken}`)
        .send({
          branchId: branch1Id,
          generation: 5,
          gender: Gender.MALE,
          livingStatus: LivingStatus.LIVING,
          birthYearBs: 2040,
          names: [
            { language: 'ne', firstName: uniqueFirstName, lastName: uniqueLastName, fullName: `${uniqueFirstName} ${uniqueLastName}`, isPrimary: true },
          ],
          justificationReason: 'Attempting duplicate creation without override',
        })
        .expect(400);

      expect(res.body.errorCode).toBe(ErrorCode.DUPLICATE_CANDIDATE_DETECTED);

      // Verify no duplicate person record was inserted in database
      const dbCheck = await db.query(
        "SELECT p.* FROM persons p JOIN person_names n ON p.id = n.person_id WHERE n.full_name = $1",
        [`${uniqueFirstName} ${uniqueLastName}`],
      );
      expect(dbCheck.rows.length).toBe(1);
    });

    it('should allow duplicate creation when allowDuplicateOverride is true and record override in audit outbox', async () => {
      const res = await request(app.getHttpServer())
        .post('/genealogy/people')
        .set('Authorization', `Bearer ${superAdminToken}`)
        .send({
          branchId: branch1Id,
          generation: 5,
          gender: Gender.MALE,
          livingStatus: LivingStatus.LIVING,
          birthYearBs: 2040,
          names: [
            { language: 'ne', firstName: uniqueFirstName, lastName: uniqueLastName, fullName: `${uniqueFirstName} ${uniqueLastName}`, isPrimary: true },
          ],
          allowDuplicateOverride: true,
          justificationReason: 'Confirmed homonymous person with verified distinct identity and parents',
        })
        .expect(201);

      expect(res.body.id).toBeDefined();
      const overridePersonId = res.body.id;

      // Verify audit outbox captured duplicate override decision
      const outboxRes = await db.query(
        "SELECT * FROM audit_outbox WHERE entity_id = $1 AND action = 'GENEALOGY_CREATE_PERSON'",
        [overridePersonId],
      );
      expect(outboxRes.rows.length).toBeGreaterThanOrEqual(1);
      const newVal = typeof outboxRes.rows[0].new_value === 'string' ? JSON.parse(outboxRes.rows[0].new_value) : outboxRes.rows[0].new_value;
      expect(newVal.duplicateOverride).toBe(true);
    });

    it('should reject person creation if justification is missing or boilerplate', async () => {
      const res = await request(app.getHttpServer())
        .post('/genealogy/people')
        .set('Authorization', `Bearer ${superAdminToken}`)
        .send({
          branchId: branch1Id,
          generation: 5,
          gender: Gender.MALE,
          livingStatus: LivingStatus.LIVING,
          names: [
            { language: 'ne', firstName: 'हरि', lastName: 'अधिकारी', fullName: 'हरि अधिकारी', isPrimary: true },
          ],
          justificationReason: 'test',
        })
        .expect(400);

      expect(res.body.errorCode).toBe(ErrorCode.JUSTIFICATION_REQUIRED);
    });
  });

  describe('2. Person Updates, Stale-Write Protection & Outbox Tracking', () => {
    let testPersonId: string;
    let initialVersion: number;

    beforeAll(async () => {
      const created = await personRepo.createPerson(
        {
          branch_id: branch1Id,
          generation: 4,
          gender: Gender.FEMALE,
          living_status: LivingStatus.LIVING,
          birth_year_bs: 2045,
        },
        [
          { language: 'ne', first_name: 'सीता', last_name: 'अधिकारी', full_name: 'सीता अधिकारी', is_primary: true },
          { language: 'en', first_name: 'Sita', last_name: 'Adhikari', full_name: 'Sita Adhikari', is_primary: true },
        ],
      );
      testPersonId = created.id;
      initialVersion = created.version;
    });

    it('should update person record, increment version, and record outbox entry', async () => {
      const res = await request(app.getHttpServer())
        .patch(`/genealogy/people/${testPersonId}`)
        .set('Authorization', `Bearer ${superAdminToken}`)
        .send({
          occupation: 'कृषि विज्ञ',
          education: 'M.Sc. Agriculture',
          version: initialVersion,
          justificationReason: 'Updated educational qualification and occupation details',
        })
        .expect(200);

      expect(res.body.version).toBe(initialVersion + 1);
      expect(res.body.occupation).toBe('कृषि विज्ञ');

      // Assert outbox entry
      const outboxRes = await db.query(
        "SELECT * FROM audit_outbox WHERE entity_id = $1 AND action = 'GENEALOGY_UPDATE_PERSON'",
        [testPersonId],
      );
      expect(outboxRes.rows.length).toBeGreaterThanOrEqual(1);
    });

    it('should reject stale update with version mismatch', async () => {
      const res = await request(app.getHttpServer())
        .patch(`/genealogy/people/${testPersonId}`)
        .set('Authorization', `Bearer ${superAdminToken}`)
        .send({
          occupation: 'इन्जिनियर',
          version: initialVersion, // Stale version
          justificationReason: 'Attempting update with stale version',
        })
        .expect(400);

      expect(res.body.errorCode).toBe(ErrorCode.STALE_UPDATE_DETECTED);
    });

    it('should reject update if version is missing', async () => {
      const res = await request(app.getHttpServer())
        .patch(`/genealogy/people/${testPersonId}`)
        .set('Authorization', `Bearer ${superAdminToken}`)
        .send({
          occupation: 'इन्जिनियर',
          justificationReason: 'Attempting update without version',
        })
        .expect(400);

      expect(res.body.errorCode).toBe(ErrorCode.STALE_UPDATE_DETECTED);
    });
  });

  describe('3. Relationship Linking, Cycle Detection & Dual-Branch Authority', () => {
    let parentAId: string;
    let childBId: string;
    let grandchildCId: string;
    let crossBranchPersonId: string;

    beforeAll(async () => {
      const [pA, cB, gC, cbP] = await Promise.all([
        personRepo.createPerson(
          { branch_id: branch1Id, generation: 1, gender: Gender.MALE, living_status: LivingStatus.LIVING },
          [{ language: 'ne', first_name: 'गोविन्द', last_name: 'अधिकारी', full_name: 'गोविन्द अधिकारी', is_primary: true }],
        ),
        personRepo.createPerson(
          { branch_id: branch1Id, generation: 2, gender: Gender.MALE, living_status: LivingStatus.LIVING },
          [{ language: 'ne', first_name: 'माधव', last_name: 'अधिकारी', full_name: 'माधव अधिकारी', is_primary: true }],
        ),
        personRepo.createPerson(
          { branch_id: branch1Id, generation: 3, gender: Gender.MALE, living_status: LivingStatus.LIVING },
          [{ language: 'ne', first_name: 'केशव', last_name: 'अधिकारी', full_name: 'केशव अधिकारी', is_primary: true }],
        ),
        personRepo.createPerson(
          { branch_id: branch2Id, generation: 2, gender: Gender.FEMALE, living_status: LivingStatus.LIVING },
          [{ language: 'ne', first_name: 'कमला', last_name: 'अधिकारी', full_name: 'कमला अधिकारी', is_primary: true }],
        ),
      ]);

      parentAId = pA.id;
      childBId = cB.id;
      grandchildCId = gC.id;
      crossBranchPersonId = cbP.id;

      // Link A -> B and B -> C
      await linkRepo.addParentLink(parentAId, childBId);
      await linkRepo.addParentLink(childBId, grandchildCId);
    });

    it('should reject self-link as parent', async () => {
      const res = await request(app.getHttpServer())
        .post(`/genealogy/people/${parentAId}/parents`)
        .set('Authorization', `Bearer ${superAdminToken}`)
        .send({ parentId: parentAId })
        .expect(400);

      expect(res.body.errorCode).toBe(ErrorCode.SELF_LINK_PROHIBITED);
    });

    it('should detect and reject cycle when attempting to link descendant as parent (C -> A)', async () => {
      const res = await request(app.getHttpServer())
        .post(`/genealogy/people/${parentAId}/parents`)
        .set('Authorization', `Bearer ${superAdminToken}`)
        .send({ parentId: grandchildCId })
        .expect(400);

      expect(res.body.errorCode).toBe(ErrorCode.CYCLE_DETECTED);
    });

    it('should enforce dual-branch authority when branch admin tries to link record from another branch', async () => {
      // branchAdminToken only has authority over branch1Id, not branch2Id
      const res = await request(app.getHttpServer())
        .post(`/genealogy/people/${crossBranchPersonId}/parents`)
        .set('Authorization', `Bearer ${branchAdminToken}`)
        .send({ parentId: parentAId })
        .expect(403);

      expect(res.body.errorCode).toBe(ErrorCode.BRANCH_MISMATCH);
    });

    it('should enforce dual-branch authority when creating person with embedded cross-branch parent link', async () => {
      const res = await request(app.getHttpServer())
        .post('/genealogy/people')
        .set('Authorization', `Bearer ${branchAdminToken}`)
        .send({
          branchId: branch1Id,
          generation: 3,
          gender: Gender.FEMALE,
          livingStatus: LivingStatus.LIVING,
          names: [
            { language: 'ne', firstName: 'कल्पना', lastName: 'अधिकारी', fullName: 'कल्पना अधिकारी', isPrimary: true },
          ],
          parentPersonIds: [
            { personId: crossBranchPersonId, parentType: ParentType.BIOLOGICAL },
          ],
          justificationReason: 'Attempting cross-branch parent attachment during creation',
        })
        .expect(403);

      expect(res.body.errorCode).toBe(ErrorCode.BRANCH_MISMATCH);
    });
  });

  describe('4. Governed Duplicate Merge, Alias Preservation & Conflict Validation', () => {
    let personXId: string;
    let personYId: string;
    let versionX: number;
    let versionY: number;

    beforeEach(async () => {
      const pX = await personRepo.createPerson(
        {
          branch_id: branch1Id,
          generation: 3,
          gender: Gender.MALE,
          living_status: LivingStatus.LIVING,
          birth_year_bs: 2030,
          gotra: 'कश्यप',
          mool_ghar: 'पोखरा',
        },
        [
          { language: 'ne', first_name: 'कृष्ण', last_name: 'अधिकारी', full_name: 'कृष्ण अधिकारी', is_primary: true },
          { language: 'en', first_name: 'Krishna', last_name: 'Adhikari', full_name: 'Krishna Adhikari', is_primary: true },
        ],
      );

      const pY = await personRepo.createPerson(
        {
          branch_id: branch1Id,
          generation: 3,
          gender: Gender.MALE,
          living_status: LivingStatus.LIVING,
          birth_year_bs: 2030,
          gotra: 'कश्यप',
          mool_ghar: 'पोखरा - बाटुलेचौर',
        },
        [
          { language: 'ne', first_name: 'कृष्णप्रसाद', last_name: 'अधिकारी', full_name: 'कृष्णप्रसाद अधिकारी', is_primary: true },
          { language: 'en', first_name: 'Krishna Prasad', last_name: 'Adhikari', full_name: 'Krishna Prasad Adhikari', is_primary: true },
        ],
      );

      personXId = pX.id;
      personYId = pY.id;
      versionX = pX.version;
      versionY = pY.version;
      // The route merges only a pair from the duplicates list.
      await db.query(
        `INSERT INTO duplicate_candidates (person_a_id, person_b_id, confidence_score, detection_signals)
         VALUES (LEAST($1::uuid, $2::uuid), GREATEST($1::uuid, $2::uuid), 0.9, '{}') ON CONFLICT DO NOTHING`, [personXId, personYId]);
    });

    it('should reject merge if material conflict exists without explicit field resolution', async () => {
      // Both records have conflicting mool_ghar ('पोखरा' vs 'पोखरा - बाटुलेचौर')
      const res = await request(app.getHttpServer())
        .post('/genealogy/duplicates/merge')
        .set('Authorization', `Bearer ${superAdminToken}`)
        .send({
          survivingPersonId: personXId,
          mergedPersonId: personYId,
          survivingPersonVersion: versionX,
          mergedPersonVersion: versionY,
          justificationReason: 'Merging duplicate records without resolving conflicting mool_ghar',
        })
        .expect(400);

      expect(res.body.errorCode).toBe(ErrorCode.MERGE_CONFLICT_UNRESOLVED);

      // Verify DB records remain active and unarchived
      const [checkX, checkY] = await Promise.all([
        personRepo.findById(personXId),
        personRepo.findById(personYId),
      ]);
      expect(checkX?.is_archived).toBe(false);
      expect(checkY?.is_archived).toBe(false);
    });

    it('should successfully merge records, preserve alias (migration 005), and record audit outbox', async () => {
      const res = await request(app.getHttpServer())
        .post('/genealogy/duplicates/merge')
        .set('Authorization', `Bearer ${superAdminToken}`)
        .send({
          survivingPersonId: personXId,
          mergedPersonId: personYId,
          survivingPersonVersion: versionX,
          mergedPersonVersion: versionY,
          fieldResolutions: {
            mool_ghar: 'पोखरा - बाटुलेचौर',
          },
          justificationReason: 'Confirmed duplicate profile registered twice during regional survey',
        })
        .expect(201);

      expect(res.body.canonicalPersonId).toBe(personXId);
      expect(res.body.mergedPersonId).toBe(personYId);

      // Verify merged record is archived with canonical reference
      const mergedPerson = await personRepo.findById(personYId, true);
      expect(mergedPerson?.is_archived).toBe(true);
      expect(mergedPerson?.archive_reason).toBe(`MERGED_INTO:${personXId}`);

      // Verify aliases preserved on surviving record
      const survivingNames = await personRepo.findNamesByPersonId(personXId);
      expect(survivingNames.length).toBeGreaterThanOrEqual(3);

      // Verify audit outbox
      const outboxRes = await db.query(
        "SELECT * FROM audit_outbox WHERE entity_id = $1 AND action = 'GENEALOGY_MERGE_DUPLICATE'",
        [personXId],
      );
      expect(outboxRes.rows.length).toBeGreaterThanOrEqual(1);
    });
  });

  describe('5. Duplicate Candidate Resolution & Dual-Branch Governance', () => {
    let candidateId: string;
    let candPersonA: string;
    let candPersonB: string;

    beforeAll(async () => {
      const [pA, pB] = await Promise.all([
        personRepo.createPerson(
          { branch_id: branch1Id, generation: 2, gender: Gender.MALE, living_status: LivingStatus.LIVING },
          [{ language: 'ne', first_name: 'कमल', last_name: 'अधिकारी', full_name: 'कमल अधिकारी', is_primary: true }],
        ),
        personRepo.createPerson(
          { branch_id: branch1Id, generation: 2, gender: Gender.MALE, living_status: LivingStatus.LIVING },
          [{ language: 'ne', first_name: 'कमल', last_name: 'अधिकारी', full_name: 'कमल अधिकारी', is_primary: true }],
        ),
      ]);
      candPersonA = pA.id;
      candPersonB = pB.id;

      const cand = await duplicateRepo.createOrUpdateCandidate(
        candPersonA,
        candPersonB,
        0.85,
        {
          nameSimilarity: 0.85,
          matchingNames: ['कमल अधिकारी'],
          sameBranch: true,
          sharedParentsCount: 0,
          reasons: ['Identical names'],
        },
      );
      candidateId = cand.id;
    });

    it('should resolve duplicate candidate to NOT_A_DUPLICATE and record audit outbox', async () => {
      const res = await request(app.getHttpServer())
        .patch(`/genealogy/duplicates/candidates/${candidateId}`)
        .set('Authorization', `Bearer ${superAdminToken}`)
        .send({
          status: DuplicateCandidateStatus.NOT_A_DUPLICATE,
          notes: 'Distinct individuals verified through maternal lineage documents',
        });

      if (res.status !== 200) {
        console.error('TEST 5 FAILED STATUS:', res.status, 'BODY:', JSON.stringify(res.body), 'candidateId:', candidateId);
      }
      expect(res.status).toBe(200);

      expect(res.body.status).toBe(DuplicateCandidateStatus.NOT_A_DUPLICATE);

      // Verify audit outbox entry
      const outboxRes = await db.query(
        "SELECT * FROM audit_outbox WHERE entity_id = $1 AND action = 'GENEALOGY_RESOLVE_DUPLICATE_CANDIDATE'",
        [candidateId],
      );
      expect(outboxRes.rows.length).toBeGreaterThanOrEqual(1);
    });
  });

  describe('6. ATOMIC ROLLBACK ON INJECTED AUDIT FAILURE', () => {
    it('should completely roll back person creation when audit outbox insertion fails', async () => {
      const spy = jest
        .spyOn(AuditOutboxRepository.prototype, 'recordAuditIntent')
        .mockRejectedValueOnce(new Error('INJECTED_AUDIT_OUTBOX_FAILURE'));

      const doomedLastName = 'अन्वेषण_' + Date.now();

      const res = await request(app.getHttpServer())
        .post('/genealogy/people')
        .set('Authorization', `Bearer ${superAdminToken}`)
        .send({
          branchId: branch1Id,
          generation: 6,
          gender: Gender.MALE,
          livingStatus: LivingStatus.LIVING,
          names: [
            { language: 'ne', firstName: 'अन्वेषक', lastName: doomedLastName, fullName: `अन्वेषक ${doomedLastName}`, isPrimary: true },
          ],
          justificationReason: 'Valid creation that should fail atomically due to injected audit failure',
        })
        .expect(500);

      // Verify mutation was rolled back: 0 rows in database
      const checkRes = await db.query(
        "SELECT p.* FROM persons p JOIN person_names n ON p.id = n.person_id WHERE n.full_name = $1",
        [`अन्वेषक ${doomedLastName}`],
      );
      expect(checkRes.rows.length).toBe(0);

      spy.mockRestore();
    });

    it('should completely roll back parent relationship link when audit outbox insertion fails', async () => {
      const [parent, child] = await Promise.all([
        personRepo.createPerson(
          { branch_id: branch1Id, generation: 1, gender: Gender.MALE, living_status: LivingStatus.LIVING },
          [{ language: 'ne', first_name: 'जनक', last_name: 'अधिकारी', full_name: 'जनक अधिकारी', is_primary: true }],
        ),
        personRepo.createPerson(
          { branch_id: branch1Id, generation: 2, gender: Gender.MALE, living_status: LivingStatus.LIVING },
          [{ language: 'ne', first_name: 'सुमन', last_name: 'अधिकारी', full_name: 'सुमन अधिकारी', is_primary: true }],
        ),
      ]);

      const spy = jest
        .spyOn(AuditOutboxRepository.prototype, 'recordAuditIntent')
        .mockRejectedValueOnce(new Error('INJECTED_AUDIT_OUTBOX_FAILURE'));

      const res = await request(app.getHttpServer())
        .post(`/genealogy/people/${child.id}/parents`)
        .set('Authorization', `Bearer ${superAdminToken}`)
        .send({ parentId: parent.id })
        .expect(500);

      // Verify parent link was rolled back
      const linkCheck = await db.query(
        'SELECT * FROM parent_links WHERE parent_id = $1 AND child_id = $2',
        [parent.id, child.id],
      );
      expect(linkCheck.rows.length).toBe(0);

      spy.mockRestore();
    });
  });

  describe('7. Dual-Branch Authorization Negative Tests & Cross-Branch Claim Invariants', () => {
    let pBranch1: string;
    let pBranch2: string;
    let crossCandidateId: string;

    beforeAll(async () => {
      const [p1, p2] = await Promise.all([
        personRepo.createPerson(
          { branch_id: branch1Id, generation: 3, gender: Gender.MALE, living_status: LivingStatus.LIVING },
          [{ language: 'ne', first_name: 'हरि', last_name: 'अधिकारी', full_name: 'हरि अधिकारी', is_primary: true }],
        ),
        personRepo.createPerson(
          { branch_id: branch2Id, generation: 3, gender: Gender.MALE, living_status: LivingStatus.LIVING },
          [{ language: 'ne', first_name: 'हरि', last_name: 'अधिकारी', full_name: 'हरि अधिकारी', is_primary: true }],
        ),
      ]);
      pBranch1 = p1.id;
      pBranch2 = p2.id;

      const cand = await duplicateRepo.createOrUpdateCandidate(
        pBranch1,
        pBranch2,
        0.88,
        {
          nameSimilarity: 0.88,
          matchingNames: ['हरि अधिकारी'],
          sameBranch: false,
          sharedParentsCount: 0,
          reasons: ['Cross-branch candidate'],
        },
      );
      crossCandidateId = cand.id;
    });

    it('should reject duplicate comparison when caller only has single-branch authority (403 BRANCH_MISMATCH)', async () => {
      const res = await request(app.getHttpServer())
        .get(`/genealogy/duplicates/compare?personAId=${pBranch1}&personBId=${pBranch2}`)
        .set('Authorization', `Bearer ${branchAdminToken}`) // Authorized only for branch1Id
        .expect(403);

      expect(res.body.errorCode).toBe(ErrorCode.BRANCH_MISMATCH);
    });

    it('should reject candidate resolution when caller only has single-branch authority (403 BRANCH_MISMATCH)', async () => {
      const res = await request(app.getHttpServer())
        .patch(`/genealogy/duplicates/candidates/${crossCandidateId}`)
        .set('Authorization', `Bearer ${branchAdminToken}`) // Authorized only for branch1Id
        .send({
          status: DuplicateCandidateStatus.NOT_A_DUPLICATE,
          notes: 'Unauthorized branch admin attempt',
        })
        .expect(403);

      expect(res.body.errorCode).toBe(ErrorCode.BRANCH_MISMATCH);
    });

    it('should reject duplicate merge across branches when caller only has single-branch authority (403 BRANCH_MISMATCH)', async () => {
      const res = await request(app.getHttpServer())
        .post('/genealogy/duplicates/merge')
        .set('Authorization', `Bearer ${branchAdminToken}`) // Authorized only for branch1Id
        .send({
          survivingPersonId: pBranch1,
          mergedPersonId: pBranch2,
          survivingPersonVersion: 1,
          mergedPersonVersion: 1,
          justificationReason: 'Unauthorized cross-branch merge attempt',
        })
        .expect(403);

      expect(res.body.errorCode).toBe(ErrorCode.BRANCH_MISMATCH);
    });

    it('should reject merge of two persons claimed by distinct user accounts (400 CANNOT_MERGE_CLAIMED_PERSONS)', async () => {
      // Create two distinct users in user_accounts linked to two persons
      const randSuffix = Math.floor(100000 + Math.random() * 900000);
      const u1 = await userRepo.findOrCreateByPhone(`+977984${randSuffix}1`);
      const u2 = await userRepo.findOrCreateByPhone(`+977984${randSuffix}2`);

      const [claimedP1, claimedP2] = await Promise.all([
        personRepo.createPerson(
          { branch_id: branch1Id, generation: 4, gender: Gender.FEMALE, living_status: LivingStatus.LIVING, is_claimed: true, claimed_user_id: u1.id },
          [{ language: 'ne', first_name: 'सीता', last_name: 'अधिकारी', full_name: 'सीता अधिकारी', is_primary: true }],
        ),
        personRepo.createPerson(
          { branch_id: branch1Id, generation: 4, gender: Gender.FEMALE, living_status: LivingStatus.LIVING, is_claimed: true, claimed_user_id: u2.id },
          [{ language: 'ne', first_name: 'सीता', last_name: 'अधिकारी', full_name: 'सीता अधिकारी', is_primary: true }],
        ),
      ]);

      await db.query('UPDATE user_accounts SET person_id = $1 WHERE id = $2', [claimedP1.id, u1.id]);
      await db.query('UPDATE user_accounts SET person_id = $1 WHERE id = $2', [claimedP2.id, u2.id]);
      // The route merges only a pair from the duplicates list.
      await db.query(
        `INSERT INTO duplicate_candidates (person_a_id, person_b_id, confidence_score, detection_signals)
         VALUES (LEAST($1::uuid, $2::uuid), GREATEST($1::uuid, $2::uuid), 0.9, '{}') ON CONFLICT DO NOTHING`, [claimedP1.id, claimedP2.id]);

      const res = await request(app.getHttpServer())
        .post('/genealogy/duplicates/merge')
        .set('Authorization', `Bearer ${superAdminToken}`)
        .send({
          survivingPersonId: claimedP1.id,
          mergedPersonId: claimedP2.id,
          survivingPersonVersion: 1,
          mergedPersonVersion: 1,
          justificationReason: 'Attempt to merge persons linked to distinct accounts',
        })
        .expect(400);

      expect(res.body.errorCode).toBe(ErrorCode.CANNOT_MERGE_CLAIMED_PERSONS);
    });
  });

  describe('8. Role-to-Branch Mixed Identity Invariants (Amendment 3 & 4)', () => {
    let mixedAdminToken: string;
    let pBranch1Mixed: string;
    let pBranch2Mixed: string;
    let mixedCandidateId: string;

    beforeAll(async () => {
      // User has BRANCH_ADMIN in branch1, but ONLY REGISTERED_USER in branch2
      const mixedUser = await userRepo.findOrCreateByPhone('+9779849999050');
      await db.query('DELETE FROM user_roles WHERE user_id = $1', [mixedUser.id]);
      await userRepo.assignRole(mixedUser.id, Role.BRANCH_ADMIN, branch1Id);
      await userRepo.assignRole(mixedUser.id, Role.REGISTERED_USER, branch2Id);

      const mixedSession = await sessionRepo.createSession({
        userId: mixedUser.id,
        refreshTokenHash: 'hash_mixed_' + Date.now(),
        devicePlatform: 'WEB',
        ipAddress: '127.0.0.1',
        userAgent: 'test-runner',
        expiresAt: new Date(Date.now() + 86400000),
      });

      mixedAdminToken = jwtService.sign(
        {
          sub: mixedUser.id,
          sid: mixedSession.id,
          phoneNumber: mixedUser.phone_number,
          tokenType: 'access',
          roles: [Role.BRANCH_ADMIN, Role.REGISTERED_USER],
          branchIds: [branch1Id, branch2Id],
        },
        {
          secret: getJwtSecret(),
          issuer: JWT_ISSUER,
          audience: JWT_AUDIENCE,
          algorithm: JWT_ALGORITHM,
          expiresIn: '15m',
        },
      );

      const [p1, p2] = await Promise.all([
        personRepo.createPerson(
          { branch_id: branch1Id, generation: 3, gender: Gender.MALE, living_status: LivingStatus.LIVING },
          [{ language: 'ne', first_name: 'हरि', last_name: 'अधिकारी', full_name: 'हरि अधिकारी', is_primary: true }],
        ),
        personRepo.createPerson(
          { branch_id: branch2Id, generation: 3, gender: Gender.MALE, living_status: LivingStatus.LIVING },
          [{ language: 'ne', first_name: 'हरि', last_name: 'अधिकारी', full_name: 'हरि अधिकारी', is_primary: true }],
        ),
      ]);

      pBranch1Mixed = p1.id;
      pBranch2Mixed = p2.id;

      const cand = await duplicateRepo.createOrUpdateCandidate(
        pBranch1Mixed,
        pBranch2Mixed,
        0.82,
        {
          nameSimilarity: 0.9,
          matchingNames: ['हरि अधिकारी'],
          sameBranch: false,
          sharedParentsCount: 0,
          reasons: ['Cross-branch candidate'],
        },
      );
      mixedCandidateId = cand.id;
    });

    it('should reject duplicate comparison for mixed user without admin authority in branch B (403 BRANCH_MISMATCH)', async () => {
      const res = await request(app.getHttpServer())
        .get(`/genealogy/duplicates/compare?personAId=${pBranch1Mixed}&personBId=${pBranch2Mixed}`)
        .set('Authorization', `Bearer ${mixedAdminToken}`)
        .expect(403);

      expect(res.body.errorCode).toBe(ErrorCode.BRANCH_MISMATCH);
    });

    it('exports only administratively assigned branches for a mixed-role account', async () => {
      await request(app.getHttpServer()).get(`/genealogy/export?branchId=${branch2Id}`)
        .set('Authorization', `Bearer ${mixedAdminToken}`).expect(403);
      const allowed = await request(app.getHttpServer()).get(`/genealogy/export?branchId=${branch1Id}`)
        .set('Authorization', `Bearer ${mixedAdminToken}`).expect(200);
      expect(allowed.body.persons.some((p: any) => p.id === pBranch1Mixed)).toBe(true);
      expect(allowed.body.persons.every((p: any) => p.branchId === branch1Id)).toBe(true);
      expect(JSON.stringify(allowed.body)).not.toContain(pBranch2Mixed);
    });

    it('should reject candidate resolution for mixed user without admin authority in branch B (403 BRANCH_MISMATCH)', async () => {
      const res = await request(app.getHttpServer())
        .patch(`/genealogy/duplicates/candidates/${mixedCandidateId}`)
        .set('Authorization', `Bearer ${mixedAdminToken}`)
        .send({
          status: DuplicateCandidateStatus.NOT_A_DUPLICATE,
          notes: 'Unauthorized branch admin attempt on non-admin branch B',
        })
        .expect(403);

      expect(res.body.errorCode).toBe(ErrorCode.BRANCH_MISMATCH);
    });

    it('should reject duplicate merge for mixed user without admin authority in branch B (403 BRANCH_MISMATCH)', async () => {
      const res = await request(app.getHttpServer())
        .post('/genealogy/duplicates/merge')
        .set('Authorization', `Bearer ${mixedAdminToken}`)
        .send({
          survivingPersonId: pBranch1Mixed,
          mergedPersonId: pBranch2Mixed,
          survivingPersonVersion: 1,
          mergedPersonVersion: 1,
          justificationReason: 'Unauthorized cross-branch merge by mixed-role user',
        })
        .expect(403);

      expect(res.body.errorCode).toBe(ErrorCode.BRANCH_MISMATCH);
    });
  });

  describe('9. Privacy Governance: Comprehensive 6-Viewer Matrix on Protected Minor Record', () => {
    let minorPersonId: string;
    let selfToken: string;
    let verifiedMemberToken: string;
    let selfUserId: string;

    beforeAll(async () => {
      // 1. Create self user
      const selfUser = await userRepo.findOrCreateByPhone('+9779849999060');
      selfUserId = selfUser.id;
      await db.query('DELETE FROM user_roles WHERE user_id = $1', [selfUser.id]);
      await userRepo.assignRole(selfUser.id, Role.REGISTERED_USER, branch1Id);
      const selfSession = await sessionRepo.createSession({
        userId: selfUser.id,
        refreshTokenHash: 'hash_self_' + Date.now(),
        devicePlatform: 'WEB',
        ipAddress: '127.0.0.1',
        userAgent: 'test-runner',
        expiresAt: new Date(Date.now() + 86400000),
      });
      selfToken = jwtService.sign(
        { sub: selfUser.id, sid: selfSession.id, phoneNumber: selfUser.phone_number, tokenType: 'access', roles: [Role.REGISTERED_USER], branchIds: [branch1Id] },
        { secret: getJwtSecret(), issuer: JWT_ISSUER, audience: JWT_AUDIENCE, algorithm: JWT_ALGORITHM, expiresIn: '15m' },
      );

      // 2. Create verified member user (different user)
      const vmUser = await userRepo.findOrCreateByPhone('+9779849999061');
      await db.query('DELETE FROM user_roles WHERE user_id = $1', [vmUser.id]);
      await userRepo.assignRole(vmUser.id, Role.VERIFIED_MEMBER, branch1Id);
      const vmSession = await sessionRepo.createSession({
        userId: vmUser.id,
        refreshTokenHash: 'hash_vm_' + Date.now(),
        devicePlatform: 'WEB',
        ipAddress: '127.0.0.1',
        userAgent: 'test-runner',
        expiresAt: new Date(Date.now() + 86400000),
      });
      verifiedMemberToken = jwtService.sign(
        { sub: vmUser.id, sid: vmSession.id, phoneNumber: vmUser.phone_number, tokenType: 'access', roles: [Role.VERIFIED_MEMBER], branchIds: [branch1Id] },
        { secret: getJwtSecret(), issuer: JWT_ISSUER, audience: JWT_AUDIENCE, algorithm: JWT_ALGORITHM, expiresIn: '15m' },
      );

      // 3. Create protected minor person record with PRIVATE address & VERIFIED_COMMUNITY dob
      const minor = await personRepo.createPerson(
        {
          branch_id: branch1Id,
          generation: 5,
          gender: Gender.FEMALE,
          living_status: LivingStatus.LIVING,
          birth_year_bs: 2075,
          birth_date_bs: '2075-02-15',
          birth_date_ad: '2018-05-29',
          birth_place: 'पोखरा',
          mool_ghar: 'कास्की',
          current_address: 'पोखरा-८, कास्की',
          occupation: 'विद्यार्थी',
          education: 'प्राथमिक',
          address_visibility: PrivacyVisibility.PRIVATE,
          dob_visibility: PrivacyVisibility.VERIFIED_COMMUNITY,
          profile_visibility: PrivacyVisibility.PUBLIC,
          is_minor_protected: true,
          is_claimed: true,
          claimed_user_id: selfUser.id,
        },
        [{ language: 'ne', first_name: 'अन्जली', last_name: 'अधिकारी', full_name: 'अन्जली अधिकारी', is_primary: true }],
      );
      minorPersonId = minor.id;
    });

    it('1. isSelf viewer should see all private, minor, and administrative fields', async () => {
      const res = await request(app.getHttpServer())
        .get(`/genealogy/people/${minorPersonId}`)
        .set('Authorization', `Bearer ${selfToken}`)
        .expect(200);

      expect(res.body.currentAddress).toBe('पोखरा-८, कास्की');
      expect(res.body.birthDateBs).toBe('2075-02-15');
      expect(res.body.birthPlace).toBe('पोखरा');
      expect(res.body.moolGhar).toBe('कास्की');
      expect(res.body.occupation).toBe('विद्यार्थी');
      expect(res.body.education).toBe('प्राथमिक');
      expect(res.body.claimedByUserId).toBe(selfUserId);
    });

    it('2. somebody who has not signed in reads nobody', async () => {
      await request(app.getHttpServer()).get(`/genealogy/people/${minorPersonId}`).expect(401);
    });

    it.each(['verified member', 'admin of another branch'])('3, 5. a living child marked open to everyone is not there for a %s', async (who) => {
      const token = who === 'verified member' ? verifiedMemberToken : branchAdmin2Token;
      const read = (id: string) => request(app.getHttpServer()).get(`/genealogy/people/${id}`).set('Authorization', `Bearer ${token}`);
      const hidden = await read(minorPersonId).expect(404);
      const unknown = await read('00000000-0000-4000-8000-000000000000').expect(404);
      expect(hidden.body).toEqual(unknown.body);
    });

    it('4. Branch Admin of branch 1 should see admin facts but PRIVATE address must remain masked', async () => {
      const res = await request(app.getHttpServer())
        .get(`/genealogy/people/${minorPersonId}`)
        .set('Authorization', `Bearer ${branchAdminToken}`) // Branch 1 Admin
        .expect(200);

      expect(res.body.birthPlace).toBe('पोखरा');
      expect(res.body.moolGhar).toBe('कास्की');
      expect(res.body.claimedByUserId).toBe(selfUserId);
      expect(res.body.birthDateBs).toBe('2075-02-15');
      expect(res.body.currentAddress).toBeUndefined(); // PRIVATE address is strictly for isSelf!
    });

    it('6. Super Admin should see admin facts but PRIVATE address must remain masked', async () => {
      const res = await request(app.getHttpServer())
        .get(`/genealogy/people/${minorPersonId}`)
        .set('Authorization', `Bearer ${superAdminToken}`)
        .expect(200);

      expect(res.body.birthPlace).toBe('पोखरा');
      expect(res.body.moolGhar).toBe('कास्की');
      expect(res.body.claimedByUserId).toBe(selfUserId);
      expect(res.body.birthDateBs).toBe('2075-02-15');
      expect(res.body.currentAddress).toBeUndefined(); // PRIVATE address is strictly for isSelf!
    });
  });

  describe('Verified immediate-family privacy across HTTP read paths', () => {
    let memberToken: string;
    let self: string;
    let parent: string;
    let child: string;
    let spouse: string;
    let unverifiedParent: string;
    const namePrefix = 'FamilyPrivacy' + Date.now();

    beforeAll(async () => {
      const makePerson = async (label: string, generation: number, visibility: PrivacyVisibility) => {
        const person = await personRepo.createPerson(
          { branch_id: branch1Id, gender: Gender.MALE, living_status: LivingStatus.LIVING,
            generation, birth_year_bs: 2030, profile_visibility: visibility },
          [{ language: 'ne', first_name: label, last_name: namePrefix,
            full_name: `${label} ${namePrefix}`, is_primary: true }],
        );
        return person.id;
      };
      self = await makePerson('Self', 3, PrivacyVisibility.PUBLIC);
      parent = await makePerson('Parent', 2, PrivacyVisibility.IMMEDIATE_FAMILY);
      child = await makePerson('Child', 4, PrivacyVisibility.IMMEDIATE_FAMILY);
      spouse = await makePerson('Spouse', 3, PrivacyVisibility.IMMEDIATE_FAMILY);
      unverifiedParent = await makePerson('Unverified', 2, PrivacyVisibility.IMMEDIATE_FAMILY);
      await db.query(`INSERT INTO parent_links (parent_id, child_id, parent_type, confidence)
        VALUES ($1, $2, 'BIOLOGICAL', 'VERIFIED'), ($2, $3, 'BIOLOGICAL', 'VERIFIED'),
               ($4, $2, 'BIOLOGICAL', 'UNVERIFIED')`, [parent, self, child, unverifiedParent]);
      await db.query(`INSERT INTO spouse_links (person_id, spouse_id, status, confidence)
        VALUES ($1, $2, 'CURRENT', 'VERIFIED'), ($2, $1, 'CURRENT', 'VERIFIED')`, [self, spouse]);
      const user = await userRepo.findOrCreateByPhone('+9779849999077');
      await userRepo.assignRole(user.id, Role.VERIFIED_MEMBER, branch1Id);
      await db.query('UPDATE user_accounts SET person_id = $1 WHERE id = $2', [self, user.id]);
      await db.query('UPDATE persons SET claimed_user_id = $1, is_claimed = TRUE WHERE id = $2', [user.id, self]);
      const session = await sessionRepo.createSession({
        userId: user.id, refreshTokenHash: `family_${Date.now()}`, devicePlatform: 'WEB',
        ipAddress: '127.0.0.1', userAgent: 'family-privacy-regression', expiresAt: new Date(Date.now() + 86400000),
      });
      memberToken = jwtService.sign({ sub: user.id, sid: session.id, tokenType: 'access' }, {
        secret: getJwtSecret(), issuer: JWT_ISSUER, audience: JWT_AUDIENCE, algorithm: JWT_ALGORITHM,
        expiresIn: '15m',
      });
    });

    it('allows verified family in search, detail, relatives, ancestors, descendants and private tree roots', async () => {
      const search = await request(app.getHttpServer()).get('/genealogy/search')
        .query({ query: namePrefix, limit: 100 }).set('Authorization', `Bearer ${memberToken}`).expect(200);
      expect(search.body.items.map((p: any) => p.id).sort()).toEqual([self, parent, child, spouse].sort());
      const detail = await request(app.getHttpServer()).get(`/genealogy/people/${self}`)
        .set('Authorization', `Bearer ${memberToken}`).expect(200);
      expect(detail.body.parents.map((p: any) => p.personId)).toEqual([parent]);
      expect(detail.body.children.map((p: any) => p.personId)).toEqual([child]);
      expect(detail.body.spouses.map((p: any) => p.spousePersonId)).toEqual([spouse]);
      const tree = await request(app.getHttpServer()).get(`/genealogy/people/${self}/tree`)
        .set('Authorization', `Bearer ${memberToken}`).expect(200);
      expect(tree.body.ancestors.map((p: any) => p.id)).toEqual([parent]);
      expect(tree.body.children.map((p: any) => p.id)).toEqual([child]);
      expect(tree.body.spouses.map((p: any) => p.id)).toEqual([spouse]);
      expect(JSON.stringify(tree.body)).not.toContain(unverifiedParent);
      for (const id of [parent, child, spouse]) {
        await request(app.getHttpServer()).get(`/genealogy/people/${id}`)
          .set('Authorization', `Bearer ${memberToken}`).expect(200);
        const root = await request(app.getHttpServer()).get(`/genealogy/people/${id}/tree`)
          .set('Authorization', `Bearer ${memberToken}`).expect(200);
        expect(root.body.id).toBe(id);
      }
    });

    it('denies unverified or revoked family access without exposing hidden IDs', async () => {
      for (const suffix of ['', '/tree']) {
        await request(app.getHttpServer()).get(`/genealogy/people/${unverifiedParent}${suffix}`)
          .set('Authorization', `Bearer ${memberToken}`).expect(404);
        await request(app.getHttpServer()).get(`/genealogy/people/${parent}${suffix}`).expect(401);
      }
      await db.query("UPDATE spouse_links SET confidence = 'UNVERIFIED' WHERE person_id = ANY($1) AND spouse_id = ANY($1)", [[self, spouse]]);
      await request(app.getHttpServer()).get(`/genealogy/people/${spouse}`)
        .set('Authorization', `Bearer ${memberToken}`).expect(404);
      const detail = await request(app.getHttpServer()).get(`/genealogy/people/${self}`)
        .set('Authorization', `Bearer ${memberToken}`).expect(200);
      expect(detail.body.spouses).toEqual([]);
      const tree = await request(app.getHttpServer()).get(`/genealogy/people/${self}/tree`)
        .set('Authorization', `Bearer ${memberToken}`).expect(200);
      expect(JSON.stringify(tree.body)).not.toContain(spouse);
      const search = await request(app.getHttpServer()).get('/genealogy/search')
        .query({ query: namePrefix, limit: 100 }).set('Authorization', `Bearer ${memberToken}`).expect(200);
      expect(search.body.items.map((p: any) => p.id).sort()).toEqual([self, parent, child].sort());
    });
  });

  describe('10. Multi-Page Search & Visibility Counting (SRCH-FR-001..008)', () => {
    let searchPrefix: string;
    const activeIds: string[] = [];
    const archivedIds: string[] = [];

    let lookerToken: string;
    // A signed-in account that is nobody's relative sees only what is open to everyone.
    const look = (path: string) => request(app.getHttpServer()).get(path).set('Authorization', `Bearer ${lookerToken}`);

    beforeAll(async () => {
      const looker = await userRepo.findOrCreateByPhone('+9779849999070');
      await userRepo.assignRole(looker.id, Role.REGISTERED_USER, null);
      const lookerSession = await sessionRepo.createSession({
        userId: looker.id, refreshTokenHash: 'hash_looker_' + Date.now(), devicePlatform: 'WEB',
        ipAddress: '127.0.0.1', userAgent: 'test-runner', expiresAt: new Date(Date.now() + 86400000),
      });
      lookerToken = jwtService.sign(
        { sub: looker.id, sid: lookerSession.id, phoneNumber: looker.phone_number, tokenType: 'access' },
        { secret: getJwtSecret(), issuer: JWT_ISSUER, audience: JWT_AUDIENCE, algorithm: JWT_ALGORITHM, expiresIn: '15m' },
      );
      // Clean up any stale search test records to guarantee test isolation
      await db.query("DELETE FROM persons WHERE id IN (SELECT person_id FROM person_names WHERE full_name LIKE '%पेजिनेसन%')");

      searchPrefix = `पेजिनेसन_${Math.random().toString(36).substring(2, 8)}_${Date.now()}`;

      // Seed exactly 5 active persons and 2 archived persons with unique prefix
      for (let i = 1; i <= 5; i++) {
        const p = await personRepo.createPerson({
          branch_id: branch1Id,
          gender: Gender.MALE,
          living_status: LivingStatus.LIVING,
          generation: 4,
          is_archived: false,
          profile_visibility: PrivacyVisibility.PUBLIC,
        }, [
          { language: 'ne', first_name: `${searchPrefix}व्यक्ति${i}`, last_name: 'अधिकारी', full_name: `${searchPrefix}व्यक्ति${i} अधिकारी`, is_primary: true },
          { language: 'en', first_name: `${searchPrefix}Person${i}`, last_name: 'Adhikari', full_name: `${searchPrefix}Person${i} Adhikari`, is_primary: false },
        ]);
        activeIds.push(p.id);
      }

      for (let j = 1; j <= 2; j++) {
        const p = await personRepo.createPerson({
          branch_id: branch1Id,
          gender: Gender.MALE,
          living_status: LivingStatus.LIVING,
          generation: 4,
          is_archived: true,
          archive_reason: 'Archived duplicate fixture for search testing',
          profile_visibility: PrivacyVisibility.PUBLIC,
        }, [
          { language: 'ne', first_name: `${searchPrefix}आर्काइभ${j}`, last_name: 'अधिकारी', full_name: `${searchPrefix}आर्काइभ${j} अधिकारी`, is_primary: true },
          { language: 'en', first_name: `${searchPrefix}Archive${j}`, last_name: 'Adhikari', full_name: `${searchPrefix}Archive${j} Adhikari`, is_primary: false },
        ]);
        archivedIds.push(p.id);
      }
    });

    afterAll(async () => {
      const allIds = [...activeIds, ...archivedIds];
      if (allIds.length > 0) {
        await db.query('DELETE FROM persons WHERE id = ANY($1)', [allIds]);
      }
    });

    it('should accurately calculate total (5 visible), paginate without gaps/overlap, and exclude archived records for an account outside the family', async () => {
      // Page 1: limit 2
      const page1Res = await look(`/genealogy/search?query=${encodeURIComponent(searchPrefix)}&page=1&limit=2`)
        .expect(200);

      expect(page1Res.body.page).toBe(1);
      expect(page1Res.body.limit).toBe(2);
      expect(page1Res.body.total).toBe(5); // Exactly 5 active records (archived excluded)
      expect(page1Res.body.items.length).toBe(2);
      expect(page1Res.body.hasMore).toBe(true);

      // Page 2: limit 2
      const page2Res = await look(`/genealogy/search?query=${encodeURIComponent(searchPrefix)}&page=2&limit=2`)
        .expect(200);

      expect(page2Res.body.page).toBe(2);
      expect(page2Res.body.limit).toBe(2);
      expect(page2Res.body.total).toBe(5);
      expect(page2Res.body.items.length).toBe(2);
      expect(page2Res.body.hasMore).toBe(true);

      // Page 3: limit 2 (final page)
      const page3Res = await look(`/genealogy/search?query=${encodeURIComponent(searchPrefix)}&page=3&limit=2`)
        .expect(200);

      expect(page3Res.body.page).toBe(3);
      expect(page3Res.body.limit).toBe(2);
      expect(page3Res.body.total).toBe(5);
      expect(page3Res.body.items.length).toBe(1);
      expect(page3Res.body.hasMore).toBe(false);

      // Verify complete coverage: all 5 active records retrieved with zero overlap and zero archived
      const retrievedIds = [
        ...page1Res.body.items.map((i: any) => i.id),
        ...page2Res.body.items.map((i: any) => i.id),
        ...page3Res.body.items.map((i: any) => i.id),
      ];
      expect(new Set(retrievedIds).size).toBe(5);
      for (const actId of activeIds) {
        expect(retrievedIds).toContain(actId);
      }
      for (const arcId of archivedIds) {
        expect(retrievedIds).not.toContain(arcId);
      }
    });

    it('should return empty result with total=0 and hasMore=false when query matches no records', async () => {
      const res = await look('/genealogy/search?query=नभएकोनाम_शून्यनतिजा_९९९९९९&page=1&limit=10')
        .expect(200);

      expect(res.body.total).toBe(0);
      expect(res.body.items.length).toBe(0);
      expect(res.body.hasMore).toBe(false);
    });

    it('should correctly match English-only names and return exact IDs, total, and hasMore progression', async () => {
      const engPrefix = `EngMatch_${Math.random().toString(36).substring(2, 8)}_${Date.now()}`;
      const engIds: string[] = [];

      // Person 1: English ONLY (no Nepali name record)
      const p1 = await personRepo.createPerson({
        branch_id: branch1Id,
        gender: Gender.FEMALE,
        living_status: LivingStatus.LIVING,
        generation: 3,
        is_archived: false,
        profile_visibility: PrivacyVisibility.PUBLIC,
      }, [
        { language: 'en', first_name: `${engPrefix}_Alice`, last_name: 'Adhikari', full_name: `${engPrefix}_Alice Adhikari`, is_primary: true },
      ]);
      engIds.push(p1.id);

      // Person 2: Bilingual with primary English
      const p2 = await personRepo.createPerson({
        branch_id: branch1Id,
        gender: Gender.MALE,
        living_status: LivingStatus.LIVING,
        generation: 3,
        is_archived: false,
        profile_visibility: PrivacyVisibility.PUBLIC,
      }, [
        { language: 'en', first_name: `${engPrefix}_Bob`, last_name: 'Adhikari', full_name: `${engPrefix}_Bob Adhikari`, is_primary: true },
        { language: 'ne', first_name: 'बब', last_name: 'अधिकारी', full_name: 'बब अधिकारी', is_primary: false },
      ]);
      engIds.push(p2.id);

      // Person 3: Bilingual with primary Nepali and English alias
      const p3 = await personRepo.createPerson({
        branch_id: branch1Id,
        gender: Gender.FEMALE,
        living_status: LivingStatus.LIVING,
        generation: 3,
        is_archived: false,
        profile_visibility: PrivacyVisibility.PUBLIC,
      }, [
        { language: 'ne', first_name: 'क्यारोल', last_name: 'अधिकारी', full_name: 'क्यारोल अधिकारी', is_primary: true },
        { language: 'en', first_name: `${engPrefix}_Carol`, last_name: 'Adhikari', full_name: `${engPrefix}_Carol Adhikari`, is_primary: false },
      ]);
      engIds.push(p3.id);

      try {
        // Page 1: limit 2
        const p1Res = await look(`/genealogy/search?query=${encodeURIComponent(engPrefix)}&page=1&limit=2`)
          .expect(200);

        expect(p1Res.body.page).toBe(1);
        expect(p1Res.body.limit).toBe(2);
        expect(p1Res.body.total).toBe(3);
        expect(p1Res.body.items.length).toBe(2);
        expect(p1Res.body.hasMore).toBe(true);

        // Page 2: limit 2
        const p2Res = await look(`/genealogy/search?query=${encodeURIComponent(engPrefix)}&page=2&limit=2`)
          .expect(200);

        expect(p2Res.body.page).toBe(2);
        expect(p2Res.body.limit).toBe(2);
        expect(p2Res.body.total).toBe(3);
        expect(p2Res.body.items.length).toBe(1);
        expect(p2Res.body.hasMore).toBe(false);

        const allRetrievedIds = [
          ...p1Res.body.items.map((i: any) => i.id),
          ...p2Res.body.items.map((i: any) => i.id),
        ];
        expect(allRetrievedIds.sort()).toEqual(engIds.sort());
      } finally {
        await db.query('DELETE FROM persons WHERE id = ANY($1)', [engIds]);
      }
    });

    it('should enforce authoritative roleAssignments for archived search (admin on Branch A, regular member on Branch B)', async () => {
      const authPrefix = `ArchAuth_${Math.random().toString(36).substring(2, 8)}_${Date.now()}`;
      const seededIds: string[] = [];

      // Branch 1: 1 active, 1 archived
      const b1Active = await personRepo.createPerson({
        branch_id: branch1Id,
        gender: Gender.MALE,
        living_status: LivingStatus.LIVING,
        generation: 5,
        is_archived: false,
      }, [
        { language: 'ne', first_name: `${authPrefix}_B1_Active`, last_name: 'अधिकारी', full_name: `${authPrefix}_B1_Active अधिकारी`, is_primary: true },
      ]);
      seededIds.push(b1Active.id);

      const b1Archived = await personRepo.createPerson({
        branch_id: branch1Id,
        gender: Gender.MALE,
        living_status: LivingStatus.LIVING,
        generation: 5,
        is_archived: true,
        archive_reason: 'Branch 1 archived duplicate test fixture',
      }, [
        { language: 'ne', first_name: `${authPrefix}_B1_Archived`, last_name: 'अधिकारी', full_name: `${authPrefix}_B1_Archived अधिकारी`, is_primary: true },
      ]);
      seededIds.push(b1Archived.id);

      // Branch 2: 1 active, 1 archived
      const b2Active = await personRepo.createPerson({
        branch_id: branch2Id,
        gender: Gender.FEMALE,
        living_status: LivingStatus.LIVING,
        generation: 5,
        is_archived: false,
        profile_visibility: PrivacyVisibility.PUBLIC,
      }, [
        { language: 'ne', first_name: `${authPrefix}_B2_Active`, last_name: 'अधिकारी', full_name: `${authPrefix}_B2_Active अधिकारी`, is_primary: true },
      ]);
      seededIds.push(b2Active.id);

      const b2Archived = await personRepo.createPerson({
        branch_id: branch2Id,
        gender: Gender.FEMALE,
        living_status: LivingStatus.LIVING,
        generation: 5,
        is_archived: true,
        archive_reason: 'Branch 2 archived duplicate test fixture',
      }, [
        { language: 'ne', first_name: `${authPrefix}_B2_Archived`, last_name: 'अधिकारी', full_name: `${authPrefix}_B2_Archived अधिकारी`, is_primary: true },
      ]);
      seededIds.push(b2Archived.id);

      // Create a user who is BRANCH_ADMIN on Branch 1, but only VERIFIED_MEMBER on Branch 2
      const mixedPhone = '+9779849999099';
      const mixedUser = await userRepo.findOrCreateByPhone(mixedPhone);
      await db.query('DELETE FROM user_roles WHERE user_id = $1', [mixedUser.id]);
      await userRepo.assignRole(mixedUser.id, Role.BRANCH_ADMIN, branch1Id);
      await userRepo.assignRole(mixedUser.id, Role.VERIFIED_MEMBER, branch2Id);

      const mixedSession = await sessionRepo.createSession({
        userId: mixedUser.id,
        refreshTokenHash: 'hash_mixed_' + Date.now(),
        devicePlatform: 'WEB',
        ipAddress: '127.0.0.1',
        userAgent: 'test-runner',
        expiresAt: new Date(Date.now() + 86400000),
      });

      const mixedToken = jwtService.sign(
        {
          sub: mixedUser.id,
          sid: mixedSession.id,
          phoneNumber: mixedUser.phone_number,
          tokenType: 'access',
          roles: [Role.BRANCH_ADMIN, Role.VERIFIED_MEMBER],
          branchIds: [branch1Id, branch2Id],
        },
        {
          secret: getJwtSecret(),
          issuer: JWT_ISSUER,
          audience: JWT_AUDIENCE,
          algorithm: JWT_ALGORITHM,
          expiresIn: '1h',
        },
      );

      try {
        // 1. With includeArchived=true:
        // Must see B1 Active, B1 Archived, and B2 Active.
        // Must NOT see B2 Archived because user is only a member in Branch 2. Total must be exactly 3.
        const archRes = await request(app.getHttpServer())
          .get(`/genealogy/search?query=${encodeURIComponent(authPrefix)}&includeArchived=true&limit=10`)
          .set('Authorization', `Bearer ${mixedToken}`)
          .expect(200);

        expect(archRes.body.total).toBe(3);
        expect(archRes.body.items.length).toBe(3);
        const archItemIds = archRes.body.items.map((i: any) => i.id);
        expect(archItemIds).toContain(b1Active.id);
        expect(archItemIds).toContain(b1Archived.id);
        expect(archItemIds).toContain(b2Active.id);
        expect(archItemIds).not.toContain(b2Archived.id);

        // 2. With includeArchived=false:
        // Must only see B1 Active and B2 Active (total: 2)
        const activeOnlyRes = await request(app.getHttpServer())
          .get(`/genealogy/search?query=${encodeURIComponent(authPrefix)}&includeArchived=false&limit=10`)
          .set('Authorization', `Bearer ${mixedToken}`)
          .expect(200);

        expect(activeOnlyRes.body.total).toBe(2);
        expect(activeOnlyRes.body.items.length).toBe(2);
        const activeItemIds = activeOnlyRes.body.items.map((i: any) => i.id);
        expect(activeItemIds).toContain(b1Active.id);
        expect(activeItemIds).toContain(b2Active.id);
        expect(activeItemIds).not.toContain(b1Archived.id);
        expect(activeItemIds).not.toContain(b2Archived.id);
      } finally {
        await db.query('DELETE FROM persons WHERE id = ANY($1)', [seededIds]);
        await db.query('DELETE FROM user_roles WHERE user_id = $1', [mixedUser.id]);
        await db.query('DELETE FROM user_sessions WHERE user_id = $1', [mixedUser.id]);
      }
    });
  });

  describe('What nobody recorded stays unknown, and a day stays that day', () => {
    const add = (extra: Record<string, unknown>) => request(app.getHttpServer())
      .post('/genealogy/people').set('Authorization', `Bearer ${superAdminToken}`)
      .send({
        names: [{ language: 'en', firstName: 'Fictional', lastName: `Person${Date.now()}`, fullName: `Fictional Person${Date.now()}`, isPrimary: true }],
        gender: Gender.FEMALE, livingStatus: LivingStatus.LIVING, branchId: branch1Id, generation: 4,
        allowDuplicateOverride: true, justificationReason: 'Added for a fictional family', ...extra,
      });
    const read = (id: string) => request(app.getHttpServer())
      .get(`/genealogy/people/${id}`).set('Authorization', `Bearer ${superAdminToken}`);

    it('nobody is given a gotra that was not entered, and an admin can enter or clear it', async () => {
      const created = await add({}).expect(201);
      expect(created.body.gotra ?? null).toBeNull();
      expect((await db.query('SELECT gotra FROM persons WHERE id = $1', [created.body.id])).rows[0].gotra).toBeNull();
      const patch = (version: number, gotra: string | null) => request(app.getHttpServer())
        .patch(`/genealogy/people/${created.body.id}`).set('Authorization', `Bearer ${superAdminToken}`)
        .send({ version, gotra, justificationReason: 'The family told us the gotra' });
      const entered = await patch(created.body.version, 'वशिष्ठ').expect(200);
      expect(entered.body.gotra).toBe('वशिष्ठ');
      const cleared = await patch(entered.body.version, ' ').expect(200);
      expect(cleared.body.gotra ?? null).toBeNull();
    });

    it('a birth and death date go out as the day that was entered', async () => {
      const created = await add({ livingStatus: LivingStatus.DECEASED, birthDateAd: '1950-01-01', deathDateAd: '2001-03-04' }).expect(201);
      const body = (await read(created.body.id).expect(200)).body;
      expect([body.birthDateAd, body.deathDateAd]).toEqual(['1950-01-01', '2001-03-04']);
    });
  });
});
