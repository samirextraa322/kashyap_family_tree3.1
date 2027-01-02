import type { EventScheduleSummaryDto } from '@kashyap/contracts';
import type { MemberPhoto } from '../genealogy';

export interface AvailableChatEventCard {
  eventId: string;
  available: true;
  title: string;
  startsAt: string | null;
  solarDate: string | null;
  isAllDay: boolean;
  tithiYearBs: number | null;
  tithiMonthBs: number | null;
  tithiPaksha: string | null;
  tithiNumber: number | null;
  location: string | null;
  myRsvp: string | null;
  eventType: string;
  lifecycleState: string;
  /** DAYS-116: an event with several days, from the reader's own days. */
  schedule?: EventScheduleSummaryDto;
}

export interface UnavailableChatEventCard {
  eventId: string;
  available: false;
}

export type ChatEventCard = AvailableChatEventCard | UnavailableChatEventCard;

export type ChatMessageKind = 'TEXT' | 'PHOTO' | 'VOICE' | 'FILE' | 'EVENT';

export interface AvailableChatReplyQuote {
  id: string;
  available: true;
  sequence: number;
  senderUserId: string;
  senderName: string | null;
  senderNameNepali: string | null;
  senderNameEnglish: string | null;
  kind: ChatMessageKind;
  content: string;
}

export interface UnavailableChatReplyQuote {
  id: string;
  available: false;
}

export type ChatReplyQuote = AvailableChatReplyQuote | UnavailableChatReplyQuote;

export interface ChatMessageAttachment {
  id: string;
  mimeType: string;
  byteSize: number;
  fileName: string;
  /** Voice messages only; reported by the sender's phone. */
  durationSeconds?: number;
}

export interface ChatQuestionCard {
  id: string;
  textNepali: string;
  textEnglish: string | null;
  answeredByMe?: boolean;
}

export interface ChatElderAnswerSummary {
  id: string;
  audience: 'PRIVATE' | 'IMMEDIATE_FAMILY' | 'RELATIVES';
  withdrawnAt: string | null;
  hiddenAt: string | null;
}

export interface ChatQuestionContext {
  questionMessageId: string;
  questionId: string;
  textNepali: string;
  textEnglish: string | null;
  askerUserId: string;
  askerName: string | null;
  askerNameNepali: string | null;
  askerNameEnglish: string | null;
  decided: boolean;
  elderAnswer: ChatElderAnswerSummary | null;
}

export interface ChatMessageRecord {
  id: string;
  conversationId: string;
  senderUserId: string;
  /** Null when the member's name may not be shown or the account is gone. */
  senderName: string | null;
  senderNameNepali: string | null;
  senderNameEnglish: string | null;
  /** Present only when this viewer may see the sender's photo. */
  senderPhoto?: MemberPhoto;
  sequence: number;
  content: string;
  isDeleted: boolean;
  createdAt: Date | string;
  attachment: ChatMessageAttachment | null;
  readByUserIds: string[];
  deliveredToUserIds: string[];
  eventCard?: ChatEventCard;
  replyTo?: ChatReplyQuote;
  question?: ChatQuestionCard;
  /** Only populated for the elder who wrote the reply to a weekly question. */
  questionContext?: ChatQuestionContext;
}

export interface VisibleEventCardRow {
  id: string;
  title: string;
  eventType: string;
  lifecycleState: string;
  startsAt: Date | string | null;
  solarDate: string | null;
  tithiYearBs: number | null;
  tithiMonthBs: number | null;
  tithiPaksha: string | null;
  tithiNumber: number | null;
  location: string | null;
  myRsvp: string | null;
  hasDays?: boolean;
  isAllDay?: boolean;
  /** DAYS-116: the reader's own first, last and next day. */
  schedule?: EventScheduleSummaryDto;
}

/**
 * Renders a permission-checked event card for a single viewer (EVT-10, AC-EVT-10-1).
 * Never falls back to cached or sender-supplied fields when the viewer cannot see the event.
 */
export function renderEventCard(
  eventId: string,
  event: VisibleEventCardRow | null | undefined,
): ChatEventCard {
  if (!event) {
    return { eventId, available: false };
  }
  const startsAt =
    event.startsAt instanceof Date
      ? event.startsAt.toISOString()
      : event.startsAt
        ? new Date(event.startsAt).toISOString()
        : null;
  return {
    eventId: event.id,
    available: true,
    title: event.title,
    startsAt,
    solarDate: event.solarDate ?? null,
    isAllDay: event.isAllDay ?? startsAt === null,
    ...(event.schedule ? { schedule: event.schedule } : {}),
    tithiYearBs: event.tithiYearBs ?? null,
    tithiMonthBs: event.tithiMonthBs ?? null,
    tithiPaksha: event.tithiPaksha ?? null,
    tithiNumber: event.tithiNumber ?? null,
    location: event.location ?? null,
    myRsvp: event.myRsvp ?? null,
    eventType: event.eventType,
    lifecycleState: event.lifecycleState,
  };
}
