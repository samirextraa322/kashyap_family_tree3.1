// ============================================================================
// Events of several days (DAYS-116, decision 33)
//
// Everything here exists only while the server has EVENT_DAYS_ENABLED=true
// (GET /capabilities -> eventDays). While it is off, the routes answer 404 and
// the calendar answers carry none of these fields.
//
// Routes (all need a signed-in member):
//   POST   /calendar/events                        `days` may be sent instead of a date (CreateCalendarEventDto)
//   GET    /calendar/events/:id                    adds `schedule` and `days`
//   GET    /calendar/events/:id/days               EventDaysDto
//   PUT    /calendar/events/:id/days               SaveEventDaysDto -> EventDaysDto      (organizers)
//   POST   /calendar/events/:id/days/rsvp          EventDayRsvpDto  -> EventDaysRsvpResultDto  (all my days)
//   POST   /calendar/events/:id/days/:dayId/rsvp   EventDayRsvpDto  -> EventDaysRsvpResultDto  (one day)
//   GET    /calendar/events/:id/days/roster        EventDaysRosterDto                    (organizers)
//   GET    /calendar/event-templates[?familyId=]   EventTemplatesDto
//   POST   /calendar/event-templates               SaveEventTemplateDto -> EventTemplateDto
//   DELETE /calendar/event-templates/:templateId   { deleted: true }
//
// A reader is only ever told about the days they are a guest of. Organizers (the
// host, and whoever may manage the event) see every day.
// ============================================================================

import type { CalendarEventRosterCountsDto, CalendarEventRosterPersonDto } from './calendar.js';

export const MAX_EVENT_DAYS = 20;
export const MAX_EVENT_TEMPLATES = 50;

/** QUIET (the 13 days after a death) is prepared in the database and refused for now. */
export type EventManner = 'CELEBRATION' | 'QUIET';

export type EventDayResponse = 'GOING' | 'MAYBE' | 'DECLINED' | 'INVITED';

/** `errorCode` values of the routes above. Events keep their own codes (EVENT_CANCELLED, EVENT_OVER, EVENT_CHANGED). */
export const EVENT_DAYS_ERROR_CODES = {
  /** 400: the list or one of its days is not acceptable. */
  INVALID: 'EVENT_DAYS_INVALID',
  /** 400: a chosen guest is not on the event's guest list. */
  GUEST_NOT_INVITED: 'EVENT_DAY_GUEST_NOT_INVITED',
  /** 404: no such day for this reader (also for a day they are not invited to). */
  DAY_NOT_FOUND: 'EVENT_DAY_NOT_FOUND',
  /** 409: the list was saved by somebody else meanwhile; load it again. */
  LIST_CHANGED: 'EVENT_DAYS_CHANGED',
  /** 409: this event has a list of days, so its own date, time, place and reminders cannot be set. */
  HAS_DAYS: 'EVENT_HAS_DAYS',
  /** 400: only CELEBRATION is available. */
  MANNER_NOT_AVAILABLE: 'EVENT_MANNER_NOT_AVAILABLE',
  /** 409: the family already keeps MAX_EVENT_TEMPLATES lists. */
  TEMPLATE_LIMIT: 'EVENT_TEMPLATE_LIMIT',
  /** 404 */
  TEMPLATE_NOT_FOUND: 'EVENT_TEMPLATE_NOT_FOUND',
} as const;

/** One day or program as the organizer sends it. Several may share a date. */
export interface EventDayInputDto {
  /** An existing day, whose answers are kept; left out for a new one. A day left out of the list is cancelled. */
  id?: string;
  /** The family's own words. At least one of the two, up to 100 characters each. */
  nameNepali?: string | null;
  nameEnglish?: string | null;
  /** Gregorian day, YYYY-MM-DD. Exactly one of `date` and `solarDate`. */
  date?: string | null;
  /** Bikram Sambat day, YYYY-MM-DD, kept as entered (as for an event today). */
  solarDate?: string | null;
  /** HH:MM, Nepal time. Left out: no time. */
  time?: string | null;
  /** Up to 255 characters. */
  place?: string | null;
  /** Up to 1000 characters. */
  note?: string | null;
  /** Left out or null: everybody invited to the event. A list: only these invited people (may be empty). */
  guestPersonIds?: string[] | null;
}

export interface SaveEventDaysDto {
  /** From EventDaysDto; 0 for an event that has no list yet. */
  scheduleVersion: number;
  /** 1 to MAX_EVENT_DAYS, in the family's order. */
  days: EventDayInputDto[];
}

/** A relative without the app whom the reader may answer for, on one day. Names are in `answerFor` of the event. */
export interface EventDayProxyDto {
  personId: string;
  response: EventDayResponse;
  partySize: number | null;
}

export interface EventDayDto {
  id: string;
  /** Place in the family's list, counted only over what this reader sees (1, 2, ...). */
  position: number;
  nameNepali: string | null;
  nameEnglish: string | null;
  /** Gregorian day; null for a BS day that is not converted. */
  date: string | null;
  solarDate: string | null;
  /** HH:MM Nepal time. */
  time: string | null;
  /** The instant, when the Gregorian day is known. Without `time` it is Nepal midnight. */
  startsAt: string | null;
  place: string | null;
  note: string | null;
  isPast: boolean;
  /** Changes when this day changes. Send as `seenVersion` with an answer. */
  version: number;
  /** null: the reader is not a guest of this day (an organizer who is not invited). */
  myResponse: EventDayResponse | null;
  myPartySize: number | null;
  /** The date or time changed after the reader answered. */
  answeredForOldTime?: boolean;
  /** Event page and days route only. */
  answerFor?: EventDayProxyDto[];
  /** Organizers only: null for everybody invited, else the chosen people. */
  guestPersonIds?: string[] | null;
}

export interface EventDayDateDto {
  date: string | null;
  solarDate: string | null;
}

/** On every calendar entry of an event with days: one entry for the event, from the reader's own days. */
export interface EventScheduleSummaryDto {
  /** Only the days this reader sees. */
  dayCount: number;
  first: EventDayDateDto;
  last: EventDayDateDto;
  /** The first day from today on; null when all the reader's days are past. */
  next: EventDayDto | null;
  /**
   * The days on which this reader has a program, each date once, in order (at most 20). A month page marks exactly
   * these: the days between `first` and `last` are not all theirs.
   */
  dates: EventDayDateDto[];
}

export interface EventDaysDto {
  eventId: string;
  canManage: boolean;
  /** Organizers only; send back with PUT. */
  scheduleVersion?: number;
  days: EventDayDto[];
}

export interface EventDayRsvpDto {
  response: 'GOING' | 'MAYBE' | 'DECLINED';
  /** Only for an event that asks the number of people: 1..20, or null to clear. */
  partySize?: number | null;
  onBehalfOfPersonId?: string;
  /** One-day route only: the day's `version` on screen. */
  seenVersion?: number;
}

export interface EventDaysRsvpResultDto {
  success: boolean;
  /** The event as a whole, as `myRsvp` of the calendar shows it. */
  myRsvp: EventDayResponse;
  days: Array<{ dayId: string; response: EventDayResponse }>;
}

export interface EventDayRosterDto {
  dayId: string;
  counts: CalendarEventRosterCountsDto;
  people: CalendarEventRosterPersonDto[];
}

export interface EventDaysRosterDto {
  eventId: string;
  askPartySize: boolean;
  days: EventDayRosterDto[];
}

/** A suggestion or a family's own way: names in order and how many days after the first. No people, no places. */
export interface EventTemplateDayDto {
  nameNepali: string | null;
  nameEnglish: string | null;
  /** 0..60 */
  offsetDays: number;
}

export type BuiltInEventTemplateKey = 'WEDDING_1_DAY' | 'WEDDING_2_DAYS' | 'WEDDING_4_DAYS' | 'BRATABANDHA' | 'EMPTY';

export interface EventTemplateDto {
  /** null for a built-in suggestion. */
  id: string | null;
  key?: BuiltInEventTemplateKey;
  /** What the list is called. */
  nameNepali: string | null;
  nameEnglish: string | null;
  days: EventTemplateDayDto[];
  canDelete: boolean;
}

export interface EventTemplatesDto {
  builtIn: EventTemplateDto[];
  family: EventTemplateDto[];
}

export interface SaveEventTemplateDto {
  /** For a member of more than one family; left out, the family of their own person. */
  familyId?: string;
  /** "Our family's way", in the family's words, up to 100 characters. */
  name: string;
  /** 1 to MAX_EVENT_DAYS. */
  days: Array<{ nameNepali?: string | null; nameEnglish?: string | null; offsetDays: number }>;
}
