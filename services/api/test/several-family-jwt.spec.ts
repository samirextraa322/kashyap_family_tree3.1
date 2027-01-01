import { Role } from '@kashyap/contracts';
import { JwtStrategy, JwtPayload } from '../src/modules/auth/guards/jwt.strategy';
import { loadAppConfig } from '../src/platform/config/app-config';
jest.mock('../src/modules/auth/family-wall', () => ({ wallRequest: jest.fn() }));
jest.mock('../src/modules/auth/half-approved-wall', () => ({ enforceHalfApprovedWall: jest.fn() }));
jest.mock('../src/database/repositories/branch-wall', () => ({ anyPrivateBranch: jest.fn().mockResolvedValue(false) }));
const A = '20000000-0000-4000-8000-000000000001';
const B = '20000000-0000-4000-8000-000000000002';
describe('R3 JWT contract adapter', () => {
  const query = jest.fn();
  const user = { id: 'fictional-account', person_id: 'person-a', is_active: true, phone_number: '' };
  const mfaEnforce = jest.fn().mockResolvedValue(undefined);
  const records: Array<{role:Role;branch_id:string|null;family_id:string|null}> = [{ role: Role.BRANCH_ADMIN, branch_id: 'branch-a', family_id: A }];
  const payload = { sub: user.id, sid: 'fictional-session', tokenType: 'access' } as JwtPayload;
  const strategy = (enabled: boolean) => {
    const config = loadAppConfig({ NODE_ENV: 'test', FAMILY_SEVERAL_ENABLED: String(enabled) });
    config.severalFamilies.backfillsReady = true;
    return Reflect.construct(JwtStrategy, [
    { findById: async () => user, getUserRoles: async () => records },
    { findById: async () => ({ id: payload.sid, user_id: user.id, revoked_at: null, expires_at: new Date(Date.now()+60000), authenticated_at: new Date() }) },
    { readFactor: async () => null, enforce: mfaEnforce },
    { query }, config,
  ]) as JwtStrategy;
  };
  beforeEach(() => {
    process.env.JWT_SECRET = 'fictional-test-signing-secret-32-characters';
    mfaEnforce.mockClear();
    query.mockReset().mockImplementation(async () => ({ rows: [{user,session:{id:payload.sid,user_id:user.id,revoked_at:null,expires_at:new Date(Date.now()+60000),authenticated_at:new Date()},roleRecords:records,factor:null,anyPrivate:false,restricted:false,member:true,waiting:false,places: [
      { id: 'a',family_id:A,person_id:'person-a',role:'OWNER',pinned:true,assignments:[] },
      { id: 'b',family_id:B,person_id:'person-b',role:'MEMBER',pinned:false,assignments:[] },
    ] }] }));
  });
  it('T01/T02: adapts person and roles before returning the authenticated actor', async () => {
    const actor = await strategy(true).validate({ method: 'GET',headers:{'x-family-id':B} },payload);
    expect(actor.personId).toBe('person-b');
    expect(actor.roles).toEqual([Role.VERIFIED_MEMBER]);
    expect(actor.branchIds).toEqual([]);
    expect(query).toHaveBeenCalledTimes(1);
  });
  it('T02: B actor never inherits A branch authority from live account rows', async () => {
    const actor = await strategy(true).validate({method:'GET',params:{familyId:B}},payload);
    expect(actor.roles).toEqual([Role.VERIFIED_MEMBER]);
    expect(actor.roleAssignments).toEqual([]);
  });
  it('T02: selecting B cannot bypass account-wide privileged MFA/session checks', async () => {
    records.push({role:Role.SUPER_ADMIN,branch_id:null,family_id:null});
    try {
      const actor = await strategy(true).validate({method:'GET',params:{familyId:B}},payload);
      expect(actor.roles).toEqual([Role.VERIFIED_MEMBER]);
      expect(mfaEnforce.mock.calls[0][2]).toContain(Role.SUPER_ADMIN);
    } finally { records.pop(); }
  });
  it('T15: old app missing scope cannot accidentally write to the legacy place with two places', async () => {
    await expect(strategy(true).validate({ method:'POST' },payload)).rejects.toThrow();
  });
  it('T15: account sessions need no selected family, even after the pin ends', async () => {
    await strategy(true).validate({method:'GET',route:{path:'/auth/sessions'}},payload);
    expect(query).toHaveBeenCalledTimes(1);
  });
  it('T15/performance: disabled adapter returns the exact legacy actor, uses one fresh database statement', async () => {
    expect(await strategy(false).validate({method:'GET',headers:{'x-family-id':B}},payload)).toEqual({
      id:user.id,phoneNumber:'',roles:[Role.BRANCH_ADMIN],branchIds:['branch-a'],
      roleAssignments:[{role:Role.BRANCH_ADMIN,branchId:'branch-a',familyId:A}],sessionId:payload.sid,personId:'person-a',
    });
    expect(query).toHaveBeenCalledTimes(1);
  });
});
