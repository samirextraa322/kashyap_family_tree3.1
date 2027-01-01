import { Body, Controller, Get, Header, HttpCode, Optional, Param, Post, Query, UseGuards } from '@nestjs/common';
import { AccountRateLimiterService, AccountRateLimitException } from '../../redis/redis.module';
import { ApiBearerAuth, ApiOperation, ApiTags } from '@nestjs/swagger';
import { Throttle } from '@nestjs/throttler';
import { assertFamilyDistantJoinEnabled } from '../../platform/config/family-distant-join';
import { AuthenticatedUser, CurrentUser, JwtAuthGuard } from '../auth';
import { DistantJoinService } from './distant-join.service';

/** FAMILY_DISTANT_JOIN_ENABLED: while off, every route answers 404. */
class DistantJoinSwitchGuard {
  canActivate(): boolean {
    assertFamilyDistantJoinEnabled();
    return true;
  }
}

@ApiTags('Distant relative join')
@ApiBearerAuth()
@Controller('distant-join')
@UseGuards(DistantJoinSwitchGuard, JwtAuthGuard)
export class DistantJoinController {
  constructor(private readonly service: DistantJoinService, @Optional() private readonly rateLimiter?: AccountRateLimiterService) {}

  // --- Part A: Distant relative already in tree ("second yes") ---

  @Post('invites')
  @Throttle({ default: { limit: 10, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  @ApiOperation({ summary: 'Issue an invite for a distant relative already in the tree' })
  async issueInvite(@CurrentUser() user: AuthenticatedUser, @Body() body: unknown) {
    const work = () => this.service.issueDistantInvite(user, body);
    return (this.rateLimiter ? this.rateLimiter.run('invitesAndJoins', user.id, work) : work());
  }

  @Post('invites/accept')
  @HttpCode(200)
  @Throttle({ default: { limit: 10, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  acceptInvite(@CurrentUser() user: AuthenticatedUser, @Body() body: unknown) {
    return this.service.acceptDistantInvite(user, body);
  }

  @Get('second-yes')
  @Header('Cache-Control', 'private, no-store')
  pendingSecondYes(@CurrentUser() user: AuthenticatedUser) {
    return this.service.pendingSecondYes(user);
  }

  @Get('second-yes/:id')
  @Header('Cache-Control', 'private, no-store')
  getSecondYes(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string) {
    return this.service.getDistantJoin(user, id);
  }

  @Post('second-yes/:id/answer')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  answerSecondYes(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Body() body: unknown) {
    return this.service.answerSecondYes(user, id, body);
  }

  // --- Part B: Step-by-step relation path ---

  @Post('paths/drafts')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  savePathDraft(@CurrentUser() user: AuthenticatedUser, @Body() body: unknown) {
    return this.service.savePathDraft(user, body);
  }

  @Get('paths/drafts')
  @Header('Cache-Control', 'private, no-store')
  listPathDrafts(@CurrentUser() user: AuthenticatedUser) {
    return this.service.listPathDrafts(user);
  }

  @Post('paths/submit')
  @HttpCode(200)
  @Throttle({ default: { limit: 10, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  submitPath(@CurrentUser() user: AuthenticatedUser, @Body() body: unknown) {
    return this.service.submitPath(user, body);
  }

  // --- Part C: "Place not known yet" ---

  @Post('unplaced/invites')
  @Throttle({ default: { limit: 10, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  async issueUnplacedInvite(@CurrentUser() user: AuthenticatedUser, @Body() body: unknown) {
    const work = () => this.service.issueUnplacedInvite(user, body);
    return (this.rateLimiter ? this.rateLimiter.run('invitesAndJoins', user.id, work) : work());
  }

  @Post('unplaced/accept')
  @HttpCode(200)
  @Throttle({ default: { limit: 10, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  acceptUnplacedInvite(@CurrentUser() user: AuthenticatedUser, @Body() body: unknown) {
    return this.service.acceptUnplacedInvite(user, body);
  }

  @Get('unplaced/me')
  @Header('Cache-Control', 'private, no-store')
  unplacedMe(@CurrentUser() user: AuthenticatedUser) {
    return this.service.unplacedMe(user);
  }

  @Get('unplaced/me/invites')
  @Header('Cache-Control', 'private, no-store')
  unplacedMyInvites(@CurrentUser() user: AuthenticatedUser) {
    return this.service.unplacedMyInvites(user);
  }

  @Get('unplaced/me/chats')
  @Header('Cache-Control', 'private, no-store')
  unplacedMyChats(@CurrentUser() user: AuthenticatedUser) {
    return this.service.listUnplacedMyChats(user);
  }

  @Get('unplaced/me/chat')
  @Header('Cache-Control', 'private, no-store')
  unplacedMyChat(@CurrentUser() user: AuthenticatedUser, @Query('with') withUserId?: string) {
    return this.service.getUnplacedChat(user, undefined, withUserId);
  }

  @Post('unplaced/me/chat')
  @HttpCode(200)
  @Throttle({ default: { limit: 30, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  async sendUnplacedMyChat(@CurrentUser() user: AuthenticatedUser, @Body() body: unknown) {
    let quotaError: AccountRateLimitException | undefined;
    try { await this.rateLimiter?.consume('chatMessages', user.id); } catch (error: unknown) {
      if (!(error instanceof AccountRateLimitException)) throw error;
      quotaError = error;
    }
    return this.service.sendUnplacedChat(user, body, undefined, quotaError);
  }

  @Post('unplaced/me/chat/block')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  blockUnplacedMyChat(@CurrentUser() user: AuthenticatedUser, @Body() body: unknown) {
    return this.service.blockUnplacedChat(user, undefined, body);
  }

  @Post('unplaced/me/chat/unblock')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  unblockUnplacedMyChat(@CurrentUser() user: AuthenticatedUser, @Body() body: unknown) {
    return this.service.unblockUnplacedChat(user, undefined, body);
  }

  @Post('unplaced/me/chat/messages/:messageId/report')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  reportUnplacedMyChat(
    @CurrentUser() user: AuthenticatedUser,
    @Param('messageId') messageId: string,
    @Body() body: unknown,
  ) {
    return this.service.reportUnplacedChatMessage(user, messageId, body);
  }

  @Post('unplaced/me/leave')
  @HttpCode(200)
  @Header('Cache-Control', 'private, no-store')
  unplacedLeave(@CurrentUser() user: AuthenticatedUser) {
    return this.service.unplacedLeave(user);
  }

  @Post('posts/:postId/invite')
  @HttpCode(200)
  @Throttle({ default: { limit: 30, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  async inviteUnplacedToPost(@CurrentUser() user: AuthenticatedUser, @Param('postId') postId: string, @Body() body: unknown) {
    const work = () => this.service.inviteUnplacedToPost(user, postId, body);
    return (this.rateLimiter ? this.rateLimiter.run('invitesAndJoins', user.id, work) : work());
  }

  @Get('families/:familyId/unplaced')
  @Header('Cache-Control', 'private, no-store')
  listUnplaced(@CurrentUser() user: AuthenticatedUser, @Param('familyId') familyId: string) {
    return this.service.listUnplacedForAdmin(user, familyId);
  }

  @Get('unplaced/:id/chat')
  @Header('Cache-Control', 'private, no-store')
  adminGetChat(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string) {
    return this.service.getUnplacedChat(user, id);
  }

  @Post('unplaced/:id/chat')
  @HttpCode(200)
  @Throttle({ default: { limit: 30, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  async adminSendChat(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Body() body: unknown) {
    let quotaError: AccountRateLimitException | undefined;
    try { await this.rateLimiter?.consume('chatMessages', user.id); } catch (error: unknown) {
      if (!(error instanceof AccountRateLimitException)) throw error;
      quotaError = error;
    }
    return this.service.sendUnplacedChat(user, body, id, quotaError);
  }

  @Post('unplaced/:id/chat/block')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  adminBlockChat(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Body() body: unknown) {
    return this.service.blockUnplacedChat(user, id, body);
  }

  @Post('unplaced/:id/chat/unblock')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  adminUnblockChat(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Body() body: unknown) {
    return this.service.unblockUnplacedChat(user, id, body);
  }

  @Post('unplaced/:id/chat/messages/:messageId/report')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  adminReportChat(
    @CurrentUser() user: AuthenticatedUser,
    @Param('id') id: string,
    @Param('messageId') messageId: string,
    @Body() body: unknown,
  ) {
    return this.service.reportUnplacedChatMessage(user, messageId, body, id);
  }

  @Get('unplaced/:id/alone')
  @Header('Cache-Control', 'private, no-store')
  placingAlone(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Query('personId') personId?: string) {
    return this.service.placingAlone(user, id, personId);
  }

  @Post('unplaced/:id/place-existing')
  @HttpCode(200)
  @Throttle({ default: { limit: 10, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  placeExisting(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Body() body: unknown) {
    return this.service.placeExisting(user, id, body);
  }

  @Post('unplaced/:id/place-path')
  @HttpCode(200)
  @Throttle({ default: { limit: 10, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  placePath(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Body() body: unknown) {
    return this.service.placePath(user, id, body);
  }

  @Post('unplaced/:id/mark-mit')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  markMit(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Body() body: unknown) {
    return this.service.markUnplacedMit(user, id, body);
  }

  @Post('unplaced/:id/end')
  @HttpCode(200)
  @Throttle({ default: { limit: 10, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  endUnplaced(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Body() body: unknown) {
    return this.service.endUnplaced(user, id, body);
  }
}
