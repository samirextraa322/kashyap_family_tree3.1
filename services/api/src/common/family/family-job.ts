import { familySqlScopeEnabled, requestPlace, runFamilyRequest, setRequestPlace, setRequestPlaceless } from './request-place';

type Queryable = { query<T extends Record<string, unknown>>(sql: string, params?: unknown[]): Promise<{rows:T[]}> };
const SYSTEM = '00000000-0000-4000-8000-000000000000';

/** A worker has no HTTP actor. Its source family is explicit and cannot inherit another job's context. */
export function runFamilyJob<T>(familyId: string, next: () => T): T {
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(familyId)) throw new Error('Invalid job family');
  return runFamilyRequest(() => {
    setRequestPlace({accountId:SYSTEM, familyId, personId:null,purpose:'JOB'});
    return next();
  });
}

/** A saved record of no one family (an account's own, or between two families): there is no family to choose. */
export function runFamilylessJob<T>(next: () => T): T {
  return runFamilyRequest(() => {
    setRequestPlaceless();
    return next();
  });
}

/** Bounded sequential family runs; disabled callers execute their original path with zero extra statements. */
export async function eachFamilyJob(db: Queryable, work: () => Promise<number>): Promise<number | undefined> {
  if (!familySqlScopeEnabled() || requestPlace()) return undefined;
  let after: string | null = null, total = 0;
  for (;;) {
    const families: Array<{id:string}> = (await db.query<{id:string}>(
      "SELECT id FROM families WHERE status='ACTIVE' AND ($1::uuid IS NULL OR id>$1) ORDER BY id LIMIT 100", [after])).rows;
    for (const family of families) total += await runFamilyJob(family.id, work);
    if (families.length < 100) return total;
    after = families[families.length-1].id;
  }
}
