export interface ChatConversationItem {
  id: string;
  title: string;
  type: string;
  isParticipant: boolean;
  unreadCount: number;
}

export interface UpsertConversationResult {
  applied: boolean;
  conversations: ChatConversationItem[];
  item: ChatConversationItem | null;
}

export function isUsableConversation(
  value: unknown,
): value is Partial<ChatConversationItem> & Pick<ChatConversationItem, 'id' | 'title' | 'type'> {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return false;
  const candidate = value as Record<string, unknown>;
  return (
    typeof candidate.id === 'string' &&
    candidate.id.length > 0 &&
    typeof candidate.title === 'string' &&
    candidate.title.length > 0 &&
    typeof candidate.type === 'string' &&
    candidate.type.length > 0
  );
}

/**
 * Inserts a newly created conversation at the top (matching updated_at DESC),
 * or merges known fields onto an existing conversation without copying unrelated keys like `{ success: true }`.
 */
export function mergeConversation(
  prev: ChatConversationItem[],
  raw: unknown,
): UpsertConversationResult {
  if (!isUsableConversation(raw)) {
    return { applied: false, conversations: prev, item: null };
  }

  const idx = prev.findIndex((item) => item.id === raw.id);
  if (idx === -1) {
    const created: ChatConversationItem = {
      id: raw.id,
      title: raw.title,
      type: raw.type,
      isParticipant: typeof raw.isParticipant === 'boolean' ? raw.isParticipant : true,
      unreadCount: typeof raw.unreadCount === 'number' ? raw.unreadCount : 0,
    };
    return { applied: true, conversations: [created, ...prev], item: created };
  }

  const existing = prev[idx];
  const updated: ChatConversationItem = {
    ...existing,
    id: raw.id,
    title: raw.title,
    type: raw.type,
    isParticipant:
      typeof raw.isParticipant === 'boolean' ? raw.isParticipant : existing.isParticipant,
    unreadCount: typeof raw.unreadCount === 'number' ? raw.unreadCount : existing.unreadCount,
  };
  const next = [...prev];
  next[idx] = updated;
  return { applied: true, conversations: next, item: updated };
}

/**
 * Leaving a DIRECT or GROUP conversation removes it from the list.
 * Leaving a FAMILY_BRANCH conversation requires reloading because the server keeps it in view
 * for branch members with `isParticipant: false` and the real unread count.
 */
export function afterLeaveConversation(
  prev: ChatConversationItem[],
  conversationId: string,
  type: string,
): { conversations: ChatConversationItem[]; needsReload: boolean } {
  if (type === 'FAMILY_BRANCH') {
    return { conversations: prev, needsReload: true };
  }
  return {
    conversations: prev.filter((item) => item.id !== conversationId),
    needsReload: false,
  };
}

export function markMessageRemoved<
  T extends { id: string; isDeleted: boolean; content: string; attachment?: unknown },
>(prev: T[], messageId: string): T[] {
  return prev.map((item) =>
    item.id === messageId ? { ...item, isDeleted: true, content: '', attachment: null } : item,
  );
}
