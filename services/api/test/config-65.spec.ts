import { NestFactory } from '@nestjs/core';
import { loadAppConfig } from '../src/platform/config/app-config';
import { unknownOriginMiddleware } from '../src/security/cookie-origin.middleware';
jest.mock('../src/app.module', () => ({ AppModule: class {} }));
jest.mock('@nestjs/core', () => ({ ...jest.requireActual('@nestjs/core'), NestFactory: { create: jest.fn() } }));

describe('CONFIG-65 configuration mistakes', () => {
  const saved = { ...process.env };
  afterEach(() => { process.env = { ...saved }; jest.clearAllMocks(); });
  it('CONFIG-65-1 refuses an untrusted CORS origin without passing an error to Nest', async () => {
    process.env.NODE_ENV = 'production';
    process.env.JWT_SECRET = 'x'.repeat(32);
    process.env.DATABASE_URL = 'postgresql://fiction:fiction@db.invalid/app';
    process.env.REDIS_URL = 'rediss://redis.invalid';
    delete process.env.ROLE;
    process.env.CORS_ORIGINS = 'https://admin.example.invalid';
    const enableCors = jest.fn();
    const app = { use: jest.fn(), useBodyParser: jest.fn(), enableCors,
      getHttpServer: () => ({}),
      getHttpAdapter: () => ({ getInstance: () => ({ set: jest.fn() }) }),
      enableShutdownHooks: jest.fn(), useGlobalPipes: jest.fn(), listen: jest.fn() };
    (NestFactory.create as jest.Mock).mockResolvedValue(app);
    jest.isolateModules(() => require('../src/main'));
    await new Promise(resolve => setImmediate(resolve));
    const options = enableCors.mock.calls[0][0] as { origin: (origin: string | undefined, callback: (error: Error | null, allowed: boolean) => void) => void };
    const callback = jest.fn();
    options.origin('https://stranger.invalid', callback);
    expect(callback).toHaveBeenLastCalledWith(null, false);
    options.origin('https://admin.example.invalid', callback);
    expect(callback).toHaveBeenLastCalledWith(null, true);
    options.origin(undefined, callback);
    expect(callback).toHaveBeenLastCalledWith(null, true);
  });
  it('CONFIG-65-1 stops a request of an unknown website before any handler, with and without a sign-in', () => {
    const guard = unknownOriginMiddleware(origin => origin === 'https://admin.example.invalid');
    const ask = (method: string, origin?: string) => {
      const next = jest.fn(); const json = jest.fn(); const status = jest.fn(() => ({ json }));
      guard({ method, originalUrl: '/auth/login', headers: { ...(origin === undefined ? {} : { origin }) } } as never, { status } as never, next);
      return { ran: next.mock.calls.length, status: status.mock.calls[0] };
    };
    for (const method of ['GET', 'POST', 'OPTIONS']) {
      expect(ask(method, 'https://stranger.invalid')).toEqual({ ran: 0, status: [403] });
      expect(ask(method, 'null')).toEqual({ ran: 0, status: [403] });
      expect(ask(method, 'https://admin.example.invalid').ran).toBe(1);
      // The phone app sends no Origin.
      expect(ask(method).ran).toBe(1);
    }
  });
  it('CONFIG-65-2 catches a malformed database port at startup', () => {
    for (const DB_PORT of ['5432oops', '-1', '65536']) expect(() => loadAppConfig({ DB_PORT })).toThrow('DB_PORT');
    for (const DB_PORT of [undefined, '', '5432']) expect(() => loadAppConfig({ DB_PORT })).not.toThrow();
  });
  it('CONFIG-65-3 catches a malformed Redis port at startup', () => {
    for (const REDIS_PORT of ['6379oops', '-1', '65536']) expect(() => loadAppConfig({ REDIS_PORT })).toThrow('REDIS_PORT');
    for (const REDIS_PORT of [undefined, '', '6379']) expect(() => loadAppConfig({ REDIS_PORT })).not.toThrow();
  });
  it('CONFIG-65-4 catches an email provider typo instead of silently selecting Brevo', () => {
    expect(() => loadAppConfig({ EMAIL_PROVIDER: 'resned' })).toThrow('EMAIL_PROVIDER');
    for (const EMAIL_PROVIDER of [undefined, '', 'brevo', 'resend', 'capture']) expect(() => loadAppConfig({ NODE_ENV: 'test', EMAIL_PROVIDER })).not.toThrow();
  });
  it('CONFIG-65-5 refuses a portal backend path with no proxy destination', () => {
    process.env.NEXT_PUBLIC_API_URL = '/backend';
    delete process.env.ADMIN_API_ORIGIN;
    expect(() => jest.isolateModules(() => require('../../../apps/admin/next.config.js'))).toThrow('ADMIN_API_ORIGIN');
    process.env.ADMIN_API_ORIGIN = 'https://api.example.invalid';
    expect(() => jest.isolateModules(() => require('../../../apps/admin/next.config.js'))).not.toThrow();
    delete process.env.NEXT_PUBLIC_API_URL;
    delete process.env.ADMIN_API_ORIGIN;
    expect(() => jest.isolateModules(() => require('../../../apps/admin/next.config.js'))).not.toThrow();
  });
});
