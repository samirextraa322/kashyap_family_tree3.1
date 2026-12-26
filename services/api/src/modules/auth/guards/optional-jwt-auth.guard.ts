import { ExecutionContext, Injectable, Optional, UnauthorizedException } from '@nestjs/common';
import { AuthGuard } from '@nestjs/passport';
import { ErrorCode } from '@kashyap/contracts';
import { DatabaseService } from '../../../database/database.service';
import { wallRequest } from '../family-wall';

/**
 * For pages that are open to visitors but show more to a member.
 *
 * Only somebody who sends no sign-in at all is a visitor. An ended sign-in, or one that could not be
 * checked, is refused: answering it as a visitor sent members their own page without any relatives, and
 * the app had no way to tell that it should renew the sign-in and ask again.
 */
@Injectable()
export class OptionalJwtAuthGuard extends AuthGuard('jwt') {
  constructor(@Optional() private readonly db?: DatabaseService) {
    super();
  }

  async canActivate(context: ExecutionContext): Promise<boolean> {
    const passed = (await super.canActivate(context)) as boolean;
    // A member's request is walled as theirs; a visitor sees the first family only, as before.
    const request = context.switchToHttp().getRequest();
    if (!request.user && this.db) await wallRequest(this.db, null, request);
    return passed;
  }

  handleRequest<T>(err: unknown, user: T, info: unknown, context: ExecutionContext): T {
    if (!err && user) return user;
    const header: unknown = context.switchToHttp().getRequest()?.headers?.authorization;
    if (typeof header !== 'string' || !/^bearer\s+\S/i.test(header)) return null as T;
    throw err || new UnauthorizedException({
      errorCode: ErrorCode.UNAUTHORIZED,
      message: info instanceof Error ? info.message : 'Sign-in is no longer valid',
    });
  }
}
