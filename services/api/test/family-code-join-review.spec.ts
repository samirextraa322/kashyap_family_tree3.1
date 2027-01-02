import * as branchWall from '../src/database/repositories/branch-wall';
import { wallRequest } from '../src/modules/auth/family-wall';
import * as access from '../src/modules/family-code-join/family-code-join-access';
import * as claims from '../src/modules/claims';
import { FamilyCodeJoinService } from '../src/modules/family-code-join';
import type { AuthenticatedUser } from '../src/modules/auth';
import type { UserRepository } from '../src/database/repositories/user.repository';
import { Role } from '@kashyap/contracts';
import type { DatabaseService } from '../src/database/database.service';
import type { PoolClient } from 'pg';
import { isHalfApprovedRouteAllowed, isPureHalfApprovedAccount } from '../src/modules/auth';
import { activeFamilyAdmins } from '../src/modules/family-code-join/family-code-join-access';
import { cleanRequiredName, cleanOptionalText } from '../src/modules/family-code-join/family-code-join.policy';

describe('CODE-50 security regressions', () => {
  const previous = process.env.FAMILY_CODE_JOIN_ENABLED;
  beforeAll(() => { process.env.FAMILY_CODE_JOIN_ENABLED = 'true'; });
  afterAll(() => {
    if (previous === undefined) delete process.env.FAMILY_CODE_JOIN_ENABLED;
    else process.env.FAMILY_CODE_JOIN_ENABLED = previous;
  });

  it('keeps ended code users behind the wall after a fresh login', async () => {
    const query = jest.fn(async (sql: string) => ({ rows: [{
      restricted: !sql.includes("r.status = 'WAITING'") && !sql.includes('c.revoked_at IS NULL'), member: false,
    }] }));
    expect(await isPureHalfApprovedAccount({ query } as unknown as DatabaseService, 'account', null, [Role.REGISTERED_USER])).toBe(true);
  });

  it('keeps join history restricted when the feature switch is disabled', async () => {
    process.env.FAMILY_CODE_JOIN_ENABLED = 'false';
    try {
      const query = jest.fn(async () => ({ rows: [{ restricted: true, member: false }] }));
      expect(await isPureHalfApprovedAccount({ query } as unknown as DatabaseService, 'account', null, [Role.REGISTERED_USER])).toBe(true);
    } finally { process.env.FAMILY_CODE_JOIN_ENABLED = 'true'; }
  });

  it('fails closed for method/path variants and ignores queries for permitted reads', () => {
    for (const method of ['HEAD', 'OPTIONS', 'PUT', 'DELETE']) {
      expect(isHalfApprovedRouteAllowed(method, '/family-code-join/tree')).toBe(false);
    }
    for (const path of ['/genealogy//search', '/genealogy%2fsearch', '/GENEALOGY/search', '/family-code-join/tree/../admin', '/family-code-join/requests/%2f/admin']) {
      expect(isHalfApprovedRouteAllowed('GET', path)).toBe(false);
    }
    expect(isHalfApprovedRouteAllowed('GET', '/family-code-join/tree/?familyId=fake')).toBe(true);
  });

  it('lets the dedicated requester service validate Family B without pre-swapping its ids', async () => {
    const query = jest.fn(async () => { throw new Error('Global member wall must defer to the dedicated code-use checks'); });
    await expect(wallRequest({ query } as unknown as DatabaseService, 'account', {
      method: 'GET', route: { path: '/family-code-join/requests/:id/posts/:postId' },
      params: { id: '11111111-1111-4111-8111-111111111111', postId: '22222222-2222-4222-8222-222222222222' },
    })).resolves.toBeUndefined();
    expect(query).not.toHaveBeenCalled();
  });

  it('limits family branch reviewers to verified membership of the target branch', async () => {
    const query = jest.fn(async (sql: string) => {
      if (sql.startsWith('SELECT branch_id')) return { rows: [{ branch_id: null }] };
      if (sql.includes('SELECT DISTINCT a.account_id')) {
        expect(sql).toContain('bmembers');
        expect(sql).toContain('m.person_id = $2');
        expect(sql).not.toContain('OR b.is_private = FALSE');
      }
      return { rows: [] };
    });
    expect(await activeFamilyAdmins({ query } as unknown as PoolClient, 'family', { targetPersonId: 'person' })).toEqual([]);
  });

  it.each(['Name\u0000Fake', 'Name\u001bFake', 'Name\u202eFake', 'https://fake.example', 'www.fake.example', '<b>Fake</b>'])('rejects unsafe public waiting names: %s', (name) => {
    expect(() => cleanRequiredName(name)).toThrow();
  });

  it('rejects control characters in review notes', () => {
    expect(() => cleanOptionalText('Fake\u0000note', 300)).toThrow();
  });
  it.each(['revoked', 'minor account', 'minor target'])('refuses %s before any membership grant', async (scenario) => {
    const accountId = '11111111-1111-4111-8111-111111111111';
    const requestId = '22222222-2222-4222-8222-222222222222';
    const familyId = '33333333-3333-4333-8333-333333333333';
    const req = { id: requestId, account_id: accountId, family_id: familyId, status: 'WAITING', kind: 'CLAIM_EXISTING', target_person_id: accountId };
    const query = jest.fn(async (sql: string) => {
      if (sql.includes('SELECT family_id FROM family_code_join_requests')) return { rows: [{ family_id: familyId }] };
      if (sql.includes('SELECT * FROM family_code_join_requests')) return { rows: [req] };
      if (sql.includes(' AS minor FROM user_accounts')) return { rows: [{ minor: scenario === 'minor account' }] };
      return { rows: [] };
    });
    const tx = { query } as unknown as PoolClient;
    const db = { transaction: async (run: (client: PoolClient) => Promise<unknown>) => run(tx) };
    const service = Object.assign(Object.create(FamilyCodeJoinService.prototype) as object, { db, links: { acquireGraphMutationLock: jest.fn() } }) as unknown as FamilyCodeJoinService;
    const grant = jest.spyOn(claims, 'joinAccountToPerson').mockRejectedValue(new Error('Unexpected membership grant'));
    jest.spyOn(access, 'assertAccountActive').mockResolvedValue({ id: accountId, person_id: null });
    jest.spyOn(access, 'canAdministerJoinRequest').mockResolvedValue(true);
    jest.spyOn(access, 'findActiveCodeUse').mockResolvedValue(scenario === 'revoked' ? null : {
      code_id: accountId, family_id: familyId, issuer_account_id: accountId, issuer_person_id: accountId, issuer_first_name: 'Fictional',
    });
    jest.spyOn(claims, 'lockAccountAndPerson').mockResolvedValue({
      user: { id: accountId, is_active: true, is_suspended: false, deleted_at: null, person_id: null } as import('../src/modules/claims/person-join').JoiningAccount,
      person: { id: accountId, family_id: familyId, branch_id: accountId, living_status: 'LIVING', is_archived: false,
        is_claimed: false, claimed_user_id: null, is_minor_protected: scenario === 'minor target', birth_date_ad_text: '1990-01-01', birth_date_bs: null, birth_year_bs: null } as import('../src/modules/claims/person-join').JoiningPerson,
    });
    try {
      await expect(service.adminDecide({ id: accountId } as AuthenticatedUser, requestId, { decision: 'APPROVE' }))
        .rejects.toMatchObject({ response: expect.objectContaining({ errorCode: scenario === 'revoked' ? 'JOIN_REQUEST_NOT_FOUND' : 'CHILD_REVIEW_REQUIRED' }) });
      expect(grant).not.toHaveBeenCalled();
    } finally { jest.restoreAllMocks(); }
  });

  it.each(['true', 'false'])('blocks an alternate join before any write with switch=%s', async (flag) => {
    process.env.FAMILY_CODE_JOIN_ENABLED = flag;
    const query = jest.fn(async (sql: string) => ({ rows: sql.includes('SELECT r.id FROM family_code_join_requests') ? [{ id: 'pending' }] : [] }));
    const users = { assignRole: jest.fn() };
    await expect(claims.joinAccountToPerson({ query } as unknown as PoolClient, users as unknown as UserRepository,
      'account', { id: 'person', branch_id: 'branch' }, 'inviter')).rejects.toMatchObject({
      response: expect.objectContaining({ errorCode: 'FAMILY_CODE_REVIEW_REQUIRED' }),
    });
    expect(query.mock.calls.some(([sql]) => /^\s*(UPDATE|INSERT)\b/.test(sql))).toBe(false);
    expect(users.assignRole).not.toHaveBeenCalled();
    process.env.FAMILY_CODE_JOIN_ENABLED = 'true';
  });

  it('uses the same code and branch checks for hidden and nonexistent targets', async () => {
    const personId = '11111111-1111-4111-8111-111111111111';
    const checks: string[] = [];
    let hiddenTarget = false;
    const tx = { query: jest.fn(async (sql: string) => ({ rows: sql.includes('SELECT id, family_id, branch_id') && hiddenTarget
      ? [{ id: personId, family_id: personId, is_archived: false }] : [] })) } as unknown as PoolClient;
    const db = { transaction: async (run: (client: PoolClient) => Promise<unknown>) => run(tx) };
    const service = Object.assign(Object.create(FamilyCodeJoinService.prototype) as object, { db, links: { acquireGraphMutationLock: jest.fn() } }) as unknown as FamilyCodeJoinService;
    jest.spyOn(access, 'assertAccountActive').mockResolvedValue({ id: personId, person_id: null });
    jest.spyOn(access, 'findActiveCodeUse').mockImplementation(async () => {
      checks.push('code');
      return { code_id: personId, family_id: personId, issuer_account_id: personId, issuer_person_id: personId, issuer_first_name: null };
    });
    jest.spyOn(branchWall, 'branchHidden').mockImplementation(async () => { checks.push('branch'); return { persons: [personId], accounts: [] }; });
    try {
      for (const exists of [false, true]) {
        hiddenTarget = exists;
        checks.length = 0;
        await expect(service.submitRequest({ id: personId } as AuthenticatedUser, { kind: 'CLAIM_EXISTING', targetPersonId: personId }))
          .rejects.toMatchObject({ response: expect.objectContaining({ errorCode: 'PERSON_NOT_FOUND' }) });
        expect(checks).toEqual(['code', 'branch']);
      }
    } finally { jest.restoreAllMocks(); }
  });

});
