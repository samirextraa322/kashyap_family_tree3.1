import { pushText } from '../src/modules/notifications/push-text';

describe('pushText', () => {
  it.each([
    ['CHAT_MESSAGE_CREATED', 'New message'], ['BIRTHDAY_TODAY', 'A family birthday today'],
    ['CALENDAR_EVENT_DAY_REMINDER', 'Family event reminder'], ['CALENDAR_EVENT_REMINDER_DUE', 'Family event reminder'],
    ['CALENDAR_EVENT_CREATED', 'New family event'], ['CALENDAR_EVENT_CANCELLED', 'An event was cancelled'],
    ['LINK_REQUEST_PROPOSED', 'Family connection update'], ['LINK_REQUEST_ACCEPTED', 'Family connection update'],
  ])('says what kind of update %s is', (type, english) => {
    expect(pushText(type)).toEqual({ title: 'Nepali Bansawali', body: expect.stringContaining(english) });
  });
  it.each([undefined, null, '', 'CLAIM_TIER1_REJECTED', 'LINK_REQUEST', 'X_CHAT_MESSAGE_CREATED'])('keeps %p general', type => {
    expect(pushText(type).body).toBe('नयाँ जानकारी / You have a new update');
  });
});
