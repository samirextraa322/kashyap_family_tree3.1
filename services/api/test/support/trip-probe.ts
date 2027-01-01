import type { Pool, PoolClient } from 'pg';

/** Add WAN latency at the physical query boundary, including SET/BEGIN/COMMIT.
 * Install only on an idle pool; stop only after the measured request settles.
 * No SQL, parameters, results or connection configuration are retained.
 */
export function tripProbe(pool: Pool, delayMs = 20) {
  if (!Number.isFinite(delayMs) || delayMs < 0) throw new Error('Invalid trip delay');
  let calls = 0, active = 0, maximum = 0;
  const originals = new Map<PoolClient, PoolClient['query']>();
  const acquired = (client: PoolClient) => {
    if (originals.has(client)) throw new Error('Trip probe saw duplicate checkout');
    active++; maximum = Math.max(maximum, active);
    const query = client.query;
    originals.set(client, query);
    // Capture the physical method, never a DatabaseService checkout proxy.
    client.query = ((...args: unknown[]) => {
      calls++;
      return new Promise<void>(resolve => setTimeout(resolve, delayMs))
        .then(() => Reflect.apply(query, client, args));
    }) as PoolClient['query'];
  };
  const released = (_error: Error | undefined, client: PoolClient) => {
    const query = originals.get(client);
    if (!query) return;
    client.query = query;
    originals.delete(client);
    active--;
  };
  pool.on('acquire', acquired);
  pool.on('release', released);
  return {
    snapshot: () => ({ calls, active, maximum, delayMs }),
    async measure<T>(run: () => Promise<T>) {
      const start = Date.now(), before = calls;
      const result = await run();
      return { result, elapsedMs: Date.now() - start, calls: calls - before, maximum };
    },
    stop() {
      if (active) throw new Error('Trip probe still has active checkouts');
      pool.removeListener('acquire', acquired);
      pool.removeListener('release', released);
    },
  };
}
