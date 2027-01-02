import type { Pool, PoolClient } from 'pg';
import { requestQueryTimeout } from '../../src/database/request-query-budget';

export interface Trip { sql: string; start: number; end: number; }

/** Records every physical statement a request sends, with an artificial wait on the wire, as a far-away
 * database would give. Background jobs on the same pool are left out. Parameters and rows are never kept.
 */
export function tripRecorder(pool: Pool, delayMs: number) {
  let trips: Trip[] = [];
  const originals = new Map<PoolClient, PoolClient['query']>();
  const connect = pool.connect;
  pool.connect = (async () => {
    const ofRequest = requestQueryTimeout() !== undefined;
    const client = await Reflect.apply(connect, pool, []) as PoolClient;
    if (!ofRequest) return client;
    const query = client.query;
    originals.set(client, query);
    client.query = (async (...args: unknown[]) => {
      const trip = { sql: typeof args[0] === 'string' ? args[0] : (args[0] as { text: string }).text, start: performance.now(), end: 0 };
      trips.push(trip);
      await new Promise<void>(resolve => setTimeout(resolve, delayMs));
      try { return await Reflect.apply(query, client, args); }
      finally { trip.end = performance.now(); }
    }) as PoolClient['query'];
    return client;
  }) as typeof pool.connect;
  const released = (_error: Error | undefined, client: PoolClient) => {
    const query = originals.get(client);
    if (query) { client.query = query; originals.delete(client); }
  };
  pool.on('release', released);
  return {
    take: (): Trip[] => { const taken = trips; trips = []; return taken; },
    stop: () => { pool.connect = connect; pool.removeListener('release', released); },
  };
}

/** The longest chain of trips in which each starts after the one before it ended: the trips the user waits for. */
export function tripsInARow(trips: Trip[]): number {
  let count = 0, free = -Infinity;
  for (const trip of [...trips].sort((a, b) => a.end - b.end)) {
    if (trip.start >= free) { count++; free = trip.end; }
  }
  return count;
}

export type TripKind = 'sign-in' | 'set' | 'transaction' | 'family' | 'other';
export function tripKind(sql: string): TripKind {
  if (/FROM user_sessions s WHERE s\.id=\$2/.test(sql)) return 'sign-in';
  if (/^\s*(SET|RESET)\b/i.test(sql)) return 'set';
  if (/^\s*(BEGIN|COMMIT|ROLLBACK|SAVEPOINT|RELEASE)\b/i.test(sql)) return 'transaction';
  if (/^\s*SELECT[\s\S]{0,400}FROM (family_memberships|families|family_branches)\b/i.test(sql)) return 'family';
  return 'other';
}
