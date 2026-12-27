import { Body, Controller, Get, HttpCode, Param, Post, Req, Res, UseGuards } from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { Request, Response } from 'express';
import { AuthenticatedUser, CurrentUser, JwtAuthGuard } from '../auth';
import { FamilyCodeRateLimitException, FamilyCodesService } from './family-codes.service';

@ApiTags('Genealogy')
@ApiBearerAuth()
@Controller('genealogy/family-codes')
@UseGuards(JwtAuthGuard)
export class FamilyCodesController {
  constructor(private readonly codes: FamilyCodesService) {}

  @Post()
  create(@CurrentUser() actor: AuthenticatedUser, @Res({ passthrough: true }) res: Response) {
    return this.withRetryAfter(res, () => this.codes.create(actor));
  }

  @Get('mine')
  mine(@CurrentUser() actor: AuthenticatedUser) {
    return this.codes.mine(actor);
  }

  @Post('redeem')
  @HttpCode(200)
  redeem(
    @CurrentUser() actor: AuthenticatedUser,
    @Body() body: unknown,
    @Req() req: Request,
    @Res({ passthrough: true }) res: Response,
  ) {
    return this.withRetryAfter(res, () => this.codes.redeem(actor, body, req.ip || req.socket?.remoteAddress || 'unknown'));
  }

  @Post(':id/revoke')
  @HttpCode(200)
  revoke(@CurrentUser() actor: AuthenticatedUser, @Param('id') id: string, @Body() body?: unknown) {
    return this.codes.revoke(actor, id, body);
  }

  private async withRetryAfter<T>(res: Response, run: () => Promise<T>): Promise<T> {
    try {
      return await run();
    } catch (error) {
      if (error instanceof FamilyCodeRateLimitException) res.setHeader('Retry-After', String(error.retryAfterSeconds));
      throw error;
    }
  }
}
