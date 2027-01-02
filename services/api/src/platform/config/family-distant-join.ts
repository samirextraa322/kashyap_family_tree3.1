import { envOn } from './env-read';
import { NotFoundException } from '@nestjs/common';

/**
 * Distant relatives, step-by-step relation paths, and "place not known yet" joins
 * (docs/20-Many-Families-Plan.md, "When the relation is not direct").
 * Off everywhere until FAMILY_DISTANT_JOIN_ENABLED=true.
 */
export const familyDistantJoinEnabled = (env: NodeJS.ProcessEnv = process.env) =>
  envOn('FAMILY_DISTANT_JOIN_ENABLED', env);

/** While off, every route answers as if it did not exist. */
export function assertFamilyDistantJoinEnabled(): void {
  if (!familyDistantJoinEnabled()) throw new NotFoundException();
}
