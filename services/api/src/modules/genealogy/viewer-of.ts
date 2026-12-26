import { Role } from '@kashyap/contracts';
import type { AuthenticatedUser } from '../auth';
import type { ViewerContext } from './privacy/privacy-engine.service';

/** The signed-in account as the person privacy rules read it. */
export function viewerOf(user?: AuthenticatedUser): ViewerContext | undefined {
  if (!user) return undefined;
  const branchIds = user.branchIds || (user.roleAssignments?.map((r) => r.branchId).filter(Boolean) as string[]) || [];
  return {
    userId: user.id,
    personId: user.personId,
    roles: user.roles as Role[],
    roleAssignments: user.roleAssignments,
    branchId: branchIds[0] || undefined,
    branchIds,
    isVerifiedMember:
      user.roles.includes(Role.VERIFIED_MEMBER) ||
      user.roles.includes(Role.SUPER_ADMIN) ||
      user.roles.includes(Role.BRANCH_ADMIN),
  };
}
