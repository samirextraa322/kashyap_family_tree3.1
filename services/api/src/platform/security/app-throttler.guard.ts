import { ExecutionContext, Injectable } from '@nestjs/common';
import { ThrottlerGuard } from '@nestjs/throttler';

/**
 * Global per-IP rate limit for every HTTP route (backlog E0-2, review A-9).
 * Routes can tighten it with @Throttle or opt out with @SkipThrottle.
 * Non-HTTP contexts are skipped; the chat socket has its own controls.
 * Behind a proxy, set TRUST_PROXY so req.ip is the client, not the proxy.
 */
@Injectable()
export class AppThrottlerGuard extends ThrottlerGuard {
  protected override generateKey(context: ExecutionContext, suffix: string, name: string): string {
    const key = super.generateKey(context, suffix, name);
    const controller = context.getClass().name;
    const method = context.getHandler().name;
    return controller === 'QrJoinController' || (controller === 'FamilyCodeJoinController' && method === 'preview')
      ? `guess:${key}` : key;
  }

  protected override async shouldSkip(context: ExecutionContext): Promise<boolean> {
    return context.getType() !== 'http' || super.shouldSkip(context);
  }
}
