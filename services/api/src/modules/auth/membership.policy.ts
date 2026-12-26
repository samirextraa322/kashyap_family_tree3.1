import { ForbiddenException } from '@nestjs/common';
import { Role } from '@kashyap/contracts';
import { AuthenticatedUser } from './decorators/current-user.decorator';
import { administersFamily } from '../../common/authority/may-administer';

/** Membership and role-scope checks shared by every module. */

const ROLE_RANK: Role[] = [
  Role.SUPER_ADMIN,
  Role.CENTRAL_ADMIN,
  Role.BRANCH_ADMIN,
  Role.BRANCH_VERIFIER,
  Role.COMMUNITY_MODERATOR,
  Role.CULTURAL_HISTORIAN,
  Role.VERIFIED_MEMBER,
  Role.REGISTERED_USER,
  Role.GUEST,
];

/** The most-privileged role in a set, so audit entries record the authority actually used. */
export function highestRole(roles: readonly (Role | string)[] | undefined | null, fallback: Role = Role.REGISTERED_USER): Role {
  if (!roles || roles.length === 0) return fallback;
  for (const candidate of ROLE_RANK) {
    if (roles.includes(candidate)) return candidate;
  }
  return (roles[0] as Role) ?? fallback;
}

export function member(user: AuthenticatedUser): void {
  if (!user || !user.roles.some(role => role !== Role.REGISTERED_USER && role !== Role.GUEST)) {
    throw new ForbiddenException('Verified community membership is required');
  }
}

export function globalAdmin(user: AuthenticatedUser): boolean {
  return user.roles.some(r => r === Role.SUPER_ADMIN || r === Role.CENTRAL_ADMIN);
}

/** `familyId` is that of the thing moderated: its family's owner and admins may, whatever its branch. */
export function canModerate(user: AuthenticatedUser, branchId?: string, familyId?: string): boolean {
  return globalAdmin(user) || administersFamily(user, familyId) || user.roleAssignments.some(a =>
    (a.role === Role.COMMUNITY_MODERATOR && (!a.branchId || a.branchId === branchId)) ||
    (a.role === Role.BRANCH_ADMIN && !!branchId && a.branchId === branchId));
}

export function branchAccess(user: AuthenticatedUser, branchId?: string): void {
  member(user);
  if (branchId && !globalAdmin(user) && !user.branchIds.includes(branchId) && !canModerate(user, branchId)) {
    throw new ForbiddenException('This branch is outside your current membership');
  }
}
