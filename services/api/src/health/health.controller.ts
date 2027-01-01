import { RedisService } from '../redis/redis.module';
import { bounded, isDraining, trackedInterval, stopInterval } from '../platform/runtime/drain';
import { MediaStorageService } from '../media/media-storage.service';
import { Controller, Get, Res, HttpStatus } from '@nestjs/common';
import { ApiTags, ApiOperation, ApiResponse } from '@nestjs/swagger';
import { Response } from 'express';
import { SkipThrottle } from '@nestjs/throttler';
import { DatabaseService } from '../database/database.service';

@ApiTags('System Health')
@SkipThrottle() // load-balancer probes must never be rate limited
@Controller('health')
export class HealthController {
  constructor(private readonly db: DatabaseService, private readonly storage: MediaStorageService, private readonly redis: RedisService) {}

  private eventAudienceStaleSeconds: number | undefined;
  private timer?: NodeJS.Timeout;

  onModuleInit() {
    this.timer = trackedInterval(() => this.refreshAudienceStaleness(), 60000);
    this.timer.unref();
  }

  async onModuleDestroy() { await stopInterval(this.timer); }

  private async refreshAudienceStaleness() {
    if (!this.db.isReady() || this.db.getIsMemoryDb()) return;
    try {
      const result = await this.db.query<{ event_audience_stale_seconds: number }>(
        `SELECT coalesce(max(greatest(0, extract(epoch FROM (clock_timestamp() - audience_stale_since)))), 0)::double precision AS event_audience_stale_seconds
         FROM calendar_events WHERE audience_stale_since IS NOT NULL`,
      );
      this.eventAudienceStaleSeconds = Number(result.rows[0]?.event_audience_stale_seconds ?? 0);
    } catch { /* Keep the last known value until the next refresh. */ }
  }

  @Get()
  @ApiOperation({ summary: 'Liveness probe' })
  @ApiResponse({ status: 200, description: 'Application process is alive' })
  getLiveness() {
    return {
      status: 'ok',
      uptime: process.uptime(),
      timestamp: new Date().toISOString(),
    };
  }

  @Get('ready')
  @ApiOperation({ summary: 'Readiness probe' })
  @ApiResponse({ status: 200, description: 'Application and dependencies ready' })
  @ApiResponse({ status: 503, description: 'Service unavailable / database disconnected' })
  async getReadiness(@Res() res: Response) {
    const down = { status: 'down' as const, latencyMs: isDraining() ? 0 : 4000, isMemoryDb: this.db.getIsMemoryDb(), error: 'DATABASE_UNAVAILABLE' };
    const [dbHealth, mediaStorage, redis] = isDraining() ? [down, 'down', 'down'] : await bounded(Promise.all([
      this.db.checkHealth().catch(() => down),
      bounded(this.storage.checkHealth().catch(() => 'down' as const), 3000, 'down' as const),
      bounded(this.redis.checkHealth().catch(() => 'down' as const), 1000, 'down' as const),
    ]), 4000, [down, 'down', 'down'] as const);
    // Redis is reported, not decisive: the host restarts a server whose probe fails, and that would
    // take the working parts away from everybody while Redis is out. Start-up still needs Redis.
    const isReady = !isDraining() && dbHealth.status === 'up' && mediaStorage === 'up';
    const statusCode = isReady ? HttpStatus.OK : HttpStatus.SERVICE_UNAVAILABLE;
    const eventAudienceStaleSeconds = this.eventAudienceStaleSeconds;

    return res.status(statusCode).json({
      status: isReady && redis === 'up' ? 'ok' : 'degraded',
      database: dbHealth.status,
      mediaStorage,
      redis,
      draining: isDraining(),
      databaseType: dbHealth.isMemoryDb ? 'in-memory-pg-mem' : 'real-postgresql',
      dbLatencyMs: dbHealth.latencyMs,
      ...(eventAudienceStaleSeconds !== undefined ? { event_audience_stale_seconds: eventAudienceStaleSeconds } : {}),
      error: dbHealth.error,
      uptime: process.uptime(),
      timestamp: new Date().toISOString(),
    });
  }
}
