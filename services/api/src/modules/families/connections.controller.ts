import { Body, Controller, Get, Header, HttpCode, Param, Post, UseGuards } from '@nestjs/common';
import { ApiBearerAuth, ApiOperation, ApiTags } from '@nestjs/swagger';
import { Throttle } from '@nestjs/throttler';
import { assertFamiliesConnectEnabled } from '../../platform/config/families-connect';
import { AuthenticatedUser, CurrentUser, JwtAuthGuard } from '../auth';
import { FamilyConnectionsService } from './connections.service';

/** FAMILIES_CONNECT_ENABLED: off, none of these exist. */
class ConnectSwitchGuard {
  canActivate(): boolean {
    assertFamiliesConnectEnabled();
    return true;
  }
}

@ApiTags('Families')
@ApiBearerAuth()
@Controller('family-connections')
@UseGuards(ConnectSwitchGuard, JwtAuthGuard)
export class FamilyConnectionsController {
  constructor(private readonly connections: FamilyConnectionsService) {}

  @Post()
  @Throttle({ default: { limit: 5, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  @ApiOperation({ summary: 'Ask to connect through a marriage; answers a one-time code for the other spouse' })
  ask(@CurrentUser() user: AuthenticatedUser, @Body() body: unknown) {
    return this.connections.ask(user.id, body);
  }

  @Post('look')
  @HttpCode(200)
  @Throttle({ default: { limit: 10, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  look(@CurrentUser() user: AuthenticatedUser, @Body() body: unknown) {
    return this.connections.look(user.id, body);
  }

  @Post('answer')
  @HttpCode(200)
  @Throttle({ default: { limit: 10, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  answer(@CurrentUser() user: AuthenticatedUser, @Body() body: unknown) {
    return this.connections.answer(user.id, body);
  }

  @Get()
  @Header('Cache-Control', 'private, no-store')
  list(@CurrentUser() user: AuthenticatedUser) {
    return this.connections.list(user.id);
  }

  @Post(':id/confirm')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  @Header('Cache-Control', 'private, no-store')
  @ApiOperation({ summary: 'The asker says whether the right person answered' })
  confirm(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Body() body: unknown) {
    return this.connections.confirm(user.id, id, body);
  }

  @Post(':id/object')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  object(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string) {
    return this.connections.object(user.id, id);
  }

  @Post(':id/withdraw-objection')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  withdrawObjection(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string) {
    return this.connections.withdrawObjection(user.id, id);
  }

  @Post(':id/approve')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  approve(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string) {
    return this.connections.approve(user.id, id);
  }

  @Post(':id/undo')
  @HttpCode(200)
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  undo(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string) {
    return this.connections.undo(user.id, id);
  }
}
