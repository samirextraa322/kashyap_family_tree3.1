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
  '/reports': [Role.SUPER_ADMIN, Role.CENTRAL_ADMIN, Role.BRANCH_ADMIN],
  '/imports': [Role.SUPER_ADMIN, Role.BRANCH_ADMIN],
  '/audit': [Role.SUPER_ADMIN, Role.CENTRAL_ADMIN],
  '/media-operations': [Role.SUPER_ADMIN],
  '/settings': [Role.SUPER_ADMIN],
};

const PORTAL_ROLES: string[] = [Role.SUPER_ADMIN, Role.CENTRAL_ADMIN, Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER];
const EDITOR_PAGES = ['/cultural', '/notifications', '/profile', '/mfa', '/devices'];

/** A Culture editor who is no admin: they write and check stories, and nothing else here is theirs. */
export const isEditorOnly = (roles: string[]) =>
  roles.includes(Role.CULTURAL_HISTORIAN) && !roles.some((role) => PORTAL_ROLES.includes(role));

const editorPage = (href: string) => EDITOR_PAGES.some((page) => new RegExp(`^${page}(?:[/?]|$)`).test(href));

/** Where somebody lands after signing in: the page they asked for, or the first one that is theirs. */
export const landingPage = (next: string | null, roles: string[]) =>
  isEditorOnly(roles) && !(next && editorPage(next)) ? '/cultural' : next;

export const mayOpen = (href: string, roles: string[]) =>
  isEditorOnly(roles) ? editorPage(href) : !PAGE_ROLES[href] || PAGE_ROLES[href].some((role) => roles.includes(role));
