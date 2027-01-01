import { DatabaseService } from '../../src/database/database.service';

interface QueryCountReport {
  total: number;
  repeated: Array<{ count: number; sql: string }>;
}

/**
 * Counts every SQL statement sent through DatabaseService (both pool queries and transaction client queries).
 */
export async function countQueries<T>(db: DatabaseService, run: () => Promise<T>): Promise<{ result: T; report: QueryCountReport }> {
  const counts = new Map<string, number>();
  let total = 0;
  const record = (text: unknown) => {
    total++;
    const raw = typeof text === 'string' ? text : (text as { text?: string } | null)?.text ?? '<unknown>';
    const norm = raw.replace(/\s+/g, ' ').trim().slice(0, 110);
    counts.set(norm, (counts.get(norm) ?? 0) + 1);
  };

  const origGetClient = db.getClient.bind(db);
  const active = new Set<(error?: Error | boolean) => void>();
  const clientSpy = jest.spyOn(db, 'getClient').mockImplementation(async () => {
    const client = await origGetClient();
    const query = client.query;
    const release = client.release;
    let released = false;
    const finish = (error?: Error | boolean) => {
      if (released) return;
      released = true;
      active.delete(finish);
      release.call(client, error);
    };
    active.add(finish);
    // Never assign through DatabaseService's proxy: that would overwrite the physical client.
    return new Proxy(client, {
      get(target, property) {
        if (property === 'release') return finish;
        if (property === 'query') return (...args: unknown[]) => {
          record(args[0]);
          return Reflect.apply(query, client, args);
        };
        return Reflect.get(target, property);
      },
    });
  });

  try {
    const result = await run();
    const repeated = [...counts.entries()]
      .filter(([, count]) => count > 1)
      .sort((a, b) => b[1] - a[1])
      .map(([sql, count]) => ({ count, sql }));
    return { result, report: { total, repeated } };
  } finally {
    clientSpy.mockRestore();
    // A failed callback may have abandoned a checkout (including an open transaction).
    for (const release of active) release(true);
  }
}

