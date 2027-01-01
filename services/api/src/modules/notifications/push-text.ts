/**
 * What a phone notification says on a lock screen: the kind of update only. Never a name, title,
 * message, place or date, because anyone near the phone can read it. Details open inside the app.
 * In the one language the phone's owner chose in the app; both when that is not known.
 */
export const TEXT: ReadonlyArray<readonly [prefix: string, body: string]> = [
  ['CHAT_VOICE_MESSAGE', 'नयाँ आवाज सन्देश / New voice message'],
  ['CHAT_MESSAGE_CREATED', 'नयाँ सन्देश / New message'],
  ['REMEMBRANCE_', 'परिवारमा सम्झनाको दिन आउँदै छ / A family remembrance is coming up'],
  ['BIRTHDAY_', 'आज परिवारमा जन्मदिन छ / A family birthday today'],
  ['CALENDAR_EVENT_CREATED', 'नयाँ पारिवारिक कार्यक्रम / New family event'],
  ['CALENDAR_EVENT_CANCELLED', 'कार्यक्रम रद्द भयो / An event was cancelled'],
  ['CALENDAR_EVENT_UPDATED', 'कार्यक्रममा परिवर्तन / An event changed'],
  ['CALENDAR_EVENT_RSVP_CHANGED', 'कार्यक्रममा नयाँ जवाफ / New reply to an event'],
  ['CALENDAR_EVENT_DAY_REMINDER', 'कार्यक्रमको सम्झना / Family event reminder'],
  ['CALENDAR_EVENT_REMINDER_DUE', 'कार्यक्रमको सम्झना / Family event reminder'],
  ['CALENDAR_EVENT_RSVP_REMINDER', 'कार्यक्रमको जवाफ दिनुहोस् / Please reply to a family event'],
  ['CALENDAR_EVENT_PHOTOS_ADDED', 'कार्यक्रमका नयाँ फोटो / New event photos'],
  ['FAMILY_ADD_TO_CONFIRM', 'नातेदारले तपाईंको परिवारमा कसैलाई थप्न चाहन्छन्। कृपया हेर्नुहोस्। / A relative wants to add someone to your family. Please check.'],
  ['FAMILY_ADD_FOR_BRANCH_ADMIN', 'नातेदारले तपाईंको परिवारमा कसैलाई थप्न चाहन्छन्। कृपया हेर्नुहोस्। / A relative wants to add someone to your family. Please check.'],
  ['FAMILY_ADD_NOT_CHECKED', 'तपाईंको थपाइबारे जानकारी आएको छ / There is news about your addition'],
  ['FAMILY_ADD_OBJECTED', 'तपाईंको थप अझै पर्खिरहेको छ। कृपया हेर्नुहोस्। / Your addition is still waiting. Please look.'],
  ['CHANGE_REQUEST_CONFIRMED_BY_RELATIVE', 'तपाईंको थप पुष्टि भयो / Your addition was confirmed'],
  ['RELATIVE_INVITE_TO_CONFIRM', 'तपाईंले पठाएको निम्तो कसैले खोल्नुभयो। कृपया हेर्नुहोस्। / Someone opened your invitation. Please check.'],
  ['RELATIVE_INVITE_CONFIRMED', 'स्वागत छ! तपाईं परिवारमा जोडिनुभयो। / Welcome! You have joined your family.'],
  ['RELATIVE_INVITE_DECLINED', 'तपाईंको निम्तोबारे जानकारी आएको छ। / There is news about your invitation.'],
  ['RELATIVE_INVITE_REMINDER', 'निम्तो खोल्ने व्यक्तिले अझै तपाईंको जवाफ पर्खिरहनुभएको छ। / Someone is still waiting for you to confirm your invitation.'],
  ['LINK_REQUEST_REMINDER', 'एक आफन्तले अझै तपाईंको जवाफ पर्खिरहनुभएको छ। / A relative is still waiting for your answer.'],
  ['FAMILY_CODE_JOIN_UNDONE', 'तपाईंको अनुरोध फेरि पर्खाइमा छ। / Your approval was undone. Your request is waiting again.'],
  ['FAMILY_CODE_JOIN_WAITING', 'परिवारको कोडबाट जोडिन अनुरोध आएको छ। / Someone asked to join with a family code.'],
  ['FAMILY_CODE_JOIN_APPROVED', 'तपाईंको अनुरोध स्वीकृत भएको छ। / Your request to join has been approved.'],
  ['FAMILY_CODE_JOIN_DECLINED', 'तपाईंको अनुरोधबारे जानकारी आएको छ। / There is news about your request.'],
  ['FAMILY_CODE_JOIN_ENDED', 'तपाईंको अनुरोध समाप्त भएको छ। / Your request to join has ended.'],
  ['FAMILY_CODE_JOIN_CHAT_MESSAGE', 'नयाँ सन्देश आएको छ। / You have a new message.'],
  // Says to look, not what happened: the phone may be in somebody else's hand.
  ['FAMILY_SAFETY_', 'परिवारको एउटा खाताबारे हेर्नुपर्ने कुरा छ / Please look at something about a family member’s account'],
  ['COMMUNITY_POST_COMMENTED', 'तपाईंको पोस्टमा नयाँ टिप्पणी / New comment on your post'],
  ['LINK_REQUEST_', 'पारिवारिक सम्बन्धको अनुरोध / Family connection update'],
  ['NOTIFICATION_BROADCAST_CREATED', 'नयाँ सूचना / New notice'],
];
const DEFAULT_TEXT = 'नयाँ जानकारी / You have a new update';

export function pushText(eventType: string | null | undefined, language?: string | null): { title: string; body: string } {
  const both = TEXT.find(([prefix]) => prefix.endsWith('_') ? eventType?.startsWith(prefix) : eventType === prefix)?.[1] ?? DEFAULT_TEXT;
  // Every entry is "Nepali / English".
  const [nepali, english] = both.split(' / ');
  return { title: language === 'ne' ? 'वंशज' : 'Bansaj', body: language === 'ne' ? nepali : language === 'en' ? english : both };
}
