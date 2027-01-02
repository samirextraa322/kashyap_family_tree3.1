import { AsyncLocalStorage } from 'async_hooks';
import type { Request, Response, NextFunction } from 'express';

const budgets = new AsyncLocalStorage<{ bounded: boolean; active: number; waiting: Array<{ grant: () => void; cancel: () => void }>; readOnly: boolean; snapshotAllowed: boolean; revision: number; privateBranches?: boolean; otherFamilies?: boolean; reads: Map<string, Promise<unknown>> }>();
export const requestQueryTimeout = (): number | undefined => budgets.getStore()?.bounded ? 15_000 : undefined;
/** Background jobs, startup/migrations and explicitly long admin operations keep their existing budgets. */
export function requestQueryBudget(req: Request, res: Response, next: NextFunction): void {
  const longJob = /^\/admin\/(genealogy-imports|retention|media)(\/|$)/i.test(req.path)
    || /^\/media-operations(\/|$)/i.test(req.path)
    || /^\/(me|profile)\/(export|retention\/review)\/?$/i.test(req.path);
  const budget = {bounded: !longJob, active: 0, waiting: [] as Array<{ grant: () => void; cancel: () => void }>,
    revision: 0, readOnly: req.method === 'GET' || req.method === 'HEAD', snapshotAllowed: req.method === 'GET' || req.method === 'HEAD', reads: new Map<string, Promise<unknown>>(), privateBranches: undefined as boolean | undefined,
    otherFamilies: undefined as boolean | undefined};
  const close = () => {budget.snapshotAllowed = false; budget.readOnly = false; budget.reads.clear(); budget.privateBranches = undefined; budget.otherFamilies = undefined;};
  res.once?.('finish', close);
  res.once?.('close', close);
  budgets.run(budget, next);
}

/** At most two connections; nested acquisitions fail after the pool’s former five-second wait. */
export async function reserveRequestConnection(): Promise<() => void> {
  const budget = budgets.getStore();
  if (!budget) return () => {};
  if (budget.active >= 2) await new Promise<void>((resolve, reject) => {
    const remove = () => { const index = budget.waiting.indexOf(waiter); if (index >= 0) budget.waiting.splice(index, 1); clearTimeout(timer); };
    const waiter = {
      grant: () => { remove(); resolve(); },
      cancel: () => { remove(); reject(new Error('DATABASE_REQUEST_CONNECTION_TIMEOUT')); },
    };
    const timer = setTimeout(waiter.cancel, 5000);
    budget.waiting.push(waiter);
  });
  else budget.active++;
  let released = false;
  return () => {
    if (released) return;
    released = true;
    const next = budget.waiting.shift();
    if (next) next.grant(); else budget.active--;
  };
}

/** Reuse this fresh sign-in fact only inside the same read-only HTTP request. */
export function rememberRequestPrivateBranches(value: boolean): void {
  const budget = budgets.getStore();
  if (budget?.readOnly) budget.privateBranches = value;
}
export function requestPrivateBranches(): boolean | undefined { return budgets.getStore()?.privateBranches; }

/** Whether any family besides the first exists: the same rule as for private branches above. */
export function rememberRequestOtherFamilies(value: boolean): void {
  const budget = budgets.getStore();
  if (budget?.readOnly) budget.otherFamilies = value;
}
export function requestOtherFamilies(): boolean | undefined { return budgets.getStore()?.otherFamilies; }

/** Deduplicate a read within a GET only; no answer outlives its HTTP request. */
export function requestRead<T>(key: string, read: () => Promise<T>): Promise<T> {
  const budget = budgets.getStore();
  if (!budget?.readOnly) return read();
  const existing = budget.reads.get(key);
  if (existing) return existing as Promise<T>;
  const pending = read();budget.reads.set(key, pending);
  return pending;
}

/** A GET handler can write; discard privacy answers before its writes. */
export function invalidateRequestReads(): void {
  const budget = budgets.getStore();
  if (budget) { budget.revision++; budget.readOnly = false; budget.reads.clear(); budget.privateBranches = undefined; budget.otherFamilies = undefined; }
}

export const requestSigninReusable = (): boolean => budgets.getStore()?.readOnly !== false;

// Annotate only the execution of an audited pure read, including read-only CTEs.
const pureReads = new AsyncLocalStorage<boolean>();
export const pureRequestRead = <T>(execute: () => T): T => pureReads.run(true, execute);
export const isPureRequestRead = (): boolean => pureReads.getStore() === true;

/** Authentication has just fetched a new authority snapshot after photo initialization.
 * Discard all earlier answers before permitting reuse of this fresh GET snapshot.
 * Handler writes still disable reuse for the rest of the request.
 */
export function beginSigninReadSnapshot(): void {
  const budget = budgets.getStore();
  if (budget?.snapshotAllowed) {
    budget.revision++; budget.reads.clear(); budget.privateBranches = undefined; budget.otherFamilies = undefined; budget.readOnly = true;
  }
}

export const requestReadRevision = (): number => budgets.getStore()?.revision ?? 0;
