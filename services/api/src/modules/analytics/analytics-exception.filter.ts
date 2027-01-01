import { ArgumentsHost, BadRequestException, Catch, HttpException, NotFoundException, Optional } from '@nestjs/common';
import { BaseExceptionFilter, HttpAdapterHost } from '@nestjs/core';
import { AnalyticsEventName } from '@kashyap/contracts';
import { AnalyticsService } from './analytics.service';
import { extractErrorCode, mapPathToScreen } from './analytics.schemas';

interface HttpRequestLike {
  originalUrl?: string;
  url?: string;
  user?: { id?: string };
}

/**
 * An id that is no id at all reaches PostgreSQL as text it cannot read. That is the caller's mistake, not ours:
 * nothing stands at such an address (404), and such an id inside a request is a bad request (400).
 */
export function withoutBadId(exception: unknown, url: string | undefined): unknown {
  const error = exception as { code?: unknown; message?: unknown } | null;
  if (error?.code !== '22P02' || typeof error.message !== 'string') return exception;
  const value = /^invalid input syntax for type uuid: "(.*)"$/s.exec(error.message)?.[1];
  if (value === undefined) return exception;
  const parts = (url ?? '').split('?')[0].split('/').map((part) => {
    try { return decodeURIComponent(part); } catch { return part; }
  });
  return parts.includes(value) ? new NotFoundException('Not found') : new BadRequestException('An id in this request is not valid');
}

@Catch()
export class AnalyticsExceptionFilter extends BaseExceptionFilter {
  constructor(
    adapterHost: HttpAdapterHost,
    @Optional() private readonly analytics?: AnalyticsService,
  ) {
    super(adapterHost?.httpAdapter);
  }

  override catch(thrown: unknown, host: ArgumentsHost): void {
    const http = host.getType() === 'http' ? host.switchToHttp().getRequest<HttpRequestLike>() : undefined;
    const exception = http ? withoutBadId(thrown, http.originalUrl ?? http.url) : thrown;
    if (host.getType() === 'http' && this.analytics) {
      const req = host.switchToHttp().getRequest<HttpRequestLike>();
      const screen = mapPathToScreen(req?.originalUrl ?? req?.url);
      const code = extractErrorCode(exception);
      const userId = typeof req?.user?.id === 'string' ? req.user.id : null;
      this.analytics.record(AnalyticsEventName.ERROR_SHOWN, userId, { screen, code });
    }
    if (host.getType() === 'http' && exception instanceof HttpException && exception.getStatus() === 429) {
      const body = exception.getResponse() as { retryAfterSeconds?: unknown } | string;
      const retry = typeof body === 'object' && body !== null && typeof body.retryAfterSeconds === 'number' && Number.isFinite(body.retryAfterSeconds)
        ? Math.max(1, Math.ceil(body.retryAfterSeconds))
        : undefined;
      if (retry !== undefined) {
        const res = host.switchToHttp().getResponse<{ setHeader?(name: string, value: string): void; headersSent?: boolean }>();
        if (!res?.headersSent) res?.setHeader?.('Retry-After', String(retry));
      }
    }
    super.catch(exception, host);
  }
}
