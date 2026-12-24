import { BadRequestException } from '@nestjs/common';
import type { MemberName } from '../../common/names/member-names';
import { HIDDEN_NAME } from '../../common/names/member-names';
import type { ChatMessageKind, ChatReplyQuote } from './chat-event-card';

export type ChatMuteDuration = '8h' | '1w' | 'forever' | 'off';

export interface ChatMuteState {
  isMuted: boolean;
  mutedForever: boolean;
  mutedUntil: string | null;
}

export interface ReplyQuoteRow {
  id: string;
  sequence: number;
  senderUserId: string;
  kind: ChatMessageKind;
  content: string;
}

export interface ChatSearchResultItem {
  id: string;
  conversationId: string;
  senderUserId: string;
  senderName: string | null;
  senderNameNepali: string | null;
  senderNameEnglish: string | null;
  sequence: number;
  content: string;
  createdAt: Date | string;
  kind: ChatMessageKind;
}

export interface ChatSearchResponse {
  items: ChatSearchResultItem[];
  page: number;
  hasMore: boolean;
}

export const CHAT_SEARCH_PAGE_SIZE = 20;
export const CHAT_SEARCH_MAX_PAGE = 100;
export const CHAT_SEARCH_MAX_LENGTH = 200;

export function escapeLikePattern(term: string): string {
  return term.replace(/[\\%_]/g, (ch) => `\\${ch}`);
}

export function parseChatSearchQuery(raw: unknown): string {
  if (typeof raw !== 'string') {
    throw new BadRequestException('Enter at least 2 characters to search');
  }
  const trimmed = raw.trim();
  const length = Array.from(trimmed).length;
  if (length < 2) {
    throw new BadRequestException('Enter at least 2 characters to search');
  }
  if (length > CHAT_SEARCH_MAX_LENGTH) {
    throw new BadRequestException(`Search query must be at most ${CHAT_SEARCH_MAX_LENGTH} characters`);
  }
  return trimmed;
}

export function parseChatSearchPage(raw: unknown): number {
  if (raw === undefined || raw === null || raw === '') return 1;
  const parsed = typeof raw === 'number' ? raw : Number(raw);
  if (!Number.isSafeInteger(parsed) || parsed < 1 || parsed > CHAT_SEARCH_MAX_PAGE) {
    throw new BadRequestException('Invalid search page');
  }
  return parsed;
}

export function parseMuteDuration(raw: unknown): ChatMuteDuration {
  if (raw === '8h' || raw === '1w' || raw === 'forever' || raw === 'off') {
    return raw;
  }
  throw new BadRequestException('Choose 8h, 1w, forever or off');
}

export function formatMuteState(row: {
  muted_forever?: boolean | null;
  muted_until?: Date | string | null;
  is_muted?: boolean | null;
}): ChatMuteState {
  const mutedForever = Boolean(row.muted_forever);
  const rawUntil = row.muted_until
    ? row.muted_until instanceof Date
      ? row.muted_until
      : new Date(row.muted_until)
    : null;
  const activeUntil =
    !mutedForever && rawUntil && !Number.isNaN(rawUntil.getTime()) && rawUntil.getTime() > Date.now()
      ? rawUntil.toISOString()
      : null;
  const isMuted =
    typeof row.is_muted === 'boolean' ? row.is_muted : mutedForever || activeUntil !== null;
  return {
    isMuted,
    mutedForever,
    mutedUntil: activeUntil,
  };
}

/**
 * Renders a reply quote for a single viewer without storing copied message text.
 * If the original is deleted, before the viewer's visibility boundary, or absent,
 * only `{ id, available: false }` is returned.
 */
export function renderReplyQuote(
  replyToMessageId: string,
  row: ReplyQuoteRow | null | undefined,
  names: ReadonlyMap<string, MemberName>,
): ChatReplyQuote {
  if (!row) {
    return { id: replyToMessageId, available: false };
  }
  const { name, nepali, english } = names.get(row.senderUserId) ?? HIDDEN_NAME;
  return {
    id: row.id,
    available: true,
    sequence: row.sequence,
    senderUserId: row.senderUserId,
    senderName: name,
    senderNameNepali: nepali,
    senderNameEnglish: english,
    kind: row.kind,
    content: row.kind === 'TEXT' ? row.content : '',
  };
}
