import { noticeFamilyAccessSql, noticeSelectedSql, ownJoinResultSql } from './notice-family';
import { ownRequestSql } from '../../database/repositories/own-requests';
import { chatFamilySql } from '../chat';
import { accountPersonSql, familySqlScopeEnabled, selectedFamilySql } from '../../common/family/request-place';
import { FAMILY_NOTICES, isFamilyNotice, OWN_RESULT_NOTICES } from '../../database/repositories/family-notices';
import { ancestorNoticeReceivers, isAncestorNotice } from '../../database/repositories/family-joins';
import { familyCommonAncestorEnabled } from '../../common/family/common-ancestor';
import { BadRequestException, Injectable, NotFoundException, Optional, Inject, forwardRef } from '@nestjs/common';
import { AnalyticsEventName } from '@kashyap/contracts';
import { AnalyticsService, classifyPushKind, lagBucket } from '../analytics';
import { DatabaseService } from '../../database/database.service';
import { pureRequestRead } from '../../database/request-query-budget';
import { accountFamiliesSql } from '../../database/repositories/families';
import { liveFamilyCodeWaitingSql } from '../../database/repositories/family-code-waiting';
import { branchHidden } from '../../database/repositories/branch-wall';
import { noticeBranchSql, type BranchTarget } from '../../database/repositories/branch-open';
import { familyBranchesEnabled } from '../../platform/config/family-branches';
import { broadcastEligibility } from './broadcast-eligibility';
import { calendarNoticeEligibility, syncLateClaimerCalendarInbox } from '../calendar/calendar-eligibility';
import { BIRTHDAY_ACTION, BIRTHDAY_MESSAGE, birthdayNoticePersonId, birthdayNoticeStillValid, eventManageability, validateViewerTimeZone,
  REMEMBRANCE_MESSAGE, isRemembranceAction, remembranceNoticeStillValid, eventNoticeDetails,
  heldForReader, personInFamiliesSql, personNoticeFactsSql, personNoticeReaders, type PersonNoticeFact } from '../calendar';
import { FamilyCirclesService } from '../genealogy';
import { memberNames, type MemberName } from '../../common/names/member-names';
import { inboxEventDetails } from './inbox-event-details';
import { relativeJoinedTexts } from './relative-joined-notices';
import { requestNotices } from './request-notices';
import { askingIsSettled, askingNotices, ASKING_ACTIONS } from './asking-notices';
import { FamilyAddService } from '../change-requests';
import { claimDisputeNotice, notificationCategoryEnabled } from './notification-policy';

import { communityNoticeEligibility, POST_ANSWERED_ACTION, POST_COMMENTED_ACTION, postAnswers } from '../community/community-notice-eligibility';
import { eligibleDirectConversationIds } from '../chat/direct-chat-safety';
import { isSafetyNotice, SAFETY_NOTICES } from '../../database/repositories/safety-notices';
import { ADDITION_FOR_ADMIN, ADDITION_FOR_BRANCH, ADDITION_NOT_CHECKED, CLAIM_FOR_ADMIN } from '../../database/repositories/addition-reviewers';

type Category = 'WORKFLOW' | 'CHAT' | 'EVENT' | 'BROADCAST' | 'BIRTHDAY' | 'REMEMBRANCE';
type Preference = 'inAppEnabled' | 'workflowEnabled' | 'chatEnabled' | 'familyEventsEnabled';
const destinations: Record<Category, string> = { WORKFLOW: '/claims', CHAT: '/chat', EVENT: '/calendar', BROADCAST: '/broadcasts', BIRTHDAY: '/calendar', REMEMBRANCE: '/calendar' };

function linkRequestInboxMessage(action: string): string {
  switch (action) {
    case 'LINK_REQUEST_REMINDER':
      return 'एक आफन्तले अझै तपाईंको जवाफ पर्खिरहनुभएको छ। कृपया हेर्नुहोस्। (A relative is still waiting for your answer. Please look.)';
    case 'LINK_REQUEST_PROPOSED':
      return 'एक नातेदारले तपाईंसँग वंशवृक्षमा जोडिन अनुरोध पठाएका छन्। (A relative asked to link with you)';
    case 'LINK_REQUEST_ACCEPTED':
      return 'तपाईंको पारिवारिक सम्बन्ध अनुरोधमा स्वीकृति प्राप्त भएको छ। (A family link request was accepted by the other party)';
    case 'LINK_REQUEST_COMMITTED':
      return 'पारिवारिक सम्बन्ध अनुरोध पूरा भएको छ। (A family link request was completed)';
    case 'LINK_REQUEST_NEEDS_REVIEW':
      return 'नाता जोड्ने अनुरोध जाँचका लागि पठाइयो। (A family link request was sent for verifier review)';
    case 'LINK_REQUEST_DECLINED':
      return 'पारिवारिक सम्बन्ध अनुरोध अस्वीकार गरिएको छ। (A family link request was declined)';
    case 'LINK_REQUEST_WITHDRAWN':
      return 'पारिवारिक सम्बन्ध अनुरोध फिर्ता लिइएको छ। (A family link request was withdrawn)';
    case 'LINK_REQUEST_EXPIRED':
      return '१४ दिन पूरा भएकाले पारिवारिक सम्बन्ध अनुरोधको म्याद सकिएको छ। (A family link request expired after 14 days)';
    case 'LINK_REQUEST_REVERTED':
      return 'पारिवारिक सम्बन्ध समीक्षामा फिर्ता गरिएको छ। (A family link was reverted after review)';
    default:
      return 'पारिवारिक सम्बन्ध अनुरोधमा अपडेट छ। (A family link request has an update)';
  }
}

export const FAMILY_ADD_MESSAGE =
  'नातेदार तपाईंको परिवारमा कसैलाई थप्न चाहनुहुन्छ। हेर्नुहोस्। (A relative wants to add someone to your family. Please check.)';
export const FAMILY_ADD_NOT_RIGHT_MESSAGE =
  'तपाईंको थप अहिले थपिएको छैन। अब परिवारको व्यवस्थापकले हेर्नुहुनेछ। (Your addition is not added yet. A family admin will look at it next.)';
export const FAMILY_ADD_CONFIRMED_MESSAGE = 'तपाईंको थप पुष्टि भयो। (Your addition was confirmed)';
export const FAMILY_ADD_NOT_CHECKED_MESSAGE =
  'तपाईंको अनुरोध हेर्न सक्ने कोही नभएकाले राखिएन। (Nobody could check your request, so it was not kept.)';
export const FAMILY_ADD_FOR_ADMIN_MESSAGE =
  'परिवारमा थप्ने एउटा अनुरोध व्यवस्थापकको जाँचको पर्खाइमा छ। (An addition is waiting for a family admin to check.)';

/** The inviter and the newcomer. The names are inside the app, never in the notice itself. */
export const RELATIVE_INVITE_MESSAGES: Record<string, string> = {
  RELATIVE_INVITE_TO_CONFIRM: 'तपाईंले पठाएको निम्तो कसैले खोल्नुभयो। कृपया हेर्नुहोस्। (Someone opened your invitation. Please check.)',
  RELATIVE_INVITE_REMINDER: 'निम्तो खोल्ने व्यक्तिले अझै तपाईंको जवाफ पर्खिरहनुभएको छ। कृपया हेर्नुहोस्। (Someone is still waiting for you to confirm your invitation. Please look.)',
  RELATIVE_INVITE_CONFIRMED: 'स्वागत छ! तपाईं परिवारमा जोडिनुभयो। (Welcome! You have joined your family.)',
  RELATIVE_INVITE_DECLINED: 'यो निम्तो पुष्टि भएन। आफ्नो नातेदारलाई सोध्नुहोस् र नयाँ निम्तो माग्नुहोस्। (This invitation was not confirmed. Please ask your relative, and ask for a new one.)',
};

/** Says what kind of message arrived, never what it says. */
export function chatNoticeMessage(newValue?: Record<string, unknown> | null): string {
  return newValue?.voice === true
    ? 'नयाँ आवाज सन्देश आएको छ। (You have a new voice message)'
    : 'नयाँ सन्देश आएको छ। (You have a new message)';
}

const RSVP_LABELS: Record<string, { ne: string; en: string }> = {
  GOING: { ne: 'जानेछु', en: 'Going' },
  MAYBE: { ne: 'सायद', en: 'Maybe' },
  DECLINED: { ne: 'जान सक्दिन', en: 'Can’t go' },
};

/**
 * Formats an organizer's in-app RSVP notice using the reader's language (one language per field).
 * Returns null whenever a visible name or known answer is unavailable, so callers keep the
 * generic notice text instead of showing "Unknown".
 */
export function formatRsvpNoticeTexts(
  member: MemberName | undefined,
  response: string | null | undefined,
): { message: string; messageNe: string; messageEn: string } | null {
  if (!member || !response) return null;
  const label = RSVP_LABELS[response];
  if (!label) return null;
  const clean = (v: string | null | undefined): string | null => {
    const t = v?.trim();
    return t ? t : null;
  };
  const nameNe = clean(member.nepali) ?? clean(member.name) ?? clean(member.english);
  const nameEn = clean(member.english) ?? clean(member.name) ?? clean(member.nepali);
  if (!nameNe || !nameEn) return null;
  const messageNe = `${nameNe}: ${label.ne}`;
  const messageEn = `${nameEn}: ${label.en}`;
  return { message: `${messageNe} (${messageEn})`, messageNe, messageEn };
}

/**
 * One line stands for a whole chat: how many messages wait, never what they say.
 * The sender or group name goes beside it as the subject.
 */
export function chatLineTexts(unread: number, voice: boolean): { message: string; messageNe: string; messageEn: string } {
  const digits = String(unread).replace(/\d/g, (d) => '०१२३४५६७८९'[Number(d)]);
  const messageNe = unread === 0 ? 'नयाँ सन्देश छैन' : unread === 1 && voice ? 'नयाँ आवाज सन्देश' : `${digits} नयाँ सन्देश`;
  const messageEn = unread === 0 ? 'No new messages' : unread === 1 ? (voice ? 'New voice message' : '1 new message') : `${unread} new messages`;
  return { message: `${messageNe} (${messageEn})`, messageNe, messageEn };
}

/**
 * "Suresh changed this event. Time: ..." The event's title is the subject beside it. Without a name the
 * reader may see, only what happened is said. Null keeps the stored line.
 */
export function eventNoticeTexts(
  action: string, member: MemberName | undefined, detail: { ne: string; en: string } | null | undefined,
): { ne: string; en: string } | null {
  const nameNe = member?.nepali ?? member?.name ?? member?.english;
  const nameEn = member?.english ?? member?.name ?? member?.nepali;
  const said = (by: { ne: string; en: string }, plain: { ne: string; en: string }) => nameNe && nameEn ? by : plain;
  if (action === 'CALENDAR_EVENT_UPDATED') {
    const what = said({ ne: `${nameNe}ले यो कार्यक्रम बदल्नुभयो।`, en: `${nameEn} changed this event.` },
      { ne: 'यो कार्यक्रम बदलियो।', en: 'This event was changed.' });
    return detail ? { ne: `${what.ne} ${detail.ne}`, en: `${what.en} ${detail.en}` } : what;
  }
  if (action === 'CALENDAR_EVENT_CREATED') return said(
    { ne: `${nameNe}ले यो कार्यक्रम थप्नुभयो।`, en: `${nameEn} added this event.` },
    { ne: 'नयाँ कार्यक्रम थपियो।', en: 'This event was added.' });
  if (action === 'CALENDAR_EVENT_CANCELLED') return detail ?? { ne: 'यो कार्यक्रम रद्द भयो।', en: 'This event was cancelled.' };
  if (action === 'CALENDAR_EVENT_PHOTOS_ADDED') return said(
    { ne: `${nameNe}ले नयाँ फोटो थप्नुभयो।`, en: `${nameEn} added new photos.` },
    { ne: 'नयाँ फोटो थपिए।', en: 'New photos were added.' });
  return null;
}

/** How many people answered a post; never who. */
export function postAnsweredTexts(people: number): { message: string; messageNe: string; messageEn: string } {
  const digits = String(people).replace(/\d/g, (d) => '०१२३४५६७८९'[Number(d)]);
  const messageNe = `${digits} जनाले तपाईंको पोस्टमा जवाफ दिनुभयो`;
  const messageEn = people === 1 ? '1 person answered your post' : `${people} people answered your post`;
  return { message: `${messageNe} (${messageEn})`, messageNe, messageEn };
}

/** Stored notices hold "Nepali (English)". Clients show one language, so both halves are also sent apart. */
export function inboxTexts(message: string): { messageNe: string; messageEn: string } {
  const match = /^([^()]*\p{Script=Devanagari}[^()]*?)\s*\(((?:(?!\p{Script=Devanagari})[^()])+)\)$/u.exec(message);
  return match ? { messageNe: match[1], messageEn: match[2] } : { messageNe: message, messageEn: message };
}

export type ReceiptAppState='foreground'|'background'|'opened';

export type DeliveryTarget = ({familyId?:string;familyName?:string|null;
  /** With `family` only: the branch to open. Beside `kind`, so that an older app still opens My family. */
  branch?: BranchTarget} & (
  | { kind: 'chat'; id: string }
  | { kind: 'event'; id: string }
  | { kind: 'remembrance'; id: string }
  | { kind: 'post'; id: string }
  | { kind: 'familyConnections' }
  /** One join through a shared ancestor, and the big family. */
  | { kind: 'familyJoin'; id: string }
  | { kind: 'familyGroup'; id: string }
  | { kind: 'myRequests' }
  | { kind: 'family' }
  /** "To review" on My family. An app that does not know the word opens the inbox. */
  | { kind: 'toReview' }
  | { kind: 'secondYes' }
  | { kind: 'waitingForPlace' }
  | { kind: 'inbox' }));

const UUID_PATTERN = /^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i;
const CALENDAR_NOTICE_ACTIONS = new Set([
  'CALENDAR_EVENT_CREATED',
  'CALENDAR_EVENT_UPDATED',
  'CALENDAR_EVENT_CANCELLED',
  'CALENDAR_EVENT_REMINDER_DUE',
  'CALENDAR_EVENT_RSVP_CHANGED',
  'CALENDAR_EVENT_DAY_REMINDER',
  'CALENDAR_EVENT_RSVP_REMINDER',
  'CALENDAR_EVENT_PHOTOS_ADDED',
]);

@Injectable()
export class NotificationInboxService {
  constructor(
    private readonly db: DatabaseService,
    @Optional() private readonly analytics?: AnalyticsService,
    @Optional() private readonly circles?: FamilyCirclesService,
    @Optional() @Inject(forwardRef(() => FamilyAddService)) private readonly familyAdd?: FamilyAddService,
  ) {}

  private classify(action: string, newValue?: Record<string, unknown> | null): { category: Category; destination: string; message: string } | null {
    if (action === 'NOTIFICATION_BROADCAST_CREATED') return {
      category: 'BROADCAST', destination: destinations.BROADCAST,
      message: 'प्रशासनिक सूचना उपलब्ध छ। (An official notice is available)',
    };
    if (action === 'COMMUNITY_POST_MODERATED') return {category:'WORKFLOW',destination:'/community',message:'समुदाय पोस्टको समीक्षा अपडेट उपलब्ध छ। (A community post review update is available)'};
    if (action === BIRTHDAY_ACTION) return { category: 'BIRTHDAY', destination: destinations.BIRTHDAY, message: BIRTHDAY_MESSAGE };
    if (isRemembranceAction(action)) return {
      category: 'REMEMBRANCE', destination: destinations.REMEMBRANCE,
      message: action === 'REMEMBRANCE_ASK'
        ? 'यो वर्ष श्राद्ध कहिले हो? पण्डितलाई सोधेर दिन लेख्नुहोस्। (When is the shraddha this year? Ask your pandit, then enter the day.)'
        : action === 'REMEMBRANCE_CHANGED' ? 'सम्झनाको दिनको विवरण बदलिएको छ। (The remembrance day has changed)'
        : REMEMBRANCE_MESSAGE,
    };
    if (action === 'CHAT_MESSAGE_CREATED') return {
      category: 'CHAT', destination: destinations.CHAT,
      message: chatNoticeMessage(newValue),
    };
    if (['CALENDAR_EVENT_CREATED','CALENDAR_EVENT_UPDATED','CALENDAR_EVENT_CANCELLED','CALENDAR_EVENT_REMINDER_DUE','CALENDAR_EVENT_RSVP_CHANGED','CALENDAR_EVENT_DAY_REMINDER','CALENDAR_EVENT_RSVP_REMINDER','CALENDAR_EVENT_PHOTOS_ADDED'].includes(action)) return {
      category: 'EVENT', destination: destinations.EVENT,
      message: action === 'CALENDAR_EVENT_CANCELLED' ? 'कार्यक्रम रद्द भएको छ। (An event was cancelled)'
        : action === 'CALENDAR_EVENT_DAY_REMINDER' && newValue?.reminderKind === 'EVENING_BEFORE'
          ? 'भोलि बिहान पारिवारिक कार्यक्रम छ। (Tomorrow morning: family ceremony)'
        : ['CALENDAR_EVENT_REMINDER_DUE','CALENDAR_EVENT_DAY_REMINDER'].includes(action) ? 'कार्यक्रमको सम्झना उपलब्ध छ। (An event reminder is available)'
        : action === 'CALENDAR_EVENT_RSVP_CHANGED' ? 'कार्यक्रममा आउनेबारेको जवाफ फेरिएको छ। (An event attendance response was updated)'
        : action === 'CALENDAR_EVENT_CREATED' ? 'नयाँ पारिवारिक कार्यक्रम थपिएको छ। (A new family event was added)'
        : action === 'CALENDAR_EVENT_RSVP_REMINDER' ? 'कार्यक्रमको जवाफ दिनुहोस्। (Please reply to a family event)'
        : action === 'CALENDAR_EVENT_PHOTOS_ADDED' ? 'कार्यक्रममा नयाँ फोटो थपिए। (New event photos were added)'
        : 'कार्यक्रममा केही फेरिएको छ। (An event update is available)',
    };
    if (['DISTANT_SECOND_YES_NEEDED', 'DISTANT_SECOND_YES_ANSWERED', 'UNPLACED_MEMBER_WAITING'].includes(action)) return {
      category: 'WORKFLOW', destination: '/distant-join', message: `${FAMILY_NOTICES[action].ne} (${FAMILY_NOTICES[action].en})`,
    };
    if (action.startsWith('FAMILY_CODE_JOIN_') && isFamilyNotice(action)) return {
      // The request itself is answered under "To review" on My family.
      category: 'WORKFLOW', destination: action === 'FAMILY_CODE_JOIN_WAITING' ? '/family' : '/family-code-join', message: `${FAMILY_NOTICES[action].ne} (${FAMILY_NOTICES[action].en})`,
    };
    if (isFamilyNotice(action)) return {
      category: 'WORKFLOW', destination: '/family', message: `${FAMILY_NOTICES[action].ne} (${FAMILY_NOTICES[action].en})`,
    };
    if (isSafetyNotice(action)) return {
      category: 'WORKFLOW', destination: '/link-requests', message: `${SAFETY_NOTICES[action].ne} (${SAFETY_NOTICES[action].en})`,
    };
    if (action === CLAIM_FOR_ADMIN) return {
      category: 'WORKFLOW', destination: '/change-requests',
      message: 'कोही परिवारमा जोडिन पर्खिरहनुभएको छ। व्यवस्थापकले हेर्नुपर्नेछ। (Someone is waiting to join the family. A family admin needs to check.)',
    };
    if (action.startsWith('CLAIM_') || claimDisputeNotice(action)) return {
      category: 'WORKFLOW', destination: '/claims',
      message: 'दाबी सम्बन्धी अपडेट छ। (A claim has an update)',
    };
    if (action === 'FAMILY_ADD_TO_CONFIRM') return {
      category: 'WORKFLOW', destination: '/link-requests', message: FAMILY_ADD_MESSAGE,
    };
    if (action === 'FAMILY_ADD_OBJECTED') return {
      category: 'WORKFLOW', destination: '/change-requests', message: FAMILY_ADD_NOT_RIGHT_MESSAGE,
    };
    if (action === 'CHANGE_REQUEST_CONFIRMED_BY_RELATIVE') return {
      category: 'WORKFLOW', destination: '/change-requests', message: FAMILY_ADD_CONFIRMED_MESSAGE,
    };
    if (action === ADDITION_FOR_BRANCH) return {
      category: 'WORKFLOW', destination: '/link-requests', message: FAMILY_ADD_MESSAGE,
    };
    if (action === ADDITION_NOT_CHECKED) return {
      category: 'WORKFLOW', destination: '/change-requests', message: FAMILY_ADD_NOT_CHECKED_MESSAGE,
    };
    if (action === ADDITION_FOR_ADMIN) return {
      category: 'WORKFLOW', destination: '/change-requests', message: FAMILY_ADD_FOR_ADMIN_MESSAGE,
    };
    if (action.startsWith('CHANGE_REQUEST_')) return {
      category: 'WORKFLOW', destination: '/change-requests',
      message: 'संशोधन अनुरोध अपडेट छ। (A change request has an update)',
    };
    if (RELATIVE_INVITE_MESSAGES[action]) return {
      category: 'WORKFLOW', destination: '/link-requests', message: RELATIVE_INVITE_MESSAGES[action],
    };
    if (action.startsWith('LINK_REQUEST_')) return {
      category: 'WORKFLOW', destination: '/link-requests',
      message: linkRequestInboxMessage(action),
    };
    return null; // Audit-only events must never create member notifications.
  }

  async record(outbox: {id: string; action: string; entity_id?: string; new_value?: Record<string, unknown> | null; family_id?: string; family_name?: string}, recipientId: string, prefs: any): Promise<void> {
    const kind = this.classify(outbox.action, outbox.new_value);
    if (!kind || prefs.in_app_enabled === false || !notificationCategoryEnabled(outbox.action, prefs)) return;
    const familyPrefix = familySqlScopeEnabled() && outbox.family_id && outbox.family_name?.trim() && !OWN_RESULT_NOTICES.includes(outbox.action)
      ? `${outbox.family_name.trim()}: `
      : '';
    // A message already read on screen before its notice arrived stays read.
    await this.db.query(`INSERT INTO notification_inbox
      (outbox_id,recipient_user_id,category,action,message,destination,chat_message_id,read_at${familySqlScopeEnabled() ? ',family_id' : ''})
      SELECT $1,u.id,$3,$4,$5,$6,$7,
        (SELECT now() FROM chat_messages m JOIN chat_participants p ON p.conversation_id=m.conversation_id AND p.user_id=u.id
          WHERE m.id=$7::uuid AND p.last_read_sequence>=m.sequence)${familySqlScopeEnabled() ? ',(SELECT family_id FROM audit_outbox WHERE id=$1)' : ''}
      FROM user_accounts u
      WHERE u.id=$2${familySqlScopeEnabled() && ['WORKFLOW','BROADCAST'].includes(kind.category) ? ` AND (${noticeFamilyAccessSql('u.id','(SELECT family_id FROM audit_outbox WHERE id=$1)')} OR ${ownJoinResultSql('u.id','$1')})` : ''} AND u.is_active=TRUE AND u.is_suspended=FALSE AND u.deleted_at IS NULL
      ON CONFLICT (outbox_id,recipient_user_id) DO NOTHING`,
      [outbox.id,recipientId,kind.category,outbox.action,`${familyPrefix}${kind.message}`,kind.destination,
        kind.category === 'CHAT' ? outbox.entity_id : null]);
  }

  // Chat notices are rechecked at read time, so leaving a group, a block,
  // or deleting a message revokes even a previously queued notice.
  // Likewise a line about answers goes when nobody is left to count.
  // And, as at sending time, nothing somebody did, hosts or wrote who is now behind a private branch's wall:
  // these lines carry names and titles without the account beside them.
  private visible(directIdsParameter: string, answeredParameter: string, hiddenParameter: string, heldParameter: string) {
    return notificationVisibleSql(directIdsParameter,answeredParameter,hiddenParameter,heldParameter);
  }

  async list(userId: string, limitRaw?: string, cursor?: string) {
    const number = limitRaw === undefined ? 30 : Number(limitRaw);
    if (!Number.isInteger(number) || number < 1 || number > 50) throw new BadRequestException('limit must be 1..50');
    let before: [string,string] | null = null;
    if (cursor !== undefined) {
      const parts = cursor.split('|');
      if (parts.length !== 2 || Number.isNaN(Date.parse(parts[0])) ||
        !/^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i.test(parts[1]))
        throw new BadRequestException('Invalid notification cursor');
      before = [new Date(parts[0]).toISOString(), parts[1]];
    }
    // The calendar notices are caught up before anything is listed or counted.
    const [directIds, answers, behind] = await Promise.all([eligibleDirectConversationIds(this.db,userId), postAnswers(this.db,this.circles,userId,'LINE'), this.behind(userId), syncLateClaimerCalendarInbox(this.db, userId)]);
    const answered = [...answers.keys()];
    const inFamily = (family: string) => `${family}=ANY(actor.families)`;
    const activeFamily = (family: string) => `${family}=ANY(actor.active_families)`;
    const familyScope = familySqlScopeEnabled();
    const listSql = `WITH actor AS MATERIALIZED (
        SELECT u.id,
          ARRAY(${accountFamiliesSql('$1::uuid')}) AS families,
          ${familyScope
            ? `ARRAY(SELECT fm.family_id FROM family_memberships fm WHERE fm.account_id=u.id AND fm.status='ACTIVE') AS active_families,
               ARRAY(SELECT fm.family_id FROM family_memberships fm WHERE fm.account_id=u.id AND fm.status='ACTIVE'
                     UNION SELECT waiting.family_id FROM (${liveFamilyCodeWaitingSql()}) live_wait
                       JOIN family_code_join_requests waiting ON waiting.id=live_wait.id) AS notice_families,`
            : `NULL::uuid[] AS active_families,
               NULL::uuid[] AS notice_families,`}
          EXISTS(SELECT 1 FROM user_roles role WHERE role.user_id=u.id AND role.role NOT IN ('GUEST','REGISTERED_USER')) AS has_member_role,
          EXISTS(SELECT 1 FROM family_branches WHERE status='ACTIVE' AND is_private) AS has_private_branch
        FROM user_accounts u
        WHERE u.id=$1 AND u.is_active=TRUE AND u.is_suspended=FALSE AND u.deleted_at IS NULL
      ),
      visible AS MATERIALIZED (
        SELECT n.id,n.outbox_id,${familyScope ? 'n.family_id,' : ''}n.category,n.action,n.message,n.destination,n.created_at,n.read_at,
          bcast.broadcast_id,
          bday.birthday_person_id,
          ev.calendar_event_id,
          ev.calendar_event_title,
          ev.rsvp_actor_id,
          ev.rsvp_response,
          ev.event_actor_id,
          modpost.subject AS mod_subject,
          m.conversation_id AS chat_conversation_id,
          m.sender_id AS chat_sender_id,
          COALESCE(m.conversation_id,n.id) AS line_key,
          (count(*) FILTER (WHERE n.read_at IS NULL) OVER (PARTITION BY COALESCE(m.conversation_id,n.id)))::int AS chat_unread,
          row_number() OVER (PARTITION BY COALESCE(m.conversation_id,n.id) ORDER BY n.created_at DESC,n.id DESC) AS line
        FROM actor
        JOIN notification_inbox n ON n.recipient_user_id=$1
        LEFT JOIN chat_messages m ON m.id = CASE WHEN n.category='CHAT' THEN n.chat_message_id END
        LEFT JOIN LATERAL (
          SELECT e.id AS calendar_event_id,
                 e.title AS calendar_event_title,
                 CASE WHEN n.action='CALENDAR_EVENT_RSVP_CHANGED' AND ${eventManageability('e', 'u', 'TRUE')} THEN o.actor_id END AS rsvp_actor_id,
                 CASE WHEN n.action='CALENDAR_EVENT_RSVP_CHANGED' AND ${eventManageability('e', 'u', 'TRUE')} THEN o.new_value->>'response' END AS rsvp_response,
                 o.actor_id AS event_actor_id
          FROM calendar_notification_recipients nr JOIN audit_outbox o ON o.id=nr.outbox_id
          JOIN calendar_events e ON e.id=nr.event_id JOIN user_accounts u ON u.id=nr.user_id
          WHERE n.category='EVENT' AND nr.outbox_id=n.outbox_id AND nr.user_id=n.recipient_user_id
            AND ${calendarNoticeEligibility('nr', 'o', 'e', 'u', {
              inFamily,
              hasPrivateBranch: 'actor.has_private_branch',
              actorActive: 'TRUE',
            })}
          LIMIT 1
        ) ev ON TRUE
        LEFT JOIN LATERAL (
          SELECT TRUE AS ok,
            CASE WHEN o.action='NOTIFICATION_BROADCAST_CREATED' AND o.entity_type='NOTIFICATION_BROADCAST' THEN b.id END AS broadcast_id
          FROM audit_outbox o JOIN notification_broadcasts b ON o.entity_id=b.id::text
          JOIN notification_broadcast_recipients r ON r.broadcast_id=b.id AND r.user_id=n.recipient_user_id
          JOIN user_accounts u ON u.id=r.user_id
          WHERE n.category='BROADCAST' AND o.id=n.outbox_id
            AND ${broadcastEligibility('b', 'u', {
              inFamily,
              actorActive: 'TRUE',
              hasMemberRole: 'actor.has_member_role',
            })}
          LIMIT 1
        ) bcast ON TRUE
        LEFT JOIN LATERAL (
          SELECT bo.person_id AS birthday_person_id
          FROM birthday_notification_recipients bnr JOIN birthday_occurrences bo ON bo.id=bnr.occurrence_id
          JOIN persons bp ON bp.id=bo.person_id
          WHERE n.category='BIRTHDAY' AND bnr.outbox_id=n.outbox_id AND bnr.user_id=n.recipient_user_id
            ${familyScope ? 'AND bp.family_id=ANY(actor.active_families)' : ''}
            AND bp.living_status='LIVING' AND bp.is_archived=FALSE AND bp.privacy_redacted_at IS NULL
            AND bp.death_date_ad IS NULL AND bp.death_date_bs IS NULL AND bp.death_year_bs IS NULL
            AND NOT EXISTS(SELECT 1 FROM chat_blocks bb JOIN user_accounts ba ON ${familyScope ? '(ba.person_id=bp.id OR EXISTS(SELECT 1 FROM family_memberships birthday_place WHERE birthday_place.account_id=ba.id AND birthday_place.person_id=bp.id))' : 'ba.person_id=bp.id'}
              WHERE (bb.blocker_id=n.recipient_user_id AND bb.blocked_id=ba.id) OR (bb.blocker_id=ba.id AND bb.blocked_id=n.recipient_user_id))
          LIMIT 1
        ) bday ON TRUE
        LEFT JOIN LATERAL (
          SELECT TRUE AS ok, p.title AS subject
          FROM audit_outbox o JOIN community_posts p ON p.id::text=o.entity_id
          JOIN user_accounts u ON u.id=n.recipient_user_id
          WHERE n.action='COMMUNITY_POST_MODERATED' AND o.id=n.outbox_id
            AND ${communityNoticeEligibility({
              inFamily,
              actorActive: 'TRUE',
            })}
          LIMIT 1
        ) modpost ON TRUE
        WHERE (n.category NOT IN ('WORKFLOW','BROADCAST') OR ${familyScope ? `n.family_id=ANY(actor.notice_families) OR ${ownJoinResultSql('actor.id','n.outbox_id')}` : 'TRUE'})
          ${selectedFamilySql() ? `AND (n.family_id IS NULL OR n.family_id=${selectedFamilySql()} OR ${ownJoinResultSql('actor.id','n.outbox_id')})` : ''}
          AND (n.category NOT IN ('BIRTHDAY','REMEMBRANCE') OR NOT (n.outbox_id=ANY($8::uuid[])))
          AND (cardinality($7::uuid[])=0 OR n.action IN (${Object.keys(FAMILY_NOTICES).map((action) => `'${action}'`).join(',')})
            OR NOT EXISTS(SELECT 1 FROM audit_outbox w WHERE w.id=n.outbox_id AND NOT ${ownRequestSql('actor.id','w.entity_id')} AND (w.actor_id=ANY(($7::uuid[])::text[])
              OR EXISTS(SELECT 1 FROM calendar_events we WHERE we.id::text=w.entity_id AND we.host_user_id=ANY($7::uuid[]))
              OR EXISTS(SELECT 1 FROM community_posts wp WHERE wp.id::text=w.entity_id AND wp.author_user_id=ANY($7::uuid[])))))
          AND (n.action <> '${POST_ANSWERED_ACTION}' OR n.outbox_id=ANY($6::uuid[]))
          AND (n.action <> 'COMMUNITY_POST_MODERATED' OR modpost.ok IS TRUE)
          AND (n.category <> 'REMEMBRANCE' OR ${remembranceNoticeStillValid('n.outbox_id', 'n.recipient_user_id', undefined, activeFamily)})
          AND (n.category <> 'BIRTHDAY' OR bday.birthday_person_id IS NOT NULL)
          AND (n.category <> 'EVENT' OR ev.calendar_event_id IS NOT NULL)
          AND (n.category <> 'BROADCAST' OR bcast.ok IS TRUE)
          AND (n.category <> 'CHAT' OR (
            m.id IS NOT NULL AND m.deleted_at IS NULL AND EXISTS (
              SELECT 1 FROM chat_participants p
              JOIN chat_conversations c ON c.id=m.conversation_id
              WHERE p.conversation_id=m.conversation_id
                AND p.user_id=n.recipient_user_id AND p.left_at IS NULL
                ${chatFamilySql('c','n.recipient_user_id').replace(/EXISTS \(SELECT 1 FROM family_memberships chat_place\s+WHERE chat_place\.account_id=n\.recipient_user_id AND chat_place\.family_id=c\.family_id AND chat_place\.status='ACTIVE'\)/, 'c.family_id=ANY(actor.active_families)')} AND m.sequence>p.history_from_sequence
                AND (c.conversation_type<>'DIRECT' OR c.id=ANY($5::uuid[]))
                AND EXISTS (SELECT 1 FROM user_roles r WHERE r.user_id=n.recipient_user_id
                  AND r.role NOT IN ('GUEST','REGISTERED_USER')
                  AND (c.branch_id IS NULL OR r.branch_id=c.branch_id OR r.role IN ('SUPER_ADMIN','CENTRAL_ADMIN')))
                AND NOT EXISTS (SELECT 1 FROM chat_blocks b WHERE
                  (b.blocker_id=n.recipient_user_id AND b.blocked_id=m.sender_id)
                  OR (b.blocker_id=m.sender_id AND b.blocked_id=n.recipient_user_id))
            )
          ))
      ),
      page AS (
        SELECT v.id,v.outbox_id,${familyScope ? `v.family_id,(SELECT COALESCE(f.name_english,f.name_nepali) FROM families f WHERE f.id=v.family_id) AS family_name,` : ''}
          v.category,v.action,v.message,v.destination,v.created_at,v.read_at,
          ${noticeBranchSql('v.action', 'v.outbox_id', '$1')} AS branch,${familyCommonAncestorEnabled() ? `
          CASE WHEN starts_with(v.action,'FAMILY_JOIN_') THEN (SELECT jo.entity_id FROM audit_outbox jo WHERE jo.id=v.outbox_id) END AS join_id,` : ''}
          v.broadcast_id,
          v.birthday_person_id,
          CASE WHEN v.category='REMEMBRANCE' THEN (SELECT sr.person_id FROM shraddha_notice_recipients sr
            WHERE sr.outbox_id=v.outbox_id AND sr.user_id=$1) END AS remembrance_person_id,
          v.calendar_event_id,
          v.rsvp_actor_id,
          v.rsvp_response,
          v.event_actor_id,
          CASE WHEN v.category='EVENT' THEN v.calendar_event_title
               WHEN v.action='COMMUNITY_POST_MODERATED' THEN v.mod_subject END AS subject,
          v.chat_conversation_id,v.chat_sender_id,v.chat_unread,
          (SELECT json_build_object('type',c.conversation_type,'title',c.title) FROM chat_conversations c
            WHERE c.id=v.chat_conversation_id) AS chat
        FROM visible v
        WHERE v.line=1 AND ($2::timestamptz IS NULL OR (v.created_at,v.id)<($2::timestamptz,$3::uuid))
        ORDER BY v.created_at DESC,v.id DESC LIMIT $4
      ),
      unread AS (
        SELECT count(DISTINCT line_key)::int AS count FROM visible WHERE read_at IS NULL
      )
      SELECT u.count AS unread_count, p.*,
        (SELECT json_agg(f) FROM (${personNoticeFactsSql(
          "SELECT v.outbox_id, $1::uuid AS account_id FROM visible v WHERE v.category IN ('BIRTHDAY','REMEMBRANCE')",
          personInFamiliesSql('(SELECT a.families FROM actor a)::uuid[]'))}) f) AS person_notices
      FROM unread u
      LEFT JOIN page p ON TRUE
      ORDER BY p.created_at DESC NULLS LAST, p.id DESC NULLS LAST`;
    const listParams = (held: string[]) => [userId, before?.[0] ?? null, before?.[1] ?? null, number + 1, directIds, answered, behind.accounts, held];
    let combined = await pureRequestRead(() => this.db.query(listSql, listParams([])));
    // Whom the reader may still be told of is asked on every list; only a notice that no longer holds costs a second read.
    const held = await heldForReader(this.circles, (combined.rows[0]?.person_notices ?? []) as PersonNoticeFact[], behind.persons);
    if (held.length) combined = await pureRequestRead(() => this.db.query(listSql, listParams(held)));
    const allPageRows = combined.rows.filter(r => r.id !== null && r.id !== undefined);
    const unreadCount = Number(combined.rows[0]?.unread_count ?? 0);
    const pageRows = allPageRows.slice(0, number);
    const rsvpActorIds = pageRows
      .filter(r => r.category==='EVENT' && r.action==='CALENDAR_EVENT_RSVP_CHANGED' && r.rsvp_actor_id && r.rsvp_response)
      .map(r => r.rsvp_actor_id as string);
    const actorIds = pageRows.filter(r => ['CALENDAR_EVENT_CREATED','CALENDAR_EVENT_UPDATED','CALENDAR_EVENT_PHOTOS_ADDED'].includes(r.action) && r.event_actor_id)
      .map(r => r.event_actor_id as string);
    const senderIds = pageRows.filter(r => r.chat?.type==='DIRECT').map(r => r.chat_sender_id as string);
    // All names have the same recipient/privacy rule. One bounded batch serves both uses.
    // Four detail tasks, with the names/revisions sharing one physical trip.
    let eventNames!: Awaited<ReturnType<typeof memberNames>>;
    let eventDetails!: Awaited<ReturnType<typeof eventNoticeDetails>>;
    let requests!: Awaited<ReturnType<typeof requestNotices>>;
    let joined!: Awaited<ReturnType<typeof relativeJoinedTexts>>;
    let asking!: Awaited<ReturnType<typeof askingNotices>>;
    const detailTasks: Array<() => Promise<void>> = [
      async () => {
        const result = await inboxEventDetails(this.db, [...rsvpActorIds, ...actorIds, ...senderIds], pageRows
          .filter(r => r.calendar_event_id && (r.action==='CALENDAR_EVENT_UPDATED' || r.action==='CALENDAR_EVENT_CANCELLED'))
          .map(r => ({id:r.id as string,eventId:r.calendar_event_id as string,action:r.action as string})), userId);
        eventNames = result.names;
        eventDetails = result.details;
      },
      async () => {
        requests = await requestNotices(this.db,
          pageRows.filter(r => /^(CHANGE_REQUEST|CLAIM)_/.test(r.action) || r.action==='FAMILY_ADD_OBJECTED').map(r => r.id as string), userId,
          async (personIds) => new Map([...await this.remembranceNames(userId, personIds, readerSight)].map(([id, n]) => [id, {ne:n.subjectNe,en:n.subjectEn}])));
      },
      async () => {
        joined = await relativeJoinedTexts(this.db, pageRows.filter(r => r.action==='RELATIVE_JOINED').map(r => r.id as string), userId, this.circles);
      },
      async () => {
        asking = await askingNotices(this.db, pageRows.filter(r => ASKING_ACTIONS.includes(r.action)).map(r => r.id as string), userId, this.familyAdd);
      },
    ];
    // Who the reader is and whom they may see is asked once for the whole page, and at the same time as
    // the details: it is a chain of four questions, and the database is far from the server.
    let sight: ReturnType<NotificationInboxService['readerSight']> | undefined;
    const readerSight = () => {
      if (!sight) { sight = this.readerSight(userId); sight.catch(() => undefined); }
      return sight;
    };
    if (pageRows.some(r => /^CHANGE_REQUEST_/.test(r.action) || r.action==='FAMILY_ADD_OBJECTED' || r.remembrance_person_id)) readerSight();
    let nextTask = 0;
    let taskFailed = false;
    const runDetailLane = async () => {
      while (!taskFailed && nextTask < detailTasks.length) {
        try { await detailTasks[nextTask++](); }
        catch (error) { taskFailed = true; throw error; }
      }
    };
    await Promise.all([runDetailLane(), runDetailLane()]);
    const senderNames = eventNames;
    // Request rendering discovers extra Person ids, so this read must follow it.
    // The reader's own requests already carry their names.
    const remembered = await this.remembranceNames(userId, [...pageRows.flatMap(r => r.remembrance_person_id ?? []),
      ...[...requests.values()].flatMap(r => r.personId && !r.own ? r.personId : [])], readerSight);
    const items = pageRows.map(r=>{
      // The group's title, or in a private chat the sender's name when it may be shown.
      const sender = r.chat?.type==='DIRECT' ? senderNames.get(r.chat_sender_id as string) : undefined;
      const subjectNe = r.chat ? (r.chat.type==='DIRECT' ? sender?.nepali ?? sender?.name : r.chat.title) : null;
      const subjectEn = r.chat ? (r.chat.type==='DIRECT' ? sender?.english ?? sender?.name : r.chat.title) : null;
      const chatTexts = r.chat ? chatLineTexts(r.chat_unread as number, String(r.message).includes('voice')) : null;
      const rsvpTexts = r.category==='EVENT' && r.action==='CALENDAR_EVENT_RSVP_CHANGED' && r.rsvp_actor_id
        ? formatRsvpNoticeTexts(eventNames.get(r.rsvp_actor_id as string), r.rsvp_response as string | null)
        : null;
      const join = joined.get(r.id as string);
      const detail = r.calendar_event_id ? eventNoticeTexts(r.action, eventNames.get(r.event_actor_id as string), eventDetails.get(r.id)) : null;
      const asked = requests.get(r.id as string);
      const about = asked?.personId && !asked.own ? remembered.get(asked.personId) : undefined;
      const answer = r.action === POST_ANSWERED_ACTION ? answers.get(r.outbox_id as string) : undefined;
      const ask = asking.get(r.id as string);
      const texts = (ask ? { message: `${ask.ne} (${ask.en})`, messageNe: ask.ne, messageEn: ask.en } : null)
        ?? chatTexts ?? rsvpTexts ?? (answer ? postAnsweredTexts(answer.userIds.length) : null)
        ?? (detail ? { message: `${detail.ne} (${detail.en})`, messageNe: detail.ne, messageEn: detail.en } : null)
        ?? (asked ? { message: `${asked.messageNe} (${asked.messageEn})`, messageNe: asked.messageNe, messageEn: asked.messageEn } : null)
        ?? (join ? { message: `${join.messageNe} (${join.messageEn})`, messageNe: join.messageNe, messageEn: join.messageEn } : null)
        ?? { message: r.message, ...inboxTexts(r.message) };
      return {id:r.id,category:r.category,action:r.action,...(familySqlScopeEnabled() && r.family_id && !OWN_RESULT_NOTICES.includes(r.action) ? {familyId:r.family_id,familyName:r.family_name} : {}),
        message:texts.message,messageNe:texts.messageNe,messageEn:texts.messageEn,
        ...(ask?.settled ? {settled:true} : {}),
        ...(r.join_id ? {joinId:r.join_id as string} : {}),
        ...(r.subject ? {subject:r.subject} : {}),...(answer ? {subject:answer.title,postId:answer.postId} : {}),destination:r.destination,createdAt:r.created_at,
        readAt:r.chat&&r.chat_unread>0 ? null : r.read_at,
        ...(r.chat ? {conversationId:r.chat_conversation_id,messageCount:r.chat_unread} : {}),
        ...(subjectEn ? {subject:subjectEn,subjectNe,subjectEn} : {}),
        ...(r.category==='BROADCAST'&&r.broadcast_id ? {broadcastId:r.broadcast_id} : {}),
        ...(r.category==='EVENT'&&r.calendar_event_id ? {calendarEventId:r.calendar_event_id} : {}),
        ...(join ? {personId:join.personId} : {}),
        // Asked again on every list: gone once the branch may no longer be opened.
        ...(r.branch ? {branch:r.branch as BranchTarget} : {}),
        // The deep link is rechecked on every list/open (NTF-04): the id disappears once access is gone.
        ...(r.category==='BIRTHDAY'&&r.birthday_person_id ? {personId:r.birthday_person_id} : {}),
        // Named only while this member still sees the person.
        ...(about?.subject ? {subject:about.subject,subjectNe:about.subjectNe,subjectEn:about.subjectEn} : {}),
        ...(remembered.get(r.remembrance_person_id) ?? {})};
    });
    const last = allPageRows[number-1];
    return {items,unreadCount,
      nextCursor:allPageRows.length>number ? `${new Date(last.created_at).toISOString()}|${last.id}` : null};
  }

  private async behind(userId: string) {
    return branchHidden(this.db, userId);
  }

  /** The reader's notices about a Person that they may no longer be told of. */
  private async held(userId: string, hiddenPersons: readonly string[]): Promise<string[]> {
    const facts = (await this.db.query<PersonNoticeFact>(personNoticeFactsSql(
      "SELECT outbox_id, recipient_user_id AS account_id FROM notification_inbox WHERE recipient_user_id=$1 AND category IN ('BIRTHDAY','REMEMBRANCE')",
      personInFamiliesSql(`ARRAY(${accountFamiliesSql('$1::uuid')})`)), [userId])).rows;
    return heldForReader(this.circles, facts, hiddenPersons);
  }

  /** The reader's own Person and everybody they may see now; null without a place in the tree. */
  private async readerSight(userId: string): Promise<{ seen: ReadonlySet<string> | ReadonlyMap<string, unknown>; hidden: ReadonlySet<string> } | null> {
    if (!this.circles) return null;
    const me = (await this.db.query<{ person_id: string | null }>(`SELECT ${accountPersonSql('u')} AS person_id FROM user_accounts u WHERE id=$1`, [userId])).rows[0]?.person_id;
    if (!me) return null;
    const [circles, behind] = await Promise.all([this.circles.forPerson(me, true), branchHidden(this.db, userId)]);
    return { seen: circles.seen, hidden: new Set(behind.persons) };
  }

  private async remembranceNames(userId: string, personIds: string[], sightOf = () => this.readerSight(userId)) {
    const found = new Map<string, { personId: string; subject?: string; subjectNe?: string; subjectEn?: string }>();
    if (!personIds.length) return found;
    const sight = await sightOf();
    if (!sight) return found;
    const { seen, hidden } = sight;
    const ids = [...new Set(personIds)].filter((id) => seen.has(id) && !hidden.has(id));
    if (!ids.length) return found;
    const names = (await this.db.query<{ person_id: string; language: string; full_name: string }>(
      'SELECT person_id,language,full_name FROM person_names WHERE person_id=ANY($1::uuid[]) ORDER BY person_id,is_primary DESC,id', [ids])).rows;
    for (const id of ids) {
      const of = (language?: string) => names.find((n) => n.person_id === id && (!language || n.language === language))?.full_name;
      found.set(id, { personId: id, subject: of(), subjectNe: of('ne') ?? of(), subjectEn: of('en') ?? of() });
    }
    return found;
  }

  private async answered(userId: string): Promise<string[]> {
    return [...(await postAnswers(this.db, this.circles, userId, 'LINE')).keys()];
  }

  async markRead(userId:string,id:string) {
    if (!/^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i.test(id)) throw new NotFoundException();
    const [directIds,answered,behind]=await Promise.all([eligibleDirectConversationIds(this.db,userId),this.answered(userId),this.behind(userId)]);
    const hidden=behind.accounts,held=await this.held(userId,behind.persons);
    const updated=await this.db.query(`WITH target AS (
      SELECT n.id,n.action,n.read_at AS prev_read_at FROM notification_inbox n
      WHERE n.id=$1 AND n.recipient_user_id=$2 AND ${this.visible('$3','$4','$5','$6')}
    )
    UPDATE notification_inbox n SET read_at=COALESCE(n.read_at,NOW())
      FROM target t WHERE n.id=t.id RETURNING n.id,n.read_at,t.action,t.prev_read_at`,[id,userId,directIds,answered,hidden,held]);
    if(!updated.rows.length)throw new NotFoundException();
    const row=updated.rows[0];
    // One line stands for the whole chat, so opening it reads all of that chat's notices.
    await this.db.query(`UPDATE notification_inbox n SET read_at=NOW()
      WHERE n.recipient_user_id=$2 AND n.read_at IS NULL AND n.category='CHAT' AND n.chat_message_id IN (
        SELECT s.id FROM notification_inbox x JOIN chat_messages t ON t.id=x.chat_message_id
        JOIN chat_messages s ON s.conversation_id=t.conversation_id
        WHERE x.id=$1 AND x.recipient_user_id=$2) AND ${this.visible('$3','$4','$5','$6')}`,[id,userId,directIds,answered,hidden,held]);
    if(row.prev_read_at===null){
      this.analytics?.record(AnalyticsEventName.PUSH_OPENED,userId,{kind:classifyPushKind(row.action)});
    }
    return {id:row.id,readAt:row.read_at};
  }

  async resolveDeliveryTarget(userId: string, deliveryId: string): Promise<DeliveryTarget> {
    return this.deliveryTarget(userId,deliveryId);
  }

  private async deliveryTarget(userId: string, deliveryId: string): Promise<DeliveryTarget> {
    if (!UUID_PATTERN.test(deliveryId)) throw new NotFoundException();
    const res = await this.db.query<{
      event_type: string;
      outbox_id: string | null;
      entity_id: string | null;
      family_id?:string|null;family_name?:string|null;
    }>(
      `SELECT d.event_type, d.outbox_id, o.entity_id${familySqlScopeEnabled() ? `,o.family_id,(SELECT COALESCE(f.name_english,f.name_nepali) FROM families f WHERE f.id=o.family_id) AS family_name` : ''}
       FROM notification_dispatches d
       JOIN user_accounts u ON u.id = d.recipient_user_id
       LEFT JOIN audit_outbox o ON o.id = d.outbox_id
       WHERE (d.id = $1 OR d.outbox_id = $1)
         AND d.recipient_user_id = $2
         AND d.channel = 'PUSH'${noticeSelectedSql('o.family_id', ownJoinResultSql('u.id','d.outbox_id'))}
         AND (${noticeFamilyAccessSql('u.id','o.family_id')} OR ${ownJoinResultSql('u.id','d.outbox_id')} OR (o.family_id IS NULL AND d.event_type='CHAT_MESSAGE_CREATED'))
         AND u.is_active = TRUE
         AND u.is_suspended = FALSE
         AND u.deleted_at IS NULL
       ORDER BY (d.id = $1) DESC
       LIMIT 1`,
      [deliveryId, userId],
    );
    const row = res.rows[0];
    if (!row) throw new NotFoundException();
    const action = row.event_type;
    const choose=async():Promise<DeliveryTarget>=>{
    if (action === 'CHAT_MESSAGE_CREATED' || action === 'CHAT_VOICE_MESSAGE') {
      if (!row.entity_id || !UUID_PATTERN.test(row.entity_id)) return { kind: 'inbox' };
      const chatRes = await this.db.query<{ conversation_id: string; conversation_type: string }>(
        `SELECT c.id AS conversation_id, c.conversation_type
         FROM chat_messages m
         JOIN chat_conversations c ON c.id = m.conversation_id
         JOIN chat_participants p ON p.conversation_id = c.id
           AND p.user_id = $2 AND p.left_at IS NULL
         WHERE m.id = $1${chatFamilySql('c','$2')}
           AND m.deleted_at IS NULL
           AND m.sequence > p.history_from_sequence
           AND EXISTS (SELECT 1 FROM user_roles r WHERE r.user_id = $2
             AND r.role NOT IN ('GUEST', 'REGISTERED_USER')
             AND (c.branch_id IS NULL OR r.branch_id = c.branch_id OR r.role IN ('SUPER_ADMIN', 'CENTRAL_ADMIN')))
           AND NOT EXISTS (SELECT 1 FROM chat_blocks b WHERE
             (b.blocker_id = $2 AND b.blocked_id = m.sender_id)
             OR (b.blocker_id = m.sender_id AND b.blocked_id = $2))
         LIMIT 1`,
        [row.entity_id, userId],
      );
      const chat = chatRes.rows[0];
      if (!chat) return { kind: 'inbox' };
      if (chat.conversation_type === 'DIRECT') {
        const eligibleIds = await eligibleDirectConversationIds(this.db, userId, [chat.conversation_id]);
        if (!eligibleIds.includes(chat.conversation_id)) return { kind: 'inbox' };
      }
      return { kind: 'chat', id: chat.conversation_id };
    }
    if (CALENDAR_NOTICE_ACTIONS.has(action)) {
      if (!row.outbox_id) return { kind: 'inbox' };
      const eventRes = await this.db.query<{ event_id: string }>(
        `SELECT e.id AS event_id
         FROM calendar_notification_recipients nr
         JOIN audit_outbox o ON o.id = nr.outbox_id
         JOIN calendar_events e ON e.id = nr.event_id
         JOIN user_accounts u ON u.id = nr.user_id
         WHERE nr.outbox_id = $1
           AND nr.user_id = $2
           AND ${calendarNoticeEligibility()}
         LIMIT 1`,
        [row.outbox_id, userId],
      );
      const event = eventRes.rows[0];
      return event ? { kind: 'event', id: event.event_id } : { kind: 'inbox' };
    }
    if (action === POST_COMMENTED_ACTION) {
      const line = row.outbox_id ? (await postAnswers(this.db, this.circles, userId, 'ALERT', row.outbox_id)).get(row.outbox_id) : undefined;
      return line ? { kind: 'post', id: line.postId } : { kind: 'inbox' };
    }
    if (isRemembranceAction(action)) {
      const person = await this.db.query<{ person_id: string }>(
        `SELECT person_id FROM shraddha_notice_recipients WHERE outbox_id=$1 AND user_id=$2 AND ${remembranceNoticeStillValid('$1', '$2')}`,
        [row.outbox_id, userId]);
      // The wall, the circle and the reader's age as they are at this tap.
      return person.rows[0] && (await personNoticeReaders(this.db, this.circles, row.outbox_id!, [userId])).length
        ? { kind: 'remembrance', id: person.rows[0].person_id } : { kind: 'inbox' };
    }
    // Taken back or answered meanwhile: the notice list says so, where the other page would be empty.
    if (row.outbox_id && ASKING_ACTIONS.includes(action) && await askingIsSettled(this.db, row.outbox_id, userId)) return { kind: 'inbox' };
    if (action.startsWith('LINK_REQUEST_') || action === 'FAMILY_ADD_TO_CONFIRM' || action === ADDITION_FOR_BRANCH || RELATIVE_INVITE_MESSAGES[action] || isSafetyNotice(action)) {
      return { kind: 'familyConnections' };
    }
    if (action === CLAIM_FOR_ADMIN || action === ADDITION_FOR_ADMIN) return { kind: 'toReview' };
    if (action === 'CHANGE_REQUEST_CONFIRMED_BY_RELATIVE' || action === 'FAMILY_ADD_OBJECTED' || action === ADDITION_NOT_CHECKED) return { kind: 'myRequests' };
    if (action === 'DISTANT_SECOND_YES_NEEDED') return { kind: 'secondYes' };
    if (action === 'UNPLACED_MEMBER_WAITING') return { kind: 'waitingForPlace' };
    // Their own refused or ended request: there is no page of that family to open.
    if (OWN_RESULT_NOTICES.includes(action)) return { kind: 'inbox' };
    if (isAncestorNotice(action)) {
      // The wall is asked again at the tap.
      if (!row.outbox_id || !(await ancestorNoticeReceivers(this.db, row.outbox_id, action, [userId])).length) return { kind: 'inbox' };
      if (action.startsWith('FAMILY_JOIN_')) return { kind: 'familyJoin', id: row.entity_id! };
      const proposal = (await this.db.query<{ group_id: string }>('SELECT group_id FROM family_group_change_proposals WHERE id::text=$1', [row.entity_id])).rows[0];
      return proposal ? { kind: 'familyGroup', id: proposal.group_id } : { kind: 'inbox' };
    }
    if (isFamilyNotice(action)) {
      const branch = row.outbox_id && familyBranchesEnabled() && action.startsWith('FAMILY_BRANCH_')
        ? (await this.db.query<{ branch: BranchTarget | null }>(
          `SELECT ${noticeBranchSql('$3::text', '$1::uuid', '$2::uuid')} AS branch`, [row.outbox_id, userId, action])).rows[0]?.branch
        : null;
      return branch ? { kind: 'family', branch } : { kind: 'family' };
    }
    return { kind: 'inbox' };
    };
    const target=await choose();
    return familySqlScopeEnabled() && row.family_id && !OWN_RESULT_NOTICES.includes(action) ? {...target,familyId:row.family_id,familyName:row.family_name} : target;
  }

  async recordDeviceReceipt(userId:string,intentId:string,appState?:ReceiptAppState) {
    if (!/^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i.test(intentId)) throw new NotFoundException();
    const updated=await this.db.query(`WITH target AS (
      SELECT id,event_type,dispatched_at,created_at,device_received_at
      FROM notification_dispatches
      WHERE (id=$1 OR outbox_id=$1) AND recipient_user_id=$2 AND channel='PUSH'
        ${familySqlScopeEnabled() ? `AND (EXISTS(SELECT 1 FROM audit_outbox source WHERE source.id=notification_dispatches.outbox_id AND source.family_id=${selectedFamilySql()})
          OR ${ownJoinResultSql('$2::uuid', 'notification_dispatches.outbox_id')})` : ''}
      ORDER BY (id=$1) DESC LIMIT 1 FOR UPDATE
    ), saved AS (
      UPDATE notification_dispatches d
      SET device_received_at=COALESCE(d.device_received_at,NOW()),
        device_app_state=CASE WHEN d.device_app_state IS NULL OR ($3::text='opened' AND d.device_app_state<>'opened') THEN COALESCE($3::text,d.device_app_state) ELSE d.device_app_state END,
        device_opened_at=CASE WHEN $3::text='opened' THEN COALESCE(d.device_opened_at,NOW()) ELSE d.device_opened_at END
      FROM target t WHERE d.id=t.id
      RETURNING d.id,d.device_received_at,d.device_opened_at,t.device_received_at AS prev_device_received_at,
        t.event_type,t.dispatched_at,t.created_at
    ) SELECT * FROM saved`,[intentId,userId,appState??null]);
    if(!updated.rows.length)throw new NotFoundException();
    const row=updated.rows[0];
    if(row.prev_device_received_at===null){
      this.analytics?.record(AnalyticsEventName.PUSH_RECEIVED,userId,{
        kind:classifyPushKind(row.event_type),
        lag_bucket:lagBucket(row.dispatched_at??row.created_at,row.device_received_at),
      });
    }
    return {id:row.id,receivedAt:row.device_received_at,openedAt:row.device_opened_at};
  }

  async markUnread(userId:string,id:string) {
    if (!/^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i.test(id)) throw new NotFoundException();
    const [directIds,answered,behind]=await Promise.all([eligibleDirectConversationIds(this.db,userId),this.answered(userId),this.behind(userId)]);
    const hidden=behind.accounts,held=await this.held(userId,behind.persons);
    const updated=await this.db.query(`UPDATE notification_inbox n SET read_at=NULL
      WHERE n.id=$1 AND n.recipient_user_id=$2 AND ${this.visible('$3','$4','$5','$6')} RETURNING n.id`,[id,userId,directIds,answered,hidden,held]);
    if(!updated.rows.length)throw new NotFoundException();
    return {id:updated.rows[0].id,readAt:null};
  }

  async markAllRead(userId:string) {
    await syncLateClaimerCalendarInbox(this.db, userId);
    const [directIds,answered,behind]=await Promise.all([eligibleDirectConversationIds(this.db,userId),this.answered(userId),this.behind(userId)]);
    const hidden=behind.accounts,held=await this.held(userId,behind.persons);
    const result=await this.db.query(`UPDATE notification_inbox n SET read_at=NOW()
      WHERE n.recipient_user_id=$1 AND n.read_at IS NULL AND ${this.visible('$2','$3','$4','$5')}`,[userId,directIds,answered,hidden,held]);
    return {updated:result.rowCount};
  }

  async preferences(userId:string) {
    const rows=await this.db.query(`SELECT in_app_enabled,workflow_enabled,chat_enabled,family_events_enabled,birthdays_enabled,post_answers_enabled,
      quiet_hours_use_device_tz,quiet_hours_timezone
      FROM notification_preferences WHERE user_id=$1`,[userId]);
    const p=rows.rows[0];return {inAppEnabled:p?.in_app_enabled??true,workflowEnabled:p?.workflow_enabled??true,
      chatEnabled:p?.chat_enabled??true,familyEventsEnabled:p?.family_events_enabled??true,
      birthdaysEnabled:p?.birthdays_enabled??true,postAnswersEnabled:p?.post_answers_enabled??true,
      quietHoursUseDeviceTz:p?.quiet_hours_use_device_tz??false,quietHoursTimezone:p?.quiet_hours_timezone??null};
  }

  async updatePreferences(userId:string,body:Record<string,unknown>) {
    const boolKeys:Preference[]=['inAppEnabled','workflowEnabled','chatEnabled','familyEventsEnabled'];
    const allowed=[...boolKeys,'birthdaysEnabled','postAnswersEnabled','quietHoursUseDeviceTz','quietHoursTimezone'];
    if(!body || Array.isArray(body) || typeof body!=='object' || !Object.keys(body).length ||
      Object.keys(body).some(key=>!allowed.includes(key)))
      throw new BadRequestException('Expected valid notification preferences');
    for (const key of [...boolKeys,'birthdaysEnabled','postAnswersEnabled','quietHoursUseDeviceTz']) {
      if (key in body && typeof body[key] !== 'boolean') {
        throw new BadRequestException('Expected one or more boolean notification preferences');
      }
    }
    let hasTz = false;
    let tz: string | null = null;
    if ('quietHoursTimezone' in body) {
      hasTz = true;
      if (body.quietHoursTimezone !== null) {
        if (typeof body.quietHoursTimezone !== 'string' || body.quietHoursTimezone.trim() === '') {
          throw new BadRequestException('Unsupported viewer time zone. Use an IANA zone such as Europe/London');
        }
        tz = validateViewerTimeZone(body.quietHoursTimezone) ?? null;
      }
    }
    await this.db.query(`INSERT INTO notification_preferences(user_id) VALUES($1) ON CONFLICT(user_id) DO NOTHING`,[userId]);
    await this.db.query(`UPDATE notification_preferences SET
      in_app_enabled=COALESCE($2::boolean,in_app_enabled),
      workflow_enabled=COALESCE($3::boolean,workflow_enabled),
      chat_enabled=COALESCE($4::boolean,chat_enabled),
      family_events_enabled=COALESCE($5::boolean,family_events_enabled),
      quiet_hours_use_device_tz=COALESCE($6::boolean,quiet_hours_use_device_tz),
      quiet_hours_timezone=CASE WHEN $7::boolean THEN $8::varchar ELSE quiet_hours_timezone END,
      birthdays_enabled=COALESCE($9::boolean,birthdays_enabled),
      post_answers_enabled=COALESCE($10::boolean,post_answers_enabled),
      updated_at=NOW()
      WHERE user_id=$1`,[userId,...boolKeys.map(k=>body[k]??null),body.quietHoursUseDeviceTz??null,hasTz,tz,body.birthdaysEnabled??null,body.postAnswersEnabled??null]);
    return this.preferences(userId);
  }
}

export function notificationVisibleSql(directIdsParameter: string, answeredParameter: string, hiddenParameter: string, heldParameter?: string) { return `((n.category NOT IN ('WORKFLOW','BROADCAST') OR ${noticeFamilyAccessSql('n.recipient_user_id','n.family_id')} OR ${ownJoinResultSql('n.recipient_user_id','n.outbox_id')}) AND ${selectedFamilySql() ? `(n.family_id IS NULL OR n.family_id=${selectedFamilySql()} OR ${ownJoinResultSql('n.recipient_user_id','n.outbox_id')}) AND` : ''}
    ${heldParameter ? `(n.category NOT IN ('BIRTHDAY','REMEMBRANCE') OR NOT (n.outbox_id=ANY(${heldParameter}::uuid[]))) AND` : ''}
    (cardinality(${hiddenParameter}::uuid[])=0 OR n.action IN (${Object.keys(FAMILY_NOTICES).map((action) => `'${action}'`).join(',')})
      OR NOT EXISTS(SELECT 1 FROM audit_outbox w WHERE w.id=n.outbox_id AND NOT ${ownRequestSql('n.recipient_user_id','w.entity_id')} AND (w.actor_id=ANY((${hiddenParameter}::uuid[])::text[])
        OR EXISTS(SELECT 1 FROM calendar_events we WHERE we.id::text=w.entity_id AND we.host_user_id=ANY(${hiddenParameter}::uuid[]))
        OR EXISTS(SELECT 1 FROM community_posts wp WHERE wp.id::text=w.entity_id AND wp.author_user_id=ANY(${hiddenParameter}::uuid[]))))) AND
    (n.action <> '${POST_ANSWERED_ACTION}' OR n.outbox_id=ANY(${answeredParameter}::uuid[])) AND
    (n.action <> 'COMMUNITY_POST_MODERATED' OR EXISTS(SELECT 1 FROM audit_outbox o
      JOIN community_posts p ON p.id::text=o.entity_id JOIN user_accounts u ON u.id=n.recipient_user_id
      WHERE o.id=n.outbox_id AND ${communityNoticeEligibility()})) AND
    (n.category <> 'REMEMBRANCE' OR ${remembranceNoticeStillValid('n.outbox_id', 'n.recipient_user_id')}) AND
    (n.category <> 'BIRTHDAY' OR ${birthdayNoticeStillValid('n.outbox_id', 'n.recipient_user_id')}) AND
    (n.category <> 'EVENT' OR EXISTS(
      SELECT 1 FROM calendar_notification_recipients nr JOIN audit_outbox o ON o.id=nr.outbox_id
      JOIN calendar_events e ON e.id=nr.event_id JOIN user_accounts u ON u.id=nr.user_id
      WHERE nr.outbox_id=n.outbox_id AND nr.user_id=n.recipient_user_id AND ${calendarNoticeEligibility()}
    )) AND (n.category <> 'BROADCAST' OR EXISTS (
      SELECT 1 FROM audit_outbox o JOIN notification_broadcasts b ON o.entity_id=b.id::text
      JOIN notification_broadcast_recipients r ON r.broadcast_id=b.id AND r.user_id=n.recipient_user_id
      JOIN user_accounts u ON u.id=r.user_id
      WHERE o.id=n.outbox_id AND ${broadcastEligibility()}
    )) AND (n.category <> 'CHAT' OR EXISTS (
      SELECT 1 FROM chat_messages m
      JOIN chat_participants p ON p.conversation_id=m.conversation_id
        AND p.user_id=n.recipient_user_id AND p.left_at IS NULL
      JOIN chat_conversations c ON c.id=m.conversation_id
      WHERE m.id=n.chat_message_id${chatFamilySql('c','n.recipient_user_id')} AND m.deleted_at IS NULL AND m.sequence>p.history_from_sequence
        AND (c.conversation_type<>'DIRECT' OR c.id=ANY(${directIdsParameter}::uuid[]))
        AND EXISTS (SELECT 1 FROM user_roles r WHERE r.user_id=n.recipient_user_id
          AND r.role NOT IN ('GUEST','REGISTERED_USER')
          AND (c.branch_id IS NULL OR r.branch_id=c.branch_id OR r.role IN ('SUPER_ADMIN','CENTRAL_ADMIN')))
        AND NOT EXISTS (SELECT 1 FROM chat_blocks b WHERE
          (b.blocker_id=n.recipient_user_id AND b.blocked_id=m.sender_id)
          OR (b.blocker_id=m.sender_id AND b.blocked_id=n.recipient_user_id))
    )))`; }
