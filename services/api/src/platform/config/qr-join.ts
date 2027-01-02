import { envOn, envSet } from './env-read';
import { NotFoundException } from '@nestjs/common';
import { relativeInvitesEnabled } from './relative-invites';

/**
 * QR-JOIN: a close relative shows a code and the person beside them is in. It issues sign-ins, so it is on by
 * default only in development and tests; anywhere else QR_JOIN_ENABLED=true is needed. It is a way of
 * inviting a relative, so it is off too while invitations are off.
 */
export function qrJoinEnabled(env: NodeJS.ProcessEnv = process.env): boolean {
  const chosen = !envSet('QR_JOIN_ENABLED', env)
    ? env.NODE_ENV === 'development' || env.NODE_ENV === 'test' : envOn('QR_JOIN_ENABLED', env);
  return chosen && relativeInvitesEnabled(env);
}

/** While off, every route answers as if it did not exist. */
export function assertQrJoinEnabled(): void {
  if (!qrJoinEnabled()) throw new NotFoundException();
}
