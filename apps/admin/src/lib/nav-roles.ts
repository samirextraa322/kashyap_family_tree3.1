import { Role } from '@kashyap/contracts';
import { isFamilyRestricted, type FamilyAccess } from './family-admin';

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
  '/reports': [Role.SUPER_ADMIN, Role.CENTRAL_ADMIN, Role.BRANCH_ADMIN],
  '/imports': [Role.SUPER_ADMIN, Role.BRANCH_ADMIN],
  '/audit': [Role.SUPER_ADMIN, Role.CENTRAL_ADMIN],
  '/media-operations': [Role.SUPER_ADMIN],
  '/settings': [Role.SUPER_ADMIN],
};

/** Hidden from family-only admins (and while family status is loading or failed). */
export const FAMILY_HIDDEN_PAGES: readonly string[] = [
  '/branches',
  '/gotra',
  '/imports',
  '/cultural',
  '/cultural/rule-proposals',
  '/mfa',
  '/lookup',
  '/follows',
];

const PORTAL_ROLES: string[] = [Role.SUPER_ADMIN, Role.CENTRAL_ADMIN, Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER];
const EDITOR_PAGES = ['/cultural', '/notifications', '/profile', '/mfa', '/devices'];

const basePath = (href: string) => href.split('?')[0].split('#')[0];

/** True when a route is hidden for family-only admins. Direct links to /cultural/[id] stay open. */
export const isHiddenForFamilyAdmin = (href: string): boolean => {
  const path = basePath(href);
  return FAMILY_HIDDEN_PAGES.includes(path);
};

/** True when the current address should show a plain refusal instead of rendering the page. */
export const isFamilyRestrictedRoute = (
  pathname: string,
  roles: string[],
  familyAccess: FamilyAccess,
): boolean => isFamilyRestricted(roles, familyAccess) && isHiddenForFamilyAdmin(pathname);

/** A Culture editor who is no admin: they write and check stories, and nothing else here is theirs. */
export const isEditorOnly = (roles: string[]) =>
  roles.includes(Role.CULTURAL_HISTORIAN) && !roles.some((role) => PORTAL_ROLES.includes(role));

const editorPage = (href: string) => EDITOR_PAGES.some((page) => new RegExp(`^${page}(?:[/?]|$)`).test(href));

/** Where somebody lands after signing in: the page they asked for, or the first one that is theirs. */
export const landingPage = (next: string | null, roles: string[]) =>
  isEditorOnly(roles) && !(next && editorPage(next)) ? '/cultural' : next;

export const FAMILY_BRANCH_BASE_PATH = '/family-branches';

export const isFamilyBranchRoute = (href: string): boolean => {
  const path = basePath(href);
  return path === FAMILY_BRANCH_BASE_PATH || path.startsWith(`${FAMILY_BRANCH_BASE_PATH}/`);
};

const hasFamilyBranchMembership = (familyAccess?: FamilyAccess): boolean =>
  Boolean(familyAccess && familyAccess.status === 'ready' && familyAccess.family !== null);

export const mayOpen = (
  href: string,
  roles: string[],
  familyAccess?: FamilyAccess,
  familyBranchesEnabled = false,
) => {
  if (isFamilyBranchRoute(href)) {
    return (
      familyBranchesEnabled &&
      hasFamilyBranchMembership(familyAccess) &&
      roles.some((role) => role !== Role.GUEST && role !== Role.REGISTERED_USER)
    );
  }
  if (familyAccess && isFamilyRestricted(roles, familyAccess) && isHiddenForFamilyAdmin(href)) {
    return false;
  }
  return isEditorOnly(roles) ? editorPage(href) : !PAGE_ROLES[href] || PAGE_ROLES[href].some((role) => roles.includes(role));
};
