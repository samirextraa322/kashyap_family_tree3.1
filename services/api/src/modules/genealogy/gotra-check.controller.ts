import { Controller, Get, Header, HttpCode, Param, ParseUUIDPipe, Post, UseGuards } from '@nestjs/common';
import { ApiBearerAuth, ApiOperation, ApiTags } from '@nestjs/swagger';
import { Role, type GotraToCheckDto } from '@kashyap/contracts';
import { AuthenticatedUser, CurrentUser, JwtAuthGuard, Roles, RolesGuard } from '../auth';
import { GotraCheckService } from './gotra-check.service';

@ApiTags('Genealogy')
@Controller('admin/gotra-check')
@UseGuards(JwtAuthGuard, RolesGuard)
@Roles(Role.SUPER_ADMIN, Role.CENTRAL_ADMIN, Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER)
@ApiBearerAuth()
export class GotraCheckController {
  constructor(private readonly gotra: GotraCheckService) {}

  @Get()
  @Header('Cache-Control', 'private, no-store')
  @ApiOperation({ summary: 'People whose gotra may only be the old default' })
  list(@CurrentUser() user: AuthenticatedUser): Promise<GotraToCheckDto> {
    return this.gotra.list(user);
  }

  @Post(':personId/confirm')
  @HttpCode(200)
  @ApiOperation({ summary: 'Record that the stored gotra is right; the value is not changed' })
  async confirm(
    @CurrentUser() user: AuthenticatedUser,
    @Param('personId', ParseUUIDPipe) personId: string,
  ): Promise<{ success: true }> {
    await this.gotra.confirm(user, personId);
    return { success: true };
  }
}
