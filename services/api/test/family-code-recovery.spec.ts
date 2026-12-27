import { enforceHalfApprovedWall, HALF_APPROVED_ALLOWLIST } from '../src/modules/auth/half-approved-wall';
import type { DatabaseService } from '../src/database/database.service';

const ENDED_JOIN_ENTRY_ROUTES = [
  { method: 'GET', path: '/genealogy/search' },
  { method: 'GET', path: '/change-requests' },
  { method: 'GET', path: '/change-requests/my-waiting' },
  { method: 'GET', path: '/genealogy/link-requests' },
  { method: 'GET', path: '/genealogy/link-requests/mine' },
  { method: 'GET', path: '/claims/mine' },
  { method: 'POST', path: '/genealogy/family-codes/redeem' },
  { method: 'POST', path: '/families' },
  { method: 'GET', path: '/families/mine' },
  { method: 'GET', path: '/newcomers/waiting' },
  { method: 'POST', path: '/newcomers/ask' },
  { method: 'POST', path: '/newcomers/remind' },
  { method: 'POST', path: '/relative-invitations/open' },
  { method: 'POST', path: '/relative-invitations/answer' },
  { method: 'GET', path: '/relative-invitations/progress' },
  { method: 'POST', path: '/relative-invitations/withdraw' },
  { method: 'GET', path: '/person-invitations/mine' },
  { method: 'POST', path: '/person-invitations/redeem' },
  { method: 'POST', path: '/distant-join/invites/accept' },
  { method: 'POST', path: '/distant-join/unplaced/accept' },
  { method: 'GET', path: '/distant-join/unplaced/me' },
  { method: 'GET', path: '/distant-join/unplaced/me/invites' },
  { method: 'GET', path: '/distant-join/unplaced/me/chats' },
  { method: 'GET', path: '/distant-join/unplaced/me/chat' },
  { method: 'POST', path: '/distant-join/unplaced/me/chat' },
  { method: 'POST', path: '/distant-join/unplaced/me/chat/block' },
  { method: 'POST', path: '/distant-join/unplaced/me/chat/unblock' },
  { method: 'POST', path: '/distant-join/unplaced/me/chat/messages/:messageId/report' },
  { method: 'POST', path: '/distant-join/paths/submit' },
  { method: 'POST', path: '/distant-join/paths/drafts' },
  { method: 'POST', path: '/change-requests/:id/withdraw' },
  { method: 'POST', path: '/genealogy/link-requests/:id/withdraw' },
  { method: 'POST', path: '/claims/:id/withdraw' },

  { method: 'POST', path: '/distant-join/unplaced/me/leave' },
  { method: 'GET', path: '/qr-join/me' },
  { method: 'POST', path: '/qr-join/member/open' },
  { method: 'POST', path: '/qr-join/member/ask' },
  { method: 'POST', path: '/qr-join/member/finish' },
  { method: 'POST', path: '/qr-join/member/stop' },
];

describe('CODE-50 ended newcomer recovery', () => {
  const oldFlag = process.env.FAMILY_CODE_JOIN_ENABLED;
  afterAll(() => { if (oldFlag === undefined) delete process.env.FAMILY_CODE_JOIN_ENABLED; else process.env.FAMILY_CODE_JOIN_ENABLED = oldFlag; });
  const db = (waiting: boolean) => ({ query: jest.fn(async (sql: string) => ({ rows: sql.includes(' AS waiting')
    ? [{ waiting }] : [{ restricted: true, member: false }] })) }) as unknown as DatabaseService;
  it.each(['true', 'false'])('restores only entry routes on every fresh validation with switch %s', async (flag) => {
    process.env.FAMILY_CODE_JOIN_ENABLED = flag;
    for (const route of ENDED_JOIN_ENTRY_ROUTES) {
      for (let login = 0; login < 2; login++) await expect(enforceHalfApprovedWall(db(false), 'fictional', null, ['REGISTERED_USER'],
        { method: route.method, route: { path: route.path } })).resolves.toBeUndefined();
    }
    for (const path of ['/genealogy/people/:id', '/community/posts', '/families/:id', '/chat/conversations', '/calendar/events', '/claims/alone-decisions']) {
      await expect(enforceHalfApprovedWall(db(false), 'fictional', null, ['REGISTERED_USER'], { method: 'GET', route: { path } }))
        .rejects.toMatchObject({ response: { errorCode: 'HALF_APPROVED_ACCESS_RESTRICTED' } });
    }
  });
  it('keeps every existing waiting permission and denies all added entry routes', async () => {
    for (const route of HALF_APPROVED_ALLOWLIST) await expect(enforceHalfApprovedWall(db(true), 'fictional', null, [],
      { method: route.method, route: { path: route.path } })).resolves.toBeUndefined();
    for (const route of ENDED_JOIN_ENTRY_ROUTES) await expect(enforceHalfApprovedWall(db(true), 'fictional', null, [],
      { method: route.method, route: { path: route.path } })).rejects.toMatchObject({ response: { errorCode:
        route.path === '/families' ? 'WITHDRAW_FAMILY_CODE_REQUEST_FIRST' : 'HALF_APPROVED_ACCESS_RESTRICTED' } });
  });
});
