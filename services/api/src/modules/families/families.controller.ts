import { Body, Controller, Delete, Get, Header, HttpCode, Param, Patch, Post, UseGuards } from '@nestjs/common';
import { ApiBearerAuth, ApiOperation, ApiTags } from '@nestjs/swagger';
import { Throttle } from '@nestjs/throttler';
import { assertFamiliesStartEnabled } from '../../platform/config/families-start';
import { AuthenticatedUser, CurrentUser, JwtAuthGuard } from '../auth';
import { FamiliesService } from './families.service';

/** FAMILIES_START_ENABLED: off, none of these exist. */
class FamiliesSwitchGuard {
  canActivate(): boolean {
    assertFamiliesStartEnabled();
    return true;
  }
}

@ApiTags('Families')
@ApiBearerAuth()
@Controller('families')
@UseGuards(FamiliesSwitchGuard, JwtAuthGuard)
export class FamiliesController {
  constructor(private readonly families: FamiliesService) {}

  @Post()
  @Throttle({ default: { limit: 5, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  @ApiOperation({ summary: 'Start a family, with its starter as the first person and owner' })
  start(@CurrentUser() user: AuthenticatedUser, @Body() body: unknown) {
    return this.families.start(user.id, body);
  }

  @Get('mine')
  @Header('Cache-Control', 'private, no-store')
  mine(@CurrentUser() user: AuthenticatedUser) {
    return this.families.mine(user.id);
  }

  @Get(':id')
  @Header('Cache-Control', 'private, no-store')
  one(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string) {
    return this.families.one(user.id, id);
  }

  @Patch(':id')
  @Header('Cache-Control', 'private, no-store')
  update(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Body() body: unknown) {
    return this.families.update(user.id, id, body);
  }

  @Post(':id/admins')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  addAdmin(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Body() body: unknown) {
    return this.families.addAdmin(user.id, id, body);
  }

  @Delete(':id/admins/:personId')
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  removeAdmin(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Param('personId') personId: string) {
    return this.families.removeAdmin(user.id, id, personId);
  }

  @Post(':id/owner')
  @HttpCode(200)
  @Throttle({ default: { limit: 5, ttl: 60000 } })
  handOver(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Body() body: unknown) {
    return this.families.handOver(user.id, id, body);
  }
}
