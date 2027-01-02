import type { EventScheduleSummaryDto } from './event-days.js';
/** R13, dormant account-only reads. Never send these results to another member. */
export interface SeveralFamilyDto {
  id: string;
  nameEnglish: string | null;
  nameNepali: string | null;
  pictureUrl: string | null;
  letter: string;
  personId: string;
  ownName: string | null;
  rights: { membershipRole: 'OWNER' | 'ADMIN' | 'MEMBER'; roles: string[]; branchIds: string[] };
}
export interface SeveralItemDto {
  id: string;
  familyId: string;
  familyName: string;
  kind: 'EVENT' | 'BIRTHDAY' | 'REMEMBRANCE' | 'POST' | 'LINK_REQUEST' | 'RELATIVE_INVITATION' | 'ADDITION_TO_CONFIRM';
  /** UTC instant for events; civil YYYY-MM-DD for birthdays/remembrances. Null means unavailable. */
  date: string | null;
  title: string | null;
  location?: string | null;
  content?: string;
  authorName?: string | null;
  authorNameNepali?: string | null;
  authorNameEnglish?: string | null;
  authorPhoto?: { personId: string; version: string };
  photos?: { assetId: string; mimeType: string; fileName: string }[];
  media?: { assetId: string; mimeType: string; fileName: string } | null;
  category?: string;
  moderationStatus?: string;
  fullMembersOnly?: boolean;
  commentsEnabled?: boolean;
  likesCount?: number;
  isLiked?: boolean;
  commentsCount?: number;
  dateBs?: string | null;
  lifecycleState?: string;
  /** DAYS-116: an event with several days is one item; `date` is the reader's first day in the window, this the last of all. */
  lastDate?: string | null;
  /** The reader's own first, last and next day of such an event. */
  schedule?: EventScheduleSummaryDto;
}
export type SeveralPageDto =
  | { status: 'available'; items: SeveralItemDto[]; nextCursor: string | null }
  | { status: 'unavailable'; items: []; nextCursor: null };
export type SeveralUnreadDto =
  | { status: 'available'; families: Array<{ familyId: string; notifications: number; chat: number }>; notifications: number; chat: number }
  | { status: 'unavailable'; families: []; notifications: null; chat: null };
export interface SeveralHomeDto {
  families: SeveralFamilyDto[];
  comingDates: SeveralPageDto;
  news: SeveralPageDto;
  openRequests: SeveralPageDto;
  unread: SeveralUnreadDto;
  unavailable: Array<'families' | 'comingDates' | 'news' | 'openRequests' | 'unread'>;
}
export interface SeveralEventsDto {
  families: SeveralFamilyDto[];
  events: SeveralPageDto;
  unavailable: Array<'families' | 'events'>;
}
