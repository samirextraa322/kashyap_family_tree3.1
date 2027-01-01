import type { PoolClient } from 'pg';
import { FamilyCodeJoinService } from '../src/modules/family-code-join';
import type { AuthenticatedUser } from '../src/modules/auth';
import * as access from '../src/modules/family-code-join/family-code-join-access';
import * as claims from '../src/modules/claims';

const id = '11111111-1111-4111-8111-111111111111';
const actor = { id: '22222222-2222-4222-8222-222222222222' } as AuthenticatedUser;

describe('REFUSE-73 refusal reversal', () => {
  afterEach(() => jest.restoreAllMocks());
  const setup = (state = 'DECLINED', codeOpen = true, allowed = true, timely = true, other = false) => {
    const req = { id, account_id: id, family_id: id, code_id: id, kind: 'CLAIM_EXISTING',
      target_person_id: id, status: state, undo_until: new Date(), decision_reason: 'Private madeup reason', decided_by: id };
    const query = jest.fn(async (sql: string) => {
      if (sql.includes('SELECT family_id FROM')) return { rows: [{ family_id: id }] };
      if (sql.includes('SELECT * FROM family_code_join_requests')) return { rows: [req] };
      if (sql.includes('timestamptz >')) return { rows: [{ ok: timely }] };
      if (sql.includes('SELECT EXISTS')) return { rows: [{ ok: other }] };
      if (sql.includes('count(*)')) return { rows: [{ count: 0 }] };
      if (sql.includes('UPDATE family_code_uses')) return { rows: [{ code_id: id }], rowCount: 1 };
      return { rows: [] };
    });
    const tx = { query } as unknown as PoolClient;
    const audit = { recordAuditIntent: jest.fn() };
    const service = Object.assign(Object.create(FamilyCodeJoinService.prototype) as object, {
      db: { transaction: async (run: (client: PoolClient) => Promise<unknown>) => run(tx) }, audit,
      loadRequestDto: async () => ({ status: 'WAITING' }),
    }) as unknown as FamilyCodeJoinService;
    jest.spyOn(access, 'assertAccountActive').mockResolvedValue({ id, person_id: null });
    jest.spyOn(access, 'canAdministerJoinRequest').mockResolvedValue(allowed);
    jest.spyOn(access, 'findActiveCodeUse').mockResolvedValue(codeOpen ? {
      code_id: id, family_id: id, issuer_account_id: id, issuer_person_id: id, issuer_first_name: null,
    } : null);
    jest.spyOn(claims, 'lockAccountAndPerson').mockResolvedValue({
      user: { id, is_active: true, is_suspended: false, deleted_at: null, person_id: null,
        is_phone_verified: false, phone_number: null, unlinked_profile: null, min_age_attested_at: null, created_at: new Date() },
      person: { id, family_id: id, branch_id: id, is_archived: false, is_claimed: false, claimed_user_id: null,
        living_status: 'LIVING', is_minor_protected: false, birth_date_ad_text: '1990-01-01', birth_date_bs: null, birth_year_bs: null },
    });
    return { service, query, audit };
  };

  it('returns to waiting, forgets both answers and emits a truthful notice without reason text', async () => {
    const { service, query, audit } = setup();
    await expect(service.adminUndoDecline(actor, id)).resolves.toEqual({ status: 'WAITING' });
    const update = query.mock.calls.map(([sql]) => sql).find((sql) => sql.includes("SET status = 'WAITING'"));
    for (const field of ['decided_by', 'decided_at', 'ended_at', 'undo_until', 'decision_reason', 'first_approval_by', 'first_approval_at', 'first_approval_key', 'first_approval_target_person_id', 'first_approval_relative_person_id', 'first_approval_details']) expect(update).toContain(`${field} = NULL`);
    expect(audit.recordAuditIntent).toHaveBeenCalledWith(expect.objectContaining({
      action: 'FAMILY_CODE_JOIN_DECLINE_UNDO_AUDIT', actorId: actor.id,
      oldValue: { status: 'DECLINED', decidedBy: id, hadReason: true },
      newValue: { status: 'WAITING', undoneBy: actor.id, hadReason: true },
    }), expect.anything());
    expect(audit.recordAuditIntent).toHaveBeenCalledWith(expect.objectContaining({
      action: 'FAMILY_CODE_JOIN_DECLINE_UNDONE', newValue: { recipientIds: [id] },
    }), expect.anything());
    expect(JSON.stringify(audit.recordAuditIntent.mock.calls)).not.toContain('Private madeup reason');
    expect(query.mock.calls.map(([sql]) => sql).join(' ')).not.toMatch(/user_sessions|refresh_tokens|INSERT INTO family_memberships/);
  });

  it.each([
    ['REQUEST_NOT_DECLINED', 'WAITING', true, true, true, false],
    ['UNDO_EXPIRED', 'DECLINED', true, true, false, false],
    ['CODE_CLOSED', 'DECLINED', false, true, true, false],
    ['JOIN_REQUEST_NOT_FOUND', 'DECLINED', true, false, true, false],
    ['HAS_OTHER_REQUEST', 'DECLINED', true, true, true, true],
  ] as const)('fails closed: %s', async (errorCode, state, codeOpen, allowed, timely, other) => {
    const { service, query, audit } = setup(state, codeOpen, allowed, timely, other);
    await expect(service.adminUndoDecline(actor, id)).rejects.toMatchObject({ response: { errorCode } });
    expect(query.mock.calls.some(([sql]) => sql.includes("SET status = 'WAITING'"))).toBe(false);
    expect(audit.recordAuditIntent).not.toHaveBeenCalled();
  });
  it('refuses a place joined by somebody else', async () => {
    const { service } = setup();
    const locked = await claims.lockAccountAndPerson({} as PoolClient, id, id);
    jest.spyOn(claims, 'lockAccountAndPerson').mockResolvedValue({
      ...locked, person: locked.person ? { ...locked.person, is_claimed: true, claimed_user_id: actor.id } : undefined,
    });
    await expect(service.adminUndoDecline(actor, id)).rejects.toMatchObject({ response: { errorCode: 'PLACE_TAKEN' } });
  });

  it.each([0, 2])('reminder counts %i admins whose notice intent was written', async (count) => {
    const query = jest.fn(async () => ({ rows: [] }));
    const audit = { recordAuditIntent: jest.fn() };
    const service = Object.assign(Object.create(FamilyCodeJoinService.prototype) as object, {
      db: { transaction: async (run: (tx: PoolClient) => Promise<unknown>) => run({ query } as unknown as PoolClient) },
      audit, requireActiveWaitingRequest: async () => ({ id, family_id: id, account_id: id,
        kind: 'CLAIM_EXISTING', target_person_id: id, last_manual_reminder_at: null }),
    }) as unknown as FamilyCodeJoinService;
    jest.spyOn(access, 'activeFamilyAdmins').mockResolvedValue(Array.from({ length: count }, (_, n) => `admin-${n}`));
    await expect(service.remindAdmin(actor, id)).resolves.toEqual({ reminded: true, adminsTold: count });
    expect(audit.recordAuditIntent).toHaveBeenCalledTimes(count ? 1 : 0);
  });

});
