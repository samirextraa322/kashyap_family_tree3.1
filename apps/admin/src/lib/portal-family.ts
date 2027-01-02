/** Family selection belongs to this document, never localStorage or the account session. */
export interface PortalFamily {
  rights?: { owner: boolean; admin: boolean; assignments: Array<{role: string; branchId: string}> };
  pictureUrl?: string | null;
  familyId: string;
  nameEnglish?: string | null;
  role: string;
  placeRole?: string;
  placeVersion?: string;
}

export function administrableFamilies(payload: unknown): PortalFamily[] {
  if (!payload || typeof payload !== 'object' || !('families' in payload) || !Array.isArray(payload.families)) {
    throw new Error('Family list unavailable');
  }
  return payload.families.filter((entry: unknown): entry is PortalFamily => {
    if (!entry || typeof entry !== 'object') return false;
    const family = entry as PortalFamily;
    return typeof family.familyId === 'string' && /^[a-f0-9-]{36}$/i.test(family.familyId) &&
      (family.rights?.owner || family.rights?.admin || family.rights?.assignments.some(a => ['BRANCH_ADMIN', 'BRANCH_VERIFIER', 'COMMUNITY_MODERATOR', 'CULTURAL_HISTORIAN'].includes(a.role)) || family.role === 'OWNER' || family.role === 'ADMIN' || family.placeRole === 'BRANCH_ADMIN');
  });
}

export function choosePortalFamily(families: PortalFamily[], requested: string | null): PortalFamily | null {
  // An explicit unavailable destination must never fall back, even with one remaining place.
  if (requested !== null) return families.find(family => family.familyId === requested) ?? null;
  return families.length === 1 ? families[0] : null;
}

export function isSystemPage(path: string): boolean {
  return ['/members', '/invitations', '/settings', '/media-operations', '/audit', '/removal-requests', '/how-it-is-going'].some(base => path === base || path.startsWith(`${base}/`));
}

export function isAccountRequest(input: string): boolean {
  const path = new URL(input, 'http://portal.invalid').pathname;
  return /^\/(auth(?:\/|$)|capabilities$|families\/mine$)/.test(path);
}

export function queuedForFamily(row: { familyId?: string }, scope: { enabled: boolean; familyId: string | null }): boolean {
  return row.familyId === undefined || (scope.enabled && scope.familyId !== null && row.familyId === scope.familyId);
}

/** Until explicit activation, legacy pages render synchronously, even on lookup failure. */
export function portalBoundaryDecision(positive: boolean, hasScope: boolean, failed = false): 'legacy' | 'pending' | 'scoped' | 'unavailable' {
  return !positive ? 'legacy' : hasScope ? 'scoped' : failed ? 'unavailable' : 'pending';
}

export function localPortalRoles(family: PortalFamily | null): string[] {
  return family?.rights?.assignments.map(a => a.role).filter(role =>
    ['BRANCH_ADMIN', 'BRANCH_VERIFIER', 'COMMUNITY_MODERATOR', 'CULTURAL_HISTORIAN'].includes(role)) ?? [];
}

/** Older account queues remain readable, but never guess a destination family for their writes. */
export function sendableForFamily(row: {familyId?:string}, scope: {enabled:boolean;familyId:string|null}): boolean {
  return scope.enabled ? scope.familyId !== null && row.familyId === scope.familyId : row.familyId === undefined;
}
