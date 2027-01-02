/**
 * Server-driven feature capabilities (ADR-0010). The server flag is the single
 * authority; client build defines only permit a feature, they never enable it.
 */
import { envOn } from '../../platform/config/env-read';
import { createHash } from 'crypto';
import { chatInlineAttachmentsEnabled } from '../../platform/config/chat-attachments';
import { communityReactionConfig, CommunityReactionType } from '../../platform/config/community-reactions';
import { qrJoinEnabled } from '../../platform/config/qr-join';
import { relativeInvitesEnabled } from '../../platform/config/relative-invites';
import { familiesStartEnabled } from '../../platform/config/families-start';
import { eventDaysEnabled } from '../../platform/config/event-days';
import { familiesConnectEnabled } from '../../platform/config/families-connect';
import { familyBranchesEnabled } from '../../platform/config/family-branches';
import { familyDistantJoinEnabled } from '../../platform/config/family-distant-join';
import { familyCodeJoinEnabled } from '../../platform/config/family-code-join';
import { BS_CALENDAR_DATASET_VERSION } from '@kashyap/localization';

export interface Capabilities {
  /** Active caller places and opaque cache tokens; populated by the controller only when enabled. */
  places?: Array<{familyId:string;placeVersion:string}>;
  /** Omitted until the complete several-family release is supported. */
  severalFamilies?: boolean;
  communityReels: boolean;
  chatCalls: boolean;
  /** MSG-03: chat attachments go through signed upload intents (ADR-0011). */
  chatAttachmentUploads: boolean;
  /** MSG-03: the legacy inline base64 attachment path is still accepted (older app builds). */
  chatInlineAttachments: boolean;
  /** Recorded voice messages (audio/mp4) are accepted as chat attachments. */
  chatVoiceMessages: boolean;
  /** JOIN-CODE: family codes can be made and redeemed (needs the invite hash key). */
  familyCodes: boolean;
  /** INVITE-LINK: members invite a close relative by a link; newcomers may ask as a spouse, brother or sister. */
  relativeInvites: boolean;
  /** QR-JOIN: a close relative can show a QR code that lets the person beside them in. */
  qrJoin: boolean;
  /** FAMILIES: an account can start a family, and families have their own admins. */
  familiesStart: boolean;
  /** FAMILIES: two families can connect through a marriage. */
  familiesConnect: boolean;
  /** FAMILIES: branches that start from an ancestor can be made and looked after. */
  familyBranches: boolean;
  /** PLACE-46: distant relatives (second yes, step-by-step path) and "place not known yet". */
  familyDistantJoin: boolean;
  /** CODE-50: join with a family code + half-approved stage. */
  familyCodeJoin: boolean;
  /** DAYS-116: one event can hold a list of days or programs. */
  eventDays: boolean;
  /** Signing in needs an invite, so the app offers members the "allow by email" page. */
  accessInvitesEnforced: boolean;
  bsConversionApproved: boolean;
  /** COM-03 / D-09: which reaction the like toggle stores, and whether every viewer may see counts. */
  communityReactionType: CommunityReactionType;
  communityReactionCountsPublic: boolean;
  /** SHRADDHA: the yearly remembrance day and its reminders; the app hides all of it while off. */
  shraddhaReminders: boolean;
  minAppVersion: string;
  calendarDatasetVersion: string;
  /** PLAY-READY: optional public help email; null while not set up. */
  publicHelpEmail: string | null;
}

export const communityReelsEnabled = (env: NodeJS.ProcessEnv = process.env) => envOn('COMMUNITY_REELS_ENABLED', env);
export const chatCallsEnabled = (env: NodeJS.ProcessEnv = process.env) => envOn('CHAT_CALLS_ENABLED', env);

/** Stored rollout for a cohort-eligible capability, already joined with this user's membership. */
export interface RolloutForUser { mode: 'GLOBAL' | 'COHORTS'; member: boolean }

/**
 * R1-4: the server flag is the master switch and always wins. A COHORTS rollout can only narrow a flag that is
 * on to the named cohorts; it can never turn on a capability whose flag is off. No rollout row means GLOBAL.
 */
export function cohortAllows(rollout: RolloutForUser | undefined): boolean {
  return !rollout || rollout.mode === 'GLOBAL' || rollout.member;
}

export function capabilities(
  env: NodeJS.ProcessEnv = process.env,
  minAppVersion = '0.0.0',
  bsConversionApproved = false,
  reelsCohortAllows = true,
  publicHelpEmail?: string | null,
): Capabilities {
  const rawHelp = publicHelpEmail !== undefined ? publicHelpEmail : (env.PUBLIC_HELP_EMAIL ?? '').trim();
  const helpEmail = rawHelp && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(rawHelp) ? rawHelp : null;
  return {
    communityReels: communityReelsEnabled(env) && reelsCohortAllows,
    chatCalls: chatCallsEnabled(env),
    chatAttachmentUploads: true,
    chatInlineAttachments: chatInlineAttachmentsEnabled(env),
    chatVoiceMessages: true,
    familyCodes: (env.ACCESS_INVITE_HASH_KEY ?? '').trim().length >= 32,
    relativeInvites: relativeInvitesEnabled(env),
    qrJoin: qrJoinEnabled(env),
    familiesStart: familiesStartEnabled(env),
    familiesConnect: familiesConnectEnabled(env),
    familyBranches: familyBranchesEnabled(env),
    familyDistantJoin: familyDistantJoinEnabled(env),
    familyCodeJoin: familyCodeJoinEnabled(env),
    eventDays: eventDaysEnabled(env),
    accessInvitesEnforced: envOn('AUTH_ACCESS_INVITES_ENFORCED', env),
    bsConversionApproved,
    communityReactionType: communityReactionConfig(env).type,
    communityReactionCountsPublic: communityReactionConfig(env).countsPublic,
    shraddhaReminders: envOn('SHRADDHA_REMINDERS_ENABLED', env),
    minAppVersion,
    calendarDatasetVersion: BS_CALENDAR_DATASET_VERSION,
    publicHelpEmail: helpEmail,
  };
}

/** Strong ETag for the exact capabilities payload (cache revalidation per ADR-0010). */
export function capabilitiesEtag(payload: Capabilities): string {
  return `"${createHash('sha256').update(JSON.stringify(payload)).digest('hex')}"`;
}

/** True when an If-None-Match header names this ETag (or "*"). */
export function ifNoneMatchSatisfied(header: string | string[] | undefined, etag: string): boolean {
  if (!header) return false;
  const value = Array.isArray(header) ? header.join(',') : header;
  return value.split(',').map(candidate => candidate.trim()).some(candidate =>
    candidate === '*' || candidate === etag || candidate === `W/${etag}`);
}
