import { uuid } from '../../common/validation/request-fields';
import { familySqlScopeEnabled } from '../../common/family/request-place';
import { Body, Controller, Delete, ExecutionContext, NotFoundException, ForbiddenException, Get, Header, HttpCode, Param, Patch, Post, UseGuards } from '@nestjs/common';
import { ApiBearerAuth, ApiOperation, ApiTags } from '@nestjs/swagger';
import { Throttle } from '@nestjs/throttler';
import { assertFamiliesStartEnabled } from '../../platform/config/families-start';
import { AuthenticatedUser, CurrentUser, JwtAuthGuard } from '../auth';
import { FamiliesService } from './families.service';

/** FAMILIES_START_ENABLED: off, none of these exist. */
class FamiliesSwitchGuard {
  canActivate(context: ExecutionContext): boolean {
    const request = context.switchToHttp().getRequest<{method:string;originalUrl?:string;url:string;route?: {path?: string};params?:Record<string,unknown>;headers?:Record<string,unknown>;body?:unknown;query?:unknown}>();
    const path = request.route?.path ?? '';
    if (/\/(leave|unlink|members\/:accountId)$/.test(path) || (familySqlScopeEnabled() && request.method === 'PATCH')) {
      if (!familySqlScopeEnabled()) throw new NotFoundException(`Cannot ${request.method} ${request.originalUrl ?? request.url}`);
      const target = uuid(request.params?.id, 'family').toLowerCase();
      const familyField = (value: unknown) => value && typeof value === 'object' ? (value as Record<string,unknown>).familyId : undefined;
      for (const selector of [request.headers?.['x-family-id'], familyField(request.body), familyField(request.query)]) {
        if (selector !== undefined && (typeof selector !== 'string' || selector.toLowerCase() !== target)) {
          throw new ForbiddenException({errorCode:'FAMILY_CONTEXT_INVALID',message:'Choose an available family.'});
        }
      }
    }
    if (familySqlScopeEnabled() && ((request.method === 'GET' && (path.endsWith('/mine') || path.endsWith('/:id'))) || request.method === 'PATCH')) return true;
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

  @Post(':id/leave')
  @HttpCode(200)
  leave(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string) {
    return this.families.leave(user.id, id);
  }

  @Post(':id/unlink')
  @HttpCode(200)
  unlink(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string) {
    return this.families.leave(user.id, id);
  }

  @Delete(':id/members/:accountId')
  removeMember(@CurrentUser() user: AuthenticatedUser, @Param('id') id: string, @Param('accountId') accountId: string) {
    return this.families.leave(user.id, id, accountId);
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
