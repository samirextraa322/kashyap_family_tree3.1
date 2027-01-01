import { AsyncLocalStorage } from 'async_hooks';
import type { Request, Response, NextFunction } from 'express';

const budgets = new AsyncLocalStorage<{ bounded: boolean; active: number; waiting: Array<() => void>; readOnly: boolean; privateBranches?: boolean; reads: Map<string, Promise<unknown>> }>();
export const requestQueryTimeout = (): number | undefined => budgets.getStore()?.bounded ? 15_000 : undefined;
/** Background jobs, startup/migrations and explicitly long admin operations keep their existing budgets. */
export function requestQueryBudget(req: Request, res: Response, next: NextFunction): void {
  const longJob = /^\/admin\/(genealogy-imports|retention|media)(\/|$)/i.test(req.path)
    || /^\/media-operations(\/|$)/i.test(req.path)
    || /^\/(me|profile)\/(export|retention\/review)\/?$/i.test(req.path);
  const budget = {bounded: !longJob, active: 0, waiting: [] as Array<() => void>,
    readOnly: req.method === 'GET' || req.method === 'HEAD', reads: new Map<string, Promise<unknown>>(), privateBranches: undefined as boolean | undefined};
  res.once?.('finish', () => {budget.readOnly = false;budget.reads.clear();budget.privateBranches = undefined;});
  budgets.run(budget, next);
}

/** A request may hold at most two pool connections, including transactions. */
export async function reserveRequestConnection(): Promise<() => void> {
  const budget = budgets.getStore();
  if (!budget) return () => {};
  if (budget.active >= 2) await new Promise<void>(resolve => budget.waiting.push(resolve));
  else budget.active++;
  let released = false;
  return () => {
    if (released) return;
    released = true;
    const next = budget.waiting.shift();
    if (next) next(); else budget.active--;
  };
}

/** Reuse this fresh sign-in fact only inside the same read-only HTTP request. */
export function rememberRequestPrivateBranches(value: boolean): void {
  const budget = budgets.getStore();
  if (budget?.readOnly) budget.privateBranches = value;
}
export function requestPrivateBranches(): boolean | undefined { return budgets.getStore()?.privateBranches; }

/** Deduplicate a read within a GET only; no answer outlives its HTTP request. */
export function requestRead<T>(key: string, read: () => Promise<T>): Promise<T> {
  const budget = budgets.getStore();
  if (!budget?.readOnly) return read();
  const existing = budget.reads.get(key);
  if (existing) return existing as Promise<T>;
  const pending = read();budget.reads.set(key, pending);
  return pending;
}
