import { Body, Controller, Get, Header, Param, Post, Query, UseGuards } from '@nestjs/common';
import { AuthenticatedUser, CurrentUser, JwtAuthGuard } from '../auth';
import { GenealogyImportService } from './genealogy-import.service';
import { GenealogyImportPromotionService } from './import-promotion.service';

@Controller('admin/genealogy-imports')
@UseGuards(JwtAuthGuard)
export class GenealogyImportController {
  constructor(
    private readonly service: GenealogyImportService,
    private readonly promotion: GenealogyImportPromotionService,
  ) {}

  @Get()
  @Header('Cache-Control', 'private, no-store')
  list(@CurrentUser() u: AuthenticatedUser, @Query() q: Record<string, unknown>) {
    return this.service.list(u.id, q);
  }

  @Post()
  @Header('Cache-Control', 'private, no-store')
  stage(@CurrentUser() u: AuthenticatedUser, @Body() b: unknown) {
    return this.service.stage(u.id, b);
  }

  @Get(':id')
  @Header('Cache-Control', 'private, no-store')
  detail(@CurrentUser() u: AuthenticatedUser, @Param('id') id: string) {
    return this.service.detail(u.id, id);
  }

  @Get(':id/runs')
  @Header('Cache-Control', 'private, no-store')
  runs(@CurrentUser() u: AuthenticatedUser, @Param('id') id: string, @Query() q: Record<string, unknown>) {
    return this.service.runs(u.id, id, q);
  }

  @Get(':id/duplicates')
  @Header('Cache-Control', 'private, no-store')
  duplicates(@CurrentUser() u: AuthenticatedUser, @Param('id') id: string) {
    return this.service.duplicates(u.id, id);
  }

  @Post(':id/match-decisions')
  @Header('Cache-Control', 'private, no-store')
  matchDecisions(@CurrentUser() u: AuthenticatedUser, @Param('id') id: string, @Body() b: unknown) {
    return this.service.saveMatchDecisions(u.id, id, b);
  }

  @Post(':id/dry-runs')
  @Header('Cache-Control', 'private, no-store')
  dryRun(@CurrentUser() u: AuthenticatedUser, @Param('id') id: string, @Body() b: Record<string, unknown>) {
    return this.service.dryRun(u.id, id, b);
  }

  @Post(':id/erase-payload')
  @Header('Cache-Control', 'private, no-store')
  erase(@CurrentUser() u: AuthenticatedUser, @Param('id') id: string, @Body() b: Record<string, unknown>) {
    return this.service.erase(u.id, id, b);
  }

  @Get(':id/promotion')
  @Header('Cache-Control', 'private, no-store')
  promotionStatus(@CurrentUser() u: AuthenticatedUser, @Param('id') id: string) {
    return this.promotion.status(u.id, id);
  }

  @Post(':id/promotion/review')
  @Header('Cache-Control', 'private, no-store')
  review(@CurrentUser() u: AuthenticatedUser, @Param('id') id: string, @Body() b: unknown) {
    return this.promotion.review(u.id, id, b);
  }

  @Post(':id/promotion/approve')
  @Header('Cache-Control', 'private, no-store')
  approve(@CurrentUser() u: AuthenticatedUser, @Param('id') id: string, @Body() b: unknown) {
    return this.promotion.approve(u.id, id, b);
  }

  @Post(':id/promote')
  @Header('Cache-Control', 'private, no-store')
  promote(@CurrentUser() u: AuthenticatedUser, @Param('id') id: string, @Body() b: unknown) {
    return this.promotion.promote(u.id, id, b);
  }

  @Post(':id/rollback')
  @Header('Cache-Control', 'private, no-store')
  rollback(@CurrentUser() u: AuthenticatedUser, @Param('id') id: string, @Body() b: unknown) {
    return this.promotion.rollback(u.id, id, b);
  }
}
