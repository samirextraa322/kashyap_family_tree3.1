import { ProfileExportService, DATA_EXPORT_AUDIT_ACTION } from '../src/modules/profile/profile-export.service';
import { FamilyBranchesService } from '../src/modules/families/branches.service';
import { DatabaseService } from '../src/database/database.service';
import { AuditOutboxRepository } from '../src/database/repositories/audit-outbox.repository';

jest.mock('../src/common/family/request-place', () => ({ familySqlScopeEnabled: () => true }));

describe('COPY-76 account copy', () => {
  it('adds own report text in the several-family answer, with no report targets or reviewer fields', async () => {
    const query = jest.fn(async (sql: string, params: unknown[]) => {
      if (sql.includes('pg_try_advisory')) return { rows: [{ free: true }] };
      if (sql.includes('own_reports')) {
        expect(params).toEqual(['fictional-account', 20001]);
        for (const predicate of ['reporter_id=$1', 'reporter_user_id=$1', 'disputant_user_id=$1', 'reported_by=$1']) expect(sql).toContain(predicate);
        for (const forbidden of ['review_notes', 'resolution_note', 'reviewed_by', 'target_id', 'person_id', 'post_id', 'message_id']) expect(sql).not.toContain(forbidden);
        expect(sql).toContain('report_note');
        return { rows: [{ id: 'fictional-report', kind: 'DUPLICATE', text: 'Fictional own note', status: 'PENDING', createdAt: '2026-01-01' }] };
      }
      return { rows: [] };
    });
    const db = { transaction: (run: (tx: { query: typeof query }) => Promise<unknown>) => run({ query }) };
    const recordAuditIntent = jest.fn();
    const service = new ProfileExportService(db as unknown as DatabaseService, { recordAuditIntent } as unknown as AuditOutboxRepository);
    const result = await service.exportAccount('fictional-account') as unknown as { reports?: unknown };
    expect(result.reports).toEqual([{ id: 'fictional-report', kind: 'DUPLICATE', text: 'Fictional own note', status: 'PENDING', createdAt: '2026-01-01' }]);
    expect(recordAuditIntent).toHaveBeenCalledWith(expect.objectContaining({ action: DATA_EXPORT_AUDIT_ACTION }), expect.anything());
    expect(JSON.stringify(recordAuditIntent.mock.calls)).not.toContain('Fictional own note');
  });
});


describe('COPY-76 creation receipt', () => {
  it('returns the exact change recorded for creation, never a name-matched change', async () => {
    const familyId = '10000000-0000-4000-8000-000000000001';
    const personId = '10000000-0000-4000-8000-000000000002';
    const db = { transaction: (run: (tx: object) => Promise<unknown>) => run({}) };
    const service = new FamilyBranchesService(db as unknown as DatabaseService, {} as AuditOutboxRepository);
    const seam = service as unknown as {
      owner: () => Promise<unknown>; make: () => Promise<unknown>;
      record: () => Promise<void>; detail: () => Promise<unknown>;
    };
    jest.spyOn(seam,'owner').mockResolvedValue({accountId:'fictional-owner',familyId,role:'OWNER'});
    jest.spyOn(seam,'make').mockResolvedValue({branchId:'fictional-branch',changeId:'exact-creation',ids:['fictional-branch']});
    jest.spyOn(seam,'record').mockResolvedValue(undefined);
    jest.spyOn(seam,'detail').mockResolvedValue({branchId:'fictional-branch',familyId});
    await expect(service.create('fictional-owner',familyId,{personId,nameEnglish:'Fictional household'}))
      .resolves.toMatchObject({branchId:'fictional-branch',familyId,changeId:'exact-creation'});
  });
});

describe('COPY-76 waiting applicant writing', () => {
  it('keeps own family-code request text and status without decision-maker fields', async () => {
    const query = jest.fn(async (sql: string, params: unknown[]) => {
      if (sql.includes('pg_try_advisory')) return { rows: [{ free: true }] };
      if (sql.includes('SELECT own.family_id')) return { rows: [{ family_id: 'fictional-family', status: 'REQUESTED', person_id: null }] };
      if (sql.includes('FROM family_code_join_requests WHERE account_id=$1 AND family_id=$2')) {
        expect(params).toEqual(['fictional-waiting', 'fictional-family', 20001]);
        expect(sql).toContain('relation_to_relative AS "relationToRelative"');
        expect(sql).toContain('proposed_name_language AS "proposedNameLanguage"');
        expect(sql).not.toMatch(/decided_by|review|JOIN persons/);
        return { rows: [{ id: 'fictional-request', status: 'WAITING', note: 'Fictional own request note', relationToRelative: 'Fictional own description', proposedNameLanguage: 'en' }] };
      }
      return { rows: [] };
    });
    const db = { transaction: (run: (tx: { query: typeof query }) => Promise<unknown>) => run({ query }) };
    const service = new ProfileExportService(db as unknown as DatabaseService, { recordAuditIntent: jest.fn() } as unknown as AuditOutboxRepository);
    const result = await service.exportAccount('fictional-waiting');
    expect(result.families?.[0]).toMatchObject({ membershipStatus: 'REQUESTED', person: null, familyCodeJoinRequests: [{ id: 'fictional-request', status: 'WAITING', note: 'Fictional own request note', relationToRelative: 'Fictional own description', proposedNameLanguage: 'en' }] });
  });
});
