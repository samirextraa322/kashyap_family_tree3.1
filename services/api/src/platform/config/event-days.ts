import { envOn } from './env-read';
import { NotFoundException } from '@nestjs/common';

/** DAYS-116: events of several days. Off everywhere until EVENT_DAYS_ENABLED=true. */
export const eventDaysEnabled = (env: NodeJS.ProcessEnv = process.env) => envOn('EVENT_DAYS_ENABLED', env);

/** While off, every route answers as if it did not exist. */
export function assertEventDaysEnabled(): void {
  if (!eventDaysEnabled()) throw new NotFoundException();
}
