import { Role } from '@kashyap/contracts';

/** Who may open each page. The API enforces the same; this only stops offering dead ends. */
export const PAGE_ROLES: Record<string, Role[]> = {
  '/members': [Role.SUPER_ADMIN],
  '/invitations': [Role.SUPER_ADMIN],
  '/claims': [Role.SUPER_ADMIN, Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER],
  '/change-requests': [Role.SUPER_ADMIN, Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER],
  '/duplicates': [Role.SUPER_ADMIN, Role.CENTRAL_ADMIN, Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER],
  '/not-joined': [Role.SUPER_ADMIN, Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER],
  '/missing-details': [Role.SUPER_ADMIN, Role.CENTRAL_ADMIN, Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER],
  '/gotra': [Role.SUPER_ADMIN, Role.CENTRAL_ADMIN, Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER],
  '/marriages': [Role.SUPER_ADMIN, Role.CENTRAL_ADMIN, Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER],
  '/removal-requests': [Role.SUPER_ADMIN, Role.CENTRAL_ADMIN],
  '/imports': [Role.SUPER_ADMIN, Role.BRANCH_ADMIN],
  '/audit': [Role.SUPER_ADMIN, Role.CENTRAL_ADMIN],
  '/media-operations': [Role.SUPER_ADMIN],
  '/settings': [Role.SUPER_ADMIN],
};

export const mayOpen = (href: string, roles: string[]) =>
  !PAGE_ROLES[href] || PAGE_ROLES[href].some((role) => roles.includes(role));
