import { Global, Module } from '@nestjs/common';
import { DatabaseModule } from '../../database/database.module';
import { AnalyticsController } from './analytics.controller';
import { AnalyticsExceptionFilter } from './analytics-exception.filter';
import { AnalyticsService } from './analytics.service';
import { HowItIsGoingService } from './how-it-is-going.service';

@Global()
@Module({
  imports: [DatabaseModule],
  controllers: [AnalyticsController],
  providers: [AnalyticsService, AnalyticsExceptionFilter, HowItIsGoingService],
  exports: [AnalyticsService, AnalyticsExceptionFilter, HowItIsGoingService],
})
export class AnalyticsModule {}
