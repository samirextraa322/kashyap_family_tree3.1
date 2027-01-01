import 'reflect-metadata';
import { ExecutionContext } from '@nestjs/common';
import { Role, SpouseStatus, Gender, LivingStatus } from '@kashyap/contracts';
import { GenealogyController } from '../src/modules/genealogy/genealogy.controller';
import { GenealogyService } from '../src/modules/genealogy/genealogy.service';
import { BranchGuard } from '../src/modules/auth/guards/branch.guard';
import { PersonRepository } from '../src/database/repositories/person.repository';
import { PrivacyEngineService } from '../src/modules/genealogy/privacy/privacy-engine.service';

const actor = { id: 'fictional-admin', roles: [Role.CENTRAL_ADMIN] };
function fixture() {
  const row = { is_archived: true, archive_reason: 'Fictional mistake', version: 4, branch_id: 'fictional-branch', is_claimed: false, claimed_user_id: null, privacy_redacted_at: null };
  let unsafe = false;
  const order: string[] = [];
  const query = jest.fn(async (sql: string) => {
    order.push(sql);
    if (sql.startsWith('SELECT p.*')) return { rows: [row] };
    if (sql.startsWith('SELECT ARRAY(SELECT a.id FROM user_accounts')) return { rows: [{ owners: [], removal: unsafe }] };
    if (sql.startsWith('SELECT marriage_date_bs')) return { rows: [{ marriage_date_bs: '2050-01-01' }] };
    if (sql.startsWith('SELECT status')) return { rows: [{ status: 'CURRENT', marriage_date_bs: '2050-01-01' }] };
    return { rows: [] };
  });
  const client = { query };
  const recordAuditIntent = jest.fn();
  const addSpouseLink = jest.fn(async () => { order.push('write spouse'); });
  const archivePerson = jest.fn();
  const service = Object.create(GenealogyService.prototype) as GenealogyService;
  Object.assign(service, { isTestFixtureMode: false, db: { transaction: (fn: (tx: typeof client) => Promise<void>) => fn(client) },
    linkRepo: { acquireGraphMutationLock: async () => { order.push('graph lock'); }, addSpouseLink },
    personRepo: { findById: async () => row, archivePerson }, auditOutboxRepo: { recordAuditIntent },
    privacyEngine: { isAuthorizedAdmin: () => true } });
  return { service, row, query, recordAuditIntent, order, archivePerson, unsafe: () => { unsafe = true; } };
}

describe('UNDO-86 archive and restore safeguards', () => {
  it('UNDO-86-01 couples audit the actual old status and retained BS date under the graph lock', async () => {
    const f = fixture();
    await f.service.addSpouseLink('fictional-a', 'fictional-b', SpouseStatus.DIVORCED, undefined, actor);
    expect(f.order[0]).toBe('graph lock');
    expect(f.order.findIndex(sql => sql.startsWith('SELECT status'))).toBeLessThan(f.order.indexOf('write spouse'));
    expect(f.recordAuditIntent).toHaveBeenCalledWith(expect.objectContaining({
      oldValue: { personId: 'fictional-a', spouseId: 'fictional-b', status: 'CURRENT', marriageDateBs: '2050-01-01' },
      newValue: { personId: 'fictional-a', spouseId: 'fictional-b', status: 'DIVORCED', marriageDateBs: '2050-01-01' },
    }), expect.anything());
  });
  it('UNDO-86-02 archive locks and refuses a second archive without a write or audit', async () => {
    const f = fixture();
    await expect(f.service.archivePerson('fictional-person', { reason: 'Fictional reason' }, actor)).rejects.toThrow('already archived');
    expect(f.query).toHaveBeenCalledWith(expect.stringContaining('FOR UPDATE OF p'), ['fictional-person', actor.id]);
    expect(f.archivePerson).not.toHaveBeenCalled();
    expect(f.recordAuditIntent).not.toHaveBeenCalled();
  });
  it('UNDO-86-03 restores, versions, audits and queues ceremony checks in the same transaction', async () => {
    const f = fixture();
    await f.service.restorePerson('fictional-person', { reason: 'Fictional correction' }, actor);
    expect(f.order[0]).toBe('graph lock');
    expect(f.query).toHaveBeenCalledWith(expect.stringContaining('version = version + 1'), ['fictional-person']);
    expect(f.query).toHaveBeenCalledWith(expect.stringContaining('calendar_audience_reresolve_jobs'), ['fictional-person']);
    expect(f.recordAuditIntent).toHaveBeenCalledWith(expect.objectContaining({ action: 'GENEALOGY_RESTORE_PERSON',
      oldValue: { is_archived: true, archive_reason: 'Fictional mistake', version: 4 },
      newValue: { is_archived: false, archive_reason: null, version: 5, reason: 'Fictional correction' },
    }), expect.anything());
  });
  it.each(['active', 'merged', 'erased', 'claimed by nobody', 'erase request'] as const)('UNDO-86-04 refuses %s before writing', async kind => {
    const f = fixture();
    if (kind === 'active') f.row.is_archived = false;
    if (kind === 'merged') f.row.archive_reason = 'MERGED_INTO:fictional-canonical';
    if (kind === 'erased') Object.assign(f.row, { privacy_redacted_at: new Date() });
    if (kind === 'claimed by nobody') f.row.is_claimed = true;
    if (kind === 'erase request') f.unsafe();
    await expect(f.service.restorePerson('fictional-person', { reason: 'Fictional correction' }, actor)).rejects.toThrow();
    expect(f.query.mock.calls.some(([sql]) => sql.startsWith('UPDATE persons'))).toBe(false);
    expect(f.recordAuditIntent).not.toHaveBeenCalled();
  });
  it('UNDO-86-05 requires a reason and enforces restore roles inside the service', async () => {
    const f = fixture();
    await expect(f.service.restorePerson('fictional-person', { reason: ' ' }, actor)).rejects.toThrow();
    await expect(f.service.restorePerson('fictional-person', { reason: 'Fictional reason' }, { ...actor, roles: [Role.BRANCH_ADMIN] })).rejects.toThrow();
    expect(f.query).not.toHaveBeenCalled();
  });
  it('UNDO-86-06 restore has the archive role and guard metadata; central admins can reach archived rows', async () => {
    const restore = GenealogyController.prototype.restorePerson;
    expect(Reflect.getMetadata('roles', restore)).toEqual([Role.SUPER_ADMIN, Role.CENTRAL_ADMIN]);
    expect(Reflect.getMetadata('__guards__', restore)).toEqual(Reflect.getMetadata('__guards__', GenealogyController.prototype.archivePerson));
    const findById = jest.fn().mockResolvedValue({ branch_id: 'fictional-branch' });
    const guard = new BranchGuard({ findById } as unknown as PersonRepository);
    for (const handler of [restore, GenealogyController.prototype.archivePerson]) {
      const context = { getHandler: () => handler, switchToHttp: () => ({ getRequest: () => ({ params: { id: 'fictional-person' }, user: actor }) }) } as unknown as ExecutionContext;
      await expect(guard.canActivate(context)).resolves.toBe(true);
      expect(findById).toHaveBeenLastCalledWith('fictional-person', true);
    }
    const ordinary = { getHandler: () => GenealogyController.prototype.updatePerson, switchToHttp: () => ({ getRequest: () => ({ params: { id: 'fictional-person' }, user: actor }) }) } as unknown as ExecutionContext;
    await guard.canActivate(ordinary);
    expect(findById).toHaveBeenLastCalledWith('fictional-person');
  });
  it('UNDO-86-07 administrative search keeps the Archived label in its projection', () => {
    const service = new PrivacyEngineService();
    const item = { id: 'fictional-person', primaryNameNepali: 'Fictional Person', primaryNameEnglish: 'Fictional Person', gender: Gender.UNKNOWN,
      livingStatus: LivingStatus.UNKNOWN, generation: 1, branchId: 'fictional-branch', branchName: 'Fictional Branch', isClaimed: false, isArchived: true, version: 1 };
    expect(service.filterSearchItem(item, { roles: [Role.CENTRAL_ADMIN] }).isArchived).toBe(true);
    expect(service.filterSearchItem(item, { roles: [Role.VERIFIED_MEMBER] }).isArchived).toBeUndefined();
  });
});
