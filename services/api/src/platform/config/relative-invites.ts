import { envOn } from './env-read';
import { NotFoundException } from '@nestjs/common';

/** INVITE-LINK: a member invites one close relative by a link, and newcomers may ask as a spouse, brother or sister. Default off. */
export const relativeInvitesEnabled = (env: NodeJS.ProcessEnv = process.env) => envOn('RELATIVE_INVITES_ENABLED', env);

export const DEFAULT_JOIN_LINK_HOST = 'kashyap-staging-admin.vercel.app';
export const JOIN_LINK_HOST_PATTERN = /^[a-z0-9]([a-z0-9.-]*[a-z0-9])?\.[a-z]{2,}$/i;

/** The token goes after '#': a browser never sends that part to a web server. */
export function joinLink(token: string, env: NodeJS.ProcessEnv = process.env): string {
  return `https://${(env.JOIN_LINK_HOST ?? '').trim() || DEFAULT_JOIN_LINK_HOST}/join#${token}`;
}

/** While off, every route answers as if it did not exist. */
export function assertRelativeInvitesEnabled(): void {
  if (!relativeInvitesEnabled()) throw new NotFoundException();
}
