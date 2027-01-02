import { envOn } from './env-read';
import { NotFoundException } from '@nestjs/common';

/** FAMILIES: two families connect through a marriage. Off everywhere until FAMILIES_CONNECT_ENABLED=true. */
export const familiesConnectEnabled = (env: NodeJS.ProcessEnv = process.env) => envOn('FAMILIES_CONNECT_ENABLED', env);

/** While off, every route answers as if it did not exist. */
export function assertFamiliesConnectEnabled(): void {
  if (!familiesConnectEnabled()) throw new NotFoundException();
}
