import 'reflect-metadata';
import { readdirSync, readFileSync, statSync } from 'fs';
import { join } from 'path';
import { RequestMethod } from '@nestjs/common';
import { GUARDS_METADATA, METHOD_METADATA, PATH_METADATA } from '@nestjs/common/constants';
import { AppModule } from '../../src/app.module';
import { JwtAuthGuard } from '../../src/modules/auth/guards/jwt-auth.guard';

/**
 * Every route that answers somebody who has not signed in. A new route with no JwtAuthGuard fails this
 * test: give it the guard, or add it here on purpose with the reason it has to be open.
 */
const OPEN: Record<string, string> = {
  'GET /health': 'liveness probe; says only that the process runs',
  'GET /health/ready': 'readiness probe for the host; no family data',
  'POST /auth/otp/request': 'signing in',
  'POST /auth/otp/verify': 'signing in',
  'POST /auth/native/verify': 'signing in',
  'POST /auth/refresh': 'renews a session; the refresh token is the proof',
  'POST /auth/native/refresh': 'renews a session; the refresh token is the proof',
  'POST /auth/logout': 'checks the access or refresh token itself, so an ended sign-in can still sign out',
  'POST /auth/email/request': 'signing in',
  'POST /auth/email/verify': 'signing in',
  'POST /auth/email/native/verify': 'signing in',
  'POST /auth/email/password/login': 'signing in',
  'POST /auth/email/password/web-login': 'signing in to the portal',
  'GET /qr-join': 'QR-JOIN: says only that joining by a relative\'s QR code is switched on; 404 while off',
  'POST /qr-join/open': 'QR-JOIN: a signed-out phone that scanned a relative\'s code; the 256-bit secret is the proof, two names are the answer',
  'POST /qr-join/ask': 'QR-JOIN: a signed-out phone asks to join by a code a close relative is showing; makes nothing but a waiting request',
  'POST /qr-join/finish': 'QR-JOIN: signing in once that relative said the numbers match; the secret only the asking phone has is the proof, one use, five minutes',
  'POST /qr-join/stop': 'QR-JOIN: the asking phone stops waiting; the secret only it has is the proof, and all it can do is cancel its own waiting request',
  'POST /auth/dev/login': 'development only; 404 unless switched on, and refused at startup when deployed',
  'GET /auth/test-otp': 'automated tests only; 404 unless NODE_ENV=test',
  'POST /auth/test-clear-cooldown': 'automated tests only; 404 unless NODE_ENV=test',
  'POST /auth/test-ensure-linked-person': 'automated tests only; 404 unless NODE_ENV=test',
  'POST /privacy/removal-requests': 'somebody who is not a member asks for their record to be removed; answers nothing about it',
};

type Ctor = { new (...args: never[]): unknown; prototype: Record<string, unknown> };

function controllersOf(root: unknown): Set<Ctor> {
  const modules = new Set<unknown>();
  const controllers = new Set<Ctor>();
  const visit = (entry: any): void => {
    if (!entry) return;
    if (typeof entry.forwardRef === 'function') return visit(entry.forwardRef());
    if (modules.has(entry) || typeof entry.then === 'function') return;
    modules.add(entry);
    const type = entry.module ?? entry;
    for (const c of [...(Reflect.getMetadata('controllers', type) ?? []), ...(entry.controllers ?? [])]) controllers.add(c);
    for (const next of [...(Reflect.getMetadata('imports', type) ?? []), ...(entry.imports ?? [])]) visit(next);
  };
  visit(root);
  return controllers;
}

const paths = (value: unknown): string[] => ([] as string[]).concat((value as string | string[] | undefined) ?? '');
const signedIn = (target: unknown) =>
  ((Reflect.getMetadata(GUARDS_METADATA, target as object) ?? []) as unknown[]).includes(JwtAuthGuard);

function openRoutes(controllers: Iterable<Ctor>): string[] {
  const found: string[] = [];
  for (const controller of controllers) {
    for (const name of Object.getOwnPropertyNames(controller.prototype)) {
      const handler = Object.getOwnPropertyDescriptor(controller.prototype, name)?.value;
      if (typeof handler !== 'function') continue;
      const method: RequestMethod | undefined = Reflect.getMetadata(METHOD_METADATA, handler);
      if (method === undefined || signedIn(controller) || signedIn(handler)) continue;
      for (const base of paths(Reflect.getMetadata(PATH_METADATA, controller))) {
        for (const path of paths(Reflect.getMetadata(PATH_METADATA, handler))) {
          found.push(`${RequestMethod[method]} /${[base, path].join('/').split('/').filter(Boolean).join('/')}`);
        }
      }
    }
  }
  return found.sort();
}

const SRC = join(__dirname, '../../src');
const sources = (dir: string): string[] => readdirSync(dir).flatMap((name) => {
  const path = join(dir, name);
  return statSync(path).isDirectory() ? sources(path) : path.endsWith('.ts') ? [path] : [];
});
const matches = (pattern: RegExp) => sources(SRC).flatMap((file) =>
  (readFileSync(file, 'utf8').match(pattern) ?? []).map(() => file.slice(SRC.length + 1)));

describe('routes that answer without a sign-in', () => {
  const controllers = controllersOf(AppModule);

  it('looks at every controller in the source', () => {
    expect(controllers.size).toBe(matches(/@Controller\(/g).length);
  });

  it('are exactly the ones written down here', () => {
    expect(openRoutes(controllers)).toEqual(Object.keys(OPEN).sort());
  });

  it('has no other door: one socket, which signs in by its first message, and the API description behind its setting', () => {
    expect(matches(/\.on\('upgrade'/g)).toEqual(['modules/chat/chat.gateway.ts']);
    expect(matches(/SwaggerModule\.setup\(/g)).toEqual(['main.ts']);
    expect(readFileSync(join(SRC, 'main.ts'), 'utf8')).toMatch(/if \(docs\) SwaggerModule\.setup\(/);
    expect(matches(/implements NestMiddleware|\.useStaticAssets\(|ServeStaticModule/g)).toEqual([]);
  });
});
