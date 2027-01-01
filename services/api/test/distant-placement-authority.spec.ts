import { Role } from '@kashyap/contracts';
import type { PoolClient } from 'pg';
import { DistantJoinService } from '../src/modules/distant-join/distant-join.service';

const actorId = '10000000-0000-4000-8000-000000000001';
const unplacedId = '10000000-0000-4000-8000-000000000002';
const personId = '10000000-0000-4000-8000-000000000003';
const familyId = '10000000-0000-4000-8000-000000000004';

describe('PLACE-46 live placement authority', () => {
  it.each([true, false])('uses live family admin=%s before derived branch-role visibility', async (admin) => {
    const query = jest.fn(async (sql: string) => {
      if (sql.includes('FROM unplaced_memberships')) return { rows: [{ id: unplacedId, family_id: familyId, status: 'WAITING', inviter_person_id: actorId, inviter_user_id: actorId }] };
      if (sql.includes('AS found')) return { rows: [{ found: false }] };
      if (sql.includes('SELECT 1 FROM user_accounts u')) return { rows: admin ? [{ '?column?': 1 }] : [] };
      if (sql.includes('SELECT r.branch_id')) return { rows: admin ? [] : [{ branch_id: 'fictional-branch' }] };
      if (sql.includes('SELECT branch_id FROM persons')) return { rows: [{ branch_id: 'fictional-branch' }] };
      if (sql.includes('FROM persons WHERE id')) return { rows: [{ id: personId, family_id: familyId, is_claimed: true }] };
      return { rows: [] };
    });
    const service = Object.assign(Object.create(DistantJoinService.prototype) as object, {
      db: { transaction: (run: (tx: PoolClient) => Promise<unknown>) => run({ query } as unknown as PoolClient) },
      graph: { acquireGraphMutationLock: jest.fn() },
      links: { visiblePeople: jest.fn().mockResolvedValue(new Set<string>()) },
    }) as unknown as DistantJoinService;
    // A disconnected family admin can administer a visible branch even when
    // its derived user_roles rows have not been synchronized. A branch admin
    // still needs the ordinary visibility check.
    const result = service.placeExisting({ id: actorId, roles: [Role.VERIFIED_MEMBER], branchIds: [], roleAssignments: [], phoneNumber: '', sessionId: 'fictional-session' }, unplacedId, { personId });
    if (admin) await expect(result).rejects.toMatchObject({ status: 409, response: { errorCode: 'PERSON_ALREADY_CLAIMED' } });
    else await expect(result).rejects.toMatchObject({ status: 404 });
    expect(query.mock.calls.some(([sql]) => /INSERT|UPDATE persons|UPDATE unplaced/.test(sql))).toBe(false);
  });
});
