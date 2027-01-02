import { envNotOff, envOn } from './env-read';
import { NotFoundException } from '@nestjs/common';

/**
 * Join with a family code + half-approved stage (docs/20-Many-Families-Plan.md, decisions 23 & 24).
 * Off everywhere until FAMILY_CODE_JOIN_ENABLED=true.
 */
export const familyCodeJoinEnabled = (env: NodeJS.ProcessEnv = process.env): boolean =>
  envOn('FAMILY_CODE_JOIN_ENABLED', env);

/** While off, every new route answers as if it did not exist. */
export function assertFamilyCodeJoinEnabled(): void {
  if (!familyCodeJoinEnabled()) throw new NotFoundException();
}

/**
 * Owner's decision (docs/20-Many-Families-Plan.md, decision 23): no extra age restriction for now —
 * children appear in the names-only tree. Flipping this to true (via FAMILY_CODE_TREE_HIDE_MINORS=true)
 * hides under-18s from the names-only tree. Read in ONE single place: family-code-join-tree.ts.
 */
export const FAMILY_CODE_TREE_HIDE_MINORS = false;

export const familyCodeTreeHideMinors = (env: NodeJS.ProcessEnv = process.env): boolean => {
  if (envOn('FAMILY_CODE_TREE_HIDE_MINORS', env)) return true;
  if (!envNotOff('FAMILY_CODE_TREE_HIDE_MINORS', env)) return false;
  return FAMILY_CODE_TREE_HIDE_MINORS;
};
