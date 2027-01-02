/**
 * Maximum chat websocket connections per API process (doc 01 §7 targets 1,000 concurrent).
 * CHAT_SOCKET_MAX_CONNECTIONS (100-20000) overrides the default of 500, so a larger server can
 * raise it without a code change. Above the cap, upgrades get 503 and clients retry.
 */
import { NUMBER_SETTINGS, envNumber } from '../../platform/config/env-read';
export const DEFAULT_CHAT_SOCKET_CAP = NUMBER_SETTINGS.CHAT_SOCKET_MAX_CONNECTIONS.fallback;

export function chatSocketCap(env: NodeJS.ProcessEnv = process.env): number {
  return envNumber('CHAT_SOCKET_MAX_CONNECTIONS', env);
}

/**
 * No single caller may take every place. Only sockets that have not signed in yet count against an address
 * (a family shares one home address, and a proxy may hide them all), so signed-in members never crowd each
 * other out; after sign-in the limit is per member, enough for several devices and tabs.
 */
export const MAX_PENDING_SOCKETS_PER_ADDRESS = 20;
export const MAX_SOCKETS_PER_MEMBER = 10;

/** The caller's address, trusting the same number of proxy hops as the HTTP side (TRUST_PROXY). */
export function socketAddress(remote: string | undefined, forwardedFor: string | undefined, hops: false | number): string {
  const chain = [remote ?? '', ...(hops && forwardedFor ? forwardedFor.split(',').map((s) => s.trim()).reverse() : [])];
  return chain[Math.min(hops || 0, chain.length - 1)];
}

/** Open places per key. take() answers null when the key is full, otherwise a release that runs once. */
export class SocketPlaces {
  private readonly open = new Map<string, number>();
  constructor(private readonly limit: number) {}

  take(key: string): (() => void) | null {
    const now = this.open.get(key) ?? 0;
    if (now >= this.limit) return null;
    this.open.set(key, now + 1);
    let released = false;
    return () => {
      if (released) return;
      released = true;
      const left = (this.open.get(key) ?? 1) - 1;
      if (left) this.open.set(key, left);
      else this.open.delete(key);
    };
  }
}
