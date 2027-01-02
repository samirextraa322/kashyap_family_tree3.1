import { Body, Controller, Get, Header, HttpCode, Optional, Param, Post, Query, Res, UseGuards } from '@nestjs/common';
import type { Response } from 'express';
import { AccountRateLimiterService } from '../../redis/redis.module';
import { ApiBearerAuth, ApiOperation, ApiTags } from '@nestjs/swagger';
import { Throttle } from '@nestjs/throttler';
import { assertFamilyCommonAncestorEnabled } from '../../common/family/common-ancestor';
import { AuthenticatedUser, CurrentUser, JwtAuthGuard } from '../auth';
import { FamilyGroupsService } from './group-governance.service';
import { FamilyJoinsService } from './joins.service';

/** FAMILY_COMMON_ANCESTOR_ENABLED: off, none of these exist. */
class CommonAncestorSwitchGuard {
  canActivate(): boolean {
    assertFamilyCommonAncestorEnabled();
    return true;
  }
}

const PRIVATE = 'private, no-store';

@ApiTags('Families')
@ApiBearerAuth()
@Controller('family-joins')
@UseGuards(CommonAncestorSwitchGuard, JwtAuthGuard)
export class FamilyJoinsController {
  constructor(private readonly joins: FamilyJoinsService) {}

  @Post()
  @Throttle({ default: { limit: 5, ttl: 60000 } })
  @Header('Cache-Control', PRIVATE)
  @ApiOperation({ summary: 'Invite another family to join under a shared ancestor; answers a one-time token and code' })
  invite(@CurrentUser() user: AuthenticatedUser, @Body() body: unknown) {
    return this.joins.invite(user.id, body);
  }

  @Post('look')
  @HttpCode(200)
  @Throttle({ default: { limit: 10, ttl: 60000 } })
  @Header('Cache-Control', PRIVATE)
  look(@CurrentUser() user: AuthenticatedUser, @Body() body: unknown) {
    return this.joins.look(user.id, body);
  }

  @Post('accept')
  @HttpCode(200)
  @Throttle({ default: { limit: 10, ttl: 60000 } })
  @Header('Cache-Control', PRIVATE)
  accept(@CurrentUser() user: AuthenticatedUser, @Body() body: unknown) {
    return this.joins.accept(user.id, body);
  }

  @Get()
  @Header('Cache-Control', PRIVATE)
  list(@CurrentUser() user: AuthenticatedUser, @Query('familyId') familyId: string) {
    return this.joins.list(user.id, familyId);
  }

  @Get(':id')
  @Header('Cache-Control', PRIVATE)
  one(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Query('familyId') familyId: string) {
    return this.joins.one(user.id, familyId, id);
  }

  @Get(':id/compare')
  @Header('Cache-Control', PRIVATE)
  compare(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Query('familyId') familyId: string) {
    return this.joins.compare(user.id, id, familyId);
  }

  @Get(':id/preview')
  @Header('Cache-Control', PRIVATE)
  preview(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Query('familyId') familyId: string) {
    return this.joins.preview(user.id, id, familyId);
  }

  @Post(':id/compare-consent')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  @Header('Cache-Control', PRIVATE)
  compareConsent(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Body() body: unknown) {
    return this.joins.compareConsent(user.id, id, body);
  }

  @Post(':id/approve')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  @Header('Cache-Control', PRIVATE)
  approve(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Body() body: unknown) {
    return this.joins.approve(user.id, id, body);
  }

  @Post(':id/object')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  @Header('Cache-Control', PRIVATE)
  object(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Body() body: unknown) {
    return this.joins.object(user.id, id, body);
  }

  @Post(':id/cancel')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  @Header('Cache-Control', PRIVATE)
  cancel(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Body() body: unknown) {
    return this.joins.cancel(user.id, id, body);
  }

  @Post(':id/separate')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  @Header('Cache-Control', PRIVATE)
  separate(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Body() body: unknown) {
    return this.joins.separate(user.id, id, body);
  }

  @Post(':id/cancel-separation')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  @Header('Cache-Control', PRIVATE)
  cancelSeparation(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Body() body: unknown) {
    return this.joins.cancelSeparation(user.id, id, body);
  }
}

@ApiTags('Families')
@ApiBearerAuth()
@Controller('family-groups')
@UseGuards(CommonAncestorSwitchGuard, JwtAuthGuard)
export class FamilyGroupsController {
  constructor(private readonly groups: FamilyGroupsService, @Optional() private readonly rateLimiter?: AccountRateLimiterService) {}

  @Post(':id/picture')
  @Header('Cache-Control', PRIVATE)
  upload(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Body() body: unknown) {
    const work = () => this.groups.uploadPicture(user.id, id, body);
    return this.rateLimiter ? this.rateLimiter.run('uploads', user.id, work) : work();
  }

  @Get(':id/picture')
  async picture(
    @CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Query('familyId') familyId: string,
    @Query('assetId') assetId: string, @Query('variant') variant: string, @Res() res: Response,
  ) {
    const file = await this.groups.readPicture(user.id, id, familyId, assetId, variant ?? 'display');
    res.setHeader('Cache-Control', PRIVATE);
    res.setHeader('Content-Type', file.mimeType);
    res.setHeader('X-Content-Type-Options', 'nosniff');
    res.setHeader('Content-Disposition', `attachment; filename="${file.fileName}"`);
    res.send(file.buffer);
  }

  @Get()
  @Header('Cache-Control', PRIVATE)
  mine(@CurrentUser() user: AuthenticatedUser, @Query('familyId') familyId: string) {
    return this.groups.mine(user.id, familyId);
  }

  @Post(':id/proposals')
  @Throttle({ default: { limit: 10, ttl: 60000 } })
  @Header('Cache-Control', PRIVATE)
  propose(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Body() body: unknown) {
    return this.groups.propose(user.id, id, body);
  }

  @Post(':id/proposals/:proposalId/approve')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  @Header('Cache-Control', PRIVATE)
  approve(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Param('proposalId') proposalId: string, @Body() body: unknown) {
    return this.groups.decide(user.id, id, proposalId, body, true);
  }

  @Post(':id/proposals/:proposalId/reject')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  @Header('Cache-Control', PRIVATE)
  reject(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Param('proposalId') proposalId: string, @Body() body: unknown) {
    return this.groups.decide(user.id, id, proposalId, body, false);
  }
}
