import { inboxTexts } from '../src/modules/notifications/notification-inbox.service';

describe('inboxTexts', () => {
  it('splits a stored "Nepali (English)" notice', () => {
    expect(inboxTexts('कार्यक्रम रद्द भएको छ। (An event was cancelled)')).toEqual({ messageNe: 'कार्यक्रम रद्द भएको छ।', messageEn: 'An event was cancelled' });
    expect(inboxTexts('भोलि बिहान पारिवारिक कार्यक्रम छ। (Tomorrow morning: family ceremony)').messageEn).toBe('Tomorrow morning: family ceremony');
  });

  it.each(['An event was cancelled', 'नेपाली मात्र', 'English (more English)', 'नेपाली (one) (two)', ''])('keeps %p whole', text => {
    expect(inboxTexts(text)).toEqual({ messageNe: text, messageEn: text });
  });
});
