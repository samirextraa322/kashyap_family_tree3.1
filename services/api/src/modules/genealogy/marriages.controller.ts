import { Controller, Get, Header, HttpCode, Param, ParseUUIDPipe, Post, UseGuards } from '@nestjs/common';
import { ApiBearerAuth, ApiOperation, ApiTags } from '@nestjs/swagger';
import { Role, type WaitingMarriagesDto } from '@kashyap/contracts';
import { AuthenticatedUser, CurrentUser, JwtAuthGuard, Roles, RolesGuard } from '../auth';
import { MarriagesService } from './marriages.service';

@ApiTags('Genealogy')
@Controller('admin/marriages')
@UseGuards(JwtAuthGuard, RolesGuard)
@Roles(Role.SUPER_ADMIN, Role.CENTRAL_ADMIN, Role.BRANCH_ADMIN, Role.BRANCH_VERIFIER)
@ApiBearerAuth()
export class MarriagesController {
  constructor(private readonly marriages: MarriagesService) {}

  @Get('waiting')
  @Header('Cache-Control', 'private, no-store')
  @ApiOperation({ summary: 'Marriages waiting to be verified, oldest first' })
  waiting(@CurrentUser() user: AuthenticatedUser): Promise<WaitingMarriagesDto> {
    return this.marriages.waiting(user);
  }

  @Post(':personId/:spouseId/verify')
  @HttpCode(200)
  @ApiOperation({ summary: 'Verify a marriage' })
  async verify(
    @CurrentUser() user: AuthenticatedUser,
    @Param('personId', ParseUUIDPipe) personId: string,
    @Param('spouseId', ParseUUIDPipe) spouseId: string,
  ): Promise<{ success: true }> {
    await this.marriages.verify(user, personId, spouseId);
    return { success: true };
  }
}
