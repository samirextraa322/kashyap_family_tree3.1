import { NotFoundException } from '@nestjs/common';
import { envOn } from '../../platform/config/env-read';
import { familySqlScopeEnabled } from './request-place';

/**
 * FAMILIES: several families join under one shared ancestor (docs/22). Needs several families to be genuinely on
 * (FAMILY_SEVERAL_ENABLED and its backfills). Off everywhere until FAMILY_COMMON_ANCESTOR_ENABLED=true.
 */
export const familyCommonAncestorEnabled = (env: NodeJS.ProcessEnv = process.env): boolean =>
  familySqlScopeEnabled() && envOn('FAMILY_COMMON_ANCESTOR_ENABLED', env);

/** While off, every route answers as if it did not exist. */
export function assertFamilyCommonAncestorEnabled(): void {
  if (!familyCommonAncestorEnabled()) throw new NotFoundException();
}
