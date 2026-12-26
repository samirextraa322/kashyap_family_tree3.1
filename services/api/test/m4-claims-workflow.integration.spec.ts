import { Test, TestingModule } from '@nestjs/testing';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { NotificationDispatcherService } from '../src/modules/notifications/notification-dispatcher.service';
import { ClaimsService } from '../src/modules/claims/claims.service';
import { ClaimStatus, DisputeStatus, Role, ErrorCode } from '@kashyap/contracts';
import { createDisposableDatabase, DisposableDatabase, assertDatabaseIsolation } from './helpers/disposable-db';

describe('Milestone 4: Governed Claims & Two-Tier Verification Integration', () => {
  let moduleRef: TestingModule;
  let db: DatabaseService;
  let claimsService: ClaimsService;
  let isoDb: DisposableDatabase;

  let testBranchId: string;
  let claimant1Id: string;
  let claimant2Id: string;
  let verifier1Id: string;
  let superAdminId: string;
  let adjudicatorId: string;
  let person1Id: string;
  let person2Id: string;

  beforeAll(async () => {
    isoDb = await createDisposableDatabase('claims');
    await assertDatabaseIsolation(isoDb.client, isoDb.dbName);
    process.env.DB_NAME = isoDb.dbName;

    moduleRef = await Test.createTestingModule({
      imports: [AppModule],
    }).compile();

    const app = moduleRef.createNestApplication();
    await app.init();

    db = moduleRef.get<DatabaseService>(DatabaseService);
    claimsService = moduleRef.get<ClaimsService>(ClaimsService);
    await assertDatabaseIsolation(db, isoDb.dbName);
    console.log(`[DISPOSABLE DB TARGET] Claims Workflow test verified running exclusively against target: ${isoDb.dbName}`);

    const suffix = Math.floor(100000 + Math.random() * 900000);
    const randPhone = () => '+97798' + Math.floor(10000000 + Math.random() * 90000000);

    // Seed test data in PostgreSQL
    const bRes = await db.query(
      `INSERT INTO branches (code, name_nepali, name_english) VALUES ('B-CLM-${suffix}', 'कास्की परीक्षण शाखा', 'Kaski Test Branch') RETURNING id`,
    );
    testBranchId = bRes.rows[0].id;

    const p1Res = await db.query(
      "INSERT INTO persons (gender, living_status, branch_id, generation, version, profile_visibility) VALUES ($1, $2, $3, $4, 1, 'PUBLIC') RETURNING id",
      ['MALE', 'LIVING', testBranchId, 4],
    );
    person1Id = p1Res.rows[0].id;

    await db.query(
      "INSERT INTO person_names (person_id, first_name, last_name, full_name, language, is_primary) VALUES ($1, 'राम', 'अधिकारी', 'राम अधिकारी', 'ne', TRUE)",
      [person1Id],
    );
    await db.query(
      "INSERT INTO person_names (person_id, first_name, last_name, full_name, language, is_primary) VALUES ($1, 'Ram', 'Adhikari', 'Ram Adhikari', 'en', TRUE)",
      [person1Id],
    );

    const p2Res = await db.query(
      "INSERT INTO persons (gender, living_status, branch_id, generation, version, profile_visibility) VALUES ($1, $2, $3, $4, 1, 'PUBLIC') RETURNING id",
      ['FEMALE', 'LIVING', testBranchId, 4],
    );
    person2Id = p2Res.rows[0].id;

    // Users
    const u1Res = await db.query(
      `INSERT INTO user_accounts (phone_number, is_phone_verified) VALUES ('${randPhone()}', TRUE) RETURNING id`,
    );
    claimant1Id = u1Res.rows[0].id;

    const u2Res = await db.query(
      `INSERT INTO user_accounts (phone_number, is_phone_verified) VALUES ('${randPhone()}', TRUE) RETURNING id`,
    );
    claimant2Id = u2Res.rows[0].id;

    const v1Res = await db.query(
      `INSERT INTO user_accounts (phone_number, is_phone_verified) VALUES ('${randPhone()}', TRUE) RETURNING id`,
    );
    verifier1Id = v1Res.rows[0].id;
    await db.query(
      'INSERT INTO user_roles (user_id, role, branch_id) VALUES ($1, $2, $3)',
      [verifier1Id, Role.BRANCH_VERIFIER, testBranchId],
    );

    const saRes = await db.query(
      `INSERT INTO user_accounts (phone_number, is_phone_verified) VALUES ('${randPhone()}', TRUE) RETURNING id`,
    );
    superAdminId = saRes.rows[0].id;
    await db.query(
      'INSERT INTO user_roles (user_id, role, branch_id) VALUES ($1, $2, NULL)',
      [superAdminId, Role.SUPER_ADMIN],
    );
    // A second Super Admin: whoever approved a claim cannot also decide a dispute about it.
    adjudicatorId = (await db.query(
      `INSERT INTO user_accounts (phone_number, is_phone_verified) VALUES ('${randPhone()}', TRUE) RETURNING id`,
    )).rows[0].id;
    await db.query('INSERT INTO user_roles (user_id, role, branch_id) VALUES ($1, $2, NULL)', [adjudicatorId, Role.SUPER_ADMIN]);

    await db.query(
      `INSERT INTO media_assets (id, uploader_user_id, storage_key, bucket, file_name, mime_type, byte_size, sha256_checksum, is_private, quarantine_status, retention_status)
       VALUES
       ('00000000-0000-4000-8000-000000000101', $1, 'k1', 'private-profiles', 'f1.jpg', 'image/jpeg', 100, 'hash1', TRUE, 'CLEAN', 'ACTIVE'),
       ('00000000-0000-4000-8000-000000000102', $1, 'k2', 'private-profiles', 'f2.jpg', 'image/jpeg', 100, 'hash2', TRUE, 'CLEAN', 'ACTIVE'),
       ('00000000-0000-4000-8000-000000000103', $2, 'k3', 'private-profiles', 'f3.jpg', 'image/jpeg', 100, 'hash3', TRUE, 'CLEAN', 'ACTIVE')`,
      [claimant1Id, claimant2Id],
    );
  });

  afterAll(async () => {
    if (moduleRef) {
      await moduleRef.close();
    }
    if (isoDb) {
      await isoDb.drop();
    }
  });

  it('1. should submit claim, create transition and record audit intent in outbox', async () => {
    const claim = await claimsService.submitClaim(claimant1Id, {
      targetPersonId: person1Id,
      relationshipDescription: 'I am Ram Adhikari',
      knownFamilyMembers: ['Hari Adhikari'],
      evidenceAttachments: [
        {
          mediaAssetId: '00000000-0000-4000-8000-000000000101',
          documentType: 'family_photo',
          description: 'Family photograph with clan elders',
        },
      ],
      statementOfTruth: true,
    });

    expect(claim.id).toBeDefined();
    expect(claim.status).toBe(ClaimStatus.PENDING_TIER1);
    expect(claim.evidenceAttachments.length).toBe(1);
    expect(claim.evidenceAttachments[0].mediaUrl).toContain('00000000-0000-4000-8000-000000000101');
    expect(claim.evidenceAttachments[0].mediaUrl).toContain('sig=');

    // Check transition table
    const transRes = await db.query(
      'SELECT * FROM workflow_state_transitions WHERE entity_id = $1 ORDER BY created_at DESC',
      [claim.id],
    );
    expect(transRes.rows.length).toBeGreaterThan(0);
    expect(transRes.rows[0].to_state).toBe('PENDING_TIER1');

    // Check audit outbox
    const auditRes = await db.query(
      "SELECT * FROM audit_outbox WHERE entity_id = $1 AND action = 'CLAIM_SUBMITTED'",
      [claim.id],
    );
    expect(auditRes.rows.length).toBe(1);
  });

  it('2. should reject duplicate active claim for same target person', async () => {
    await expect(
      claimsService.submitClaim(claimant2Id, {
        targetPersonId: person1Id,
        relationshipDescription: 'Another claim',
        statementOfTruth: true,
      }),
    ).rejects.toMatchObject({
      response: {
        errorCode: ErrorCode.ACTIVE_CLAIM_EXISTS,
      },
    });
  });

  it('3. should support correction request and resubmission workflow', async () => {
    const activeClaim = await claimsService.listClaims(undefined, { claimantUserId: claimant1Id });
    const claimId = activeClaim[0].id;

    const verifierUser = {
      id: verifier1Id,
      roles: [Role.BRANCH_VERIFIER],
      roleAssignments: [{ role: Role.BRANCH_VERIFIER, branchId: testBranchId }],
    } as any;

    // 1. Request correction
    const corrected = await claimsService.requestCorrection(claimId, verifierUser, {
      notes: 'Please attach clearer family photo',
    });
    expect(corrected.status).toBe(ClaimStatus.CORRECTION_REQUESTED);
    expect(corrected.correctionRequestNotes).toBe('Please attach clearer family photo');

    // A stale member screen must not consume a newer correction request.
    await expect(claimsService.resubmit(claimId, claimant1Id, {
      expectedVersion: corrected.version - 1,
      relationshipDescription: 'Stale correction must not be written',
      statementOfTruth: true,
    })).rejects.toMatchObject({ status: 409 });
    const stillCorrected = await claimsService.getClaimById(claimId, {
      id: claimant1Id, roles: [Role.REGISTERED_USER], roleAssignments: [],
    } as any);
    expect(stillCorrected.version).toBe(corrected.version);
    expect(stillCorrected.status).toBe(ClaimStatus.CORRECTION_REQUESTED);
    expect(stillCorrected.resubmissionCount).toBe(corrected.resubmissionCount);
    expect(stillCorrected.relationshipDescription).toBe(corrected.relationshipDescription);
    expect(stillCorrected.evidenceAttachments.map(({ id, mediaAssetId }) => ({ id, mediaAssetId })))
      .toEqual(corrected.evidenceAttachments.map(({ id, mediaAssetId }) => ({ id, mediaAssetId })));

    // 2. Claimant resubmits the correction version actually read.
    const resubmitted = await claimsService.resubmit(claimId, claimant1Id, {
      expectedVersion: corrected.version,
      relationshipDescription: 'Updated with clearer photo',
      evidenceAttachments: [
        {
          mediaAssetId: '00000000-0000-4000-8000-000000000102',
          documentType: 'elder_voucher',
          description: 'Elder written statement',
        },
      ],
      statementOfTruth: true,
    });
    expect(resubmitted.status).toBe(ClaimStatus.PENDING_TIER1);
    expect(resubmitted.resubmissionCount).toBe(1);
    expect(resubmitted.version).toBe(corrected.version + 1);
    for (const original of corrected.evidenceAttachments) {
      expect(resubmitted.evidenceAttachments).toContainEqual(expect.objectContaining({
        id: original.id, mediaAssetId: original.mediaAssetId, documentType: original.documentType,
      }));
    }
    expect(resubmitted.evidenceAttachments.some((attachment) =>
      attachment.mediaAssetId === '00000000-0000-4000-8000-000000000102')).toBe(true);
  });

  it('4. should enforce Tier 1 vouch and Tier 2 approval separation of duties', async () => {
    const activeClaim = await claimsService.listClaims(undefined, { claimantUserId: claimant1Id });
    const claimId = activeClaim[0].id;

    const verifierUser = {
      id: verifier1Id,
      roles: [Role.BRANCH_VERIFIER],
      roleAssignments: [{ role: Role.BRANCH_VERIFIER, branchId: testBranchId }],
    } as any;

    // Tier 1 Vouch
    const vouched = await claimsService.tier1Review(claimId, verifierUser, {
      decision: 'VOUCHED',
      notes: 'Vouched by branch elder',
    });
    expect(vouched.status).toBe(ClaimStatus.PENDING_TIER2);
    expect(vouched.tier1ReviewedBy).toBe(verifier1Id);

    // Tier 2 Self/Separation check: Tier 1 reviewer cannot approve Tier 2
    const fakeSuperAdminSameAsTier1 = {
      id: verifier1Id,
      roles: [Role.SUPER_ADMIN],
      roleAssignments: [{ role: Role.SUPER_ADMIN, branchId: null }],
    } as any;

    await expect(
      claimsService.tier2Review(claimId, fakeSuperAdminSameAsTier1, {
        decision: 'APPROVED',
        notes: 'Attempting invalid same-reviewer approval',
      }),
    ).rejects.toMatchObject({
      response: {
        errorCode: ErrorCode.SEPARATION_OF_DUTIES_VIOLATION,
      },
    });

    // Valid Super Admin Tier 2 Approval
    const superAdminUser = {
      id: superAdminId,
      roles: [Role.SUPER_ADMIN],
      roleAssignments: [{ role: Role.SUPER_ADMIN, branchId: null }],
    } as any;

    const approvedResult = await claimsService.tier2Review(claimId, superAdminUser, {
      decision: 'APPROVED',
      notes: 'Final Super Admin verification link established',
    });
    expect(approvedResult.claim.status).toBe(ClaimStatus.APPROVED);
    expect(approvedResult.alreadyApproved).toBe(false);

    // Verify linkage in database
    const userRow = await db.query('SELECT person_id FROM user_accounts WHERE id = $1', [claimant1Id]);
    expect(userRow.rows[0].person_id).toBe(person1Id);

    const personRow = await db.query('SELECT is_claimed, claimed_user_id, version FROM persons WHERE id = $1', [person1Id]);
    expect(personRow.rows[0].is_claimed).toBe(true);
    expect(personRow.rows[0].claimed_user_id).toBe(claimant1Id);
    expect(personRow.rows[0].version).toBeGreaterThan(1);

    // GENUINE IDEMPOTENCY: calling tier 2 review again returns alreadyApproved = true
    const reApprovedResult = await claimsService.tier2Review(claimId, superAdminUser, {
      decision: 'APPROVED',
      notes: 'Re-approval should be idempotent',
    });
    expect(reApprovedResult.alreadyApproved).toBe(true);
    expect(reApprovedResult.claim.status).toBe(ClaimStatus.APPROVED);

    // Approval also makes the claimant a verified member of that branch: once, and nothing more.
    const roles = await db.query('SELECT role, branch_id, granted_by FROM user_roles WHERE user_id = $1', [claimant1Id]);
    expect(roles.rows).toEqual([{ role: Role.VERIFIED_MEMBER, branch_id: testBranchId, granted_by: superAdminId }]);
  });

  it('5. should support dispute filing and dispute resolution', async () => {
    const activeClaim = await claimsService.listClaims(undefined, { claimantUserId: claimant1Id });
    const claimId = activeClaim[0].id;

    // Disputant files dispute
    const dispute = await claimsService.fileDispute(claimId, claimant2Id, {
      reason: 'I am the real Ram Adhikari, claimant 1 is an imposter',
      evidenceAttachments: [
        {
          mediaAssetId: '00000000-0000-4000-8000-000000000103',
          documentType: 'clan_record',
          description: 'Historical vamshavali photocopy',
        },
      ],
    });

    expect(dispute.status).toBe(DisputeStatus.OPEN);

    const claimAfterDispute = await claimsService.getClaimById(claimId, { id: claimant1Id, roles: [Role.REGISTERED_USER] } as any);
    expect(claimAfterDispute.status).toBe(ClaimStatus.DISPUTED);

    // Super Admin dismisses dispute
    const superAdminUser = {
      id: adjudicatorId,
      roles: [Role.SUPER_ADMIN],
      roleAssignments: [{ role: Role.SUPER_ADMIN, branchId: null }],
    } as any;

    const inspected = await claimsService.listClaimDisputes(claimId, superAdminUser);
    expect(inspected).toEqual(expect.arrayContaining([expect.objectContaining({ id: dispute.id, status: DisputeStatus.OPEN, reason: dispute.reason })]));
    await expect(claimsService.listClaimDisputes(claimId, { id: verifier1Id, roles: [Role.BRANCH_VERIFIER] } as any)).rejects.toMatchObject({ status: 403 });

    const resolved = await claimsService.resolveDispute(dispute.id, superAdminUser, {
      decision: 'DISMISSED',
      notes: 'Dispute lacks valid evidence; claim restored to APPROVED',
    });

    expect(resolved.status).toBe(DisputeStatus.DISMISSED);
    expect((await claimsService.listClaimDisputes(claimId, superAdminUser))[0]).toMatchObject({ id: dispute.id, status: DisputeStatus.DISMISSED, resolutionNotes: resolved.resolutionNotes, resolvedByUserId: adjudicatorId });

    // Actual transactional adjudication event must reach BOTH parties, not just its actor.
    // Disable all external channels explicitly; this proves durable inbox routing, not providers.
    for (const userId of [claimant1Id, claimant2Id, adjudicatorId]) {
      await db.query(`INSERT INTO notification_preferences(user_id,push_enabled,sms_enabled,email_enabled)
        VALUES($1,FALSE,FALSE,FALSE) ON CONFLICT(user_id) DO UPDATE
        SET push_enabled=FALSE,sms_enabled=FALSE,email_enabled=FALSE`, [userId]);
    }
    const notice = (await db.query(`SELECT * FROM audit_outbox WHERE entity_type='CLAIM_DISPUTE'
      AND entity_id=$1 AND action='DISPUTE_DISMISSED'`, [dispute.id])).rows[0];
    expect(notice).toBeDefined();
    const dispatcher = moduleRef.get(NotificationDispatcherService);
    await dispatcher.processRecord(notice);
    await dispatcher.processRecord(notice);
    const inbox = await db.query('SELECT recipient_user_id,message FROM notification_inbox WHERE outbox_id=$1', [notice.id]);
    expect(inbox.rows.map(row => row.recipient_user_id).sort()).toEqual([claimant1Id, claimant2Id, adjudicatorId].sort());
    expect(inbox.rows.every(row => !row.message.includes(dispute.reason) && !row.message.includes(resolved.resolutionNotes))).toBe(true);

    const claimRestored = await claimsService.getClaimById(claimId, superAdminUser);
    expect(claimRestored.status).toBe(ClaimStatus.APPROVED);
  });
  it('6. should enforce designated Super Admin adjudication on ESCALATED claims', async () => {
    // Submit another claim to test escalation
    const suffix = Math.floor(100000 + Math.random() * 900000);
    const pRes = await db.query(
      "INSERT INTO persons (gender, living_status, branch_id, generation, version, profile_visibility) VALUES ($1, $2, $3, $4, 1, 'PUBLIC') RETURNING id",
      ['FEMALE', 'LIVING', testBranchId, 4],
    );
    const newPersonId = pRes.rows[0].id;

    const uRes = await db.query(
      `INSERT INTO user_accounts (phone_number, is_active) VALUES ('+9779841${suffix}', TRUE) RETURNING id`,
    );
    const newClaimantId = uRes.rows[0].id;

    const submitted = await claimsService.submitClaim(newClaimantId, {
      targetPersonId: newPersonId,
      relationshipDescription: 'Daughter of branch elder',
      evidenceAttachments: [],
      statementOfTruth: true,
    });

    const verifierUser = {
      id: verifier1Id,
      roles: [Role.BRANCH_VERIFIER],
      roleAssignments: [{ role: Role.BRANCH_VERIFIER, branchId: testBranchId }],
    } as any;

    // Escalate from Tier 1
    const escalated = await claimsService.escalate(submitted.id, verifierUser, 'Complex adoption case; requires central adjudication');
    expect(escalated.status).toBe(ClaimStatus.ESCALATED);

    // Non-SuperAdmin attempting Tier 2 review on ESCALATED claim must be rejected
    const branchAdminUser = {
      id: verifier1Id,
      roles: [Role.BRANCH_ADMIN],
      roleAssignments: [{ role: Role.BRANCH_ADMIN, branchId: testBranchId }],
    } as any;

    await expect(
      claimsService.tier2Review(submitted.id, branchAdminUser, {
        decision: 'APPROVED',
        notes: 'Attempting branch admin approval of escalated case',
      }),
    ).rejects.toThrow();

    // Designated Super Admin adjudicator approves with mandatory notes
    const superAdminUser = {
      id: superAdminId,
      roles: [Role.SUPER_ADMIN],
      roleAssignments: [{ role: Role.SUPER_ADMIN, branchId: null }],
    } as any;

    const adjudicated = await claimsService.tier2Review(submitted.id, superAdminUser, {
      decision: 'APPROVED',
      notes: 'Central Genealogy Authority reviewed archival documents and verified adoption lineage',
    });
    expect(adjudicated.claim.status).toBe(ClaimStatus.APPROVED);
  });

  it('tells a reviewer who is asking and why they may not decide, and tells nobody else', async () => {
    const insert = async (sql: string, params: unknown[] = []) => (await db.query(sql, params)).rows[0].id as string;
    const account = (extra = '{}') => insert(
      'INSERT INTO user_accounts (phone_number, is_phone_verified, unlinked_profile) VALUES ($1, TRUE, $2) RETURNING id',
      ['+97798' + Math.floor(10000000 + Math.random() * 90000000), extra]);
    const person = () => insert(
      "INSERT INTO persons (gender, living_status, branch_id, generation, version, profile_visibility) VALUES ('MALE', 'LIVING', $1, 4, 1, 'PUBLIC') RETURNING id",
      [testBranchId]);
    const claimant = await account(JSON.stringify({ personalProfile: { fullName: 'Fictional Asking Member' } }));
    await db.query('INSERT INTO account_email_identities (email, user_id) VALUES ($1, $2)', ['asking.member@example.test', claimant]);
    const target = await person();
    const claimId = await insert(
      `INSERT INTO profile_claims (target_person_id, claimant_user_id, status, relationship_description, known_family_members, statement_of_truth, version)
       VALUES ($1, $2, 'PENDING_TIER1', 'Fictional relationship', '["Fictional Elder"]', TRUE, 1) RETURNING id`,
      [target, claimant]);
    const admin = (id: string) => ({ id, roles: [Role.SUPER_ADMIN], roleAssignments: [] }) as any;

    const seen = await claimsService.getClaimById(claimId, admin(superAdminId));
    expect(seen.claimantName).toBe('Fictional Asking Member');
    expect(seen.claimantEmail).toBe('asking.member@example.test');
    expect(seen.reviewBlock).toBeUndefined();

    // The claimant gets none of the reviewer fields.
    const own = await claimsService.getClaimById(claimId, { id: claimant, roles: [Role.REGISTERED_USER], roleAssignments: [] } as any);
    expect(own.claimantName).toBeUndefined();
    expect(own.reviewBlock).toBeUndefined();
    expect((await claimsService.getClaimById(claimId, admin(claimant))).reviewBlock).toBe('OWN_CLAIM');

    // A close relative is told why, and still sees no contact details.
    const relative = await account();
    const parent = await person();
    await db.query('UPDATE user_accounts SET person_id = $1 WHERE id = $2', [parent, relative]);
    await db.query("INSERT INTO parent_links (parent_id, child_id) VALUES ($1, $2)", [parent, target]);
    const related = await claimsService.getClaimById(claimId, admin(relative));
    expect(related.reviewBlock).toBe('CLOSE_FAMILY');
    expect(related.claimantEmail).toBeUndefined();
    expect(related.claimantName).toBeUndefined();

    await claimsService.tier1Review(claimId, admin(superAdminId), { decision: 'VOUCHED', notes: 'Fictional first note' });
    const again = await claimsService.getClaimById(claimId, admin(superAdminId));
    expect(again.reviewBlock).toBe('FIRST_REVIEWER');
    expect(again.tier1Notes).toBe('Fictional first note');
    await expect(claimsService.tier2Review(claimId, admin(superAdminId), { decision: 'APPROVED', notes: '' }))
      .rejects.toMatchObject({ response: { errorCode: ErrorCode.SEPARATION_OF_DUTIES_VIOLATION } });
    const verifier = { id: verifier1Id, roles: [Role.BRANCH_VERIFIER], roleAssignments: [{ role: Role.BRANCH_VERIFIER, branchId: testBranchId }] } as any;
    expect((await claimsService.getClaimById(claimId, verifier)).reviewBlock).toBe('SUPER_ADMIN_ONLY');
  });

  it('takes the member role back with the link when a dispute shows the claim was wrong', async () => {
    const superAdminUser = { id: adjudicatorId, roles: [Role.SUPER_ADMIN], roleAssignments: [{ role: Role.SUPER_ADMIN, branchId: null }] } as any;
    const claim = (await db.query(
      "SELECT id FROM profile_claims WHERE claimant_user_id = $1 AND target_person_id = $2 AND status = 'APPROVED'", [claimant1Id, person1Id])).rows[0];
    const other = (await db.query("INSERT INTO user_roles (user_id, role, branch_id) VALUES ($1, $2, $3) RETURNING id",
      [claimant1Id, Role.BRANCH_VERIFIER, testBranchId])).rows[0].id;
    const dispute = await claimsService.fileDispute(claim.id, claimant2Id, { reason: 'Fictional: this is my record' });
    await claimsService.resolveDispute(dispute.id, superAdminUser, { decision: 'RESOLVED', notes: 'Fictional: wrong person' });
    expect((await db.query('SELECT person_id FROM user_accounts WHERE id = $1', [claimant1Id])).rows[0].person_id).toBeNull();
    // Only the access that came with the claim.
    expect((await db.query('SELECT id FROM user_roles WHERE user_id = $1', [claimant1Id])).rows).toEqual([{ id: other }]);
  });
});
