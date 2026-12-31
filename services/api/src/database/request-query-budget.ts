import { AsyncLocalStorage } from 'async_hooks';
import type { Request, Response, NextFunction } from 'express';

const budgets = new AsyncLocalStorage<boolean>();
export const requestQueryTimeout = (): number | undefined => budgets.getStore() ? 15_000 : undefined;
/** Background jobs, startup/migrations and explicitly long admin operations keep their existing budgets. */
export function requestQueryBudget(req: Request, _res: Response, next: NextFunction): void {
  const longJob = /^\/admin\/(genealogy-imports|retention|media)(\/|$)/i.test(req.path)
    || /^\/media-operations(\/|$)/i.test(req.path)
    || /^\/(me|profile)\/(export|retention\/review)\/?$/i.test(req.path);
  budgets.run(!longJob, next);
}
