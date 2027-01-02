import { Controller, Get, Header, Query, UseGuards } from '@nestjs/common';
import { AuthenticatedUser, CurrentUser, JwtAuthGuard } from '../auth';
import { OpenReportsService } from './open-reports.service';

@Controller('me')
@UseGuards(JwtAuthGuard)
export class OpenReportsController {
  constructor(private readonly reports: OpenReportsService) {}

  @Get('open-reports')
  @Header('Cache-Control', 'private, no-store')
  list(@CurrentUser() user: AuthenticatedUser, @Query('phone') phone?: string) {
    // `?phone=1`: an app that decides events, photos and chat messages itself (REPORTS-100).
    return this.reports.list(user, phone === '1');
  }
}
