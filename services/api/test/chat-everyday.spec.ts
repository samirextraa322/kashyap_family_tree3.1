import { randomUUID } from 'crypto';
import {
  escapeLikePattern,
  formatMuteState,
  parseChatSearchPage,
  parseChatSearchQuery,
  parseMuteDuration,
  renderReplyQuote,
} from '../src/modules/chat/chat-everyday';
import { ChatService } from '../src/modules/chat/chat.service';
import { NotificationDispatcherService } from '../src/modules/notifications/notification-dispatcher.service';
import { Role } from '@kashyap/contracts';

describe('CHAT-EVERYDAY unit rules', () => {
  it('escapes SQL LIKE wildcards and rejects short or oversized search queries', () => {
    expect(escapeLikePattern('100%_a\\b')).toBe('100\\%\\_a\\\\b');
    expect(escapeLikePattern('दशैं_२०८३%')).toBe('दशैं\\_२०८३\\%');
    expect(parseChatSearchQuery('  नम  ')).toBe('नम');
    expect(parseChatSearchQuery('  hi  ')).toBe('hi');
    expect(() => parseChatSearchQuery('')).toThrow('at least 2 characters');
    expect(() => parseChatSearchQuery('a')).toThrow('at least 2 characters');
    expect(() => parseChatSearchQuery('क')).toThrow('at least 2 characters');
    expect(() => parseChatSearchQuery('x'.repeat(201))).toThrow('at most 200');
    expect(() => parseChatSearchQuery(undefined)).toThrow('at least 2 characters');
  });

  it('validates search page bounds and mute durations', () => {
    expect(parseChatSearchPage(undefined)).toBe(1);
    expect(parseChatSearchPage('2')).toBe(2);
    expect(() => parseChatSearchPage('0')).toThrow('Invalid search page');
    expect(() => parseChatSearchPage('101')).toThrow('Invalid search page');
    expect(() => parseChatSearchPage('1.5')).toThrow('Invalid search page');

    expect(parseMuteDuration('8h')).toBe('8h');
    expect(parseMuteDuration('1w')).toBe('1w');
    expect(parseMuteDuration('forever')).toBe('forever');
    expect(parseMuteDuration('off')).toBe('off');
    expect(() => parseMuteDuration('1h')).toThrow('Choose 8h, 1w, forever or off');
  });

  it('formats active, expired, and forever mute states accurately', () => {
    const future = new Date(Date.now() + 3600_000);
    const past = new Date(Date.now() - 3600_000);
    expect(formatMuteState({ muted_forever: true, muted_until: null })).toEqual({
      isMuted: true,
      mutedForever: true,
      mutedUntil: null,
    });
    expect(formatMuteState({ muted_forever: false, muted_until: future })).toEqual({
      isMuted: true,
      mutedForever: false,
      mutedUntil: future.toISOString(),
    });
    expect(formatMuteState({ muted_forever: false, muted_until: past })).toEqual({
      isMuted: false,
      mutedForever: false,
      mutedUntil: null,
    });
    expect(formatMuteState({ muted_forever: false, muted_until: null })).toEqual({
      isMuted: false,
      mutedForever: false,
      mutedUntil: null,
    });
  });

  it('renders unavailable reply quotes without leaking sender or content, and blanks non-text quote bodies', () => {
    const id = randomUUID();
    const sender = randomUUID();
    const names = new Map([[sender, { name: 'Fictional Asha', nepali: null, english: 'Fictional Asha' }]]);
    expect(renderReplyQuote(id, null, names)).toEqual({ id, available: false });
    expect(renderReplyQuote(id, { id, sequence: 3, senderUserId: sender, kind: 'TEXT', content: 'Hello' }, names)).toEqual({
      id,
      available: true,
      sequence: 3,
      senderUserId: sender,
      senderName: 'Fictional Asha',
      senderNameNepali: null,
      senderNameEnglish: 'Fictional Asha',
      kind: 'TEXT',
      content: 'Hello',
    });
    expect(renderReplyQuote(id, { id, sequence: 4, senderUserId: sender, kind: 'PHOTO', content: 'Hidden caption' }, names)).toMatchObject({
      available: true,
      kind: 'PHOTO',
      content: '',
    });
    expect(renderReplyQuote(id, { id, sequence: 5, senderUserId: sender, kind: 'VOICE', content: 'Voice message' }, names)).toMatchObject({
      available: true,
      kind: 'VOICE',
      content: '',
    });
    expect(renderReplyQuote(id, { id, sequence: 6, senderUserId: sender, kind: 'EVENT', content: 'Secret Event Title' }, names)).toMatchObject({
      available: true,
      kind: 'EVENT',
      content: '',
    });
  });

  it('rejects malformed replyToMessageId and extra mute fields before opening a transaction', async () => {
    const user = { id: randomUUID(), roles: [Role.VERIFIED_MEMBER], branchIds: [], roleAssignments: [] };
    const db = { query: jest.fn(), transaction: jest.fn() };
    const service = new ChatService(db as never, {} as never, {} as never, {} as never);
    await expect(
      service.send(randomUUID(), user as never, {
        content: 'Reply',
        clientMessageId: randomUUID(),
        replyToMessageId: 'not-a-uuid',
      }),
    ).rejects.toThrow('Invalid reply message');
    await expect(
      service.mute(randomUUID(), user as never, { duration: '8h', userId: randomUUID() }),
    ).rejects.toThrow('Unexpected request fields');
    expect(db.transaction).not.toHaveBeenCalled();
  });

  it('skips push delivery for a muted conversation at the push decision boundary', async () => {
    const job = { id: 'job', channel: 'PUSH', recipient_user_id: 'recipient', payload: { action: 'CHAT_MESSAGE_CREATED', entityId: 'msg' } };
    let claimed = false;
    const query = jest.fn(async (sql: string, _args?: unknown[]) => {
      if (sql.includes('RETURNING *')) {
        if (claimed) return { rows: [] };
        claimed = true;
        return { rows: [job] };
      }
      if (sql.includes('FROM user_accounts u')) return { rows: [{ push_enabled: true, chat_enabled: true }] };
      if (sql.includes('FROM chat_messages')) return { rows: [{ conversation_id: 'c1', conversation_type: 'GROUP', is_muted: true }] };
      if (sql.includes('dispatched_at')) return { rows: [{ id: 'job' }] };
      return { rows: [] };
    });
    const dispatcher = new NotificationDispatcherService({ query } as never);
    const gateway = jest.spyOn(global, 'fetch');
    try {
      expect(await dispatcher.retryFailedDispatches()).toBe(1);
      expect(gateway).not.toHaveBeenCalled();
      const update = query.mock.calls.find((call) => call[0].includes('dispatched_at'));
      expect(update?.[1]?.[0]).toBe('SKIPPED');
    } finally {
      gateway.mockRestore();
    }
  });
});
