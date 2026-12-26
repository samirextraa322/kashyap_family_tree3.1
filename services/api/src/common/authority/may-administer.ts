import { Role } from '@kashyap/contracts';

export interface AdministeringActor {
  roles?: readonly string[];
  /** `familyId` is set on the rows that come from being owner or admin of that family (families.ts). */
  roleAssignments?: ReadonlyArray<{ role: string; branchId?: string | null; familyId?: string | null }>;
  branchId?: string | null;
  branchIds?: readonly string[];
}

const BRANCH_ROLES: readonly Role[] = [Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER];
const isMainRole = (role: string) => role === Role.SUPER_ADMIN || role === Role.CENTRAL_ADMIN;

export function isMainAdmin(actor: AdministeringActor): boolean {
  return Boolean(actor.roles?.some(isMainRole) || actor.roleAssignments?.some((a) => isMainRole(a.role)));
}

/**
 * Owners and admins of a family hold, on that family's branches, what a branch admin holds, so the branch rule
 * below covers them. These say what goes further: what only the main admin could do in the first family, a
 * family admin does in their own, and nowhere else.
 */
export const administeredFamilies = (actor: AdministeringActor): string[] =>
  [...new Set((actor.roleAssignments ?? []).flatMap((a) => (a.familyId ? [a.familyId] : [])))];

export const administersFamily = (actor: AdministeringActor, familyId: string | null | undefined): boolean =>
  !!familyId && administeredFamilies(actor).includes(familyId);

/** The same for a record that is named by its branch. */
export const administersFamilyBranch = (actor: AdministeringActor, branchId: string | null | undefined): boolean =>
  !!branchId && !!actor.roleAssignments?.some((a) => !!a.familyId && a.branchId === branchId);

/**
 * The roles that are authority over the app: what needs an authenticator, ends a session early or lifts an
 * app-wide limit. Running one's own family is none of that.
 */
export function authorityRoles<T extends string>(actor: { roles: T[]; roleAssignments?: ReadonlyArray<{ role: T; familyId?: string | null }> }): T[] {
  return actor.roleAssignments ? actor.roleAssignments.filter((a) => !a.familyId).map((a) => a.role) : actor.roles;
}

/**
 * The one answer to "may this person administer a record of this branch". Super and Central Admins may
 * administer any record. Anyone else needs one of `as` on exactly that branch, and a record with no
 * branch belongs to no branch admin: it is refused.
 */
export function mayAdminister(
  actor: AdministeringActor,
  branchId: string | null | undefined,
  as: readonly Role[] = BRANCH_ROLES,
): boolean {
  if (isMainAdmin(actor)) return true;
  if (!branchId) return false;
  if (actor.roleAssignments !== undefined) {
    return actor.roleAssignments.some((a) => a.branchId === branchId && (as as readonly string[]).includes(a.role));
  }
  // Callers without per-role assignments (older unit-test viewers only; signed-in users always carry them).
  return Boolean(
    actor.roles?.some((r) => (as as readonly string[]).includes(r)) &&
    (actor.branchId === branchId || actor.branchIds?.includes(branchId)),
  );
}

/** What to tell a branch admin who meets a record with no branch. */
export const NO_BRANCH_MESSAGE = 'This record has no branch yet. A Super Admin or Central Admin can handle it.';
export const NO_BRANCH_MESSAGE_NE = 'यस विवरणको शाखा तोकिएको छैन। सुपर एडमिन वा केन्द्रीय एडमिनले यो मिलाउन सक्नुहुन्छ।';
