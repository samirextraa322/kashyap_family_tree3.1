import { BadRequestException, PayloadTooLargeException } from '@nestjs/common';
import type { Request, Response, NextFunction } from 'express';
import type { NestExpressApplication } from '@nestjs/platform-express';
import type { AppConfig } from '../config/app-config';

const LOCAL_ORIGINS = [3000, 3001, 3002].flatMap(port => [`http://localhost:${port}`, `http://127.0.0.1:${port}`]);
export function originAllowed(origin: string | undefined, config: Pick<AppConfig, 'deployed' | 'corsOrigins'>): boolean {
  if (!origin) return true;
  if ((config.corsOrigins ?? (config.deployed ? [] : LOCAL_ORIGINS)).includes(origin)) return true;
  return !config.deployed && /^http:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/.test(origin);
}

// Legacy clients send inline base64 here. Preserve their wire format and ceiling; build 57 mapping is unverified.
const INLINE_MEDIA = [
  /^\/(me|profile)\/(photo|claim-evidence)\/?$/i,
  /^\/chat\/conversations\/[^/]+\/attachments\/?$/i,
  /^\/community\/posts\/[^/]+\/media\/?$/i,
  /^\/calendar\/events\/[^/]+\/photos\/?$/i,
  /^\/cultural\/content\/pictures\/?$/i,
  /^\/families\/[^/]+\/picture\/?$/i,
  /^\/family-groups\/[^/]+\/picture\/?$/i,
];
export function applyRequestParsers(app: NestExpressApplication): void {
  // Register through the framework's production dependency, rather than importing dev-only express.
  app.useBodyParser('json', {limit: '16mb', type: req => {
    const request = req as Request;
    return request.method === 'POST'
      && /^application\/json(?:;|$)/i.test(request.headers['content-type'] ?? '')
      && INLINE_MEDIA.some(path => path.test(request.path));
  }});
  app.useBodyParser('json', {limit: '256kb'});
  app.useBodyParser('urlencoded', {extended: true, limit: '256kb'});
  app.use((error: unknown, _req: Request, _res: Response, next: NextFunction) => {
    if ((error as {type?: string} | undefined)?.type === 'entity.too.large') return next(new PayloadTooLargeException());
    if ((error as {type?: string} | undefined)?.type === 'entity.parse.failed') return next(new BadRequestException('Request body is not valid JSON'));
    next(error);
  });
}
