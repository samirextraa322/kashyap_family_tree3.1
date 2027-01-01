import type { INestApplicationContext } from '@nestjs/common';
import type { Server } from 'http';

let draining = false;
export const isDraining = (): boolean => draining;

/** A deadline bounds waiting, not the underlying operation. Callers must stop admissions first. */
export async function bounded<T>(work: Promise<T>, ms: number, fallback: T): Promise<T> {
  let timer: NodeJS.Timeout | undefined;
  try { return await Promise.race([work, new Promise<T>(resolve => { timer = setTimeout(() => resolve(fallback), ms); })]); }
  finally { if (timer) clearTimeout(timer); }
}

const passes = new Map<NodeJS.Timeout, { stop: () => void; done: () => Promise<unknown> }>();
/** Keep the actual pass, rather than only its timer; never overlap timer passes. */
export function trackedInterval(work: () => Promise<unknown>, ms: number): NodeJS.Timeout {
  let current: Promise<unknown> = Promise.resolve();
  let busy = false;
  const timer = setInterval(() => {
    if (draining || busy) return;
    busy = true;
    current = Promise.resolve().then(work).catch(() => undefined).finally(() => { busy = false; });
  }, ms);
  passes.set(timer, { stop: () => clearInterval(timer), done: () => current });
  return timer;
}
export async function stopInterval(timer: NodeJS.Timeout | null | undefined): Promise<void> {
  if (!timer) return;
  clearInterval(timer);
  const pass = passes.get(timer);
  if (pass) { await bounded(pass.done(), 2000, undefined); passes.delete(timer); }
}

const jobs = new Set<() => Promise<unknown>>();
const registeredJobs = new WeakSet<object>();
export function registerDrainJob(job: { onModuleDestroy(): Promise<unknown> }): void {
  if (registeredJobs.has(job)) return;
  registeredJobs.add(job);
  jobs.add(async () => {
    const stop = job.onModuleDestroy.bind(job);
    const done = bounded(Promise.resolve().then(stop), 2000, undefined);
    // Nest destruction reuses the bounded stop instead of awaiting a hung pass again.
    job.onModuleDestroy = () => done;
    await done;
  });
}

interface DrainOptions {
  http?: Server;
  sockets?: () => Promise<void>;
  exit?: (code: number) => void;
  requestMs?: number;
  totalMs?: number;
}
/** Own signals: Nest's destroy hooks precede HTTP disposal in the installed Nest 11. */
export function installDrain(app: Pick<INestApplicationContext, 'close'>, options: DrainOptions = {}): () => void {
  let stopping: Promise<void> | undefined;
  const exit = options.exit ?? ((code: number) => process.exit(code));
  const signal = () => {
    if (stopping) return;
    draining = true;
    const deadline = setTimeout(() => exit(1), options.totalMs ?? 25000);
    for (const pass of passes.values()) pass.stop();
    const sockets = options.sockets?.() ?? Promise.resolve();
    stopping = (async () => {
      if (options.http) {
        const closed = new Promise<void>(resolve => options.http!.close(() => resolve()));
        options.http.closeIdleConnections();
        await bounded(Promise.all([closed, sockets]).then(() => undefined), options.requestMs ?? 20000, undefined);
        options.http.closeAllConnections();
      }
      await bounded(Promise.allSettled([
        ...[...passes.values()].map(pass => pass.done()),
        ...[...jobs].map(stop => Promise.resolve().then(stop)),
      ]), 2000, []);
      jobs.clear();
      passes.clear();
      await app.close();
      clearTimeout(deadline);
      exit(0);
    })().catch(() => { clearTimeout(deadline); exit(1); });
  };
  process.on('SIGTERM', signal);
  process.on('SIGINT', signal);
  return () => { process.off('SIGTERM', signal); process.off('SIGINT', signal); };
}
