import { MODULE_METADATA, PATH_METADATA } from '@nestjs/common/constants';
import { Role } from '@kashyap/contracts';
import { DatabaseService } from '../src/database/database.service';
import { AuthenticatedUser } from '../src/modules/auth';
import { CommunityModule } from '../src/modules/community/community.module';
import { OpenReportsController } from '../src/modules/community/open-reports.controller';
import { OpenReportKind, OpenReportsService } from '../src/modules/community/open-reports.service';
const user: AuthenticatedUser = {
  id: '00000000-0000-4000-8000-000000000094', phoneNumber: '', sessionId: 'fictional',
  roles: [Role.BRANCH_ADMIN], branchIds: ['00000000-0000-4000-8000-000000000095'],
  roleAssignments: [{ role: Role.BRANCH_ADMIN, branchId: '00000000-0000-4000-8000-000000000095' }],
};
function fixture(items: unknown[] = []) {
  const query = jest.fn().mockResolvedValue({ rows: [{ total: items.length, items }] });
  const db = { transaction: async (fn: (c: { query: typeof query }) => Promise<unknown>) => fn({ query }) };
  return { service: new OpenReportsService(db as unknown as DatabaseService), query };
}
describe('REPORTS-94 open reports', () => {
  it('registers the read-only route independently of several-family release', () => {
    expect(Reflect.getMetadata(MODULE_METADATA.CONTROLLERS, CommunityModule)).toContain(OpenReportsController);
    expect(Reflect.getMetadata(PATH_METADATA, OpenReportsController)).toBe('me');
    expect(Reflect.getMetadata(PATH_METADATA, OpenReportsController.prototype.list)).toBe('open-reports');
  });
  it.each<OpenReportKind>(['COMMENT', 'POST', 'EVENT', 'EVENT_PHOTO', 'CHAT_MESSAGE'])('returns only neutral %s metadata', async kind => {
    const { service, query } = fixture([{ kind, id: 'fictional-id', reviewId: 'fictional-review', postId: null, eventId: null,
      reportedAt: '2027-01-01T00:00:00Z', reportCount: 2, reporter: 'secret-reporter', content: 'secret-words', picture: 'secret-picture' }]);
    const answer = await service.list(user);
    expect(answer.total).toBe(1);
    expect(Object.keys(answer.items[0]).sort()).toEqual(['kind','id','reviewId','postId','eventId','description','reportedAt','reportCount'].sort());
    expect(JSON.stringify(answer)).not.toContain('secret');
    expect(query).toHaveBeenCalledTimes(1);
  });
  it('REPORTS-94 excludes decision conflicts before aggregation',async()=>{
    const {service,query}=fixture();await service.list(user);
    const sql=query.mock.calls[0][0] as string;
    for(const rule of ['own.reporter_user_id=$1','d.reviewer_user_id=$1','community_escalations x',
      'r.reporter_user_id IS DISTINCT FROM $1','r.reporter_id IS DISTINCT FROM $1','m.sender_id IS DISTINCT FROM $1'])expect(sql).toContain(rule);
  });
  it('gives a member no queue without querying content', async () => {
    const { service, query } = fixture();
    expect(await service.list({ ...user, roles: [Role.VERIFIED_MEMBER], roleAssignments: [], branchIds: [] })).toEqual({ items: [], total: 0 });
    expect(query).not.toHaveBeenCalled();
  });
  it('keeps branch scope, family wall and hidden chat senders before count and limit', async () => {
    const { service, query } = fixture();
    await service.list(user);
    const [sql, params] = query.mock.calls[0] as [string, unknown[]];
    expect(params[2]).toEqual([]);
    expect(params[3]).toEqual(user.branchIds);
    expect(sql).toContain('p.family_id IN');
    expect(sql).toContain('e.family_id IN');
    expect(sql).toContain('m.sender_id = ANY(h.accounts');
    expect(sql).toContain('e.host_user_id=ANY(h.accounts)');
    expect(sql).toContain('ORDER BY "reportedAt",kind,id LIMIT 50');
    expect(sql).toContain('SELECT count(*)::int FROM cases');
  });
});
