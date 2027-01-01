import { SeveralFeedModule } from './modules/several-feed/several-feed.module';
import { GenealogyImportModule } from './modules/genealogy-import/genealogy-import.module';
import { ApplicationSettingsModule } from './modules/application-settings/application-settings.module';
import { BranchAdministrationModule } from './modules/branch-administration/branch-administration.module';
import { AdminLookupModule } from './modules/admin-lookup/admin-lookup.module';
import { MediaStorageModule } from './media/media-storage.module';
import { Module } from '@nestjs/common';
import { ConfigModule } from '@nestjs/config';
import { ThrottlerModule } from '@nestjs/throttler';
import { APP_FILTER, APP_GUARD } from '@nestjs/core';
import { AppConfig, APP_CONFIG, validateEnvironment } from './platform/config/app-config';
import { AppConfigModule } from './platform/config/app-config.module';
import { AppThrottlerGuard } from './platform/security/app-throttler.guard';
import { DatabaseModule } from './database/database.module';
import { RedisModule, RedisService, GuessThrottlerStorage } from './redis/redis.module';
import { HealthModule } from './health/health.module';
import { AuthModule } from './modules/auth/auth.module';
import { GenealogyModule } from './modules/genealogy/genealogy.module';
import { ClaimsModule } from './modules/claims/claims.module';
import { NewcomersModule } from './modules/newcomers/newcomers.module';
import { ChangeRequestsModule } from './modules/change-requests/change-requests.module';
import { CulturalRulesModule } from './modules/cultural-rules/cultural-rules.module';
import { AuditModule } from './modules/audit/audit.module';
import { CommunityModule } from './modules/community/community.module';
import { MapModule } from './modules/map/map.module';
import { ChatModule } from './modules/chat/chat.module';
import { ProfileModule } from './modules/profile/profile.module';
import { CalendarModule } from './modules/calendar/calendar.module';
import { NotificationsModule } from './modules/notifications/notifications.module';
import { CapabilitiesModule } from './modules/capabilities/capabilities.module';
import { AnalyticsExceptionFilter, AnalyticsModule } from './modules/analytics';
import { RetentionModule } from './modules/retention';
import { FamiliesModule } from './modules/families/families.module';
import { DistantJoinModule } from './modules/distant-join/distant-join.module';
import { FamilyCodeJoinModule } from './modules/family-code-join/family-code-join.module';
import { PrivacyRequestsModule } from './modules/privacy-requests';

@Module({
  imports: [
    ConfigModule.forRoot({
      isGlobal: true,
      envFilePath: ['.env.local', '.env'],
      // Tests must be hermetic: never pick up a developer's local .env.
      ignoreEnvFile: process.env.NODE_ENV === 'test',
      validate: validateEnvironment,
    }),
    AppConfigModule,
    ThrottlerModule.forRootAsync({
      imports: [RedisModule],
      inject: [APP_CONFIG, RedisService],
      useFactory: (config: AppConfig, redis: RedisService) => ({
        throttlers: [{ ttl: config.throttle.ttlMs, limit: config.throttle.limit }],
        storage: new GuessThrottlerStorage(redis, config.redisKeyPrefix),
      }),
    }),
    DatabaseModule,
    AnalyticsModule,
    RetentionModule,
    PrivacyRequestsModule,
    MediaStorageModule,
    RedisModule,
    HealthModule,
    AuthModule,
    GenealogyModule,
    ClaimsModule,
    NewcomersModule,
    ChangeRequestsModule,
    CulturalRulesModule,
    AuditModule,
    CommunityModule,
    MapModule,
    ChatModule,
    ProfileModule,
    CalendarModule,
    NotificationsModule,
    AdminLookupModule,
    ApplicationSettingsModule,
    BranchAdministrationModule,
    GenealogyImportModule,
    CapabilitiesModule,
    FamiliesModule,
    SeveralFeedModule,
    DistantJoinModule,
    FamilyCodeJoinModule,
  ],
  providers: [
    { provide: APP_GUARD, useClass: AppThrottlerGuard },
    { provide: APP_FILTER, useClass: AnalyticsExceptionFilter },
  ],
})
export class AppModule {}
