import { Role } from '@kashyap/contracts';
import {
  evaluateClearParentChildMatch,
  isParentAgeGapValid,
} from '../src/modules/genealogy/link-eligibility';
import {
  LINK_REQUEST_DAILY_LIMIT,
  LINK_REQUEST_OPEN_LIMIT,
  LinkExpiryPollerService,
  LinkService,
} from '../src/modules/genealogy/link.service';

describe('E3-3 Mutual-consent link requests & G-13 eligibility (unit)', () => {
  const branchId = '11111111-1111-4111-8111-111111111111';
  const otherBranchId = '22222222-2222-4222-8222-222222222222';
  const anilAccountId = '33333333-3333-4333-8333-333333333333';
  const anilPersonId = '44444444-4444-4444-8444-444444444444';
  const raviAccountId = '55555555-5555-4555-8555-555555555555';
  const mayaAccountId = '66666666-6666-4666-8666-666666666666';
  const outsiderAccountId = '77777777-7777-4777-8777-777777777777';
  const requestId = '88888888-8888-4888-8888-888888888888';

  describe('G-13 clear parent-child match rules (AC-GEN-06-5)', () => {
    const baseInput = {
      matchScore: 0.9,
      parentMatchSignals: 1,
      autoProposeThreshold: 0.8,
      parentDobAd: '1978-05-10',
      childDobAd: '2007-05-10',
      parentSex: 'MALE' as const,
      existingVerifiedParents: [] as Array<{ personId: string; sex: string; parentType: string }>,
      hasOpenConflict: false,
      parentBranchId: branchId,
      childBranchId: branchId,
      mutualConsentBranches: 'ALL' as const,
    };

    it('AC-GEN-06-5: rejects mutual consent and routes to review when parent is only 14 years older (G-13 rule 2)', () => {
      const res = evaluateClearParentChildMatch({
        ...baseInput,
        parentDobAd: '1993-05-11',
        childDobAd: '2007-05-10',
      });
      expect(res.eligible).toBe(false);
      expect(res.routeToReview).toBe(true);
      expect(res.reason).toBe('AGE_GAP_OUT_OF_RANGE');
      expect(isParentAgeGapValid('1993-05-11', '2007-05-10')).toBe(false);
    });

    it('accepts exact 15-year and 60-year day-precision boundaries', () => {
      expect(isParentAgeGapValid('1992-05-10', '2007-05-10')).toBe(true);
      expect(isParentAgeGapValid('1947-05-10', '2007-05-10')).toBe(true);
      expect(isParentAgeGapValid('1947-05-09', '2007-05-10')).toBe(false);
    });

    it('routes to review when match score is below threshold or lacks a parent signal (G-13 rule 1)', () => {
      expect(evaluateClearParentChildMatch({ ...baseInput, matchScore: 0.79 })).toMatchObject({
        eligible: false,
        routeToReview: true,
        reason: 'MATCH_SCORE_BELOW_THRESHOLD',
      });
      expect(evaluateClearParentChildMatch({ ...baseInput, parentMatchSignals: 0 })).toMatchObject({
        eligible: false,
        routeToReview: true,
        reason: 'MATCH_SCORE_BELOW_THRESHOLD',
      });
    });

    it('routes to review when child already has a verified parent of the same sex or >= 2 biological parents (G-13 rule 3)', () => {
      expect(
        evaluateClearParentChildMatch({
          ...baseInput,
          existingVerifiedParents: [{ personId: 'p1', sex: 'MALE', parentType: 'BIOLOGICAL' }],
        }),
      ).toMatchObject({
        eligible: false,
        routeToReview: true,
        reason: 'SAME_SEX_PARENT_EXISTS',
      });

      expect(
        evaluateClearParentChildMatch({
          ...baseInput,
          parentSex: 'OTHER',
          existingVerifiedParents: [
            { personId: 'p1', sex: 'MALE', parentType: 'BIOLOGICAL' },
            { personId: 'p2', sex: 'FEMALE', parentType: 'BIOLOGICAL' },
          ],
        }),
      ).toMatchObject({
        eligible: false,
        routeToReview: true,
        reason: 'TOO_MANY_PARENTS',
      });
    });

    it('routes to review when an open claim/request exists or branch is excluded (G-13 rules 4 & 5)', () => {
      expect(evaluateClearParentChildMatch({ ...baseInput, hasOpenConflict: true })).toMatchObject({
        eligible: false,
        routeToReview: true,
        reason: 'OPEN_CONFLICT',
      });

      expect(
        evaluateClearParentChildMatch({
          ...baseInput,
          mutualConsentBranches: new Set([otherBranchId]),
        }),
      ).toMatchObject({
        eligible: false,
        routeToReview: true,
        reason: 'BRANCH_NOT_ENABLED',
      });
    });
  });

  describe('LinkService guards & transitions', () => {
    function makeMocks(opts: {
      isKnownMinor?: (id: string) => Promise<boolean>;
      openCount?: number;
      dailyCount?: number;
      targetPerson?: Record<string, unknown> | null;
      callerAccount?: Record<string, unknown>;
      counterpartAccount?: Record<string, unknown>;
      requestRow?: Record<string, unknown> | null;
      issuerPersonId?: string | null;
    } = {}) {
      const queries: Array<{ sql: string; params: unknown[] }> = [];
      const callerAccount = opts.callerAccount ?? {
        id: raviAccountId,
        person_id: null,
        is_phone_verified: true,
        has_verified_email: false,
        is_active: true,
        is_suspended: false,
        deleted_at: null,
        unlinked_profile: {
          personalProfile: {
            fullName: 'Ravi Adhikari',
            nameLanguage: 'en',
            birthDate: { calendar: 'AD', value: '2007-05-10' },
          },
        },
      };
      const counterpartAccount = opts.counterpartAccount ?? {
        id: anilAccountId,
        person_id: anilPersonId,
        is_phone_verified: true,
        has_verified_email: false,
        is_active: true,
        is_suspended: false,
        deleted_at: null,
        unlinked_profile: {},
      };
      const targetPerson =
        opts.targetPerson === undefined
          ? {
              id: anilPersonId,
              branch_id: branchId,
              generation: 4,
              gender: 'MALE',
              living_status: 'LIVING',
              birth_date_ad_text: '1978-05-10',
              profile_visibility: 'PUBLIC',
              is_archived: false,
              is_claimed: true,
              claimed_user_id: anilAccountId,
            }
          : opts.targetPerson;

      const tx = {
        query: jest.fn(async (sql: string, params: unknown[] = []) => {
          queries.push({ sql, params });
          if (sql.includes('pg_advisory_xact_lock') || sql.includes('SET LOCAL lock_timeout')) return { rows: [] };
          if (sql.includes('FROM link_request_receipts')) return { rows: [] };
          if (sql.includes('FROM user_accounts u') && sql.includes('WHERE u.id = $1')) {
            const id = params[0];
            if (id === callerAccount.id) return { rows: [callerAccount] };
            if (id === counterpartAccount.id) return { rows: [counterpartAccount] };
            return { rows: [] };
          }
          if (sql.includes('FROM access_invites')) {
            return { rows: opts.issuerPersonId ? [{ issuer_person_id: opts.issuerPersonId }] : [] };
          }
          if (sql.includes('FROM persons') && sql.includes('WHERE id = $1')) {
            return { rows: targetPerson ? [targetPerson] : [] };
          }
          if (sql.includes('FROM person_names WHERE person_id')) {
            return { rows: [{ full_name: 'Anil Adhikari' }] };
          }
          if (sql.includes('FROM link_requests lr') && sql.includes('WHERE lr.id = $1')) {
            return { rows: opts.requestRow ? [opts.requestRow] : [] };
          }
          if (sql.includes('FROM link_requests') && sql.includes("status IN ('proposed', 'half_accepted', 'committing')")) {
            return { rows: [{ count: opts.openCount ?? 0 }] };
          }
          if (sql.includes('FROM link_requests') && sql.includes('created_at >= $2')) {
            return { rows: [{ count: opts.dailyCount ?? 0 }] };
          }
          if (sql.includes('INSERT INTO link_requests')) {
            return {
              rows: [
                {
                  id: requestId,
                  kind: 'parent_child',
                  parent_person_id: anilPersonId,
                  parent_account_id: anilAccountId,
                  child_person_id: null,
                  child_account_id: raviAccountId,
                  proposer_account_id: raviAccountId,
                  proposer_relation: 'PARENT_OF_ME',
                  parent_role: 'BIOLOGICAL',
                  parent_accepted_at: null,
                  child_accepted_at: null,
                  status: params[7] ?? 'proposed',
                  expires_at: new Date(Date.now() + 14 * 86400_000),
                  committed_edge_id: null,
                  created_person_id: null,
                  review_reason: params[8] ?? null,
                  created_at: new Date(),
                  updated_at: new Date(),
                },
              ],
            };
          }
          if (sql.includes('UPDATE link_requests')) {
            const base = opts.requestRow ?? {};
            return {
              rows: [
                {
                  ...base,
                  status: sql.includes("status = 'half_accepted'")
                    ? 'half_accepted'
                    : sql.includes("status = 'declined'")
                      ? 'declined'
                      : sql.includes("status = 'withdrawn'")
                        ? 'withdrawn'
                        : base.status,
                  updated_at: new Date(),
                },
              ],
            };
          }
          return { rows: [] };
        }),
      };

      const db = {
        query: jest.fn((sql: string, params: unknown[] = []) => tx.query(sql, params)),
        transaction: jest.fn(async (fn: (c: typeof tx) => Promise<unknown>) => fn(tx)),
      };
      const minorPolicy = {
        isKnownMinor: jest.fn(opts.isKnownMinor ?? (async () => false)),
      };
      const settings = {
        mutualConsentBranches: jest.fn(async () => 'ALL' as const),
        matchingAutoProposeThreshold: jest.fn(async () => 0.8),
      };
      const kinship = {
        distance: jest.fn(async () => null),
        distancesFrom: jest.fn(async () => new Map()),
      };
      const privacyEngine = {
        isRecordVisible: jest.fn(() => true),
        isNameOnly: jest.fn(() => false),
      };
      const linkRepo = {
        acquireGraphMutationLock: jest.fn(async () => undefined),
        checkWouldCreateCycle: jest.fn(async () => false),
      };
      const users = {
        assignRole: jest.fn(async () => undefined),
      };
      const audit = {
        recordAuditIntent: jest.fn(async () => ({ id: 'outbox-1' })),
      };
      const analytics = {
        record: jest.fn(),
      };

      const service = new LinkService(
        db as never,
        audit as never,
        linkRepo as never,
        users as never,
        kinship as never,
        privacyEngine as never,
        minorPolicy as never,
        settings as never,
        analytics as never,
      );
      return { service, db, tx, minorPolicy, privacyEngine, audit, analytics, queries };
    }

    it('Invariant 1: rejects known minor via MinorPolicyService.isKnownMinor regardless of MIN_AGE_ENFORCEMENT_ENABLED', async () => {
      const { service, minorPolicy } = makeMocks({
        isKnownMinor: async (id) => id === mayaAccountId,
        callerAccount: {
          id: mayaAccountId,
          person_id: null,
          is_phone_verified: true,
          has_verified_email: false,
          is_active: true,
          is_suspended: false,
          deleted_at: null,
          unlinked_profile: {
            personalProfile: {
              fullName: 'Maya Adhikari',
              nameLanguage: 'en',
              birthDate: { calendar: 'AD', value: '2009-05-10' },
            },
          },
        },
      });

      await expect(
        service.propose(
          { id: mayaAccountId, roles: [Role.REGISTERED_USER] } as never,
          { targetPersonId: anilPersonId, relation: 'PARENT_OF_ME' },
        ),
      ).rejects.toMatchObject({ status: 403, response: { code: 'MINOR_NOT_ALLOWED' } });
      expect(minorPolicy.isKnownMinor).toHaveBeenCalledWith(mayaAccountId, expect.anything());
    });

    it('Invariant 1: rejects an account with no recorded DOB with 422 DOB_REQUIRED', async () => {
      const { service } = makeMocks({
        callerAccount: {
          id: raviAccountId,
          person_id: null,
          is_phone_verified: true,
          has_verified_email: false,
          is_active: true,
          is_suspended: false,
          deleted_at: null,
          unlinked_profile: {},
        },
      });

      await expect(
        service.propose(
          { id: raviAccountId, roles: [Role.REGISTERED_USER] } as never,
          { targetPersonId: anilPersonId, relation: 'PARENT_OF_ME' },
        ),
      ).rejects.toMatchObject({ status: 422, response: { code: 'DOB_REQUIRED' } });
    });

    it('Invariant 2 (AC-GEN-06-4): returns 422 PARENT_NOT_LINKED when parent side is unclaimed', async () => {
      const { service } = makeMocks({
        targetPerson: {
          id: anilPersonId,
          branch_id: branchId,
          generation: 4,
          gender: 'MALE',
          living_status: 'LIVING',
          birth_date_ad_text: '1978-05-10',
          profile_visibility: 'PUBLIC',
          is_archived: false,
          is_claimed: false,
          claimed_user_id: null,
        },
      });

      await expect(
        service.propose(
          { id: raviAccountId, roles: [Role.REGISTERED_USER] } as never,
          { targetPersonId: anilPersonId, relation: 'PARENT_OF_ME' },
        ),
      ).rejects.toMatchObject({ status: 422, response: { code: 'PARENT_NOT_LINKED' } });
    });

    it('Invariant 6: returns identical 404 for unknown or invisible targets and non-party requests', async () => {
      const missingMocks = makeMocks({ targetPerson: null });
      await expect(
        missingMocks.service.propose(
          { id: raviAccountId, roles: [Role.REGISTERED_USER] } as never,
          { targetPersonId: anilPersonId, relation: 'PARENT_OF_ME' },
        ),
      ).rejects.toMatchObject({ status: 404 });

      const hiddenMocks = makeMocks();
      hiddenMocks.privacyEngine.isRecordVisible.mockReturnValue(false);
      await expect(
        hiddenMocks.service.propose(
          { id: raviAccountId, roles: [Role.REGISTERED_USER] } as never,
          { targetPersonId: anilPersonId, relation: 'PARENT_OF_ME' },
        ),
      ).rejects.toMatchObject({ status: 404 });

      const nonPartyMocks = makeMocks({
        requestRow: {
          id: requestId,
          kind: 'parent_child',
          parent_person_id: anilPersonId,
          parent_account_id: anilAccountId,
          child_person_id: null,
          child_account_id: raviAccountId,
          proposer_account_id: raviAccountId,
          proposer_relation: 'PARENT_OF_ME',
          parent_role: 'BIOLOGICAL',
          status: 'proposed',
          expires_at: new Date(Date.now() + 86400_000),
        },
      });
      await expect(
        nonPartyMocks.service.accept({ id: outsiderAccountId, roles: [Role.VERIFIED_MEMBER] } as never, requestId),
      ).rejects.toMatchObject({ status: 404 });
    });

    it('Invariant 6: enforces open and daily proposal rate limits (429)', async () => {
      const openCap = makeMocks({ openCount: LINK_REQUEST_OPEN_LIMIT });
      await expect(
        openCap.service.propose(
          { id: raviAccountId, roles: [Role.REGISTERED_USER] } as never,
          { targetPersonId: anilPersonId, relation: 'PARENT_OF_ME' },
        ),
      ).rejects.toMatchObject({ status: 429 });

      const dailyCap = makeMocks({ dailyCount: LINK_REQUEST_DAILY_LIMIT });
      await expect(
        dailyCap.service.propose(
          { id: raviAccountId, roles: [Role.REGISTERED_USER] } as never,
          { targetPersonId: anilPersonId, relation: 'PARENT_OF_ME' },
        ),
      ).rejects.toMatchObject({ status: 429 });
    });

    it('enforces 409 on invalid state transitions and non-proposer withdraw', async () => {
      const declinedMocks = makeMocks({
        requestRow: {
          id: requestId,
          kind: 'parent_child',
          parent_person_id: anilPersonId,
          parent_account_id: anilAccountId,
          child_person_id: null,
          child_account_id: raviAccountId,
          proposer_account_id: raviAccountId,
          proposer_relation: 'PARENT_OF_ME',
          parent_role: 'BIOLOGICAL',
          parent_accepted_at: null,
          child_accepted_at: null,
          status: 'declined',
          expires_at: new Date(Date.now() + 86400_000),
        },
      });
      await expect(
        declinedMocks.service.accept({ id: anilAccountId, roles: [Role.VERIFIED_MEMBER] } as never, requestId),
      ).rejects.toMatchObject({ status: 409 });

      const doubleAcceptMocks = makeMocks({
        requestRow: {
          id: requestId,
          kind: 'parent_child',
          parent_person_id: anilPersonId,
          parent_account_id: anilAccountId,
          child_person_id: null,
          child_account_id: raviAccountId,
          proposer_account_id: raviAccountId,
          proposer_relation: 'PARENT_OF_ME',
          parent_role: 'BIOLOGICAL',
          parent_accepted_at: null,
          child_accepted_at: new Date(),
          status: 'half_accepted',
          expires_at: new Date(Date.now() + 86400_000),
        },
      });
      await expect(
        doubleAcceptMocks.service.accept({ id: raviAccountId, roles: [Role.REGISTERED_USER] } as never, requestId),
      ).rejects.toMatchObject({ status: 409 });

      const withdrawByCounterpart = makeMocks({
        requestRow: {
          id: requestId,
          kind: 'parent_child',
          parent_person_id: anilPersonId,
          parent_account_id: anilAccountId,
          child_person_id: null,
          child_account_id: raviAccountId,
          proposer_account_id: raviAccountId,
          proposer_relation: 'PARENT_OF_ME',
          parent_role: 'BIOLOGICAL',
          parent_accepted_at: null,
          child_accepted_at: null,
          status: 'proposed',
          expires_at: new Date(Date.now() + 86400_000),
        },
      });
      await expect(
        withdrawByCounterpart.service.withdraw({ id: anilAccountId, roles: [Role.VERIFIED_MEMBER] } as never, requestId),
      ).rejects.toMatchObject({ status: 403 });
    });

    it('AC-GEN-06-7: LinkExpiryPollerService expires due requests and inserts neutral inbox items for both sides', async () => {
      const queries: string[] = [];
      const tx = {
        query: jest.fn(async (sql: string) => {
          queries.push(sql);
          if (sql.includes('FROM link_requests lr')) {
            return {
              rows: [
                {
                  id: requestId,
                  status: 'half_accepted',
                  parent_account_id: anilAccountId,
                  child_account_id: raviAccountId,
                  linked_child_account_id: null,
                },
              ],
            };
          }
          return { rows: [] };
        }),
      };
      const db = { transaction: jest.fn(async (fn: (c: typeof tx) => Promise<unknown>) => fn(tx)) };
      const audit = { recordAuditIntent: jest.fn(async () => ({ id: 'outbox-exp-1' })) };
      const poller = new LinkExpiryPollerService(db as never, audit as never);
      const count = await poller.expireDueRequests(new Date('2026-12-25T00:00:00.000Z'));

      expect(count).toBe(1);
      expect(audit.recordAuditIntent).toHaveBeenCalledWith(
        expect.objectContaining({ action: 'LINK_REQUEST_EXPIRED', entityType: 'LINK_REQUEST', entityId: requestId }),
        tx,
      );
      expect(queries.some((q) => q.includes('INSERT INTO notification_inbox'))).toBe(true);
    });
  });

  describe('GEN-06-NAME: newcomer childName exposure & privacy', () => {
    const childPersonId = '99999999-9999-4999-8999-999999999999';
    const secondRequestId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
    const newPersonId = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
    const newcomerName = 'Ravi Adhikari';

    function makeChildNameMocks(opts: {
      childAccount?: Record<string, unknown>;
      childPerson?: Record<string, unknown> | null;
      listRows?: Array<Record<string, unknown>>;
      requestRow?: Record<string, unknown>;
      receipts?: Map<string, { payload_hash: string; response_json: unknown }>;
    } = {}) {
      const receipts = opts.receipts ?? new Map<string, { payload_hash: string; response_json: unknown }>();
      const executed: Array<{ sql: string; params: unknown[] }> = [];
      const auditIntents: Array<Record<string, unknown>> = [];
      const analyticsEvents: Array<unknown[]> = [];
      const inboxInserts: Array<{ sql: string; params: unknown[] }> = [];

      const parentPerson = {
        id: anilPersonId,
        branch_id: branchId,
        generation: 4,
        gender: 'MALE',
        living_status: 'LIVING',
        birth_year_bs: 2045,
        birth_date_ad_text: '1978-05-10',
        profile_visibility: 'PUBLIC',
        is_archived: false,
        is_claimed: true,
        claimed_user_id: anilAccountId,
      };
      const parentAccount = {
        id: anilAccountId,
        person_id: anilPersonId,
        is_phone_verified: true,
        has_verified_email: false,
        is_active: true,
        is_suspended: false,
        deleted_at: null,
        unlinked_profile: {},
        created_at: new Date('2026-12-01T00:00:00.000Z'),
      };
      const childAccount: Record<string, unknown> = opts.childAccount ?? {
        id: raviAccountId,
        person_id: null,
        is_phone_verified: true,
        has_verified_email: false,
        is_active: true,
        is_suspended: false,
        deleted_at: null,
        unlinked_profile: {
          personalProfile: {
            fullName: `  ${newcomerName}  `,
            nameLanguage: 'en',
            birthDate: { calendar: 'AD', value: '2007-05-10' },
            fatherName: 'Should Not Leak',
          },
        },
        created_at: new Date('2026-12-08T00:00:00.000Z'),
      };
      let currentRequest: Record<string, unknown> = {
        id: requestId,
        kind: 'parent_child',
        parent_person_id: anilPersonId,
        parent_account_id: anilAccountId,
        child_person_id: null,
        child_account_id: raviAccountId,
        proposer_account_id: raviAccountId,
        proposer_relation: 'PARENT_OF_ME',
        parent_role: 'BIOLOGICAL',
        parent_accepted_at: null,
        child_accepted_at: null,
        status: 'proposed',
        expires_at: new Date('2027-01-10T00:00:00.000Z'),
        committed_edge_id: null,
        created_person_id: null,
        match_score: null,
        review_reason: null,
        review_candidate_ids: null,
        review_candidates: null,
        decided_by: null,
        decided_at: null,
        created_at: new Date('2026-12-20T00:00:00.000Z'),
        updated_at: new Date('2026-12-20T00:00:00.000Z'),
        ...(opts.requestRow ?? {}),
      };

      const computeChildNameFromAccount = (acct: Record<string, unknown>): string | null => {
        if (acct.person_id !== null || acct.is_suspended || acct.deleted_at) return null;
        const pp = (acct.unlinked_profile as { personalProfile?: { fullName?: unknown } } | null)?.personalProfile;
        if (typeof pp?.fullName !== 'string') return null;
        const trimmed = pp.fullName.trim();
        return trimmed.length > 0 ? trimmed : null;
      };

      const tx = {
        query: jest.fn(async (sql: string, params: unknown[] = []) => {
          executed.push({ sql, params });
          if (
            sql.includes('pg_advisory_xact_lock') ||
            sql.includes('SET LOCAL lock_timeout') ||
            sql.includes('SAVEPOINT') ||
            sql.includes('graph_state')
          ) {
            return { rows: [] };
          }
          if (sql.includes('INSERT INTO notification_inbox')) {
            inboxInserts.push({ sql, params });
            return { rows: [] };
          }
          if (sql.includes('FROM link_request_receipts')) {
            const key = `${String(params[0])}|${String(params[1])}|${String(params[2])}`;
            const hit = receipts.get(key);
            return { rows: hit ? [hit] : [] };
          }
          if (sql.includes('INSERT INTO link_request_receipts')) {
            const key = `${String(params[0])}|${String(params[1])}|${String(params[2])}`;
            receipts.set(key, {
              payload_hash: String(params[3]),
              response_json: JSON.parse(String(params[5])) as unknown,
            });
            return { rows: [] };
          }
          if (sql.includes('AS child_name') && sql.includes('FROM user_accounts') && sql.includes('WHERE id = $1')) {
            const id = params[0];
            const acct = id === childAccount.id ? childAccount : id === parentAccount.id ? parentAccount : null;
            return { rows: acct ? [{ child_name: computeChildNameFromAccount(acct) }] : [] };
          }
          if (sql.includes('FROM user_accounts u') && sql.includes('WHERE u.id = $1')) {
            const id = params[0];
            if (id === parentAccount.id) return { rows: [parentAccount] };
            if (id === childAccount.id) return { rows: [childAccount] };
            return { rows: [] };
          }
          if (sql.includes('FROM persons') && sql.includes('WHERE id = $1')) {
            if (params[0] === anilPersonId) return { rows: [parentPerson] };
            if (opts.childPerson && params[0] === opts.childPerson.id) return { rows: [opts.childPerson] };
            return { rows: [] };
          }
          if (sql.includes('FROM person_names WHERE person_id')) {
            return { rows: [{ full_name: 'Anil Adhikari' }] };
          }
          if (sql.includes('FROM link_requests lr') && sql.includes('LEFT JOIN user_accounts cu')) {
            const callerId = String(params[0]);
            const source = opts.listRows ?? [currentRequest];
            const visible = source.filter(
              (r) =>
                r.parent_account_id === callerId ||
                r.child_account_id === callerId ||
                (r.child_person_id !== null && r.linked_child_account_id === callerId),
            );
            return {
              rows: visible.map((r) => ({
                ...r,
                child_name:
                  r.child_person_id === null &&
                  r.created_person_id === null &&
                  r.child_account_id === childAccount.id
                    ? computeChildNameFromAccount(childAccount)
                    : null,
              })),
            };
          }
          if (sql.includes('FROM link_requests lr') && sql.includes('WHERE lr.id = $1')) {
            return { rows: [{ ...currentRequest }] };
          }
          if (sql.includes('FROM link_requests') && sql.includes("status IN ('proposed', 'half_accepted', 'committing')")) {
            return { rows: sql.includes('count(*)') ? [{ count: 0 }] : [] };
          }
          if (sql.includes('FROM link_requests') && sql.includes('created_at >= $2')) {
            return { rows: [{ count: 0 }] };
          }
          if (sql.includes('INSERT INTO link_requests')) {
            currentRequest = {
              ...currentRequest,
              child_person_id: params[2],
              child_account_id: params[3],
              proposer_account_id: params[4],
              proposer_relation: params[5],
              parent_role: params[6],
              status: params[7],
              review_reason: params[8],
              created_person_id: null,
              updated_at: new Date('2026-12-20T00:00:00.000Z'),
            };
            return { rows: [{ ...currentRequest }] };
          }
          if (sql.includes('INSERT INTO persons')) return { rows: [{ id: newPersonId }] };
          if (sql.includes('INSERT INTO profile_claims')) return { rows: [{ id: 'claim-1' }] };
          if (sql.includes('INSERT INTO parent_links')) return { rows: [{ id: 'edge-1' }] };
          if (sql.includes('INSERT INTO link_samples')) return { rows: [{ id: 'sample-1' }] };
          if (sql.includes('UPDATE user_accounts SET person_id = $1')) {
            childAccount.person_id = params[0];
            return { rows: [] };
          }
          if (sql.includes('UPDATE link_requests')) {
            if (sql.includes("status = 'half_accepted'")) {
              const side = params[1];
              currentRequest = {
                ...currentRequest,
                parent_accepted_at: side === 'parent' ? params[2] : currentRequest.parent_accepted_at,
                child_accepted_at: side === 'child' ? params[2] : currentRequest.child_accepted_at,
                status: 'half_accepted',
                updated_at: params[2],
              };
            } else if (sql.includes("status = 'committing'")) {
              const side = params[1];
              currentRequest = {
                ...currentRequest,
                parent_accepted_at: side === 'parent' ? params[2] : currentRequest.parent_accepted_at,
                child_accepted_at: side === 'child' ? params[2] : currentRequest.child_accepted_at,
                status: 'committing',
                updated_at: params[2],
              };
            } else if (sql.includes("status = 'committed'")) {
              currentRequest = {
                ...currentRequest,
                status: 'committed',
                created_person_id: params[1],
                committed_edge_id: params[2],
                updated_at: params[6],
              };
            } else if (sql.includes("status = 'declined'")) {
              currentRequest = { ...currentRequest, status: 'declined', updated_at: params[2] };
            } else if (sql.includes("status = 'withdrawn'")) {
              currentRequest = { ...currentRequest, status: 'withdrawn', updated_at: params[2] };
            }
            return { rows: [{ ...currentRequest }] };
          }
          return { rows: [] };
        }),
      };

      const db = {
        query: jest.fn((sql: string, params: unknown[] = []) => tx.query(sql, params)),
        transaction: jest.fn(async (fn: (c: typeof tx) => Promise<unknown>) => fn(tx)),
      };
      const audit = {
        recordAuditIntent: jest.fn(async (intent: Record<string, unknown>) => {
          auditIntents.push(intent);
          return { id: `outbox-${auditIntents.length}` };
        }),
      };
      const analytics = {
        record: jest.fn((...args: unknown[]) => {
          analyticsEvents.push(args);
        }),
      };
      const service = new LinkService(
        db as never,
        audit as never,
        { acquireGraphMutationLock: jest.fn(async () => undefined), checkWouldCreateCycle: jest.fn(async () => false) } as never,
        { assignRole: jest.fn(async () => undefined) } as never,
        { distance: jest.fn(async () => null), distancesFrom: jest.fn(async () => new Map()) } as never,
        { isRecordVisible: jest.fn(() => true), isNameOnly: jest.fn(() => false) } as never,
        { isKnownMinor: jest.fn(async () => false) } as never,
        { mutualConsentBranches: jest.fn(async () => 'ALL' as const), matchingAutoProposeThreshold: jest.fn(async () => 0.8) } as never,
        analytics as never,
      );

      return { service, db, executed, receipts, auditIntents, analyticsEvents, inboxInserts, childAccount };
    }

    it('returns trimmed childName to both parent and child, in one list query, and hides the request from a third account', async () => {
      const { service, db } = makeChildNameMocks();

      const parentList = await service.listMine({ id: anilAccountId, roles: [Role.VERIFIED_MEMBER] } as never);
      expect(db.query).toHaveBeenCalledTimes(1);
      expect(parentList.incoming).toHaveLength(1);
      expect(parentList.incoming[0].childName).toBe(newcomerName);
      expect(parentList.incoming[0]).not.toHaveProperty('fatherName');

      const childList = await service.listMine({ id: raviAccountId, roles: [Role.REGISTERED_USER] } as never);
      expect(childList.outgoing).toHaveLength(1);
      expect(childList.outgoing[0].childName).toBe(newcomerName);

      const outsiderList = await service.listMine({ id: outsiderAccountId, roles: [Role.VERIFIED_MEMBER] } as never);
      expect(outsiderList.incoming).toHaveLength(0);
      expect(outsiderList.outgoing).toHaveLength(0);
    });

    it('returns null childName when childPersonId is set, when fullName is blank/missing, or when account is suspended/deleted', async () => {
      const linked = makeChildNameMocks({
        listRows: [
          {
            id: secondRequestId,
            kind: 'parent_child',
            parent_person_id: anilPersonId,
            parent_account_id: anilAccountId,
            child_person_id: childPersonId,
            child_account_id: null,
            linked_child_account_id: raviAccountId,
            proposer_account_id: raviAccountId,
            proposer_relation: 'PARENT_OF_ME',
            parent_role: 'BIOLOGICAL',
            parent_accepted_at: null,
            child_accepted_at: null,
            status: 'proposed',
            expires_at: new Date('2027-01-10T00:00:00.000Z'),
            committed_edge_id: null,
            created_person_id: null,
            review_reason: null,
            created_at: new Date('2026-12-20T00:00:00.000Z'),
            updated_at: new Date('2026-12-20T00:00:00.000Z'),
          },
        ],
      });
      const linkedRes = await linked.service.listMine({ id: anilAccountId, roles: [Role.VERIFIED_MEMBER] } as never);
      expect(linkedRes.incoming[0].childName).toBeNull();

      for (const unlinked_profile of [
        { personalProfile: { fullName: '   ', nameLanguage: 'en', birthDate: { calendar: 'AD', value: '2007-05-10' } } },
        { personalProfile: { nameLanguage: 'en', birthDate: { calendar: 'AD', value: '2007-05-10' } } },
        {},
      ]) {
        const blank = makeChildNameMocks({
          childAccount: {
            id: raviAccountId,
            person_id: null,
            is_phone_verified: true,
            has_verified_email: false,
            is_active: true,
            is_suspended: false,
            deleted_at: null,
            unlinked_profile,
          },
        });
        const res = await blank.service.listMine({ id: anilAccountId, roles: [Role.VERIFIED_MEMBER] } as never);
        expect(res.incoming[0].childName).toBeNull();
      }

      for (const statusOverride of [{ is_suspended: true }, { deleted_at: new Date('2026-12-21T00:00:00.000Z') }]) {
        const inactive = makeChildNameMocks({
          childAccount: {
            id: raviAccountId,
            person_id: null,
            is_phone_verified: true,
            has_verified_email: false,
            is_active: true,
            is_suspended: false,
            deleted_at: null,
            unlinked_profile: {
              personalProfile: {
                fullName: newcomerName,
                nameLanguage: 'en',
                birthDate: { calendar: 'AD', value: '2007-05-10' },
              },
            },
            ...statusOverride,
          },
        });
        const res = await inactive.service.listMine({ id: anilAccountId, roles: [Role.VERIFIED_MEMBER] } as never);
        expect(res.incoming[0].childName).toBeNull();
      }
    });

    it('keeps childName out of audit, outbox, inbox, analytics, and stored idempotency rows across propose/accept/decline/withdraw and replays', async () => {
      const m = makeChildNameMocks();
      const childActor = { id: raviAccountId, roles: [Role.REGISTERED_USER] } as never;
      const parentActor = { id: anilAccountId, roles: [Role.VERIFIED_MEMBER] } as never;

      const created = await m.service.propose(childActor, { targetPersonId: anilPersonId, relation: 'PARENT_OF_ME' }, 'k-create');
      expect(created.childName).toBe(newcomerName);

      const replayedCreate = await m.service.propose(childActor, { targetPersonId: anilPersonId, relation: 'PARENT_OF_ME' }, 'k-create');
      expect(replayedCreate.childName).toBe(newcomerName);

      const accepted1 = await m.service.accept(childActor, requestId, 'k-accept1');
      expect(accepted1.status).toBe('half_accepted');
      expect(accepted1.childName).toBe(newcomerName);

      const replayedAccept1 = await m.service.accept(childActor, requestId, 'k-accept1');
      expect(replayedAccept1.childName).toBe(newcomerName);

      for (const receipt of m.receipts.values()) {
        expect((receipt.response_json as { childName: string | null }).childName).toBeNull();
        expect(JSON.stringify(receipt.response_json)).not.toContain(newcomerName);
      }

      // Decline and withdraw replays also hydrate while storing childName: null.
      const declined = await m.service.decline(parentActor, requestId, 'k-decline');
      expect(declined.status).toBe('declined');
      expect(declined.childName).toBe(newcomerName);
      const replayedDecline = await m.service.decline(parentActor, requestId, 'k-decline');
      expect(replayedDecline.childName).toBe(newcomerName);

      // Reset to proposed to exercise withdraw + receipt privacy.
      const w = makeChildNameMocks();
      const withdrawn = await w.service.withdraw(childActor, requestId, 'k-withdraw');
      expect(withdrawn.status).toBe('withdrawn');
      expect(withdrawn.childName).toBe(newcomerName);
      const replayedWithdraw = await w.service.withdraw(childActor, requestId, 'k-withdraw');
      expect(replayedWithdraw.childName).toBe(newcomerName);

      for (const receipt of [...m.receipts.values(), ...w.receipts.values()]) {
        expect((receipt.response_json as { childName: string | null }).childName).toBeNull();
        expect(JSON.stringify(receipt.response_json)).not.toContain(newcomerName);
      }
      for (const entry of [...m.auditIntents, ...w.auditIntents]) {
        expect(JSON.stringify(entry)).not.toContain(newcomerName);
      }
      for (const item of [...m.inboxInserts, ...w.inboxInserts]) {
        expect(JSON.stringify(item.params)).not.toContain(newcomerName);
      }
      for (const ev of [...m.analyticsEvents, ...w.analyticsEvents]) {
        expect(JSON.stringify(ev)).not.toContain(newcomerName);
      }
    });

    it('returns null childName after commit (and on list and replay after commit)', async () => {
      const m = makeChildNameMocks({
        requestRow: {
          status: 'half_accepted',
          child_accepted_at: new Date('2026-12-20T00:00:00.000Z'),
        },
      });
      const childActor = { id: raviAccountId, roles: [Role.REGISTERED_USER] } as never;
      const parentActor = { id: anilAccountId, roles: [Role.VERIFIED_MEMBER] } as never;

      // Save a create receipt before commit (stored with childName: null).
      await m.service.propose(childActor, { targetPersonId: anilPersonId, relation: 'PARENT_OF_ME' }, 'k-pre');

      const committed = await m.service.accept(parentActor, requestId, 'k-commit');
      expect(committed.status).toBe('committed');
      expect(committed.createdPersonId).toBe(newPersonId);
      expect(committed.childName).toBeNull();

      // List after commit also returns null even though child_person_id remains NULL in DB.
      const parentList = await m.service.listMine(parentActor);
      expect(parentList.incoming[0].childName).toBeNull();

      // Replay of pre-commit create receipt also returns null now that the child account has a Person.
      const replayedAfterCommit = await m.service.propose(childActor, { targetPersonId: anilPersonId, relation: 'PARENT_OF_ME' }, 'k-pre');
      expect(replayedAfterCommit.childName).toBeNull();

      for (const receipt of m.receipts.values()) {
        expect((receipt.response_json as { childName: string | null }).childName).toBeNull();
        expect(JSON.stringify(receipt.response_json)).not.toContain(newcomerName);
      }
    });
  });
});
