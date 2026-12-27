import { pushText } from '../src/modules/notifications/push-text';

describe('pushText', () => {
  it.each([
    ['CHAT_MESSAGE_CREATED', 'New message'], ['BIRTHDAY_TODAY', 'A family birthday today'],
    ['CALENDAR_EVENT_DAY_REMINDER', 'Family event reminder'], ['CALENDAR_EVENT_REMINDER_DUE', 'Family event reminder'],
    ['CALENDAR_EVENT_CREATED', 'New family event'], ['CALENDAR_EVENT_CANCELLED', 'An event was cancelled'],
    ['LINK_REQUEST_PROPOSED', 'Family connection update'], ['LINK_REQUEST_ACCEPTED', 'Family connection update'],
  ])('says what kind of update %s is', (type, english) => {
    expect(pushText(type)).toEqual({ title: 'Bansaj', body: expect.stringContaining(english) });
  });
  it.each([undefined, null, '', 'CLAIM_TIER1_REJECTED', 'LINK_REQUEST', 'X_CHAT_MESSAGE_CREATED'])('keeps %p general', type => {
    expect(pushText(type).body).toBe('नयाँ जानकारी / You have a new update');
  });
  it('CODE-50 undo push supplies both existing notice languages', () => {
    expect(pushText('FAMILY_CODE_JOIN_UNDONE', 'en').body).toBe('Your approval was undone. Your request is waiting again.');
    expect(pushText('FAMILY_CODE_JOIN_UNDONE', 'ne').body).toBe('तपाईंको अनुरोध फेरि पर्खाइमा छ।');
    expect(pushText('FAMILY_CODE_JOIN_UNDONE').body).toBe('तपाईंको अनुरोध फेरि पर्खाइमा छ। / Your approval was undone. Your request is waiting again.');
  });
  it('speaks the one chosen language, both when unknown, and no names either way', () => {
    expect(pushText('CHAT_MESSAGE_CREATED', 'ne').body).toBe('नयाँ सन्देश');
    expect(pushText('CHAT_MESSAGE_CREATED', 'en').body).toBe('New message');
    expect(pushText('CHAT_MESSAGE_CREATED', 'ne').title).toBe('वंशज');
    expect(pushText('CHAT_MESSAGE_CREATED', 'en').title).toBe('Bansaj');
    expect(pushText('CHAT_MESSAGE_CREATED', null).body).toBe('नयाँ सन्देश / New message');
    expect(pushText('SOMETHING_ELSE', 'en').body).toBe('You have a new update');
    for (const type of ['FAMILY_ADD_TO_CONFIRM', 'RELATIVE_INVITE_CONFIRMED', 'RELATIVE_INVITE_TO_CONFIRM']) {
      expect(pushText(type, 'en').body).not.toMatch(/[\u0900-\u097F]/);
      expect(pushText(type, 'ne').body).not.toMatch(/[A-Za-z]/);
    }
  });
});
