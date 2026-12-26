import { Role } from '@kashyap/contracts';

export interface AdministeringActor {
  roles?: readonly string[];
  roleAssignments?: ReadonlyArray<{ role: string; branchId?: string | null }>;
  branchId?: string | null;
  branchIds?: readonly string[];
}

const BRANCH_ROLES: readonly Role[] = [Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER];
const isMainRole = (role: string) => role === Role.SUPER_ADMIN || role === Role.CENTRAL_ADMIN;

export function isMainAdmin(actor: AdministeringActor): boolean {
  return Boolean(actor.roles?.some(isMainRole) || actor.roleAssignments?.some((a) => isMainRole(a.role)));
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
