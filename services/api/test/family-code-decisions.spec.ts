import { createHash } from 'crypto';
import type { PoolClient } from 'pg';
import type { AuthenticatedUser } from '../src/modules/auth';
import { FamilyCodeJoinService } from '../src/modules/family-code-join';
import { AloneDecisionsService } from '../src/modules/claims/alone-decisions.service';
import * as access from '../src/modules/family-code-join/family-code-join-access';
import * as child from '../src/modules/family-code-join/family-code-child-review';
import * as claims from '../src/modules/claims';
import * as second from '../src/database/repositories/second-person';
import * as branch from '../src/database/repositories/branch-wall';
import * as sessions from '../src/database/repositories/end-sessions';

const actorId = '11111111-1111-4111-8111-111111111111';
const applicantId = '22222222-2222-4222-8222-222222222222';
const requestId = '33333333-3333-4333-8333-333333333333';
const actor = { id: actorId } as AuthenticatedUser;
const placement = { decision: 'APPROVE', existingPersonId: null, relativePersonId: null, relationToRelative: null, proposedName: null, proposedNameLanguage: null };

describe('CODE-50 shared undo and child approvals', () => {
  afterEach(() => jest.restoreAllMocks());
  const setup = (minor = false, first: string | null = null) => {
    const req = { id: requestId, account_id: applicantId, family_id: requestId, code_id: requestId,
      status: 'WAITING', kind: 'CLAIM_EXISTING', target_person_id: requestId,
      first_approval_by: first, first_approval_key: createHash('sha256').update(JSON.stringify(placement)).digest('hex') };
    const query = jest.fn(async (sql: string) => {
      if (sql.includes('SELECT family_id')) return { rows: [{ family_id: requestId }] };
      if (sql.includes('SELECT * FROM family_code_join_requests')) return { rows: [req] };
      if (sql.includes(' AS minor FROM user_accounts')) return { rows: [{ minor }] };
      if (sql.includes('INSERT INTO profile_claims')) return { rows: [{ id: applicantId }] };
      return { rows: [] };
    });
    const tx = { query } as unknown as PoolClient;
    const db = { transaction: async (run: (client: PoolClient) => Promise<unknown>) => run(tx) };
    const audit = { recordAuditIntent: jest.fn() };
    const service = Object.assign(Object.create(FamilyCodeJoinService.prototype) as object,
      { db, audit, users: {}, links: { acquireGraphMutationLock: jest.fn() }, loadRequestDto: jest.fn(async () => req) }) as unknown as FamilyCodeJoinService;
    jest.spyOn(access, 'assertAccountActive').mockResolvedValue({ id: actorId, person_id: null });
    jest.spyOn(access, 'canAdministerJoinRequest').mockResolvedValue(true);
    jest.spyOn(access, 'activeFamilyAdmins').mockResolvedValue([actorId]);
    jest.spyOn(access, 'findActiveCodeUse').mockResolvedValue({ code_id: requestId, family_id: requestId,
      issuer_account_id: actorId, issuer_person_id: requestId, issuer_first_name: null });
    jest.spyOn(second, 'mayDecideAlone').mockResolvedValue(true);
    const record = jest.spyOn(second, 'recordAloneDecision').mockResolvedValue();
    const grant = jest.spyOn(claims, 'joinAccountToPerson').mockResolvedValue();
    jest.spyOn(claims, 'lockAccountAndPerson').mockResolvedValue({
      user: { id: applicantId, is_active: true, person_id: null } as claims.JoiningAccount,
      person: { id: requestId, family_id: requestId, branch_id: requestId, living_status: 'LIVING',
        birth_date_ad_text: '1990-01-01', is_archived: false, is_claimed: false, claimed_user_id: null, is_minor_protected: false, birth_date_bs: null, birth_year_bs: null } as claims.JoiningPerson,
    });
    return { service, query, req, record, grant, tx };
  };
  it.each(['APPROVE', 'OTHER_PLACE'])('connects %s to the existing decision and claim in the grant transaction', async (decision) => {
    const { service, query, record, grant } = setup();
    await service.adminDecide(actor, requestId, { decision, ...(decision === 'OTHER_PLACE' ? { existingPersonId: requestId } : {}) });
    expect(grant).toHaveBeenCalledTimes(1);
    expect(second.mayDecideAlone).toHaveBeenCalled();
    expect(record).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({ claimId: applicantId, accountId: applicantId }));
    expect(query.mock.calls.some(([sql]) => sql.includes('claim_id = $7') && sql.includes('change_request_id = $8'))).toBe(true);
  });
  it('keeps an adult approval final when another admin can confirm', async () => {
    const { service, record, grant } = setup();
    jest.mocked(second.mayDecideAlone).mockResolvedValue(false);
    await service.adminDecide(actor, requestId, { decision: 'APPROVE' });
    expect(grant).toHaveBeenCalledTimes(1); expect(record).toHaveBeenCalledTimes(1);
  });
  it('saves the first child yes without granting a membership', async () => {
    const { service, query, grant } = setup(true);
    jest.spyOn(child, 'childConfirmers').mockResolvedValue([actorId, 'other']);
    await service.adminDecide(actor, requestId, { decision: 'APPROVE' });
    expect(grant).not.toHaveBeenCalled();
    expect(query.mock.calls.some(([sql]) => sql.includes('SET first_approval_by = $2'))).toBe(true);
  });
  it('finishes a child approval only for a different reviewer of the same placement', async () => {
    const { service, grant } = setup(true, 'other');
    jest.spyOn(child, 'childConfirmers').mockResolvedValue([actorId, 'other']);
    await service.adminDecide(actor, requestId, { decision: 'APPROVE' });
    expect(grant).toHaveBeenCalledTimes(1);
  });
  it('refuses the same child reviewer twice', async () => {
    const { service, grant } = setup(true, actorId);
    jest.spyOn(child, 'childConfirmers').mockResolvedValue([actorId, 'other']);
    await expect(service.adminDecide(actor, requestId, { decision: 'APPROVE' })).rejects.toMatchObject({ response: { errorCode: 'SECOND_REVIEWER_MUST_DIFFER' } });
    expect(grant).not.toHaveBeenCalled();
  });
  it('explains why a sole admin cannot approve a child', async () => {
    const { service } = setup(true);
    jest.spyOn(child, 'childConfirmers').mockResolvedValue([actorId]);
    await expect(service.adminDecide(actor, requestId, { decision: 'APPROVE' })).rejects.toMatchObject({ response: { errorCode: 'CHILD_REVIEW_REQUIRED', reason: 'NO_OTHER_CONFIRMING_ACCOUNT' } });
  });
  it('shared undo restores WAITING, ends sessions and tells the applicant', async () => {
    const row = { id: requestId, family_id: requestId, claim_id: applicantId, account_id: applicantId,
      person_id: requestId, created_persons: [], open: true };
    const claim = { id: applicantId, status: 'APPROVED' };
    const query = jest.fn(async (sql: string) => ({ rows: sql.includes('FROM sole_admin_decisions') ? [row]
      : sql.includes('SELECT * FROM profile_claims') ? [claim]
      : sql.includes('UPDATE family_code_join_requests') ? [{ id: requestId, code_id: requestId, change_request_id: null }] : [] }));
    const db = { transaction: async (run: (tx: PoolClient) => Promise<unknown>) => run({ query } as unknown as PoolClient) };
    const audit = { recordAuditIntent: jest.fn() };
    const undo = jest.fn();
    const service = Object.assign(Object.create(AloneDecisionsService.prototype) as object, { db, claims: { undoApprovedJoin: undo }, audit }) as unknown as AloneDecisionsService;
    jest.spyOn(branch, 'anyPrivateBranch').mockResolvedValue(false);
    jest.spyOn(branch, 'branchHidden').mockResolvedValue({ persons: [], accounts: [] });
    jest.spyOn(second, 'runsFamily').mockResolvedValue(true);
    const end = jest.spyOn(sessions, 'endSessions').mockResolvedValue();
    await service.undo(actor, requestId);
    expect(undo).toHaveBeenCalledTimes(1);
    expect(query).toHaveBeenCalledWith(
      expect.stringContaining('UPDATE family_code_uses SET ended_at = NULL, account_person_id = NULL'),
      [requestId, applicantId]);
    expect(query.mock.calls.some(([sql]) => sql.includes("SET status = 'WAITING'") && sql.includes('first_approval_by = NULL'))).toBe(true);
    expect(end).toHaveBeenCalledWith(expect.anything(), applicantId);
    expect(audit.recordAuditIntent).toHaveBeenCalledWith(expect.objectContaining({ action: 'FAMILY_CODE_JOIN_UNDONE',
      newValue: expect.objectContaining({ recipientIds: [applicantId] }) }), expect.anything());
  });
});
