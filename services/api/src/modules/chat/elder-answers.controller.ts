import { Body, Controller, Delete, Get, Header, Param, Patch, Post, Query, Res, UseGuards } from '@nestjs/common';
import type { Response } from 'express';
import { CurrentUser, JwtAuthGuard, type AuthenticatedUser } from '../auth';
import { ElderAnswersService } from './elder-answers.service';

const PRIVATE = 'private, no-store';

@Controller('elder-answers')
@UseGuards(JwtAuthGuard)
export class ElderAnswersController {
  constructor(private readonly answers: ElderAnswersService) {}

  @Post(':messageId/decide')
  @Header('Cache-Control', PRIVATE)
  decide(@Param('messageId') messageId: string, @CurrentUser() user: AuthenticatedUser, @Body() body: unknown) {
    return this.answers.decide(messageId, user, body);
  }

  @Patch(':id/audience')
  @Header('Cache-Control', PRIVATE)
  updateAudience(@Param('id') id: string, @CurrentUser() user: AuthenticatedUser, @Body() body: unknown) {
    return this.answers.updateAudience(id, user, body);
  }

  @Post(':id/withdraw')
  @Header('Cache-Control', PRIVATE)
  withdrawPost(@Param('id') id: string, @CurrentUser() user: AuthenticatedUser) {
    return this.answers.withdraw(id, user);
  }

  @Delete(':id')
  @Header('Cache-Control', PRIVATE)
  withdrawDelete(@Param('id') id: string, @CurrentUser() user: AuthenticatedUser) {
    return this.answers.withdraw(id, user);
  }

  @Get('elders')
  @Header('Cache-Control', PRIVATE)
  elders(@CurrentUser() user: AuthenticatedUser) {
    return this.answers.elders(user);
  }

  @Get('home')
  @Header('Cache-Control', PRIVATE)
  forHome(@CurrentUser() user: AuthenticatedUser) {
    return this.answers.forHome(user);
  }

  @Get('topics')
  @Header('Cache-Control', PRIVATE)
  forTopics(@CurrentUser() user: AuthenticatedUser) {
    return this.answers.forTopics(user);
  }

  @Get('person/:personId')
  @Header('Cache-Control', PRIVATE)
  listForPerson(@Param('personId') personId: string, @CurrentUser() user: AuthenticatedUser) {
    return this.answers.listForPerson(personId, user);
  }

  @Get(':id/audio-url')
  @Header('Cache-Control', PRIVATE)
  audioUrl(@Param('id') id: string, @CurrentUser() user: AuthenticatedUser) {
    return this.answers.getAudioUrl(id, user);
  }

  @Get(':id/audio')
  async audio(@Param('id') id: string, @CurrentUser() user: AuthenticatedUser, @Res() res: Response) {
    const file = await this.answers.downloadAudio(id, user);
    res.setHeader('Content-Type', file.mimeType);
    res.setHeader('Cache-Control', PRIVATE);
    res.setHeader('X-Content-Type-Options', 'nosniff');
    res.setHeader('Content-Disposition', `inline; filename="${file.fileName}"`);
    res.send(file.buffer);
  }

  @Get(':id/audio-signed')
  async signedAudio(
    @Param('id') id: string,
    @CurrentUser() user: AuthenticatedUser,
    @Query('v') v: string | undefined,
    @Query('expires') expires: string | undefined,
    @Query('sig') sig: string | undefined,
    @Res() res: Response,
  ) {
    const file = await this.answers.downloadAudio(id, user, { v, expires, sig });
    res.setHeader('Content-Type', file.mimeType);
    res.setHeader('Cache-Control', PRIVATE);
    res.setHeader('X-Content-Type-Options', 'nosniff');
    res.setHeader('Content-Disposition', `inline; filename="${file.fileName}"`);
    res.send(file.buffer);
  }

  @Post(':id/report')
  @Header('Cache-Control', PRIVATE)
  report(@Param('id') id: string, @CurrentUser() user: AuthenticatedUser, @Body() body: unknown) {
    return this.answers.report(id, user, body);
  }
}
