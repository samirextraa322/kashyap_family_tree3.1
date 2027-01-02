import { BadRequestException, ConflictException, ForbiddenException, NotFoundException } from '@nestjs/common';
import { Role } from '@kashyap/contracts';
import type { DatabaseService } from '../src/database/database.service';
import type { AuditOutboxRepository } from '../src/database/repositories/audit-outbox.repository';
import type { AuthenticatedUser } from '../src/modules/auth';
import { ContentReportsService } from '../src/modules/calendar/content-reports.service';

const EVENT_ID = '11111111-1111-4111-8111-111111111111';
const PHOTO_ID = '22222222-2222-4222-8222-222222222222';
const REPORT_ID = '33333333-3333-4333-8333-333333333333';
const USER: AuthenticatedUser = {
  id: '44444444-4444-4444-8444-444444444444',
  phoneNumber: '+9779800000001',
  roles: [Role.VERIFIED_MEMBER],
  roleAssignments: [{ role: Role.VERIFIED_MEMBER, branchId: null }],
  branchIds: [],
  sessionId: 'sess-1',
};
const ADMIN: AuthenticatedUser = {
  id: '55555555-5555-4555-8555-555555555555',
  phoneNumber: '+9779800000002',
  roles: [Role.SUPER_ADMIN],
  roleAssignments: [{ role: Role.SUPER_ADMIN, branchId: null }],
  branchIds: [],
  sessionId: 'sess-2',
};

describe('ContentReportsService (PLAY-READY)', () => {
  const makeService = (clientQuery: jest.Mock, dbQuery: jest.Mock = jest.fn()) => {
    const client = { query: clientQuery };
    const db = {
      query: dbQuery,
      transaction: jest.fn(async (fn: (c: typeof client) => Promise<unknown>) => fn(client)),
    } as unknown as DatabaseService;
    const audit = { recordAuditIntent: jest.fn(async () => undefined) } as unknown as AuditOutboxRepository;
    return { service: new ContentReportsService(db, audit), audit };
  };

  it('rejects hidden events with 404 without revealing existence', async () => {
    const query = jest.fn().mockResolvedValueOnce({ rows: [] });
    const { service } = makeService(query);
    await expect(service.reportEvent(EVENT_ID, USER, { reason: 'Wrong event details' })).rejects.toBeInstanceOf(NotFoundException);
    expect(query).toHaveBeenCalledTimes(1);
  });

  it('rejects short reasons before hitting the database', async () => {
    const query = jest.fn();
    const { service } = makeService(query);
    await expect(service.reportEvent(EVENT_ID, USER, { reason: 'bad' })).rejects.toBeInstanceOf(BadRequestException);
    expect(query).not.toHaveBeenCalled();
  });

  it('prevents duplicate open reports from the same member', async () => {
    const query = jest.fn()
      .mockResolvedValueOnce({ rows: [{ id: EVENT_ID }] })
      .mockResolvedValueOnce({ rows: [{ id: REPORT_ID }] });
    const { service } = makeService(query);
    await expect(service.reportEvent(EVENT_ID, USER, { reason: 'Harassment in description' })).rejects.toBeInstanceOf(ConflictException);
  });

  it('creates an open event photo report and records an audit intent', async () => {
    const query = jest.fn()
      .mockResolvedValueOnce({ rows: [{ id: EVENT_ID }] })
      .mockResolvedValueOnce({ rows: [{ id: PHOTO_ID }] })
      .mockResolvedValueOnce({ rows: [] })
      .mockResolvedValueOnce({ rows: [] }) // report quota lock
      .mockResolvedValueOnce({ rows: [{ n: 0 }] }) // reports in the last hour
      .mockResolvedValueOnce({ rows: [{ id: REPORT_ID }] });
    const { service, audit } = makeService(query);
    const result = await service.reportEventPhoto(EVENT_ID, PHOTO_ID, USER, { reason: 'Unwanted photo uploaded' });
    expect(result).toEqual({ id: REPORT_ID, status: 'OPEN' });
    expect(audit.recordAuditIntent).toHaveBeenCalledWith(
      expect.objectContaining({ action: 'CONTENT_REPORT_CREATED', entityId: PHOTO_ID }),
      expect.anything(),
    );
  });

  it('forbids regular members from listing or resolving reports', async () => {
    const { service } = makeService(jest.fn());
    await expect(service.listReports(USER)).rejects.toBeInstanceOf(ForbiddenException);
    await expect(service.resolveReport(REPORT_ID, USER, { decision: 'DISMISSED' })).rejects.toBeInstanceOf(ForbiddenException);
  });

  it('removes the reported photo when an admin marks an EVENT_PHOTO report ACTIONED', async () => {
    const query = jest.fn()
      .mockResolvedValueOnce({ rows: [{ found: false }] }) // TRIPS-103: is any branch private?
      .mockResolvedValueOnce({
        rows: [{ id: REPORT_ID, target_type: 'EVENT_PHOTO', target_id: PHOTO_ID, event_id: EVENT_ID, branch_id: null, status: 'OPEN' }],
      })
      .mockResolvedValueOnce({ rows: [] })
      .mockResolvedValueOnce({ rows: [] });
    const { service, audit } = makeService(query);
    const res = await service.resolveReport(REPORT_ID, ADMIN, { decision: 'ACTIONED' });
    expect(res).toEqual({ id: REPORT_ID, status: 'ACTIONED' });
    expect(query.mock.calls[2][0]).toContain('UPDATE calendar_event_photos');
    expect(audit.recordAuditIntent).toHaveBeenCalledWith(
      expect.objectContaining({ action: 'CONTENT_REPORT_RESOLVED', newValue: { reportId: REPORT_ID, decision: 'ACTIONED', targetType: 'EVENT_PHOTO' } }),
      expect.anything(),
    );
  });
});
