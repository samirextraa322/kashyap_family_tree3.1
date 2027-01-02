import { beginSigninReadSnapshot, rememberRequestPrivateBranches, rememberRequestOtherFamilies, requestSigninReusable, requestReadRevision } from '../../database/request-query-budget';
import { Place, FamilyScopeRequest, personalChatSelectors, signinPlacesSql } from './family-context';
import type { DatabaseService } from '../../database/database.service';
import type { UserAccountRecord, UserRoleRecord } from '../../database/repositories/user.repository';
import type { UserSessionRecord } from '../../database/repositories/session.repository';
import { FIRST_FAMILY_ID } from '../../database/repositories/families';
import { liveFamilyCodeWaitingSql } from '../../database/repositories/family-code-waiting';

export interface RequestSignin {
  places?: Place[];
  user: UserAccountRecord | null;
  session: UserSessionRecord | null;
  roleRecords: Array<UserRoleRecord & {profile_order?: number}>;
  factor: { generation: number; enabled_at: string | null } | null;
  anyPrivate: boolean;
  /** A family besides the first one exists, so the family wall has something to check. */
  otherFamilies?: boolean;
  restricted: boolean;
  member: boolean;
  waiting: boolean;
}

// Weak keys make this strictly request-local, without changing the actor's wire shape.
const signins = new WeakMap<object, { signin: RequestSignin; revision: number }>();
export const rememberSignin = (actor: object, signin: RequestSignin): void => { signins.set(actor, { signin, revision: requestReadRevision() }); };
export const requestSignin = (actor: object): RequestSignin | undefined => requestSigninReusable() && signins.get(actor)?.revision === requestReadRevision() ? signins.get(actor)?.signin : undefined;

export async function readSignin(db: DatabaseService, accountId: string, sessionId: string, request?: FamilyScopeRequest): Promise<RequestSignin> {
  const selectors = request ? personalChatSelectors(request) : [null, null];
  const places = request ? `ARRAY(SELECT row_to_json(place) FROM (${signinPlacesSql().replace(/\$3/g, '$4').replace(/\$2/g, '$3')}) place) AS places,` : '';
  const row = (await db.query<RequestSignin>(`SELECT ${places}
    (SELECT row_to_json(u) FROM user_accounts u WHERE u.id=$1 AND u.deleted_at IS NULL) AS user,
    (SELECT row_to_json(s) FROM user_sessions s WHERE s.id=$2) AS session,
    ARRAY(SELECT row_to_json(assignment) FROM (
      SELECT r.id,r.user_id,r.role,r.branch_id,r.granted_by,r.created_at,r.profile_order,
        CASE WHEN r.family_grant THEN b.family_id END AS family_id
      FROM (SELECT *, row_number() OVER () AS profile_order FROM user_roles WHERE user_id=$1) r
      LEFT JOIN branches b ON b.id=r.branch_id
      WHERE r.user_id=$1 ORDER BY r.created_at ASC
    ) assignment) AS "roleRecords",
    (SELECT json_build_object('generation',a.generation,'enabled_at',a.enabled_at)
      FROM account_authenticators a WHERE a.user_id=$1) AS factor,
    EXISTS(SELECT 1 FROM family_branches WHERE is_private) AS "anyPrivate",
    EXISTS(SELECT 1 FROM families WHERE id <> '${FIRST_FAMILY_ID}') AS "otherFamilies",
    EXISTS(SELECT 1 FROM family_code_join_requests WHERE account_id=$1) AS restricted,
    EXISTS(SELECT 1 FROM family_memberships WHERE account_id=$1 AND status='ACTIVE') AS member,
    EXISTS(${liveFamilyCodeWaitingSql()}) AS waiting`, [accountId, sessionId, ...(request ? selectors : [])])).rows[0];
  // pg parses timestamp columns to Date; JSON aggregates need the same conversion.
  const dates = (record: object | null, fields: readonly string[]) => {
    if (!record) return;
    const values = record as Record<string, unknown>;
    for (const field of fields) if (typeof values[field] === 'string') values[field] = new Date(values[field] as string);
  };
  dates(row.user, ['created_at','updated_at','deleted_at','consent_timestamp','deletion_requested_at','deletion_effective_at',
    'min_age_attested_at','adult_privacy_prompt_ack_at','created_by_qr_at']);
  dates(row.session, ['expires_at','authenticated_at','revoked_at','created_at','owner_revoked_at','mfa_verified_at']);
  for (const role of row.roleRecords) dates(role, ['created_at']);
  // The only write in this statement initializes photos; the authority fields are live reads.
  beginSigninReadSnapshot();
  rememberRequestPrivateBranches(row.anyPrivate);
  if (typeof row.otherFamilies === 'boolean') rememberRequestOtherFamilies(row.otherFamilies);
  return row;
}
