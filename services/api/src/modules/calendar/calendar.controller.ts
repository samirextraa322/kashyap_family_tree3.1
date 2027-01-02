import {
  Controller,
  Delete,
  Get,
  Header,
  Post,
  Patch,
  BadRequestException,
  Body,
  Optional,
  Param,
  Query,
  Res,
  UseGuards,
} from '@nestjs/common';
import type { Response } from 'express';
import {
  AnalyticsCalendarEntry,
  AnalyticsEventName,
  CreateCalendarEventDto,
  ResolveCalendarCreationDto,
  CalendarEventDetailDto,
  CalendarEventRosterDto,
  CalendarEventRsvpDto,
  EventAudienceScope,
} from '@kashyap/contracts';
import { CalendarService } from './calendar.service';
import { ContentReportsService } from './content-reports.service';
import { EventPhotosService } from './event-photos.service';
import { CurrentUser, AuthenticatedUser } from '../auth/decorators/current-user.decorator';
import { JwtAuthGuard } from '../auth/guards/jwt-auth.guard';
import { AnalyticsService } from '../analytics';
import { AccountRateLimiterService } from '../../redis/redis.module';

function normalizeCalendarEntry(entry: string | undefined, fallback: AnalyticsCalendarEntry): AnalyticsCalendarEntry {
  if (entry === 'home_header' || entry === 'deep_link' || entry === 'tab') return entry;
  return fallback;
}

@Controller('calendar')
@UseGuards(JwtAuthGuard)
export class CalendarController {
  constructor(
    private readonly calendarService: CalendarService,
    private readonly eventPhotos: EventPhotosService,
    private readonly contentReports: ContentReportsService,
    @Optional() private readonly analytics?: AnalyticsService,
    @Optional() private readonly rateLimiter?: AccountRateLimiterService,
  ) {}

  @Post(['', 'events'])
  @Header('Cache-Control','private, no-store')
  async createEvent(
    @CurrentUser() user: AuthenticatedUser,
    @Body() dto: CreateCalendarEventDto,
  ): Promise<CalendarEventDetailDto> {
    return this.calendarService.createEvent(user.id, dto);
  }

  @Post('events/creation-resolution')
  @Header('Cache-Control','private, no-store')
  resolveCreation(@CurrentUser() user:AuthenticatedUser,@Body() dto:ResolveCalendarCreationDto){
    return this.calendarService.resolveCreation(user.id,dto);
  }

  @Get('invitees')
  invitees(@CurrentUser() user: AuthenticatedUser, @Query() query: any) {
    return this.calendarService.availableInvitees(user.id, query);
  }

  @Post('events/preview')
  @Header('Cache-Control','private, no-store')
  preview(@CurrentUser() user: AuthenticatedUser, @Body() body: any) {
    return this.calendarService.previewWithNames(user.id, body);
  }

  @Patch('events/:id')
  update(@Param('id') id: string, @CurrentUser() user: AuthenticatedUser, @Body() body: any) {
    if (!Number.isInteger(body?.version)) throw new BadRequestException('Current event version required');
    return this.calendarService.updateEvent(id, user, body);
  }

  @Post('events/:id/guests')
  @Header('Cache-Control','private, no-store')
  guests(@Param('id') id: string, @CurrentUser() user: AuthenticatedUser, @Body() body: Record<string, unknown>) {
    return this.calendarService.changeGuests(id, user, body);
  }

  @Post('events/:id/remind')
  @Header('Cache-Control','private, no-store')
  remind(@Param('id') id: string, @CurrentUser() user: AuthenticatedUser) {
    return this.calendarService.remindUnanswered(id, user);
  }

  @Post('events/:id/cancel')
  cancel(@Param('id') id: string, @CurrentUser() user: AuthenticatedUser, @Body() body: any) {
    return this.calendarService.cancelEvent(id, user, body);
  }

  @Get('events/:id/history')
  @Header('Cache-Control','private, no-store')
  history(@Param('id') id: string, @CurrentUser() user: AuthenticatedUser) {
    return this.calendarService.history(id, user);
  }

  @Get('events/:id/roster')
  @Header('Cache-Control', 'private, no-store')
  async getEventRoster(
    @Param('id') id: string,
    @CurrentUser() user: AuthenticatedUser,
  ): Promise<CalendarEventRosterDto> {
    return this.calendarService.getEventRoster(id, user);
  }

  @Get(['', 'events'])
  async listEvents(
    @CurrentUser() user: AuthenticatedUser,
    @Query('yearBs') yearBs?: string,
    @Query('monthBs') monthBs?: string,
    @Query('branchId') branchId?: string,
    @Query('audienceScope') audienceScope?: EventAudienceScope,
    @Query('tz') tz?: string,
    @Query('when') when?: string,
  ): Promise<CalendarEventDetailDto[]> {
    return this.calendarService.listEvents(user, { branchId, audienceScope, tz, when, yearBs: yearBs === undefined ? undefined : Number(yearBs), monthBs: monthBs === undefined ? undefined : Number(monthBs) });
  }

  @Get('period')
  async period(@CurrentUser() user:AuthenticatedUser,@Query('source') source?:string,@Query('view') view?:string,@Query('date') date?:string,@Query('before') before?:string,@Query('entry') entry?:string){
    const result = await this.calendarService.periodEvents(user,{source,view,date,before});
    this.analytics?.record(AnalyticsEventName.CALENDAR_OPENED, user.id, { entry: normalizeCalendarEntry(entry, 'tab') });
    return result;
  }

  @Get('browse')
  browse(@CurrentUser() user:AuthenticatedUser,@Query('yearBs') year?:string,@Query('monthBs') month?:string,@Query('before') before?:string,@Query('branchId') branchId?:string,@Query('audienceScope') audienceScope?:EventAudienceScope,@Query('q') q?:string){
    return this.calendarService.browseEvents(user,{yearBs:year===undefined?undefined:Number(year),monthBs:month===undefined?undefined:Number(month),before,branchId,audienceScope,q});
  }

  @Get('events/:id')
  async getEvent(
    @Param('id') id: string,
    @CurrentUser() user: AuthenticatedUser,
    @Query('tz') tz?: string,
    @Query('entry') entry?: string,
  ): Promise<CalendarEventDetailDto> {
    const result = await this.calendarService.getEventById(id, user, tz);
    this.analytics?.record(AnalyticsEventName.CALENDAR_OPENED, user.id, { entry: normalizeCalendarEntry(entry, 'deep_link') });
    return result;
  }

  @Post('events/:id/rsvp')
  async rsvpEvent(
    @Param('id') id: string,
    @CurrentUser() user: AuthenticatedUser,
    @Body() dto: CalendarEventRsvpDto,
  ): Promise<{ success: boolean; myRsvp: string }> {
    return this.calendarService.rsvpEvent(id, user.id, dto);
  }

  @Get('events/:id/photos')
  @Header('Cache-Control', 'private, no-store')
  listEventPhotos(
    @Param('id') id: string,
    @CurrentUser() user: AuthenticatedUser,
    @Query('before') before?: string,
  ) {
    return this.eventPhotos.list(id, user, before);
  }

  @Post('events/:id/photos')
  @Header('Cache-Control', 'private, no-store')
  async uploadEventPhoto(
    @Param('id') id: string,
    @CurrentUser() user: AuthenticatedUser,
    @Body() body: unknown,
  ) {
    const work = () => this.eventPhotos.upload(id, user, body);
    return (this.rateLimiter ? this.rateLimiter.run('uploads', user.id, work) : work());
  }

  @Get('events/:id/photos/:photoId')
  async downloadEventPhoto(
    @Param('id') id: string,
    @Param('photoId') photoId: string,
    @CurrentUser() user: AuthenticatedUser,
    @Query('variant') variant: string | undefined,
    @Res() res: Response,
  ) {
    const file = await this.eventPhotos.download(id, photoId, user, variant);
    res.setHeader('Content-Type', file.mimeType);
    res.setHeader('Cache-Control', 'private, no-store');
    res.setHeader('X-Content-Type-Options', 'nosniff');
    res.send(file.buffer);
  }

  @Delete('events/:id/photos/:photoId')
  @Header('Cache-Control', 'private, no-store')
  removeEventPhoto(
    @Param('id') id: string,
    @Param('photoId') photoId: string,
    @CurrentUser() user: AuthenticatedUser,
  ) {
    return this.eventPhotos.remove(id, photoId, user);
  }

  @Post('events/:id/report')
  @Header('Cache-Control', 'private, no-store')
  reportEvent(
    @Param('id') id: string,
    @CurrentUser() user: AuthenticatedUser,
    @Body() body: unknown,
  ) {
    return this.contentReports.reportEvent(id, user, body);
  }

  @Post('events/:id/photos/:photoId/report')
  @Header('Cache-Control', 'private, no-store')
  reportEventPhoto(
    @Param('id') id: string,
    @Param('photoId') photoId: string,
    @CurrentUser() user: AuthenticatedUser,
    @Body() body: unknown,
  ) {
    return this.contentReports.reportEventPhoto(id, photoId, user, body);
  }

  @Get('content-reports')
  @Header('Cache-Control', 'private, no-store')
  listContentReports(
    @CurrentUser() user: AuthenticatedUser,
    @Query('status') status?: string,
    @Query('id') id?: string,
  ) {
    return this.contentReports.listReports(user, status, id);
  }

  @Post('content-reports/:reportId/resolve')
  @Header('Cache-Control', 'private, no-store')
  resolveContentReport(
    @Param('reportId') reportId: string,
    @CurrentUser() user: AuthenticatedUser,
    @Body() body: unknown,
    @Query('keep') keep?: string,
  ) {
    return this.contentReports.resolveReport(reportId, user, body, keep === '1');
  }
}
