import { Body, CanActivate, Controller, Get, Header, HttpCode, Injectable, Optional, Param, Post, Query, Res, UseGuards } from '@nestjs/common';
import { AccountRateLimiterService } from '../../redis/redis.module';
import { Throttle } from '@nestjs/throttler';
import type { Response } from 'express';
import { assertRelativeInvitesEnabled } from '../../platform/config/relative-invites';
import { AuthenticatedUser, CurrentUser, JwtAuthGuard } from '../auth';
import { RelativeInvitationsService, RelativeInviteDailyLimit } from './relative-invitations.service';

/** Off means the routes do not exist, for anybody. */
@Injectable()
export class RelativeInvitesSwitch implements CanActivate {
  canActivate(): boolean {
    assertRelativeInvitesEnabled();
    return true;
  }
}

/** The link's token is only ever read from a request body: never from a path, a query or a header. */
@Controller('relative-invitations')
@UseGuards(RelativeInvitesSwitch, JwtAuthGuard)
export class RelativeInvitationsController {
  constructor(private readonly invitations: RelativeInvitationsService, @Optional() private readonly rateLimiter?: AccountRateLimiterService) {}

  @Get()
  @Header('Cache-Control', 'private, no-store')
  mine(@CurrentUser() actor: AuthenticatedUser) {
    return this.invitations.mine(actor);
  }

  @Post()
  @Header('Cache-Control', 'private, no-store')
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  async issue(@CurrentUser() actor: AuthenticatedUser, @Body() body: unknown, @Res({ passthrough: true }) res: Response) {
    try {
      const work = () => this.invitations.issue(actor, body);
      return await (this.rateLimiter ? this.rateLimiter.run('invitesAndJoins', actor.id, work) : work());
    } catch (error) {
      if (error instanceof RelativeInviteDailyLimit) res.setHeader('Retry-After', String(error.retryAfterSeconds));
      throw error;
    }
  }

  @Post('open')
  @HttpCode(200)
  @Header('Cache-Control', 'private, no-store')
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  open(@CurrentUser() actor: AuthenticatedUser, @Body() body: unknown) {
    return this.invitations.open(actor, body);
  }

  @Post('answer')
  @HttpCode(200)
  @Header('Cache-Control', 'private, no-store')
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  answer(@CurrentUser() actor: AuthenticatedUser, @Body() body: unknown) {
    return this.invitations.answer(actor, body);
  }

  @Get('progress')
  @Header('Cache-Control', 'private, no-store')
  async progress(@CurrentUser() actor: AuthenticatedUser) {
    return { progress: await this.invitations.progressOf(actor) };
  }

  @Post('withdraw')
  @HttpCode(200)
  withdraw(@CurrentUser() actor: AuthenticatedUser, @Body() body?: unknown) {
    return this.invitations.withdraw(actor, body);
  }

  @Post(':id/confirm')
  @HttpCode(200)
  @Header('Cache-Control', 'private, no-store')
  confirm(@CurrentUser() actor: AuthenticatedUser, @Param('id') id: string, @Body() body: unknown) {
    return this.invitations.confirm(actor, id, body);
  }

  @Post(':id/cancel')
  @HttpCode(200)
  cancel(@CurrentUser() actor: AuthenticatedUser, @Param('id') id: string) {
    return this.invitations.cancel(actor, id);
  }
}

@Controller('admin/relative-invitations')
@UseGuards(JwtAuthGuard)
export class AdminRelativeInvitationsController {
  constructor(private readonly invitations: RelativeInvitationsService) {}

  @Get()
  @Header('Cache-Control', 'private, no-store')
  list(@CurrentUser() actor: AuthenticatedUser, @Query('cursor') cursor?: string, @Query('status') status?: string) {
    return this.invitations.adminList(actor, cursor, status);
  }

  @Post(':id/undo')
  @HttpCode(200)
  undo(@CurrentUser() actor: AuthenticatedUser, @Param('id') id: string, @Body() body: unknown) {
    return this.invitations.undo(actor, id, body);
  }
}
