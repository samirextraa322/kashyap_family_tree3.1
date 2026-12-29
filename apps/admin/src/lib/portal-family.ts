/** Family selection belongs to this document, never localStorage or the account session. */
export interface PortalFamily {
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
      (family.role === 'OWNER' || family.role === 'ADMIN' || family.placeRole === 'BRANCH_ADMIN');
  });
}

export function choosePortalFamily(families: PortalFamily[], requested: string | null): PortalFamily | null {
  // An explicit unavailable destination must never fall back, even with one remaining place.
  if (requested !== null) return families.find(family => family.familyId === requested) ?? null;
  return families.length === 1 ? families[0] : null;
}

export function isSystemPage(path: string): boolean {
  return ['/members', '/invitations', '/settings', '/media-operations'].some(base => path === base || path.startsWith(`${base}/`));
}

export function isAccountRequest(input: string): boolean {
  const path = new URL(input, 'http://portal.invalid').pathname;
  return /^\/(auth(?:\/|$)|capabilities$|families\/mine$)/.test(path);
}

export function queuedForFamily(row: { familyId?: string }, scope: { enabled: boolean; familyId: string | null }): boolean {
  return scope.enabled ? scope.familyId !== null && row.familyId === scope.familyId : row.familyId === undefined;
}
