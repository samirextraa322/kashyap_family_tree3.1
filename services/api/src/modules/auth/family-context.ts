import { ForbiddenException } from '@nestjs/common';
import { Role } from '@kashyap/contracts';
import type { DatabaseService } from '../../database/database.service';
import type { UserRoleAssignment } from './decorators/current-user.decorator';

export interface FamilyContext {
  accountId: string;
  familyId: string;
  membershipId: string;
  personId: string | null;
  status: 'ACTIVE';
  roles: Role[];
  roleAssignments: UserRoleAssignment[];
  branchIds: string[];
  membershipVersion: number;
  policyVersion: number;
  /** Existing account-private chat proven in the same live read; never family authority. */
  personalConversationId?: string;
}
export interface FamilyScopeRequest {
  method?: string;
  headers?: Record<string, unknown>;
  params?: Record<string, unknown>;
  query?: unknown;
  body?: unknown;
  route?: { path?: unknown };
  originalUrl?: string;
  url?: string;
}
export interface Place {
  id: string; family_id: string; person_id: string | null;
  role: 'OWNER' | 'ADMIN' | 'MEMBER'; pinned: boolean;
  assignments: UserRoleAssignment[];
  version?: number;
  policy_version?: number;
  valid?: boolean;
  has_history?: boolean;
  personal_chat?: boolean; personal_chat_id?: string;
}
const refuse = (errorCode = 'FAMILY_CONTEXT_INVALID'): never => {
  throw new ForbiddenException({ errorCode, message: 'Choose an available family.' });
};
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const field = (value: unknown): unknown => value && typeof value === 'object'
  ? (value as Record<string, unknown>).familyId : undefined;

/** One live read; family authority never comes from JWT claims or the first membership. */
export async function readFamilyContext(
  db: DatabaseService, accountId: string, request: FamilyScopeRequest, knownPlaces?: Place[],
): Promise<FamilyContext | undefined> {
  const supplied = [request.params?.familyId, field(request.query), field(request.body), request.headers?.['x-family-id']]
    .filter((v) => v !== undefined);
  if (supplied.some((v) => typeof v !== 'string' || !uuid.test(v))) refuse();
  const scopes = supplied.map((v) => (v as string).toLowerCase());
  if (new Set(scopes).size > 1) refuse();
  // Only a current participant's existing personal pair chat can bypass a place.
  // This proof shares the existing context statement; groups and creation never match.
  const [personal, intent] = personalChatSelectors(request);
  const places = knownPlaces ?? (await db.query<Place>(signinPlacesSql(), [accountId, personal, intent])).rows;
  const personalChat = places[0]?.personal_chat === true;
  if (places.some((p) => p.valid === false)) refuse();
  if (!places.length || !places[0].id) {
    if (scopes.length) return refuse('FAMILY_NOT_CHOSEN');
    return undefined;
  }
  const place = scopes.length ? places.find((p) => p.family_id === scopes[0]) : places.length === 1 ? places[0] : places.find((p) => p.pinned) ?? (personalChat ? places[0] : undefined);
  if (!place) return refuse('FAMILY_NOT_CHOSEN');
  if (!personalChat && !scopes.length && places.length > 1 && !['GET', 'HEAD', 'OPTIONS'].includes(request.method ?? '')) {
    return refuse('FAMILY_NOT_CHOSEN');
  }
  const roleAssignments = [...place.assignments];
  if (place.role !== 'MEMBER') roleAssignments.push({ role: Role.BRANCH_ADMIN, branchId: null, familyId: place.family_id });
  const roles = [...new Set([place.person_id ? Role.VERIFIED_MEMBER : Role.REGISTERED_USER, ...roleAssignments.map((r) => r.role)])];
  return { ...(personalChat && place.personal_chat_id ? {personalConversationId:place.personal_chat_id} : {}), accountId, familyId: place.family_id, membershipId: place.id, personId: place.person_id,
    status: 'ACTIVE', roles, roleAssignments,
    branchIds: roleAssignments.flatMap((r) => r.branchId ? [r.branchId] : []), membershipVersion: place.version ?? 1, policyVersion: place.policy_version ?? 1 };
}

/** These routes operate on the login account; they never require a selected genealogy place. */
export function accountContextOnly(request: FamilyScopeRequest): boolean {
  const path = (typeof request.route?.path === 'string' ? request.route.path : request.originalUrl ?? request.url ?? '')
    .split('?')[0].replace(/\/$/, '');
  if (/^(?:\/api(?:\/v1)?)?\/me\/(?:home|events)$/.test(path)) return true;
  if (/^(?:\/api(?:\/v1)?)?\/families(?:\/mine)?$/.test(path)) return true;
  if (/^(?:\/api(?:\/v1)?)?\/families\/[^/]+\/(?:leave|unlink|members\/[^/]+)$/.test(path)) return true;
  if (/^(?:\/api(?:\/v1)?)?\/relative-invitations\/(?:open|answer|withdraw|progress)$/.test(path)) return true;
  if (/^(?:\/api(?:\/v1)?)?\/family-code-join\/(?!admin(?:\/|$))/.test(path)) return true;
  return /^(?:\/api(?:\/v1)?)?\/(?:capabilities|auth\/(?:me|logout|logout-all|sessions(?:\/[^/]+\/revoke)?|mfa\/.*)|(?:me|profile)\/(?:export|sessions(?:\/[^/]+)?|delete(?:\/keep)?|delete-challenge)|me\/families)$/.test(path);
}

/**
 * The pages about the whole app (members, settings, audit, privacy removals and the like). A Super or Central Admin
 * who names no family uses them as their account, not as a member of the one family they have a place in.
 */
export function wholeAppRequest(request: FamilyScopeRequest, accountRoles: readonly Role[]): boolean {
  if (!accountRoles.some((role) => role === Role.SUPER_ADMIN || role === Role.CENTRAL_ADMIN)) return false;
  if ([request.params?.familyId, field(request.query), field(request.body), request.headers?.['x-family-id']].some((v) => v !== undefined)) return false;
  const path = (typeof request.route?.path === 'string' ? request.route.path : request.originalUrl ?? request.url ?? '')
    .split('?')[0].replace(/\/$/, '');
  return /^(?:\/api(?:\/v1)?)?\/(?:admin\/(?:members|settings|relative-invitations|removal-requests|retention|capability-cohorts)|analytics|audit(?!\/(?:attention|dashboard)(?:\/|$))|auth\/roles)(?:\/|$)/.test(path);
}

export function personalChatSelectors(request: FamilyScopeRequest): [string | null, string | null] {
  const path = (request.originalUrl ?? request.url ?? '').split('?')[0];
  const conversation = path.match(/^(?:\/api(?:\/v1)?)?\/chat\/conversations\/([0-9a-f-]{36})(?:\/|$)/i)?.[1];
  const upload = path.match(/^(?:\/api(?:\/v1)?)?\/chat\/attachment-uploads\/([0-9a-f-]{36})$/i)?.[1];
  const personal = conversation && uuid.test(conversation) ? conversation : null;
  const intent = upload && uuid.test(upload) ? upload : null;
  return [personal, intent];
}

/** Same canonical projection, embedded in the fresh sign-in statement. */
export function signinPlacesSql(): string { return `
    WITH initialized AS MATERIALIZED (SELECT initialize_family_photo($1::uuid)),
    personal AS MATERIALIZED (SELECT c.id FROM chat_conversations c JOIN chat_participants cp ON cp.conversation_id=c.id
      WHERE c.id=COALESCE($2::uuid,(SELECT conversation_id FROM chat_attachment_uploads WHERE id=$3::uuid AND user_id=$1))
        AND c.conversation_type='DIRECT' AND c.family_id IS NULL
        AND c.direct_key NOT LIKE 'unplaced:%' AND c.direct_key NOT LIKE 'fcjoin:%'
        AND cp.user_id=$1 AND cp.left_at IS NULL AND cp.removed_at IS NULL)
    SELECT m.id, m.family_id, m.person_id, m.role,
           EXISTS (SELECT 1 FROM personal) AS personal_chat,(SELECT id FROM personal) AS personal_chat_id,
           (m.family_id = COALESCE(u.legacy_family_id, (SELECT family_id FROM persons WHERE id = u.person_id))) IS TRUE AS pinned,
           m.version, m.policy_version,
           (m.person_id IS NULL OR COALESCE(p.claimed_user_id = u.id AND p.is_claimed, FALSE)) AS valid,
           (u.person_id IS NOT NULL OR EXISTS (SELECT 1 FROM family_memberships past WHERE past.account_id = u.id)) AS has_history,
           COALESCE((SELECT jsonb_agg(jsonb_build_object('role', r.role, 'branchId', r.branch_id,
                       'familyId', CASE WHEN r.family_grant THEN b.family_id END))
             FROM user_roles r JOIN branches b ON b.id = r.branch_id
             WHERE r.user_id = u.id AND b.family_id = m.family_id
               AND (NOT r.family_grant OR m.role IN ('OWNER', 'ADMIN'))
               AND r.role IN ('VERIFIED_MEMBER', 'BRANCH_ADMIN', 'BRANCH_VERIFIER', 'COMMUNITY_MODERATOR', 'CULTURAL_HISTORIAN')
               -- Preserve ordinary branch metadata and membership for branch-qualified requests.
               -- It conveys no administration and cannot follow a stale role to a different branch.
               AND (r.role <> 'VERIFIED_MEMBER' OR r.branch_id = p.branch_id)), '[]'::jsonb) AS assignments
      FROM initialized CROSS JOIN user_accounts u LEFT JOIN family_memberships m ON m.account_id = u.id AND m.status = 'ACTIVE'
      LEFT JOIN persons p ON p.id = m.person_id AND p.family_id = m.family_id
     WHERE u.id = $1`; }
