import { Controller, Get, Header, UseGuards } from '@nestjs/common';
import { AuthenticatedUser, CurrentUser, JwtAuthGuard } from '../auth';
import { OpenReportsService } from './open-reports.service';

@Controller('me')
@UseGuards(JwtAuthGuard)
export class OpenReportsController {
  constructor(private readonly reports: OpenReportsService) {}

  @Get('open-reports')
  @Header('Cache-Control', 'private, no-store')
  list(@CurrentUser() user: AuthenticatedUser) {
    return this.reports.list(user);
  }
}
