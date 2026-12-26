import { Role } from '@kashyap/contracts';
import { CalendarService } from '../src/modules/calendar/calendar.service';
import { ContentReportsService } from '../src/modules/calendar/content-reports.service';
import { familyFixture, FamilyFixture } from './helpers/family-fixture';

// SECURITY-31 M1, M2: private events and reports about events. Fictional people only.
describe('SECURITY-31 events and reports (PostgreSQL)', () => {
  let f: FamilyFixture;
  let calendar: CalendarService;
  let reports: ContentReportsService;

  beforeAll(async () => {
    f = await familyFixture('security_31_calendar');
    calendar = f.moduleRef.get(CalendarService, { strict: false });
    reports = f.moduleRef.get(ContentReportsService, { strict: false });
  }, 120000);
  afterAll(async () => { delete process.env.REPORT_QUOTA_PER_HOUR; if (f) await f.close(); });

  const actor = async (role: Role) => {
    const id = await f.account(null, role);
    return { id, roles: [role], roleAssignments: [{ role, branchId: f.branchId }], branchIds: [f.branchId], phoneNumber: '', sessionId: '' } as never as
      Parameters<ContentReportsService['listReports']>[0];
  };
  const event = async (hostId: string, scope: string) =>
    (await f.db.query(
      `INSERT INTO calendar_events (title, event_type, date_bs, date_ad, starts_at, host_user_id, branch_id, audience_scope)
       VALUES ('Fictional gathering', 'GENERAL_EVENT', '2083-09-20', CURRENT_DATE + 20, NOW() + INTERVAL '20 days', $1, $2, $3) RETURNING id`,
      [hostId, f.branchId, scope],
    )).rows[0].id as string;
  const state = async (id: string) =>
    (await f.db.query('SELECT lifecycle_state, version FROM calendar_events WHERE id = $1', [id])).rows[0];

  it('M2: a branch admin cannot change, read or cancel a private event they are not invited to', async () => {
    const host = await actor(Role.VERIFIED_MEMBER);
    const admin = await actor(Role.BRANCH_ADMIN);
    for (const scope of ['PRIVATE', 'INVITED_ONLY']) {
      const id = await event(host.id, scope);
      await expect(calendar.cancelEvent(id, admin, { version: 1 })).rejects.toMatchObject({ status: 404 });
      await expect(calendar.updateEvent(id, admin, { title: 'Changed', version: 1 } as never)).rejects.toMatchObject({ status: 404 });
      await expect(calendar.changeGuests(id, admin, { removePersonIds: [host.id] } as never)).rejects.toMatchObject({ status: 404 });
      expect(await state(id)).toEqual({ lifecycle_state: 'ACTIVE', version: 1 });
      await calendar.cancelEvent(id, host, { version: 1 });
      expect((await state(id)).lifecycle_state).toBe('CANCELLED');
    }
    const open = await event(host.id, 'COMMUNITY');
    await calendar.cancelEvent(open, admin, { version: 1 });
    expect((await state(open)).lifecycle_state).toBe('CANCELLED');
  });

  it('M1: nobody decides a report about their own event, or one they sent; another admin can', async () => {
    const hostAdmin = await actor(Role.BRANCH_ADMIN);
    const member = await actor(Role.VERIFIED_MEMBER);
    const other = await actor(Role.BRANCH_ADMIN);
    const id = await event(hostAdmin.id, 'COMMUNITY');
    const report = await reports.reportEvent(id, member, { reason: 'Fictional complaint' });
    for (const decision of ['DISMISSED', 'ACTIONED']) {
      await expect(reports.resolveReport(report.id, hostAdmin, { decision }))
        .rejects.toMatchObject({ status: 403, response: { errorCode: 'OWN_CONTENT' } });
    }
    expect((await reports.listReports(other)).items.map((r) => r.id)).toContain(report.id);

    const own = await reports.reportEvent(id, other, { reason: 'Fictional own complaint' });
    await expect(reports.resolveReport(own.id, other, { decision: 'ACTIONED' }))
      .rejects.toMatchObject({ status: 403, response: { errorCode: 'OWN_REPORT' } });
    await expect(reports.resolveReport(report.id, other, { decision: 'DISMISSED' })).resolves.toMatchObject({ status: 'DISMISSED' });
  });

  it('M1: event reports count against the hourly report limit', async () => {
    const host = await actor(Role.VERIFIED_MEMBER);
    const member = await actor(Role.VERIFIED_MEMBER);
    process.env.REPORT_QUOTA_PER_HOUR = '1';
    await reports.reportEvent(await event(host.id, 'COMMUNITY'), member, { reason: 'Fictional complaint' });
    await expect(reports.reportEvent(await event(host.id, 'COMMUNITY'), member, { reason: 'Fictional complaint' }))
      .rejects.toMatchObject({ status: 429 });
    delete process.env.REPORT_QUOTA_PER_HOUR;
  });
});
