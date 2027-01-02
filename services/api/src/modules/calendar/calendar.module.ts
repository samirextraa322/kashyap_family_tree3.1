import { CalendarRecurrenceService } from './calendar-recurrence.service';
import { CalendarRecurrenceController } from './calendar-recurrence.controller';
import { ApplicationSettingsModule } from '../application-settings/application-settings.module';
import { ProfileModule } from '../profile/profile.module';
import { EventPhotosService } from './event-photos.service';
import { ContentReportsService } from './content-reports.service';
import { CalendarAudienceReresolveService } from './calendar-audience-reresolve.service';
import { CalendarAudienceService } from './calendar-audience.service';
import { Module } from '@nestjs/common';
import { GenealogyModule } from '../genealogy/genealogy.module';
import { BirthdayService } from './birthday.service';
import { LifeController } from './life.controller';
import { ShraddhaController } from './shraddha.controller';
import { ShraddhaService } from './shraddha.service';
import { DatabaseModule } from '../../database/database.module';
import { CalendarService } from './calendar.service';
import { CalendarDeliveryService } from './calendar-delivery.service';
import { CalendarController } from './calendar.controller';
import { EventDaysController, EventTemplatesController } from './event-days.controller';
import { EventTemplatesService } from './event-templates.service';

@Module({
  imports: [DatabaseModule, ApplicationSettingsModule, GenealogyModule, ProfileModule],
  controllers: [EventDaysController, EventTemplatesController, CalendarController, CalendarRecurrenceController, LifeController, ShraddhaController],
  providers: [EventTemplatesService, CalendarRecurrenceService, CalendarService, CalendarDeliveryService, CalendarAudienceService, CalendarAudienceReresolveService, BirthdayService, EventPhotosService, ContentReportsService, ShraddhaService],
  exports: [CalendarService],
})
export class CalendarModule {}
