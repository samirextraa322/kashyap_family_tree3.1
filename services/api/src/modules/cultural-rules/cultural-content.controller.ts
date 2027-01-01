import { Controller, Get, Post, Body, Optional, Param, Query, Res, UseGuards, Header } from '@nestjs/common';
import { Response } from 'express';
import { AccountRateLimiterService } from '../../redis/redis.module';
import { CulturalContentService } from './cultural-content.service';
import { CulturalPicturesService } from './cultural-pictures.service';
import { CulturalQuestionsService } from './cultural-questions.service';
import { JwtAuthGuard } from '../auth/guards/jwt-auth.guard';
import { CurrentUser, AuthenticatedUser } from '../auth/decorators/current-user.decorator';

const PRIVATE = 'private, no-store';
type Fields = Record<string, unknown>;

function send(res: Response, file: { buffer: Buffer; mimeType: string }) {
  res.setHeader('Content-Type', file.mimeType);
  res.setHeader('Cache-Control', PRIVATE);
  res.setHeader('X-Content-Type-Options', 'nosniff');
  res.send(file.buffer);
}

/** Any signed-in person may read published stories and this week's question, linked to a family record or not. */
@Controller('cultural/content')
@UseGuards(JwtAuthGuard)
export class CulturalContentController {
  constructor(
    private readonly service: CulturalContentService,
    private readonly pictures: CulturalPicturesService,
    private readonly questions: CulturalQuestionsService,
    @Optional() private readonly rateLimiter?: AccountRateLimiterService,
  ) {}

  @Get('published') @Header('Cache-Control', PRIVATE) published(@CurrentUser() u: AuthenticatedUser, @Query('q') q?: string) { return this.service.published(q, u.id); }
  @Get('stories') @Header('Cache-Control', PRIVATE) stories(@CurrentUser() u: AuthenticatedUser, @Query('before') before?: string) { return this.service.stories(before, u.id); }
  @Get('published/:id/picture') async publishedPicture(@Param('id') id: string, @Query('variant') variant: string, @Res() res: Response) {
    send(res, await this.pictures.publishedPicture(id, variant));
  }

  @Get('documents') @Header('Cache-Control', PRIVATE) list(@CurrentUser() u: AuthenticatedUser, @Query('tab') tab?: string, @Query('page') page?: string) {
    return this.service.list(u, tab, page);
  }
  @Post('documents') create(@CurrentUser() u: AuthenticatedUser, @Body() b: Fields) { return this.service.create(u, b); }
  @Post('documents/prepared') addPrepared(@CurrentUser() u: AuthenticatedUser) { return this.service.addPrepared(u); }
  @Post('documents/prepared/picture') async addPreparedPicture(@CurrentUser() u: AuthenticatedUser, @Body() b: Fields) { const work = () => this.service.addPreparedPicture(u, b);
    return (this.rateLimiter ? this.rateLimiter.run('uploads', u.id, work) : work()); }
  @Get('mine') @Header('Cache-Control', PRIVATE) mine(@CurrentUser() u: AuthenticatedUser) { return this.service.mine(u); }
  @Get('documents/:id') @Header('Cache-Control', PRIVATE) detail(@Param('id') id: string, @CurrentUser() u: AuthenticatedUser) { return this.service.detail(id, u); }
  @Post('documents/:id/revisions') revise(@Param('id') id: string, @CurrentUser() u: AuthenticatedUser, @Body() b: Fields) { return this.service.revise(id, u, b); }
  @Post('documents/:id/approver') designate(@Param('id') id: string, @CurrentUser() u: AuthenticatedUser, @Body() b: Fields) { return this.service.designate(id, u, b); }
  @Post('documents/:id/transition') transition(@Param('id') id: string, @CurrentUser() u: AuthenticatedUser, @Body() b: Fields) { return this.service.transition(id, u, b); }
  @Get('documents/:id/history') @Header('Cache-Control', PRIVATE) history(@Param('id') id: string, @CurrentUser() u: AuthenticatedUser, @Query('before') before?: string) {
    return this.service.history(id, u, before);
  }
  @Get('documents/:id/events') @Header('Cache-Control', PRIVATE) events(@Param('id') id: string, @CurrentUser() u: AuthenticatedUser, @Query('before') before?: string) {
    return this.service.events(id, u, before);
  }
  @Post('pictures') async upload(@CurrentUser() u: AuthenticatedUser, @Body() b: Fields) { const work = () => this.pictures.upload(u, b);
    return (this.rateLimiter ? this.rateLimiter.run('uploads', u.id, work) : work()); }
  @Get('documents/:id/picture') async draftPicture(@Param('id') id: string, @CurrentUser() u: AuthenticatedUser, @Query('variant') variant: string, @Res() res: Response) {
    send(res, await this.pictures.draftPicture(id, u, variant));
  }

  @Get('questions/this-week') @Header('Cache-Control', PRIVATE) thisWeek(@CurrentUser() u: AuthenticatedUser, @Query('skip') skip?: string) { return this.questions.thisWeek(new Date(), skip, u.id); }
  @Get('questions') @Header('Cache-Control', PRIVATE) allQuestions(@CurrentUser() u: AuthenticatedUser) { return this.questions.list(u); }
  @Post('questions') addQuestion(@CurrentUser() u: AuthenticatedUser, @Body() b: Fields) { return this.questions.add(u, b); }
  @Post('questions/:id') editQuestion(@Param('id') id: string, @CurrentUser() u: AuthenticatedUser, @Body() b: Fields) { return this.questions.edit(id, u, b); }
  @Post('questions/:id/move') moveQuestion(@Param('id') id: string, @CurrentUser() u: AuthenticatedUser, @Body() b: Fields) { return this.questions.move(id, u, b); }
}
