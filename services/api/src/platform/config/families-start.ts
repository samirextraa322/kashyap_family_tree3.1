import { envOn } from './env-read';
import { NotFoundException } from '@nestjs/common';

/** FAMILIES: anybody starts a family and runs it. Off everywhere until FAMILIES_START_ENABLED=true. */
export const familiesStartEnabled = (env: NodeJS.ProcessEnv = process.env) => envOn('FAMILIES_START_ENABLED', env);

/** While off, every route answers as if it did not exist. */
export function assertFamiliesStartEnabled(): void {
  if (!familiesStartEnabled()) throw new NotFoundException();
}
