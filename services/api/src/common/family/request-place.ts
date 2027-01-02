import { ForbiddenException } from '@nestjs/common';
import { AsyncLocalStorage } from 'async_hooks';

/** Request lifetime only. Authentication populates this from the canonical live reader. */
export interface RequestPlace {
  purpose?: 'JOB';
  personalConversationId?: string;
  accountId: string;
  familyId: string;
  personId: string | null;
  membershipVersion?: number;
  roleAssignments?: ReadonlyArray<{role:string;branchId?:string|null;familyId?:string|null}>;
}
const policies = new Set<() => boolean>();
/** Registered for the lifetime of the server, including workers and socket handlers. */
export function registerFamilySqlPolicy(enabled: () => boolean): () => void {
  policies.add(enabled);
  return () => { policies.delete(enabled); };
}
export const familySqlScopeEnabled = (): boolean => [...policies].some(enabled => enabled());
const requests = new AsyncLocalStorage<{ place?: RequestPlace; placeless?: boolean }>();
export const runFamilyRequest = <T>(next: () => T): T => requests.run({}, next);
export function setRequestPlace(place: RequestPlace): void {
  const request = requests.getStore();
  if (request) request.place = place;
}
/** The signed-in account has a place in no family (new, or only waiting): there is no family to choose between. */
export function setRequestPlaceless(): void {
  const request = requests.getStore();
  if (request) request.placeless = true;
}
export const requestPlace = (): RequestPlace | undefined => requests.getStore()?.place;

/** SQL fragments contain only server-validated UUIDs, never request text. No extra database read. */
export function selectedFamilySql(): string | undefined {
  const place = requestPlace();
  // An account in no family is read as it is with the switch off; it belongs to nothing that could be mixed up.
  if (!place && familySqlScopeEnabled() && !requests.getStore()?.placeless) {
    throw new ForbiddenException({ errorCode: 'FAMILY_NOT_CHOSEN', message: 'Family SQL requires an explicit family context.' });
  }
  return place ? `'${place.familyId}'::uuid` : undefined;
}

/** Canonical account-to-person projection inside the selected family. Legacy SQL stays byte-for-byte off. */
export function accountPersonSql(account: string): string {
  const family = selectedFamilySql();
  return family
    ? `(SELECT place.person_id FROM family_memberships place WHERE place.account_id = ${account}.id AND place.family_id = ${family} AND place.status = 'ACTIVE')`
    : `${account}.person_id`;
}

/** Restrict a content query before paging, counting or taking a row lock. Empty while disabled. */
export function selectedContentFamilySql(column: string): string {
  const family = selectedFamilySql();
  return family ? ` AND ${column} = ${family}` : '';
}

/** Live role rows of this place only; account safety roles are handled separately by authentication. */
export function selectedRoleSql(role: string): string {
  const family = selectedFamilySql();
  return family ? ` AND EXISTS (SELECT 1 FROM branches local_branch WHERE local_branch.id = ${role}.branch_id AND local_branch.family_id = ${family})` : '';
}

/** Optional source columns/values keep disabled INSERTs and statement counts unchanged. */
export function contentSourceColumnsSql(): string {
  return selectedFamilySql() ? ',source_actor' : '';
}
export function contentSourceValueSql(account: string): string {
  const family = selectedFamilySql();
  return family ? `,family_content_actor(${account}::uuid, ${family})` : '';
}

/** Membership grants ordinary participation; authority comes only from this family's role rows. */
export function selectedAccountRolesSql(account: string): string | undefined {
  const family = selectedFamilySql();
  return family ? `ARRAY(SELECT CASE WHEN m.person_id IS NULL THEN 'REGISTERED_USER' ELSE 'VERIFIED_MEMBER' END
    FROM family_memberships m WHERE m.account_id=${account} AND m.family_id=${family} AND m.status='ACTIVE'
    UNION SELECT r.role FROM user_roles r JOIN branches b ON b.id=r.branch_id
      WHERE r.user_id=${account} AND b.family_id=${family}
        AND r.role IN ('BRANCH_ADMIN','BRANCH_VERIFIER','COMMUNITY_MODERATOR','CULTURAL_HISTORIAN'))` : undefined;
}

/** Family administration never follows an account to a different open family. */
export function selectedFamilyAdminSql(account: string): string {
  const family = selectedFamilySql();
  return family ? ` OR EXISTS (SELECT 1 FROM family_memberships admin_place
    WHERE admin_place.account_id=${account} AND admin_place.family_id=${family}
      AND admin_place.status='ACTIVE' AND admin_place.role IN ('OWNER','ADMIN'))` : '';
}

/** Ownership safety checks must not miss a second place, even if its membership just ended. */
export function accountOwnsPersonSql(account: string, person: string): string {
  return familySqlScopeEnabled()
    ? `(${account}.person_id=${person} OR EXISTS(SELECT 1 FROM family_memberships owned_place WHERE owned_place.account_id=${account}.id AND owned_place.person_id=${person}))`
    : `${account}.person_id = ${person}`;
}
