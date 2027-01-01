import { familySqlScopeEnabled } from '../../common/family/request-place';
import { liveFamilyCodeWaitingSql } from '../../database/repositories/family-code-waiting';
import { ForbiddenException } from '@nestjs/common';
import type { DatabaseService } from '../../database/database.service';

export interface AllowedRoute {
  readonly method: 'GET' | 'POST' | 'PUT' | 'PATCH' | 'DELETE';
  readonly path: string;
}

/**
 * FAIL-CLOSED allow-list for a pure Stage 1 (half-approved) account: one with a WAITING
 * family_code_join_requests row and NO active family membership, NO person_id, and NO role
 * outside GUEST/REGISTERED_USER.
 *
 * Every authenticated HTTP route NOT listed here (including routes added in the future) is
 * refused with 403 HALF_APPROVED_ACCESS_RESTRICTED inside JwtStrategy.validate().
 * WebSocket upgrades (no HTTP request object) are also refused.
 */
export const HALF_APPROVED_ALLOWLIST: ReadonlyArray<AllowedRoute> = [
  // Capabilities (read-only feature flags)
  { method: 'GET', path: '/capabilities' },

  // Own account & session management
  // The app asks for the sign-in check before it shows anything: refusing it locks a waiting person out.
  { method: 'GET', path: '/auth/mfa/status' },
  { method: 'GET', path: '/auth/me' },
  { method: 'POST', path: '/auth/logout-all' },
  { method: 'GET', path: '/auth/email/password' },
  { method: 'POST', path: '/auth/email/password' },
  { method: 'POST', path: '/auth/email/link/request' },
  { method: 'POST', path: '/auth/email/link/verify' },
  { method: 'GET', path: '/auth/sessions' },
  { method: 'POST', path: '/auth/sessions/:id/revoke' },
  { method: 'GET', path: '/me' },
  { method: 'GET', path: '/me/me' },
  { method: 'PATCH', path: '/me' },
  { method: 'PATCH', path: '/me/profile' },
  { method: 'GET', path: '/me/export' },
  { method: 'POST', path: '/me/onboarding' },
  { method: 'GET', path: '/me/privacy' },
  { method: 'PUT', path: '/me/privacy' },
  { method: 'GET', path: '/me/preferences' },
  { method: 'PUT', path: '/me/preferences' },
  { method: 'GET', path: '/me/policies' },
  { method: 'POST', path: '/me/policies/acknowledgements' },
  { method: 'GET', path: '/me/sessions' },
  { method: 'DELETE', path: '/me/sessions/:id' },
  { method: 'POST', path: '/me/delete-challenge' },
  { method: 'POST', path: '/me/delete' },
  { method: 'POST', path: '/me/delete/keep' },
  { method: 'GET', path: '/profile' },
  { method: 'GET', path: '/profile/me' },
  { method: 'PATCH', path: '/profile' },
  { method: 'PATCH', path: '/profile/profile' },
  { method: 'GET', path: '/profile/export' },
  { method: 'POST', path: '/profile/onboarding' },
  { method: 'GET', path: '/profile/privacy' },
  { method: 'PUT', path: '/profile/privacy' },
  { method: 'GET', path: '/profile/preferences' },
  { method: 'PUT', path: '/profile/preferences' },
  { method: 'GET', path: '/profile/policies' },
  { method: 'POST', path: '/profile/policies/acknowledgements' },
  { method: 'GET', path: '/profile/sessions' },
  { method: 'DELETE', path: '/profile/sessions/:id' },
  { method: 'POST', path: '/profile/delete-challenge' },
  { method: 'POST', path: '/profile/delete' },
  { method: 'POST', path: '/profile/delete/keep' },

  // Own notifications & push tokens (neutral push text only; full_members_only excluded)
  { method: 'GET', path: '/notifications' },
  { method: 'GET', path: '/notifications/preferences' },
  { method: 'PATCH', path: '/notifications/preferences' },
  { method: 'POST', path: '/notifications/read-all' },
  { method: 'POST', path: '/notifications/:id/read' },
  { method: 'POST', path: '/notifications/:id/unread' },
  { method: 'GET', path: '/notifications/deliveries/:deliveryId/target' },
  { method: 'POST', path: '/notifications/:intentId/received' },
  { method: 'GET', path: '/notifications/push-registration' },
  { method: 'PUT', path: '/notifications/push-registration' },
  { method: 'DELETE', path: '/notifications/push-registration' },

  // Stage 0 & Stage 1 family-code join routes (admin routes intentionally NOT listed)
  { method: 'POST', path: '/family-code-join/preview' },
  { method: 'GET', path: '/family-code-join/tree' },
  { method: 'POST', path: '/family-code-join/requests' },
  { method: 'GET', path: '/family-code-join/me' },
  { method: 'POST', path: '/family-code-join/requests/:id/withdraw' },
  { method: 'POST', path: '/family-code-join/requests/:id/remind' },
  { method: 'GET', path: '/family-code-join/requests/:id/feed' },
  { method: 'GET', path: '/family-code-join/requests/:id/posts/:postId' },
  { method: 'GET', path: '/family-code-join/requests/:id/events' },
  { method: 'GET', path: '/family-code-join/requests/:id/events/:eventId' },
  { method: 'GET', path: '/family-code-join/requests/:id/chats' },
  { method: 'GET', path: '/family-code-join/requests/:id/chat' },
  { method: 'POST', path: '/family-code-join/requests/:id/chat' },
  { method: 'POST', path: '/family-code-join/requests/:id/chat/block' },
  { method: 'POST', path: '/family-code-join/requests/:id/chat/unblock' },
  { method: 'POST', path: '/family-code-join/requests/:id/chat/messages/:messageId/report' },
];

/** Entry routes only: ended applicants keep the family read wall, but can start again. */
export const ENDED_JOIN_ENTRY_ROUTES: ReadonlyArray<AllowedRoute> = [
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

const normalizePath = (raw: string): string => {
  const noQuery = raw.split('?')[0] ?? '';
  if (!noQuery) return '/';
  const collapsed = noQuery.replace(/\/+/g, '/');
  if (collapsed.length > 1 && collapsed.endsWith('/')) return collapsed.slice(0, -1);
  return collapsed.startsWith('/') ? collapsed : `/${collapsed}`;
};

const routeSegmentsMatch = (pattern: string, actual: string): boolean => {
  const pSegs = pattern.split('/');
  const aSegs = actual.split('/');
  if (pSegs.length !== aSegs.length) return false;
  for (let i = 0; i < pSegs.length; i++) {
    const p = pSegs[i];
    const a = aSegs[i];
    if (p.startsWith(':')) {
      if (!a || a === '.' || a === '..') return false;
      continue;
    }
    if (p !== a) return false;
  }
  return true;
};

/** True only when (method, path) matches an explicit entry in HALF_APPROVED_ALLOWLIST. */
export function isHalfApprovedRouteAllowed(method: string | undefined, rawPath: string | undefined): boolean {
  if (!method || !rawPath) return false;
  const upperMethod = method.toUpperCase();
  const normalized = normalizePath(rawPath);
  return HALF_APPROVED_ALLOWLIST.some(
    (entry) => entry.method === upperMethod && (entry.path === normalized || routeSegmentsMatch(entry.path, normalized)),
  );
}

/**
 * True when the account has family-code join history AND has no
 * full family membership, no linked person_id, and no role outside GUEST / REGISTERED_USER.
 * Ended requests remain restricted across fresh logins and switch changes.
 * The feature switch gates entry points, never removes an existing access restriction.
 *
 * An account that is already a member of Family B and half-approved in Family A returns false
 * here so its Family B access is completely unchanged (Family A stays walled from normal routes
 * because waiting requests create no membership, person_id, or role).
 */
export async function isPureHalfApprovedAccount(
  db: DatabaseService,
  accountId: string,
  personId: string | null,
  roles: readonly string[],
): Promise<boolean> {
  if (personId) return false;
  if (roles.some((r) => r !== 'GUEST' && r !== 'REGISTERED_USER')) return false;
  const res = await db.query<{ restricted: boolean; member: boolean }>(
    `SELECT (
              EXISTS (
                SELECT 1 FROM family_code_join_requests r
                 WHERE r.account_id = $1
              )
            ) AS restricted,
            EXISTS (
              SELECT 1 FROM family_memberships fm
               WHERE fm.account_id = $1 AND fm.status = 'ACTIVE'
            ) AS member`,
    [accountId],
  );
  const row = res.rows[0];
  return Boolean(row?.restricted && !row.member);
}

export function throwHalfApprovedRestricted(): never {
  throw new ForbiddenException({
    errorCode: 'HALF_APPROVED_ACCESS_RESTRICTED',
    message: 'Your request to join is still waiting for a family admin.',
  });
}

type GuardRequest = {
  method?: string;
  route?: { path?: unknown };
  path?: string;
  originalUrl?: string;
  url?: string;
};

/**
 * Single global fail-closed enforcement point called from JwtStrategy.validate().
 * Also called with request=undefined for WebSocket upgrades (always refused for pure Stage 1).
 */
export async function enforceHalfApprovedWall(
  db: DatabaseService,
  accountId: string,
  personId: string | null,
  roles: readonly string[],
  request?: GuardRequest,
  known?: { restricted: boolean; member: boolean; waiting: boolean },
): Promise<void> {
  if (familySqlScopeEnabled() && request?.method === 'POST' && /^\/families\/(?:[^/]+)\/(leave|unlink)$/.test(String(request.route?.path ?? request.url))) return;
  const restricted = known
    ? !personId && !roles.some(r => r !== 'GUEST' && r !== 'REGISTERED_USER') && known.restricted && !known.member
    : await isPureHalfApprovedAccount(db, accountId, personId, roles);
  if (!restricted) return;
  if (!request) throwHalfApprovedRestricted();
  const routePath = typeof request.route?.path === 'string'
    ? request.route.path
    : request.path || request.originalUrl || request.url;
  const waiting = known?.waiting ?? (await db.query<{ waiting: boolean }>(
    `SELECT EXISTS (${liveFamilyCodeWaitingSql()}) AS waiting`,
    [accountId],
  )).rows[0]?.waiting !== false;
  if (waiting && request.method === 'POST' && routePath && normalizePath(routePath) === '/families') {
    throw new ForbiddenException({ errorCode: 'WITHDRAW_FAMILY_CODE_REQUEST_FIRST', message: 'Withdraw your waiting family-code request before starting a family.' });
  }
  if (!waiting && request.method && routePath && ENDED_JOIN_ENTRY_ROUTES.some(
    (entry) => entry.method === request.method && routeSegmentsMatch(entry.path, normalizePath(routePath)),
  )) return;
  if (!isHalfApprovedRouteAllowed(request.method, routePath)) {
    throwHalfApprovedRestricted();
  }
}
