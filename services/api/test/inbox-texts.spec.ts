import { formatRsvpNoticeTexts, inboxTexts } from '../src/modules/notifications/notification-inbox.service';

describe('inboxTexts', () => {
  it('splits a stored "Nepali (English)" notice', () => {
    expect(inboxTexts('कार्यक्रम रद्द भएको छ। (An event was cancelled)')).toEqual({ messageNe: 'कार्यक्रम रद्द भएको छ।', messageEn: 'An event was cancelled' });
    expect(inboxTexts('भोलि बिहान पारिवारिक कार्यक्रम छ। (Tomorrow morning: family ceremony)').messageEn).toBe('Tomorrow morning: family ceremony');
  });

  it.each(['An event was cancelled', 'नेपाली मात्र', 'English (more English)', 'नेपाली (one) (two)', ''])('keeps %p whole', text => {
    expect(inboxTexts(text)).toEqual({ messageNe: text, messageEn: text });
  });
});

describe('formatRsvpNoticeTexts', () => {
  it('shows one language per field with matching RSVP labels', () => {
    expect(
      formatRsvpNoticeTexts({ name: 'Sita Adhikari', nepali: 'सीता अधिकारी', english: 'Sita Adhikari' }, 'GOING'),
    ).toEqual({
      message: 'सीता अधिकारी: जानेछु (Sita Adhikari: Going)',
      messageNe: 'सीता अधिकारी: जानेछु',
      messageEn: 'Sita Adhikari: Going',
    });
    expect(
      formatRsvpNoticeTexts({ name: 'Hari Adhikari', nepali: 'हरि अधिकारी', english: 'Hari Adhikari' }, 'MAYBE'),
    ).toMatchObject({ messageNe: 'हरि अधिकारी: सम्भवतः', messageEn: 'Hari Adhikari: Maybe' });
    expect(
      formatRsvpNoticeTexts({ name: 'Sita Adhikari', nepali: null, english: 'Sita Adhikari' }, 'DECLINED'),
    ).toMatchObject({ messageNe: 'Sita Adhikari: जान सक्दिन', messageEn: 'Sita Adhikari: Can’t go' });
  });

  it('never renders Unknown when name or answer is missing', () => {
    expect(formatRsvpNoticeTexts(undefined, 'GOING')).toBeNull();
    expect(formatRsvpNoticeTexts({ name: null, nepali: null, english: null }, 'GOING')).toBeNull();
    expect(formatRsvpNoticeTexts({ name: '  ', nepali: '', english: '   ' }, 'GOING')).toBeNull();
    expect(formatRsvpNoticeTexts({ name: 'Sita Adhikari', nepali: 'सीता अधिकारी', english: 'Sita Adhikari' }, 'UNKNOWN')).toBeNull();
    expect(formatRsvpNoticeTexts({ name: 'Sita Adhikari', nepali: 'सीता अधिकारी', english: 'Sita Adhikari' }, null)).toBeNull();
  });
});
