import {
  Body,
  Controller,
  Get,
  Header,
  HttpCode,
  Optional,
  Param,
  Post,
  Query,
  Req,
  Res,
  UseGuards,
} from '@nestjs/common';
import { AccountRateLimiterService, AccountRateLimitException } from '../../redis/redis.module';
import { ApiBearerAuth, ApiOperation, ApiTags } from '@nestjs/swagger';
import { Throttle } from '@nestjs/throttler';
import type { Request, Response } from 'express';
import { assertFamilyCodeJoinEnabled } from '../../platform/config/family-code-join';
import { AuthenticatedUser, CurrentUser, JwtAuthGuard } from '../auth';
import { FamilyCodeJoinRateLimitException } from './family-code-join.policy';
import { FamilyCodeJoinService } from './family-code-join.service';

/** FAMILY_CODE_JOIN_ENABLED: while off, every route answers 404. */
class FamilyCodeJoinSwitchGuard {
  canActivate(): boolean {
    assertFamilyCodeJoinEnabled();
    return true;
  }
}

@ApiTags('Family code join')
@ApiBearerAuth()
@Controller('family-code-join')
@UseGuards(FamilyCodeJoinSwitchGuard, JwtAuthGuard)
export class FamilyCodeJoinController {
  constructor(private readonly service: FamilyCodeJoinService, @Optional() private readonly rateLimiter?: AccountRateLimiterService) {}

  // --- Stage 0: code entered, nothing chosen ---

  @Post('preview')
  @HttpCode(200)
  @Throttle({ default: { limit: 15, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  @ApiOperation({ summary: 'Enter a family code and see which family (Stage 0)' })
  async preview(
    @CurrentUser() user: AuthenticatedUser,
    @Body() body: unknown,
    @Req() req: Request,
    @Res({ passthrough: true }) res: Response,
  ) {
    try {
      return await this.service.preview(user, body, req.ip || req.socket?.remoteAddress || 'unknown');
    } catch (error) {
      if (error instanceof FamilyCodeJoinRateLimitException) {
        res.setHeader('Retry-After', String(error.retryAfterSeconds));
      }
      throw error;
    }
  }

  @Get('tree')
  @Header('Cache-Control', 'private, no-store')
  @ApiOperation({ summary: 'Names-only family tree with Joined, Free, Waiting, and closed branches' })
  tree(@CurrentUser() user: AuthenticatedUser, @Query('familyId') familyId?: string) {
    return this.service.tree(user, familyId);
  }

  // --- Stage 1: half-approved requester ---

  @Post('requests')
  @Throttle({ default: { limit: 10, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  @ApiOperation({ summary: 'Pick a free person or add yourself next to a relative (Stage 1)' })
  async submitRequest(@CurrentUser() user: AuthenticatedUser, @Body() body: unknown) {
    const work = () => this.service.submitRequest(user, body);
    return (this.rateLimiter ? this.rateLimiter.run('invitesAndJoins', user.id, work) : work());
  }

  @Get('me')
  @Header('Cache-Control', 'private, no-store')
  me(@CurrentUser() user: AuthenticatedUser) {
    return this.service.me(user);
  }

  @Post('requests/:id/withdraw')
  @HttpCode(200)
  @Throttle({ default: { limit: 10, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  withdraw(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string) {
    return this.service.withdraw(user, id);
  }

  @Post('requests/:id/remind')
  @HttpCode(200)
  @Throttle({ default: { limit: 5, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  remind(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string) {
    return this.service.remindAdmin(user, id);
  }

  @Get('requests/:id/feed')
  @Header('Cache-Control', 'private, no-store')
  feed(
    @CurrentUser() user: AuthenticatedUser,
    @Param('id') id: string,
    @Query('limit') limit?: string,
    @Query('offset') offset?: string,
  ) {
    return this.service.feed(user, id, limit, offset);
  }

  @Get('requests/:id/posts/:postId')
  @Header('Cache-Control', 'private, no-store')
  postDetail(
    @CurrentUser() user: AuthenticatedUser,
    @Param('id') id: string,
    @Param('postId') postId: string,
  ) {
    return this.service.postDetail(user, id, postId);
  }

  @Get('requests/:id/events')
  @Header('Cache-Control', 'private, no-store')
  events(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string) {
    return this.service.events(user, id);
  }

  @Get('requests/:id/events/:eventId')
  @Header('Cache-Control', 'private, no-store')
  eventDetail(
    @CurrentUser() user: AuthenticatedUser,
    @Param('id') id: string,
    @Param('eventId') eventId: string,
  ) {
    return this.service.eventDetail(user, id, eventId);
  }

  // --- Stage 1 Chat with active family admins only ---

  @Get('requests/:id/chats')
  @Header('Cache-Control', 'private, no-store')
  listChats(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string) {
    return this.service.listChats(user, id);
  }

  @Get('requests/:id/chat')
  @Header('Cache-Control', 'private, no-store')
  getChat(
    @CurrentUser() user: AuthenticatedUser,
    @Param('id') id: string,
    @Query('with') withUserId?: string,
  ) {
    return this.service.getChat(user, id, withUserId);
  }

  @Post('requests/:id/chat')
  @HttpCode(200)
  @Throttle({ default: { limit: 30, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  async sendChat(
    @CurrentUser() user: AuthenticatedUser,
    @Param('id') id: string,
    @Body() body: unknown,
  ) {
    let quotaError: AccountRateLimitException | undefined;
    try { await this.rateLimiter?.consume('chatMessages', user.id); } catch (error: unknown) {
      if (!(error instanceof AccountRateLimitException)) throw error;
      quotaError = error;
    }
    return this.service.sendChat(user, id, body, quotaError);
  }

  @Post('requests/:id/chat/block')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  blockChat(
    @CurrentUser() user: AuthenticatedUser,
    @Param('id') id: string,
    @Body() body: unknown,
  ) {
    return this.service.blockChat(user, id, body);
  }

  @Post('requests/:id/chat/unblock')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  unblockChat(
    @CurrentUser() user: AuthenticatedUser,
    @Param('id') id: string,
    @Body() body: unknown,
  ) {
    return this.service.unblockChat(user, id, body);
  }

  @Post('requests/:id/chat/messages/:messageId/report')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  reportChatMessage(
    @CurrentUser() user: AuthenticatedUser,
    @Param('id') id: string,
    @Param('messageId') messageId: string,
    @Body() body: unknown,
  ) {
    return this.service.reportChatMessage(user, id, messageId, body);
  }

  // --- Admin review endpoints (NOT in HALF_APPROVED_ALLOWLIST) ---

  @Get('admin/families/:familyId/requests')
  @Header('Cache-Control', 'private, no-store')
  adminList(
    @CurrentUser() user: AuthenticatedUser,
    @Param('familyId') familyId: string,
    @Query('refused') refused?: string,
  ) {
    return this.service.adminList(user, familyId, refused === 'true');
  }

  @Get('admin/requests/:id')
  @Header('Cache-Control', 'private, no-store')
  adminDetail(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string) {
    return this.service.adminDetail(user, id);
  }

  @Post('admin/requests/:id/undo-decline')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  adminUndoDecline(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string) {
    return this.service.adminUndoDecline(user, id);
  }

  @Post('admin/requests/:id/decide')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  adminDecide(
    @CurrentUser() user: AuthenticatedUser,
    @Param('id') id: string,
    @Body() body: unknown,
  ) {
    return this.service.adminDecide(user, id, body);
  }

  @Get('admin/requests/:id/chat')
  @Header('Cache-Control', 'private, no-store')
  adminGetChat(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string) {
    return this.service.adminGetChat(user, id);
  }

  @Post('admin/requests/:id/chat')
  @HttpCode(200)
  @Throttle({ default: { limit: 30, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  async adminSendChat(
    @CurrentUser() user: AuthenticatedUser,
    @Param('id') id: string,
    @Body() body: unknown,
  ) {
    let quotaError: AccountRateLimitException | undefined;
    try { await this.rateLimiter?.consume('chatMessages', user.id); } catch (error: unknown) {
      if (!(error instanceof AccountRateLimitException)) throw error;
      quotaError = error;
    }
    return this.service.adminSendChat(user, id, body, quotaError);
  }

  @Post('admin/requests/:id/chat/block')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  adminBlockChat(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string) {
    return this.service.adminBlockChat(user, id);
  }

  @Post('admin/requests/:id/chat/unblock')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  adminUnblockChat(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string) {
    return this.service.adminUnblockChat(user, id);
  }

  @Post('admin/requests/:id/chat/messages/:messageId/report')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  adminReportChatMessage(
    @CurrentUser() user: AuthenticatedUser,
    @Param('id') id: string,
    @Param('messageId') messageId: string,
    @Body() body: unknown,
  ) {
    return this.service.adminReportChatMessage(user, id, messageId, body);
  }
}
