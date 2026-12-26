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
    known.clear();
    owner = userId;
  }
  known.add(token);
  latest = token;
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

export async function apiFetch(input: string, init?: RequestInit): Promise<Response> {
  const headers = new Headers(init?.headers);
  const sent = headers.get('Authorization')?.replace(/^Bearer /, '');
  if (!sent || !known.has(sent)) return fetch(input, init);
  const send = (token: string) => {
    if (token === sent) return fetch(input, init);
    headers.set('Authorization', `Bearer ${token}`);
    return fetch(input, { ...init, headers });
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
