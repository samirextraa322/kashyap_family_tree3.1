import { randomUUID } from 'crypto';
import { ChatAttachmentUploadsService } from '../src/modules/chat/chat-attachment-uploads.service';
import { CHAT_AUDIO_MAX_BYTES, CHAT_ATTACHMENT_MAX_BYTES, matchesMagicBytes } from '../src/modules/chat/chat-attachment-rules';
import { decodeChatAttachment } from '../src/modules/chat/chat-attachments.service';
import { chatNoticeMessage, inboxTexts } from '../src/modules/notifications/notification-inbox.service';
import { pushText } from '../src/modules/notifications/push-text';

const header = (brand: string) => Buffer.concat([Buffer.from([0, 0, 0, 24]), Buffer.from(`ftyp${brand}`, 'ascii'), Buffer.alloc(12)]);
const user: any = { id: randomUUID() };
const service = () => {
  const query = jest.fn().mockResolvedValue({ rows: [{ id: randomUUID() }] });
  const db: any = { transaction: (work: any) => work({ query }), query };
  const chat: any = { assertCanPost: jest.fn().mockResolvedValue({}) };
  return { uploads: new ChatAttachmentUploadsService(db, chat, {} as any, {} as any, {} as any), query };
};

describe('voice messages', () => {
  it('accepts an m4a header with a known brand and nothing else', () => {
    for (const brand of ['M4A ', 'mp42', 'isom']) expect(matchesMagicBytes('audio/mp4', header(brand))).toBe(true);
    expect(matchesMagicBytes('audio/mp4', header('heic'))).toBe(false);
    expect(matchesMagicBytes('audio/mp4', Buffer.from('ftypM4A without the size box'))).toBe(false);
    expect(matchesMagicBytes('audio/mp4', Buffer.from('%PDF-1.7 M4A '))).toBe(false);
    expect(matchesMagicBytes('audio/mp4', Buffer.alloc(0))).toBe(false);
  });

  it('allows up to 2 MiB and 5 minutes, leaving picture limits alone', async () => {
    const { uploads, query } = service();
    const result = await uploads.createIntent(randomUUID(), user, { mimeType: 'audio/mp4', byteSize: CHAT_AUDIO_MAX_BYTES, durationSeconds: 300 });
    expect(result.maxBytes).toBe(CHAT_AUDIO_MAX_BYTES);
    expect(query.mock.calls[0][1][5]).toBe(300);
    expect((await uploads.createIntent(randomUUID(), user, { mimeType: 'image/png', byteSize: CHAT_ATTACHMENT_MAX_BYTES })).maxBytes).toBe(CHAT_ATTACHMENT_MAX_BYTES);
  });

  it.each([
    [{ mimeType: 'audio/mp4', byteSize: CHAT_AUDIO_MAX_BYTES + 1 }],
    [{ mimeType: 'audio/mp4', byteSize: 10, durationSeconds: 0 }],
    [{ mimeType: 'audio/mp4', byteSize: 10, durationSeconds: 301 }],
    [{ mimeType: 'audio/mp4', byteSize: 10, durationSeconds: 1.5 }],
    [{ mimeType: 'audio/mp4', byteSize: 10, durationSeconds: '12' }],
    [{ mimeType: 'image/png', byteSize: 10, durationSeconds: 12 }],
    [{ mimeType: 'audio/mpeg', byteSize: 10 }],
  ])('refuses %j', async body => {
    const { uploads, query } = service();
    await expect(uploads.createIntent(randomUUID(), user, body)).rejects.toThrow();
    expect(query).not.toHaveBeenCalled();
  });

  it('is not accepted by the old inline path', () => {
    expect(() => decodeChatAttachment({ content: 'x', clientMessageId: randomUUID(), mimeType: 'audio/mp4', dataBase64: header('M4A ').toString('base64') })).toThrow();
  });

  it('tells the reader a voice message arrived, in either language, with no content', () => {
    expect(inboxTexts(chatNoticeMessage({ voice: true }))).toEqual({ messageNe: 'नयाँ आवाज सन्देश आएको छ।', messageEn: 'You have a new voice message' });
    expect(chatNoticeMessage({})).toContain('new private message');
    expect(pushText('CHAT_VOICE_MESSAGE').body).toBe('नयाँ आवाज सन्देश / New voice message');
    expect(pushText('CHAT_MESSAGE_CREATED').body).toBe('नयाँ सन्देश / New message');
  });
});
