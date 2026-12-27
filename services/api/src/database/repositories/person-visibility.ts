import { livingMinorSql } from '../../common/privacy/known-minor';
import { inFamilySql } from './families';

/**
 * Profile-visibility predicate shared by Person search and duplicate/match candidate lookup, so a hidden
 * Person is never returned (or scored) for a viewer who could not search for it. Extracted unchanged from
 * PersonRepository.searchPersons (E3-1); SQL uses the alias `p` for `persons`.
 */
export interface PersonVisibilityViewer {
  userId?: string;
  personId?: string;
  roles?: string[];
  roleAssignments?: Array<{ role: string; branchId?: string | null }>;
  branchIds?: string[];
  isVerifiedMember?: boolean;
  /** From FamilyCirclesService; the same answer the privacy engine uses. Absent: nobody through the family. */
  circles?: { readonly seen: ReadonlyMap<string, 'CLOSE' | 'RELATIVES' | 'LINE'> };
}

export function appendPersonVisibilityConditions(
  viewer: PersonVisibilityViewer | undefined,
  params: unknown[],
  conditions: string[],
  options: {
    includeArchived?: boolean; alsoVisible?: string; nameOnlyMatch?: () => string;
    /** People of connected families this viewer sees (family-door.ts); the one way past the family condition. */
    connected?: string[];
  } = {},
): string | undefined {
  const isSuperAdmin = viewer?.roles?.some((r) => r === 'SUPER_ADMIN' || r === 'CENTRAL_ADMIN');
  let branchAdminBranches: string[] = [];

  if (viewer?.roleAssignments && viewer.roleAssignments.length > 0) {
    // Authoritative roleAssignments present: strictly determine admin branches from assignments
    branchAdminBranches = viewer.roleAssignments
      .filter((ra) => (ra.role === 'BRANCH_ADMIN' || ra.role === 'BRANCH_VERIFIER') && ra.branchId)
      .map((ra) => ra.branchId as string);
  } else if (viewer?.branchIds && (viewer.roles?.includes('BRANCH_ADMIN') || viewer.roles?.includes('BRANCH_VERIFIER'))) {
    // Fallback only when roleAssignments is absent
    branchAdminBranches = [...viewer.branchIds];
  }

  if (isSuperAdmin && options.includeArchived) {
    // Super admin can search archived records when explicitly requested
  } else if (branchAdminBranches.length > 0 && options.includeArchived) {
    params.push(branchAdminBranches);
    conditions.push(`(p.is_archived = FALSE OR (p.is_archived = TRUE AND p.branch_id = ANY($${params.length})))`);
  } else {
    // Regular users and guests only see active records
    conditions.push('p.is_archived = FALSE');
  }

  // Everything below is inside the viewer's families, also for a main admin, whose own is the first.
  const family = inFamilySql(viewer?.userId ? `$${params.push(viewer.userId)}::uuid` : 'NULL::uuid', 'p.family_id');
  const orConnected = (own: string) =>
    options.connected?.length ? `((${own}) OR p.id = ANY($${params.push(options.connected)}::uuid[]))` : own;
  if (isSuperAdmin) {
    conditions.push(orConnected(family));
    return undefined;
  }
  // PUBLIC pages (never a living child's), the viewer's own record, their family circles, and an admin's branches.
  const open = [`(p.profile_visibility = 'PUBLIC' AND NOT ${livingMinorSql('p')})`];
  if (viewer?.userId) {
    open.push(`p.claimed_user_id = $${params.push(viewer.userId)}`);
    if (viewer.personId) open.push(`p.id = $${params.push(viewer.personId)}`);
    const seen = [...(viewer.circles?.seen ?? [])];
    const near = seen.filter(([, circle]) => circle !== 'LINE').map(([id]) => id);
    const line = seen.filter(([, circle]) => circle === 'LINE').map(([id]) => id);
    if (near.length) open.push(`p.id = ANY($${params.push(near)}::uuid[])`);
    // Of these people only name and generation are known, so nothing else may decide that they match.
    if (line.length) open.push(`(p.id = ANY($${params.push(line)}::uuid[]) AND (${options.nameOnlyMatch?.() ?? 'TRUE'}))`);
    if (branchAdminBranches.length > 0) open.push(`p.branch_id = ANY($${params.push(branchAdminBranches)})`);
  }
  const usual = `(${open.join(' OR ')})`;
  const alsoVisible = viewer?.userId ? options.alsoVisible : undefined;
  conditions.push(orConnected(`${family} AND ${alsoVisible ? `(${usual} OR (${alsoVisible}))` : usual}`));
  return alsoVisible ? usual : undefined;
}
