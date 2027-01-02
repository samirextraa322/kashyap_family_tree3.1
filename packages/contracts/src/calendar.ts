// ============================================================================
// Calendar & Event Contracts
// ============================================================================

import { EventAudienceScope } from './enums.js';
import type { EventDayDto, EventDayInputDto, EventManner, EventScheduleSummaryDto } from './event-days.js';

export type GenealogyAudienceSelection =
  | { type: 'BRANCH'; branchId: string }
  | { type: 'GENERATION'; branchId: string; generation: number }
  | { type: 'DESCENDANTS'; ancestorPersonId: string }
  /** Relatives the organizer picked one by one. */
  | { type: 'PEOPLE'; personIds: string[] }
  | {
      type: 'DEFAULT';
      includePersonIds?: string[];
      excludePersonIds?: string[];
      includeUserIds?: string[];
      excludeUserIds?: string[];
    }
  | {
      type: 'BOTH_FAMILIES';
      partnerAPersonId?: string;
      partnerBPersonId?: string;
      includePersonIds?: string[];
      excludePersonIds?: string[];
      includeUserIds?: string[];
      excludeUserIds?: string[];
    };

export interface CalendarAudienceRecipientDto {
  userId: string;
  personId: string | null;
  name: string;
  nameNepali?: string;
  nameEnglish?: string;
}

export interface CalendarAudienceGroupDto {
  key: 'partner_a' | 'partner_b' | 'custom_include';
  label: string;
  recipientCount: number;
  recipients: CalendarAudienceRecipientDto[];
  unclaimedPersonCount: number;
  unclaimedPersonIds: string[];
  relativesWithoutAppLabel: string | null;
}

export interface CalendarAudiencePreviewDto {
  previewId: string;
  expiresAt: string | Date;
  selection: GenealogyAudienceSelection;
  recipientCount: number;
  recipients: CalendarAudienceRecipientDto[];
  unclaimedPersonCount: number;
  unclaimedPersonIds: string[];
  relativesWithoutAppLabel: string | null;
  groups?: CalendarAudienceGroupDto[];
}

export interface CreateCalendarEventDto {
  /** For a member of more than one family; left out, the family of their own person. */
  familyId?: string;
  /** Optional UUID retry identity, scoped to the authenticated account and create operation. */
  creationKey?: string;
  audienceSelection?: GenealogyAudienceSelection;
  audiencePreviewId?: string;
  startsAt?: string | null;
  reminderOffsets?: number[];
  version?: number;
  title: string;
  description?: string;
  eventType: string;
  audienceScope: EventAudienceScope;
  branchId?: string;
  location?: string;
  isAllDay?: boolean;
  solarDate?: string;
  tithiYearBs?: number;
  tithiMonthBs?: number;
  tithiPaksha?: string;
  tithiNumber?: number;
  startTime?: string;
  endTime?: string;
  invitedUserIds?: string[];
  /** RELATED #3: when true, guests who answer Going may report 1..20 people from their house. Off by default. */
  askPartySize?: boolean;
  /** DAYS-116: a list of days instead of the event's own date, time and place. Refused unless /capabilities has eventDays. */
  days?: EventDayInputDto[];
  /** DAYS-116: only 'CELEBRATION' is accepted. */
  manner?: EventManner;
}

/** Full original payload verifies its fingerprint; key-only recovery exposes only an owned result ID. */
export type ResolveCalendarCreationDto = Partial<CreateCalendarEventDto> & {creationKey:string};
export type CalendarCreationResolutionDto = {outcome:'CREATED';eventId:string}|{outcome:'ABANDONED'};

/** CAL-07: start time in the viewer's device zone. Present only for timed events when a viewer zone is supplied and differs from Nepal. */
export interface DeviceLocalStartDto {
  timeZone: string;
  date: string;
  time: string;
  utcOffsetMinutes: number;
  /** e.g. "10:00 NPT · 05:15 London" */
  label: string;
}

export interface CalendarEventDetailDto {
  deviceLocal?: DeviceLocalStartDto;
  recurrenceRuleId?: string | null;
  recurrenceYear?: number | null;
  audienceSelection?: GenealogyAudienceSelection;
  invitedUserIds?: string[];
  startsAt?: string | null;
  reminderOffsets?: number[];
  version?: number;
  lifecycleState?: 'ACTIVE' | 'CANCELLED';
  canManage?: boolean;
  canMessageOrganizer?: boolean;
  id: string;
  createdByUserId: string;
  title: string;
  description?: string;
  eventType: string;
  audienceScope: EventAudienceScope;
  branchId?: string | null;
  location?: string | null;
  isAllDay: boolean;
  solarDate?: string | null;
  tithiYearBs?: number | null;
  tithiMonthBs?: number | null;
  tithiPaksha?: string | null;
  tithiNumber?: number | null;
  startTime?: string | null;
  endTime?: string | null;
  rsvpCounts?: { going: number; maybe: number; declined: number; awaiting?: number };
  myRsvp?: string;
  /** Shown to anyone who may see a cancelled event. */
  cancellationReason?: string;
  /** Latest date/time and venue changes this viewer may see; on the event page only. */
  changes?: { startsAt?: { old: string | null; new: string | null }; location?: { old: string | null; new: string | null } };
  /** Who sent the invitation, when the viewer may see that person. */
  invitedBy?: { nameNepali?: string; nameEnglish?: string };
  /** Managers only: how many accounts a change or cancellation is told to. */
  noticeCount?: number;
  /** The event's group chat, only for someone who is in it. */
  eventChat?: { id: string; title: string; type: string };
  /** ANSWER-FOR: set when someone else answered the caller's own invitation (e.g. before the caller joined). */
  myRsvpProxyBy?: string | null;
  myRsvpProxyByName?: string | null;
  myRsvpProxyByNameNepali?: string | null;
  myRsvpProxyByNameEnglish?: string | null;
  /** ANSWER-FOR: invited relatives without an active account whom the caller may answer for (at most 50). */
  answerFor?: CalendarRsvpProxyTargetDto[];
  answerForTotal?: number;
  rsvpProxies?: CalendarRsvpProxyDto[];
  /** RELATED #3: whether the organizer asked guests who answer Going for a household headcount. */
  askPartySize?: boolean;
  /** RELATED #3: the caller's own household headcount (1..20 or null). Never exposes anyone else's number. */
  myPartySize?: number | null;
  /**
   * DAYS-116: present on an event with a list of days. Then `startsAt`, `solarDate`, `location` and `isAllDay` above
   * are those of the first day this reader sees, which is what apps that know one date show.
   */
  schedule?: EventScheduleSummaryDto;
  /** DAYS-116: the reader's days, on the event page only. */
  days?: EventDayDto[];
  createdAt: string;
  updatedAt: string;
}

/** ANSWER-FOR: one invited Person without an active account whom this member may answer for. */
export interface CalendarRsvpProxyTargetDto {
  personId: string;
  displayName: string;
  displayNameNepali: string | null;
  displayNameEnglish: string | null;
  photoVersion: string | null;
  response: CalendarRosterResponseStatus;
  proxyBy: string | null;
  proxyByName: string | null;
  proxyByNameNepali: string | null;
  proxyByNameEnglish: string | null;
  answeredByMe: boolean;
  /** True when the caller is a verified parent, child, or current spouse of this person. */
  isCloseRelative: boolean;
}

/** EVT-12: an answer recorded for an invited Person by someone else. */
export interface CalendarRsvpProxyDto {
  personId: string | null;
  userId?: string | null;
  response: string;
  proxyBy: string;
  proxyByName?: string | null;
}

export interface CalendarEventRsvpDto {
  response: 'GOING' | 'MAYBE' | 'DECLINED';
  note?: string;
  /** EVT-12: answer for this invited Person instead of the caller. */
  onBehalfOfPersonId?: string;
  /** The event version on screen; a reply to an older one is refused. */
  seenVersion?: number;
  /** RELATED #3: household headcount including the guest (1..20), or null to clear. Ignored/cleared when not Going. */
  partySize?: number | null;
}

export type CalendarRosterResponseStatus = 'GOING' | 'MAYBE' | 'DECLINED' | 'INVITED';

/** EVT-07 / AC-EVT-07-3: individual invitee row in the organizer-only roster. */
export interface CalendarEventRosterPersonDto {
  personId: string | null;
  userId: string | null;
  displayName: string;
  displayNameNepali?: string | null;
  displayNameEnglish?: string | null;
  photoVersion?: string | null;
  response: CalendarRosterResponseStatus;
  hasApp: boolean;
  marker: 'no app' | null;
  proxyBy: string | null;
  proxyByName: string | null;
  proxyByNameNepali?: string | null;
  proxyByNameEnglish?: string | null;
  answeredByMe?: boolean;
  canAnswerFor?: boolean;
  answeredByLabel: string | null;
  respondedAt: string | null;
  /** RELATED #3: household headcount reported with a Going reply (1..20), organizer-only roster. */
  partySize?: number | null;
  /** The time was changed after this answer was given. */
  answeredForOldTime?: boolean;
}

export interface CalendarEventRosterGroupDto {
  status: CalendarRosterResponseStatus;
  key: 'going' | 'maybe' | 'declined' | 'awaiting';
  label: 'Going' | 'Maybe' | 'Not going' | 'Awaiting';
  count: number;
  people: CalendarEventRosterPersonDto[];
}

export interface CalendarEventRosterCountsDto {
  going: number;
  maybe: number;
  declined: number;
  notGoing: number;
  awaiting: number;
  total: number;
  /** RELATED #3: sum of reported household headcounts across Going replies. */
  peopleComing?: number;
  /** RELATED #3: number of Going replies that included a household headcount. */
  partyReplies?: number;
  /** RELATED #3: true when two Going replies with a headcount share a household (spouse, parent/child, or proxy). */
  possibleDoubleCount?: boolean;
}

export interface CalendarEventRosterDto {
  eventId: string;
  askPartySize?: boolean;
  counts: CalendarEventRosterCountsDto;
  groups: CalendarEventRosterGroupDto[];
  people: CalendarEventRosterPersonDto[];
}
