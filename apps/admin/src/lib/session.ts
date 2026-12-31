import { isAccountRequest } from './portal-family';

/**
 * The one place admin pages send requests from. The access token lasts 15 minutes, so a request that
 * comes back 401 renews it (one renewal shared by everyone waiting) and is sent once more.
 */
type Renewer = () => Promise<string | null>;

let renewer: Renewer | null = null;
let renewal: Promise<string | null> | null = null;
let latest: string | null = null;
let owner: string | null = null;
/** Tokens this tab has held for the signed-in account; only these are ever swapped for a newer one. */
const known = new Set<string>();
const waiting: ((token: string) => void)[] = [];

export function rememberToken(token: string | null, userId?: string | null) {
  if (!token) {
    known.clear();
    latest = owner = null;
    return;
  }
  if (userId && userId !== owner) {
    configureFamilyScope(false, null);
    known.clear();
    owner = userId;
  }
  const changed = latest !== token;
  known.add(token);
  latest = token;
  if (changed && typeof window !== 'undefined') window.dispatchEvent(new Event('portal-session-renewed'));
  waiting.splice(0).forEach((resolve) => resolve(token));
}

export function latestToken(): string | null {
  return latest;
}

/** For a request a page makes as it opens, which can be before the sign-in has been restored. */
export function signedInToken(): Promise<string> {
  return latest ? Promise.resolve(latest) : new Promise((resolve) => waiting.push(resolve));
}

export function setRenewer(next: Renewer) {
  renewer = next;
}

export function renewSession(): Promise<string | null> {
  if (!renewer) return Promise.resolve(null);
  renewal ??= renewer().finally(() => {
    renewal = null;
  });
  return renewal;
}

let familyScope: { enabled: boolean; familyId: string | null; system: boolean } = { enabled: false, familyId: null, system: false };
let scopeEpoch = 0;
let scopeVersion: string | undefined;

export function configureFamilyScope(enabled: boolean, familyId: string | null, system = false, version?: string) {
  if (familyScope.enabled !== enabled || familyScope.familyId !== familyId || familyScope.system !== system || scopeVersion !== version) scopeEpoch += 1;
  familyScope = { enabled, familyId, system };
  scopeVersion = version;
}

export async function apiFetch(input: string, init?: RequestInit): Promise<Response> {
  const epoch = scopeEpoch;
  const requestOwner = owner;
  const scoped = familyScope.enabled && !isAccountRequest(input);
  if (scoped) {
    const pinned = new Headers(init?.headers);
    if (!familyScope.familyId && !familyScope.system) throw new Error('Choose a family first');
    const explicit = pinned.get('x-family-id');
    if (explicit && explicit !== familyScope.familyId) throw new Error('Family not available');
    if (familyScope.familyId) pinned.set('x-family-id', familyScope.familyId);
    init = { ...init, headers: pinned };
  }
  const checkedFetch = async (requestInit?: RequestInit) => {
    if (scoped && (epoch !== scopeEpoch || owner !== requestOwner)) throw new Error('Family changed');
    const response = await fetch(input, requestInit);
    if (scoped && (epoch !== scopeEpoch || owner !== requestOwner)) throw new Error('Family changed');
    return response;
  };
  const headers = new Headers(init?.headers);
  const sent = headers.get('Authorization')?.replace(/^Bearer /, '');
  if (!sent || !known.has(sent)) return checkedFetch(init);
  const send = (token: string) => {
    if (token === sent) return checkedFetch(init);
    headers.set('Authorization', `Bearer ${token}`);
    return checkedFetch({ ...init, headers });
  };
  const used = latest ?? sent;
  const response = await send(used);
  if (response.status !== 401 || !known.has(sent)) return response;
  // Another request may already have renewed while this one was on its way.
  const fresh = latest && latest !== used ? latest : await renewSession();
  return fresh ? send(fresh) : response;
}

/** A path inside this portal, or null. Stops `?next=` sending someone to another site. */
export function safeNext(value: string | null): string | null {
  // Browsers drop tabs and newlines from an address, so "/<tab>/host" would leave the portal.
  return value && /^\/(?![/\\])[^\\\u0000-\u001f\u007f]*$/.test(value) && !value.startsWith('/login') ? value : null;
}

/** Programmatic page destinations use the same document boundary as menu links. */
export function navigateInFamily(path: string, fallback: (path: string) => void) {
  if (!familyScope.enabled) return fallback(path);
  const url = new URL(path, window.location.href);
  if (url.origin !== window.location.origin) throw new Error('Page not available');
  if (!url.searchParams.has('family') && familyScope.familyId) url.searchParams.set('family', familyScope.familyId);
  window.location.assign(url.href);
}

export function captureFamilyScope(): { enabled: boolean; familyId: string | null } {
  return { enabled: familyScope.enabled, familyId: familyScope.familyId };
}

/** Existing unscoped drafts stay untouched; they cannot become a new family's draft. */
export function familyStorageKey(key: string): string {
  return familyScope.enabled ? `${key}:family:${familyScope.familyId ?? 'none'}` : key;
}
