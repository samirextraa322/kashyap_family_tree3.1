import { Body, Controller, Get, Header, HttpCode, Param, Post, UseGuards } from '@nestjs/common';
import { Throttle } from '@nestjs/throttler';
import { Role } from '@kashyap/contracts';
import { AuthenticatedUser, CurrentUser, JwtAuthGuard, Roles, RolesGuard } from '../auth';
import { NewcomersService } from './newcomers.service';

@Controller('newcomers')
@UseGuards(JwtAuthGuard, RolesGuard)
export class NewcomersController {
  constructor(private readonly newcomers: NewcomersService) {}

  @Get('waiting')
  @Header('Cache-Control', 'private, no-store')
  waiting(@CurrentUser() user: AuthenticatedUser) {
    return this.newcomers.waiting(user.id);
  }

  @Post('ask')
  @HttpCode(200)
  @Header('Cache-Control', 'private, no-store')
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  ask(@CurrentUser() user: AuthenticatedUser, @Body() body: unknown) {
    return this.newcomers.ask(user.id, body);
  }

  @Post('remind')
  @HttpCode(200)
  @Header('Cache-Control', 'private, no-store')
  @Throttle({ default: { limit: 30, ttl: 60000 } })
  remind(@CurrentUser() user: AuthenticatedUser, @Body() body: unknown) {
    return this.newcomers.remind(user.id, body);
  }

  @Post(':id/add')
  @HttpCode(200)
  @Header('Cache-Control', 'private, no-store')
  @Roles(Role.SUPER_ADMIN, Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER)
  add(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Body() body: unknown) {
    return this.newcomers.add(user, id, body);
  }

  @Get('empty-tree')
  @Header('Cache-Control', 'private, no-store')
  @Roles(Role.SUPER_ADMIN)
  emptyTree(@CurrentUser() user: AuthenticatedUser) {
    return this.newcomers.treeIsEmpty(user);
  }

  @Post(':id/add-first')
  @HttpCode(200)
  @Header('Cache-Control', 'private, no-store')
  @Roles(Role.SUPER_ADMIN)
  addFirst(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Body() body: unknown) {
    return this.newcomers.addFirst(user, id, body);
  }

  @Post(':id/move-join')
  @HttpCode(200)
  @Header('Cache-Control', 'private, no-store')
  @Roles(Role.SUPER_ADMIN)
  moveJoin(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Body() body: unknown) {
    return this.newcomers.moveJoin(user, id, body);
  }
}
