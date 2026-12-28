import { Role } from '@kashyap/contracts';
import { readFamilyContext } from '../src/modules/auth/family-context';
import { DatabaseService } from '../src/database/database.service';
import { loadAppConfig } from '../src/platform/config/app-config';
import { capabilities } from '../src/modules/capabilities/capabilities';
const A = '10000000-0000-4000-8000-000000000001';
const B = '10000000-0000-4000-8000-000000000002';
describe('Several families R1–R3 (fictional places)', () => {
  const rows = [
    { id: 'membership-a', family_id: A, person_id: 'fictional-person-a', role: 'OWNER', pinned: true, assignments: [] },
    { id: 'membership-b', family_id: B, person_id: 'fictional-person-b', role: 'MEMBER', pinned: false, assignments: [] },
  ];
  const query = jest.fn();
  const db = { query } as unknown as DatabaseService;
  beforeEach(() => query.mockReset().mockResolvedValue({ rows }));
  it('T01: one live read selects B person without changing A or its pin', async () => {
    const result = await readFamilyContext(db, 'fictional-account', { headers: { 'x-family-id': B } });
    expect(result?.personId).toBe('fictional-person-b');
    expect(query).toHaveBeenCalledTimes(1);
    expect(rows[0].pinned).toBe(true);
  });
  it('T02: A owner conveys no B authority; roles are live on the next request', async () => {
    expect((await readFamilyContext(db, 'x', { params: { familyId: A } }))?.roles).toContain(Role.BRANCH_ADMIN);
    expect((await readFamilyContext(db, 'x', { params: { familyId: B } }))?.roles).toEqual([Role.VERIFIED_MEMBER]);
    query.mockResolvedValue({ rows: [{ ...rows[0], role: 'MEMBER' }] });
    expect((await readFamilyContext(db, 'x', { params: { familyId: A } }))?.roles).toEqual([Role.VERIFIED_MEMBER]);
  });
  it('T15: missing scope pins reads, rejects ambiguous writes and uses the only active place after pin ends', async () => {
    expect((await readFamilyContext(db, 'x', { method: 'GET' }))?.familyId).toBe(A);
    await expect(readFamilyContext(db, 'x', { method: 'POST' })).rejects.toThrow();
    query.mockResolvedValue({ rows: [rows[1]] });
    expect((await readFamilyContext(db, 'x', { method: 'GET' }))?.familyId).toBe(B);
    expect((await readFamilyContext(db, 'x', { method: 'POST' }))?.familyId).toBe(B);
  });
  it('T15: route, query, body and header must agree, including malformed duplicates', async () => {
    await expect(readFamilyContext(db, 'x', { params: { familyId: A }, body: { familyId: B } })).rejects.toThrow();
    await expect(readFamilyContext(db, 'x', { headers: { 'x-family-id': [A, A] } })).rejects.toThrow();
    expect(query).not.toHaveBeenCalled();
  });
  it('T12: no active place returns newcomer context even after all old places ended', async () => {
    query.mockResolvedValue({rows:[{id:null,has_history:true}]});
    expect(await readFamilyContext(db, 'fictional-account', {method:'POST'})).toBeUndefined();
    await expect(readFamilyContext(db, 'fictional-account', {headers:{'x-family-id':A}})).rejects.toThrow();
    expect(query).toHaveBeenCalledTimes(2);
  });
  it('T15: switch defaults off and capability stays absent even if requested before completion', () => {
    expect(loadAppConfig({ NODE_ENV: 'test' }).severalFamilies.enabled).toBe(false);
    expect(loadAppConfig({ NODE_ENV: 'test', FAMILY_SEVERAL_ENABLED: 'true' }).severalFamilies.enabled).toBe(true);
    expect(() => loadAppConfig({ NODE_ENV: 'test', FAMILY_SEVERAL_ENABLED: 'yes' })).toThrow('FAMILY_SEVERAL_ENABLED');
    expect(capabilities({ FAMILY_SEVERAL_ENABLED: 'true' })).not.toHaveProperty('severalFamilies');
  });
});
