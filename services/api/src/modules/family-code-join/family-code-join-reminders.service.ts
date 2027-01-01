import { trackedInterval, stopInterval } from '../../platform/runtime/drain';
import { Inject, Injectable, Logger, OnModuleDestroy, OnModuleInit } from '@nestjs/common';
import { familyCodeJoinEnabled } from '../../platform/config/family-code-join';
import { runsBackgroundJobs } from '../../platform/runtime/process-role';
import { FamilyCodeJoinService } from './family-code-join.service';

const REMINDER_CHECK_INTERVAL_MS = 15 * 60 * 1000;

/**
 * Periodic reminder job for WAITING family-code join requests (day 3 and day 7).
 * Respects process role via runsBackgroundJobs() and skips automatically in tests and when off.
 */
@Injectable()
export class FamilyCodeJoinReminderService implements OnModuleInit, OnModuleDestroy {
  private readonly logger = new Logger(FamilyCodeJoinReminderService.name);
  private timer: NodeJS.Timeout | null = null;
  private running = false;

  constructor(private readonly service: FamilyCodeJoinService) {}

  onModuleInit(): void {
    if (process.env.NODE_ENV === 'test') return;
    if (!runsBackgroundJobs()) return;
    if (!familyCodeJoinEnabled()) return;
    this.timer = trackedInterval(() => {
      return this.tick();
    }, REMINDER_CHECK_INTERVAL_MS);
    this.timer.unref();
  }

  async onModuleDestroy(): Promise<void> {
    if (this.timer) {
      await stopInterval(this.timer);
      this.timer = null;
    }
  }

  private async tick(): Promise<void> {
    if (this.running || !familyCodeJoinEnabled()) return;
    this.running = true;
    try {
      await this.service.runReminders();
    } catch {
      this.logger.warn('FAMILY_CODE_JOIN_REMINDER_TICK_FAILED');
    } finally {
      this.running = false;
    }
  }
}
