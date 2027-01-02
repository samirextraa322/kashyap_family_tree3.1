import { BadRequestException, Body, Controller, Delete, Get, Header, Param, Patch, Post, Query, UseGuards } from '@nestjs/common';
import { Throttle } from '@nestjs/throttler';
import { JwtAuthGuard } from '../auth/guards/jwt-auth.guard';
import { AuthenticatedUser, CurrentUser } from '../auth/decorators/current-user.decorator';
import { NotificationInboxService, ReceiptAppState } from './notification-inbox.service';
import { NotificationFollowsService } from './notification-follows.service';

@Controller('notifications')
@UseGuards(JwtAuthGuard)
export class NotificationsController {
  constructor(private readonly inbox:NotificationInboxService,private readonly follows:NotificationFollowsService){}
  @Get() list(@CurrentUser() user:AuthenticatedUser,@Query('limit') limit?:string,@Query('cursor') cursor?:string) {
    return this.inbox.list(user.id,limit,cursor);
  }
  @Get('preferences') preferences(@CurrentUser() user:AuthenticatedUser) {return this.inbox.preferences(user.id);}
  @Patch('preferences') update(@CurrentUser() user:AuthenticatedUser,@Body() body:Record<string,unknown>) {
    return this.inbox.updatePreferences(user.id,body);
  }
  // Without a parameter: the plain list the phone app reads. With one: every follow, a page at a time.
  @Get('follows') listFollows(@CurrentUser() user:AuthenticatedUser,@Query('limit') limit?:string,@Query('cursor') cursor?:string) {
    return limit===undefined&&cursor===undefined?this.follows.list(user):this.follows.page(user,limit,cursor);
  }
  @Post('follows') follow(@CurrentUser() user:AuthenticatedUser,@Body() body:unknown) {return this.follows.create(user,body);}
  @Delete('follows/:id') unfollow(@CurrentUser() user:AuthenticatedUser,@Param('id') id:string) {return this.follows.remove(user,id);}
  @Post('read-all') readAll(@CurrentUser() user:AuthenticatedUser) {return this.inbox.markAllRead(user.id);}
  @Post(':id/read') read(@CurrentUser() user:AuthenticatedUser,@Param('id') id:string) {
    return this.inbox.markRead(user.id,id);
  }
  @Post(':id/unread') unread(@CurrentUser() user:AuthenticatedUser,@Param('id') id:string) {
    return this.inbox.markUnread(user.id,id);
  }
  /** Exact in-app destination for a push delivery owned by this account; never exposes names or text. */
  @Get('deliveries/:deliveryId/target')
  @Header('Cache-Control', 'private, no-store')
  target(@CurrentUser() user:AuthenticatedUser,@Param('deliveryId') deliveryId:string) {
    return this.inbox.resolveDeliveryTarget(user.id,deliveryId);
  }
  /** NTF-09: `:intentId` is the opaque deliveryId carried in the push data payload. Body is optional. */
  @Post(':intentId/received')
  @Throttle({ default: { limit: () => (process.env.NODE_ENV === 'test' && !process.env.THROTTLE_LIMIT ? 1_000_000 : 60), ttl: 60_000 } })
  received(@CurrentUser() user:AuthenticatedUser,@Param('intentId') intentId:string,@Body() body?:unknown) {
    const raw=(body as {appState?:unknown}|undefined)?.appState;
    if (raw!==undefined && raw!=='foreground' && raw!=='background' && raw!=='opened') throw new BadRequestException('INVALID_APP_STATE');
    return this.inbox.recordDeviceReceipt(user.id,intentId,raw as ReceiptAppState|undefined);
  }
}
