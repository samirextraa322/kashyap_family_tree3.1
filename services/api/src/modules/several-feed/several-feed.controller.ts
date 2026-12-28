import { CanActivate, Controller, ExecutionContext, Get, Header, Headers, Inject, Injectable, NotFoundException, Query, UseGuards } from '@nestjs/common';
import { APP_CONFIG, AppConfig, severalFamiliesEnabled } from '../../platform/config/app-config';
import { AuthenticatedUser, CurrentUser, JwtAuthGuard } from '../auth';
import { SeveralFeedService } from './several-feed.service';

@Injectable()
export class SeveralFeedSwitch implements CanActivate {
  constructor(@Inject(APP_CONFIG) private readonly config: AppConfig) {}
  canActivate(context: ExecutionContext): boolean {
    if (!severalFamiliesEnabled(this.config)) {
      const req=context.switchToHttp().getRequest<{method:string;originalUrl:string}>();
      throw new NotFoundException(`Cannot ${req.method} ${req.originalUrl}`);
    }
    return true;
  }
}
@Controller('me')
@UseGuards(SeveralFeedSwitch, JwtAuthGuard)
export class SeveralFeedController {
  constructor(private readonly feeds: SeveralFeedService) {}
  @Get('home')
  @Header('Cache-Control','private, no-store')
  home(@CurrentUser() user: AuthenticatedUser,@Query() query: Record<string,unknown>,@Headers('x-family-id') family?: string) {
    return this.feeds.home(user.id,query,family);
  }
  @Get('events')
  @Header('Cache-Control','private, no-store')
  events(@CurrentUser() user: AuthenticatedUser,@Query() query: Record<string,unknown>,@Headers('x-family-id') family?: string) {
    return this.feeds.events(user.id,query,family);
  }
}
