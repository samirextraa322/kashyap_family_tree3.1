import { Role, type MyFamiliesDto } from '@kashyap/contracts';

export type FamilyAdminRole = 'OWNER' | 'ADMIN';

export interface FamilyAdminInfo {
  familyId: string;
  name: string;
  role: FamilyAdminRole;
  /** Also has a task in the app itself: then nothing is hidden, the family's own tools are added. */
  hasAppRole?: boolean;
}

export type FamilyLookupStatus = 'idle' | 'loading' | 'ready' | 'error';

export interface FamilyAccess {
  localRights?: { owner: boolean; admin: boolean; assignments: Array<{role: string; branchId: string}> };
  status: FamilyLookupStatus;
  family: FamilyAdminInfo | null;
}

/** Roles that always see the full admin portal, regardless of family membership. */
export const GLOBAL_NON_FAMILY_ROLES: readonly Role[] = [Role.SUPER_ADMIN, Role.CENTRAL_ADMIN];

/** Roles allowed by the server to archive or bring back a person record (POST /genealogy/people/:id/archive and /restore). */
export const ARCHIVE_PERSON_ROLES: readonly Role[] = [Role.SUPER_ADMIN, Role.CENTRAL_ADMIN];

/** Roles allowed by the server to moderate chat reports without family-admin status. */
export const CENTRAL_CHAT_MOD_ROLES: readonly Role[] = [
  Role.SUPER_ADMIN,
  Role.CENTRAL_ADMIN,
  Role.COMMUNITY_MODERATOR,
];

export const IDLE_FAMILY_ACCESS: FamilyAccess = { status: 'idle', family: null };
export const LOADING_FAMILY_ACCESS: FamilyAccess = { status: 'loading', family: null };

export function needsFamilyLookup(roles: readonly string[]): boolean {
  return (
    roles.length > 0 &&
    !roles.some((role) => GLOBAL_NON_FAMILY_ROLES.includes(role as Role))
  );
}

/**
 * Reads GET /families/mine and picks the active OWNER/ADMIN family (or the first one).
 * Throws on malformed responses so callers fail closed instead of treating junk as "not a family admin".
 */
export function pickFamilyAdmin(payload: unknown): FamilyAdminInfo | null {
  if (!payload || typeof payload !== 'object' || !Array.isArray((payload as MyFamiliesDto).families)) {
    throw new Error('Unexpected response from /families/mine');
  }
  const { families } = payload as MyFamiliesDto;
  const adminFamilies = families.filter(
    (entry) =>
      entry &&
      typeof entry === 'object' &&
      typeof entry.familyId === 'string' &&
      entry.familyId.trim().length > 0 &&
      (entry.role === 'OWNER' || entry.role === 'ADMIN'),
  );
  if (adminFamilies.length === 0) return null;
  const chosen = adminFamilies.find((entry) => entry.isActive) ?? adminFamilies[0];
  const nameEnglish = typeof chosen.nameEnglish === 'string' ? chosen.nameEnglish.trim() : '';
  const nameNepali = typeof chosen.nameNepali === 'string' ? chosen.nameNepali.trim() : '';
  return {
    familyId: chosen.familyId,
    name: nameEnglish || nameNepali,
    role: chosen.role as FamilyAdminRole,
    ...((payload as MyFamiliesDto).hasAppRole === true ? { hasAppRole: true } : {}),
  };
}

/**
 * True only when GET /families/mine succeeded and returned OWNER/ADMIN for an account
 * without SUPER_ADMIN or CENTRAL_ADMIN.
 * Safe to use for unlocking family-admin features (disputes, chat reports).
 */
export function isFamilyOnlyAdmin(roles: readonly string[], access: FamilyAccess): boolean {
  if (access.localRights) return access.localRights.owner || access.localRights.admin;
  return needsFamilyLookup(roles) && access.status === 'ready' && access.family !== null;
}

/**
 * True whenever family-only restrictions must apply:
 * - confirmed family-only OWNER/ADMIN, OR
 * - while GET /families/mine is still loading or failed for an account without a global role.
 * Fails closed so forbidden menu items and pages never appear or flash.
 */
export function isFamilyRestricted(roles: readonly string[], access: FamilyAccess): boolean {
  if (access.localRights) return (access.localRights.owner || access.localRights.admin) && roles.length === 0;
  // A Culture editor's pages never depend on a family.
  if (roles.includes(Role.CULTURAL_HISTORIAN)) return false;
  return needsFamilyLookup(roles) && (access.status !== 'ready' || (access.family !== null && !access.family.hasAppRole));
}

export function familyAdminRoleLabel(family: FamilyAdminInfo | null): 'Family owner' | 'Family admin' | null {
  if (!family) return null;
  return family.role === 'OWNER' ? 'Family owner' : 'Family admin';
}

export function canArchivePeople(roles: readonly string[]): boolean {
  return roles.some((role) => ARCHIVE_PERSON_ROLES.includes(role as Role));
}

export function canViewClaimDisputes(roles: readonly string[], access: FamilyAccess): boolean {
  if (access.localRights) return access.localRights.owner || access.localRights.admin;
  return roles.includes(Role.SUPER_ADMIN) || isFamilyOnlyAdmin(roles, access);
}

export function canModerateChatReports(roles: readonly string[], access: FamilyAccess): boolean {
  if (access.localRights) return access.localRights.owner || access.localRights.admin || access.localRights.assignments.some(a => a.role === Role.COMMUNITY_MODERATOR);
  return (
    roles.some((role) => CENTRAL_CHAT_MOD_ROLES.includes(role as Role)) ||
    isFamilyOnlyAdmin(roles, access)
  );
}

/** Auto-generated family branch codes (FAM-<hex>) are internal and must never be shown to users. */
export function isFamilyBranchCode(code: string | null | undefined): boolean {
  return typeof code === 'string' && /^FAM-[0-9a-f]+$/i.test(code.trim());
}

export function visibleBranchCode(code: string | null | undefined): string | null {
  if (typeof code !== 'string') return null;
  const trimmed = code.trim();
  if (!trimmed || isFamilyBranchCode(trimmed)) return null;
  return trimmed;
}

export function branchDisplayLabel(
  branch: {
    nameEnglish?: string | null;
    nameNepali?: string | null;
    name_nepali?: string | null;
    code?: string | null;
  },
  fallback = 'Family branch',
  englishOnly = false,
): string {
  const en = typeof branch.nameEnglish === 'string' ? branch.nameEnglish.trim() : '';
  if (en) return en;
  if (!englishOnly) {
    const ne =
      typeof branch.nameNepali === 'string'
        ? branch.nameNepali.trim()
        : typeof branch.name_nepali === 'string'
        ? branch.name_nepali.trim()
        : '';
    if (ne) return ne;
  }
  return visibleBranchCode(branch.code) ?? fallback;
}

/** A branch task permits controls only on the branches explicitly listed for this family. */
export function canEditFamilyRecords(roles: readonly string[], access: FamilyAccess, branchId?: string | null): boolean {
  if (!access.localRights) return roles.some(role => [Role.SUPER_ADMIN, Role.CENTRAL_ADMIN, Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER].includes(role as Role));
  const rights = access.localRights;
  return rights.owner || rights.admin || rights.assignments.some(assignment =>
    [Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER].includes(assignment.role as Role) && (!branchId || assignment.branchId === branchId));
}
