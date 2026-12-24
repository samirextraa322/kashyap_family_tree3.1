import { Role } from '@kashyap/contracts';

/** Roles a Super Admin can give or remove, in plain words. */
export const ROLE_LABELS: Partial<Record<Role, string>> = {
  [Role.SUPER_ADMIN]: 'Super Admin (everything)',
  [Role.CENTRAL_ADMIN]: 'Central Admin',
  [Role.BRANCH_ADMIN]: 'Branch Admin',
  [Role.BRANCH_VERIFIER]: 'Branch Verifier',
  [Role.CULTURAL_HISTORIAN]: 'Culture editor',
  [Role.COMMUNITY_MODERATOR]: 'Community moderator',
  [Role.VERIFIED_MEMBER]: 'Verified member',
};

export const BRANCH_ROLES: Role[] = [Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER];

export const roleLabel = (role: Role) =>
  ROLE_LABELS[role] ?? (role === Role.REGISTERED_USER ? 'Member' : 'Visitor');
