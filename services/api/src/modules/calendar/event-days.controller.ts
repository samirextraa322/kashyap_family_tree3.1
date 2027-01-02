import { Body, CanActivate, Controller, Delete, Get, Header, Injectable, Param, Post, Put, Query, UseGuards } from '@nestjs/common';
import type {
  EventDayRsvpDto, EventDaysDto, EventDaysRosterDto, EventDaysRsvpResultDto, EventTemplateDto, EventTemplatesDto,
} from '@kashyap/contracts';
import { AuthenticatedUser, CurrentUser, JwtAuthGuard } from '../auth';
import { assertEventDaysEnabled } from '../../platform/config/event-days';
import { CalendarService } from './calendar.service';
import { EventTemplatesService } from './event-templates.service';

/** While events of several days are off these addresses do not exist, whatever is sent to them. */
@Injectable()
export class EventDaysSwitchGuard implements CanActivate {
  canActivate() { assertEventDaysEnabled(); return true; }
}

@Controller('calendar/events/:id/days')
@UseGuards(EventDaysSwitchGuard, JwtAuthGuard)
export class EventDaysController {
  constructor(private readonly calendar: CalendarService) {}

  @Get()
  @Header('Cache-Control', 'private, no-store')
  days(@Param('id') id: string, @CurrentUser() user: AuthenticatedUser): Promise<EventDaysDto> {
    return this.calendar.getEventDays(id, user);
  }

  @Put()
  @Header('Cache-Control', 'private, no-store')
  save(@Param('id') id: string, @CurrentUser() user: AuthenticatedUser, @Body() body: unknown): Promise<EventDaysDto> {
    return this.calendar.saveEventDays(id, user, body);
  }

  @Get('roster')
  @Header('Cache-Control', 'private, no-store')
  roster(@Param('id') id: string, @CurrentUser() user: AuthenticatedUser): Promise<EventDaysRosterDto> {
    return this.calendar.getEventDaysRoster(id, user);
  }

  @Post('rsvp')
  answerAll(@Param('id') id: string, @CurrentUser() user: AuthenticatedUser, @Body() body: EventDayRsvpDto): Promise<EventDaysRsvpResultDto> {
    return this.calendar.answerEventDays(id, user.id, body, null);
  }

  @Post(':dayId/rsvp')
  answerOne(@Param('id') id: string, @Param('dayId') dayId: string, @CurrentUser() user: AuthenticatedUser,
    @Body() body: EventDayRsvpDto): Promise<EventDaysRsvpResultDto> {
    return this.calendar.answerEventDays(id, user.id, body, dayId);
  }
}

@Controller('calendar/event-templates')
@UseGuards(EventDaysSwitchGuard, JwtAuthGuard)
export class EventTemplatesController {
  constructor(private readonly templates: EventTemplatesService) {}

  @Get()
  @Header('Cache-Control', 'private, no-store')
  list(@CurrentUser() user: AuthenticatedUser, @Query('familyId') familyId?: string): Promise<EventTemplatesDto> {
    return this.templates.list(user.id, familyId);
  }

  @Post()
  @Header('Cache-Control', 'private, no-store')
  save(@CurrentUser() user: AuthenticatedUser, @Body() body: unknown): Promise<EventTemplateDto> {
    return this.templates.save(user.id, body);
  }

  @Delete(':templateId')
  remove(@Param('templateId') templateId: string, @CurrentUser() user: AuthenticatedUser): Promise<{ deleted: true }> {
    return this.templates.remove(user.id, templateId);
  }
}
