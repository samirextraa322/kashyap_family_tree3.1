import { NotFoundException } from '@nestjs/common';

/** FAMILIES: anybody starts a family and runs it. Off everywhere until FAMILIES_START_ENABLED=true. */
export const familiesStartEnabled = (env: NodeJS.ProcessEnv = process.env) => env.FAMILIES_START_ENABLED === 'true';

/** While off, every route answers as if it did not exist. */
export function assertFamiliesStartEnabled(): void {
  if (!familiesStartEnabled()) throw new NotFoundException();
}
