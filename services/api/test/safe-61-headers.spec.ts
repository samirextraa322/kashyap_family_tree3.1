import type { INestApplication } from '@nestjs/common';
import type { Request, Response, NextFunction } from 'express';
import { readFileSync } from 'fs';
import { join } from 'path';
import { loadAppConfig } from '../src/platform/config/app-config';
import { applyRequestParsers } from '../src/platform/security/request-settings';
import type { NestExpressApplication } from '@nestjs/platform-express';
import { applyHttpSecurity } from '../src/platform/security/http-security';

describe('SAFE-61 HTTP headers without opening sockets', () => {
 it('denies framing, suppresses referrers and removes framework headers', () => {
  let middleware!: (req: Request, res: Response, next: NextFunction) => void;
  const app = {
   getHttpAdapter: () => ({ getInstance: () => ({ set: jest.fn() }) }),
   getHttpServer: () => ({}),
   use: (fn: typeof middleware) => { middleware = fn; },
  } as unknown as INestApplication;
  applyHttpSecurity(app, loadAppConfig({ NODE_ENV:'test' }));
  const headers: Record<string, string> = { 'x-powered-by':'fictional' };
  const req = { headers: {}, method:'GET' } as Request;
  const res = { setHeader: (key: string, value: string) => { headers[key.toLowerCase()] = value; }, removeHeader: (key: string) => { delete headers[key.toLowerCase()]; } } as Response;
  const next = jest.fn(); middleware(req, res, next);
  expect(next).toHaveBeenCalledWith();
  expect(headers['x-frame-options']).toBe('DENY');
  expect(headers['referrer-policy']).toBe('no-referrer');
  expect(headers['x-powered-by']).toBeUndefined();
  expect(headers['x-content-type-options']).toBe('nosniff');
 });
 it('does not echo malformed JSON fragments in parser errors and retains 413 handling', () => {
  let errors!: (error: unknown, req: Request, res: Response, next: NextFunction) => void;
  const app = {useBodyParser:jest.fn(),use:(fn:typeof errors)=>{errors=fn;}} as unknown as NestExpressApplication;
  applyRequestParsers(app); const next = jest.fn();
  errors({type:'entity.parse.failed',status:400,message:'fictional-private-fragment'},{} as Request,{} as Response,next);
  expect(next.mock.calls[0][0]).toMatchObject({status:400,message:'Request body is not valid JSON'});
  expect(JSON.stringify(next.mock.calls[0][0])).not.toContain('fictional-private-fragment');
  errors({type:'entity.too.large'},{} as Request,{} as Response,next);
  expect(next.mock.calls[1][0]).toMatchObject({status:413});
 });
 it('admin removes its framework header and suppresses referrers in static config and nonce middleware', async () => {
  const root = join(__dirname, '../../../apps/admin');
  const config = require(join(root, 'next.config.js')) as { poweredByHeader: boolean; headers(): Promise<Array<{headers:Array<{key:string;value:string}>}>> };
  expect(config.poweredByHeader).toBe(false);
  const base = (await config.headers())[0].headers;
  expect(base).toContainEqual({key:'Referrer-Policy',value:'no-referrer'});
  const middleware = readFileSync(join(root,'src/middleware.ts'),'utf8');
  expect(middleware).toContain("response.headers.set('Referrer-Policy', 'no-referrer')");
  expect(middleware).toContain("frame-ancestors 'none'");
  expect(middleware).toContain("'strict-dynamic'");
 });
});
