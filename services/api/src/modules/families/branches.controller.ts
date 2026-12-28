import { Body, Controller, Delete, Get, Header, HttpCode, Param, Patch, Post, UseGuards } from '@nestjs/common';
import { ApiBearerAuth, ApiOperation, ApiTags } from '@nestjs/swagger';
import { Throttle } from '@nestjs/throttler';
import { assertFamilyBranchesEnabled } from '../../platform/config/family-branches';
import { AuthenticatedUser, CurrentUser, JwtAuthGuard } from '../auth';
import { FamilyBranchesService } from './branches.service';

/** FAMILY_BRANCHES_ENABLED: off, none of these exist. */
class BranchesSwitchGuard {
  canActivate(): boolean {
    assertFamilyBranchesEnabled();
    return true;
  }
}

@ApiTags('Family branches')
@ApiBearerAuth()
@Controller()
@UseGuards(BranchesSwitchGuard, JwtAuthGuard)
export class FamilyBranchesController {
  constructor(private readonly branches: FamilyBranchesService) {}

  @Get('families/:familyId/branches')
  @Header('Cache-Control', 'private, no-store')
  list(@CurrentUser() user: AuthenticatedUser, @Param('familyId') familyId: string) {
    return this.branches.list(user.id, familyId);
  }

  @Get('families/:familyId/branch-ancestors')
  @Header('Cache-Control', 'private, no-store')
  ancestors(@CurrentUser() user: AuthenticatedUser, @Param('familyId') familyId: string) {
    return this.branches.ancestors(user.id, familyId);
  }

  @Post('families/:familyId/branches')
  @Throttle({ default: { limit: 10, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  @ApiOperation({ summary: 'Make a branch from an ancestor' })
  create(@CurrentUser() user: AuthenticatedUser, @Param('familyId') familyId: string, @Body() body: unknown) {
    return this.branches.create(user.id, familyId, body);
  }

  @Post('families/:familyId/branches/preview')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  preview(@CurrentUser() user: AuthenticatedUser, @Param('familyId') familyId: string, @Body() body: unknown) {
    return this.branches.preview(user.id, familyId, body);
  }

  @Get('family-branches/:id')
  @Header('Cache-Control', 'private, no-store')
  one(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string) {
    return this.branches.one(user.id, id);
  }

  @Patch('family-branches/:id')
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  rename(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Body() body: unknown) {
    return this.branches.rename(user.id, id, body);
  }

  @Post('family-branches/:id/admins')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  addAdmin(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Body() body: unknown) {
    return this.branches.addAdmin(user.id, id, body);
  }

  @Delete('family-branches/:id/admins/:personId')
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  removeAdmin(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Param('personId') personId: string) {
    return this.branches.removeAdmin(user.id, id, personId);
  }

  @Post('family-branches/:id/privacy')
  @HttpCode(200)
  @Throttle({ default: { limit: 5, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  @ApiOperation({ summary: 'An admin of the branch makes it private or open again' })
  privacy(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Body() body: unknown) {
    return this.branches.setPrivacy(user.id, id, body);
  }

  @Post('family-branches/:id/move')
  @HttpCode(200)
  @Throttle({ default: { limit: 10, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  @ApiOperation({ summary: 'Put a person and everybody below them into this branch' })
  move(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Body() body: unknown) {
    return this.branches.move(user.id, id, body);
  }

  @Post('family-branches/:id/join')
  @HttpCode(200)
  @Throttle({ default: { limit: 10, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  @ApiOperation({ summary: 'Join this branch into another' })
  join(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Body() body: unknown) {
    return this.branches.join(user.id, id, body);
  }

  @Post('family-branches/:id/archive')
  @HttpCode(200)
  @Throttle({ default: { limit: 10, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  @ApiOperation({ summary: 'Put a branch away' })
  archive(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string) {
    return this.branches.archive(user.id, id);
  }

  @Post('family-branch-changes/:id/undo')
  @HttpCode(200)
  @Throttle({ default: { limit: 10, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  @ApiOperation({ summary: 'Undo a change of branches, within 7 days' })
  undo(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string) {
    return this.branches.undo(user.id, id);
  }

  @Get('families/:familyId/branch-changes')
  @Header('Cache-Control', 'private, no-store')
  changes(@CurrentUser() user: AuthenticatedUser, @Param('familyId') familyId: string) {
    return this.branches.changes(user.id, familyId);
  }

  @Post('family-branches/:id/admin-offers')
  @HttpCode(200)
  @Throttle({ default: { limit: 5, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  @ApiOperation({ summary: 'A member offers to look after a private branch that has no admin' })
  offer(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string) {
    return this.branches.offerToLookAfter(user.id, id);
  }

  @Get('family-branches/:id/admin-offers')
  @Header('Cache-Control', 'private, no-store')
  offers(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string) {
    return this.branches.offers(user.id, id);
  }

  @Post('family-branches/:id/admin-offers/:offerId/accept')
  @HttpCode(200)
  @Throttle({ default: { limit: 10, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  accept(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Param('offerId') offerId: string) {
    return this.branches.acceptOffer(user.id, id, offerId);
  }
}
