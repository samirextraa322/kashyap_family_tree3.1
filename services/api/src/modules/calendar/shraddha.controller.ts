import { Body, Controller, Get, Header, HttpCode, Param, Post, Put, UseGuards } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { AuthenticatedUser, CurrentUser, JwtAuthGuard } from '../auth';
import { ShraddhaService } from './shraddha.service';

/** SHRADDHA: remembrance days. Every answer depends on who asks, so nothing is cached. */
@ApiTags('Remembrance')
@Controller('life/shraddha')
@UseGuards(JwtAuthGuard)
export class ShraddhaController {
  constructor(private readonly shraddha: ShraddhaService) {}

  @Get('upcoming') @Header('Cache-Control', 'private, no-store')
  upcoming(@CurrentUser() user: AuthenticatedUser) { return this.shraddha.upcoming(user); }

  @Get('people/:personId') @Header('Cache-Control', 'private, no-store')
  page(@CurrentUser() user: AuthenticatedUser, @Param('personId') personId: string) { return this.shraddha.page(user, personId); }

  @Put('people/:personId/remember') @Header('Cache-Control', 'private, no-store')
  remember(@CurrentUser() user: AuthenticatedUser, @Param('personId') personId: string, @Body() body: unknown) {
    return this.shraddha.setRemember(user, personId, body);
  }

  @Post('people/:personId/days') @Header('Cache-Control', 'private, no-store')
  enter(@CurrentUser() user: AuthenticatedUser, @Param('personId') personId: string, @Body() body: unknown) {
    return this.shraddha.enterDay(user, personId, body);
  }

  @Put('days/:dayId') @Header('Cache-Control', 'private, no-store')
  correct(@CurrentUser() user: AuthenticatedUser, @Param('dayId') dayId: string, @Body() body: unknown) {
    return this.shraddha.correctDay(user, dayId, body);
  }

  @Post('days/:dayId/reply') @HttpCode(200) @Header('Cache-Control', 'private, no-store')
  reply(@CurrentUser() user: AuthenticatedUser, @Param('dayId') dayId: string, @Body() body: unknown) {
    return this.shraddha.reply(user, dayId, body);
  }
}
