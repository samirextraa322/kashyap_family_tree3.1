/** Stable wire kinds. Only the category already disclosed by the visible text.
 * Mobile repository tests read this list; never rename a shipped code.
 */
export const PUSH_KINDS = {
  CHAT_VOICE_MESSAGE: 'chat',
  CHAT_MESSAGE_CREATED: 'chat',
  REMEMBRANCE_: 'remembrance',
  BIRTHDAY_: 'birthday',
  CALENDAR_EVENT_CREATED: 'new_event',
  CALENDAR_EVENT_CANCELLED: 'event_cancelled',
  CALENDAR_EVENT_UPDATED: 'event_changed',
  CALENDAR_EVENT_RSVP_CHANGED: 'event_reply',
  CALENDAR_EVENT_DAY_REMINDER: 'event_reminder',
  CALENDAR_EVENT_REMINDER_DUE: 'event_reminder',
  CALENDAR_EVENT_RSVP_REMINDER: 'event_reminder',
  CALENDAR_EVENT_PHOTOS_ADDED: 'event_photos',
  FAMILY_ADD_TO_CONFIRM: 'link_request',
  FAMILY_ADD_FOR_BRANCH_ADMIN: 'link_request',
  FAMILY_ADD_NOT_CHECKED: 'request_confirmed',
  FAMILY_ADD_OBJECTED: 'request_confirmed',
  CHANGE_REQUEST_CONFIRMED_BY_RELATIVE: 'request_confirmed',
  RELATIVE_INVITE_TO_CONFIRM: 'link_request',
  RELATIVE_INVITE_CONFIRMED: 'link_request',
  RELATIVE_INVITE_DECLINED: 'link_request',
  RELATIVE_INVITE_REMINDER: 'link_request',
  LINK_REQUEST_REMINDER: 'link_request',
  FAMILY_CODE_JOIN_UNDONE: 'family_code_join_undone',
  FAMILY_CODE_JOIN_WAITING: 'family_code_join',
  FAMILY_CODE_JOIN_APPROVED: 'family_code_join_approved',
  FAMILY_CODE_JOIN_DECLINED: 'family_code_join_ended',
  FAMILY_CODE_JOIN_ENDED: 'family_code_join_ended',
  FAMILY_CODE_JOIN_CHAT_MESSAGE: 'family_code_join_chat',
  FAMILY_SAFETY_: 'link_request',
  COMMUNITY_POST_COMMENTED: 'post_comment',
  LINK_REQUEST_: 'link_request',
  NOTIFICATION_BROADCAST_CREATED: 'notice',
  DEFAULT: 'other',
} as const;

/**
 * Joined families (docs/22). Not in the list above: every entry there has its own sentence in push-text.ts, and
 * these are sent with the general one. The phone knows the code.
 */
const JOINED_FAMILIES = ['FAMILY_JOIN_', 'FAMILY_GROUP_'];

export function pushKind(eventType: string | null | undefined): typeof PUSH_KINDS[keyof typeof PUSH_KINDS] | 'family_join' {
  if (JOINED_FAMILIES.some((prefix) => eventType?.startsWith(prefix))) return 'family_join';
  const prefix = Object.keys(PUSH_KINDS).find(key => key !== 'DEFAULT' &&
    (key.endsWith('_') ? eventType?.startsWith(key) : eventType === key));
  return prefix ? PUSH_KINDS[prefix as keyof typeof PUSH_KINDS] : PUSH_KINDS.DEFAULT;
}
