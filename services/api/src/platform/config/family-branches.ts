import { NotFoundException } from '@nestjs/common';

/**
 * FAMILIES: branches that start from an ancestor. Off everywhere until FAMILY_BRANCHES_ENABLED=true. The switch
 * covers making and changing them; a branch already private stays private without it (branch-wall.ts).
 */
export const familyBranchesEnabled = (env: NodeJS.ProcessEnv = process.env) => env.FAMILY_BRANCHES_ENABLED === 'true';

/** While off, every route answers as if it did not exist. */
export function assertFamilyBranchesEnabled(): void {
  if (!familyBranchesEnabled()) throw new NotFoundException();
}
