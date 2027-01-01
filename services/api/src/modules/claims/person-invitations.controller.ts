import { Body, Controller, Get, Header, Optional, Param, Post, UseGuards } from '@nestjs/common';
import { AccountRateLimiterService } from '../../redis/redis.module';
import { Throttle } from '@nestjs/throttler';
import { IssuePersonInvitationDto, RedeemPersonInvitationDto } from '@kashyap/contracts';
import { AuthenticatedUser, CurrentUser } from '../auth/decorators/current-user.decorator';
import { JwtAuthGuard } from '../auth/guards/jwt-auth.guard';
import { PersonInvitationsService } from './person-invitations.service';

@Controller('person-invitations')
@UseGuards(JwtAuthGuard) // rate limit: global AppThrottlerGuard + @Throttle below
export class PersonInvitationsController {
  constructor(private readonly invitations: PersonInvitationsService, @Optional() private readonly rateLimiter?: AccountRateLimiterService) {}
  /** Whether a code waits for the caller's own verified phone or e-mail. */
  @Get('mine')
  mine(@CurrentUser() user: AuthenticatedUser) {
    return this.invitations.waitingForMe(user);
  }

  @Get('person/:personId')
  @Header('Cache-Control', 'private, no-store')
  @Throttle({ default: { limit: 30, ttl: 60000 } })
  list(@CurrentUser() user: AuthenticatedUser, @Param('personId') personId: string) {
    return this.invitations.listPending(user, personId);
  }

  @Post()
  @Header('Cache-Control', 'private, no-store')
  @Throttle({ default: { limit: 30, ttl: 60000 } })
  async issue(@CurrentUser() user: AuthenticatedUser, @Body() body: IssuePersonInvitationDto) {
    const work = () => this.invitations.issue(user, body);
    return (this.rateLimiter ? this.rateLimiter.run('invitesAndJoins', user.id, work) : work());
  }
  @Post('redeem')
  @Header('Cache-Control', 'private, no-store')
  @Throttle({ default: { limit: 30, ttl: 60000 } })
  redeem(@CurrentUser() user: AuthenticatedUser, @Body() body: RedeemPersonInvitationDto) {
    return this.invitations.redeem(user, body);
  }
  @Post(':id/revoke')
  @Header('Cache-Control', 'private, no-store')
  @Throttle({ default: { limit: 30, ttl: 60000 } })
  revoke(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Body() body: { reason: string }) {
    return this.invitations.revoke(user, id, body);
  }
}
