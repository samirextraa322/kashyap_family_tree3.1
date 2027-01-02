import type { CalendarEventDetailDto } from '@kashyap/contracts';
import { contentAlreadyRemoved } from '../../common/errors/content-removed';
import { runFamilyRequest, familySqlScopeEnabled, accountPersonSql, selectedFamilySql, selectedContentFamilySql, requestPlace } from '../../common/family/request-place';
import { lockContentActor } from '../../common/family/content-actor';
import { chatFamilySql, chatSourceColumnsSql, chatSourceValuesSql } from './chat-family';
import { branchHidden } from '../../database/repositories/branch-wall';
import { withoutBranchHidden } from '../auth';
import { administeredFamilies } from '../../common/authority/may-administer';
import { mayModerateMessageSql, chatMessageHiddenByBranchSql } from '../../database/repositories/families';
import { sharesFamilySql, noSharedFamilySql } from '../../database/repositories/families';
import { assertReportQuota } from '../../common/abuse/report-quota';
import { ChatMediaService } from './chat-media.service';
import { Injectable, Optional, NotFoundException, BadRequestException, ForbiddenException, ConflictException } from '@nestjs/common';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { PrivacyEngineService } from '../genealogy/privacy/privacy-engine.service';
import { PoolClient } from 'pg';
import { GenealogyService } from '../genealogy/genealogy.service';
import { PersonPhotoService, type ViewerContext } from '../genealogy';
import { AuthenticatedUser } from '../auth';
import { HIDDEN_NAME, memberNames, type MemberName } from '../../common/names/member-names';
import { isLivingMinor, type MinorFacts } from '../../common/privacy/known-minor';
import { allowedFields, textField, uuid } from '../../common/validation/request-fields';
import { branchAccess, canModerate, globalAdmin, member } from '../auth';
import { directParticipantsEligible, eligibleDirectConversationIds } from './direct-chat-safety';
import { eventManageability, eventViewableOrSuperAdmin, eventVisibility, loadReaderDays, withDays } from '../calendar';
import { eventDaysEnabled } from '../../platform/config/event-days';
import { ChatMessageRecord, ChatQuestionCard, ChatQuestionContext, renderEventCard, VisibleEventCardRow } from './chat-event-card';
import {
  CHAT_SEARCH_PAGE_SIZE,
  ChatMuteState,
  ChatSearchResponse,
  ChatSearchResultItem,
  escapeLikePattern,
  formatMuteState,
  parseChatSearchPage,
  parseChatSearchQuery,
  parseMuteDuration,
  renderReplyQuote,
  ReplyQuoteRow,
} from './chat-everyday';
import { DerivedEventMemberRow, EventGroupResponse, formatEventGroupTitle, selectEligibleEventMemberIds } from './chat-event-group';
import { ChatEvents, ChatSignalKind } from './chat-events';
import { AccountRateLimiterService, AccountRateLimitException } from '../../redis/redis.module';
import { AnalyticsEventName, LivingStatus, Role } from '@kashyap/contracts';
import { AnalyticsService } from '../analytics';

/** Who a private chat is with; null names when that member's name may not be shown. */
function partnerFields(names: ReadonlyMap<string, MemberName>, accountId?: string) {
 const { name, nepali, english } = names.get(accountId ?? '') ?? HIDDEN_NAME;
 return { partnerName: name, partnerNameNepali: nepali, partnerNameEnglish: english };
}

/** Who wrote a message, under the same rule as chat titles; null names mean the app shows a neutral label. */
function senderFields(names: ReadonlyMap<string, MemberName>, accountId: string) {
 const { name, nepali, english } = names.get(accountId) ?? HIDDEN_NAME;
 return { senderName: name, senderNameNepali: nepali, senderNameEnglish: english };
}

@Injectable()
export class ChatService {
 constructor(private readonly db:DatabaseService,private readonly audit:AuditOutboxRepository,private readonly genealogy:GenealogyService,private readonly privacy:PrivacyEngineService,
  private readonly media: ChatMediaService = new ChatMediaService(),@Optional() private readonly events?:ChatEvents,@Optional() private readonly analytics?:AnalyticsService,@Optional() private readonly photos?:PersonPhotoService,
  @Optional() private readonly rateLimiter?:AccountRateLimiterService) {}

 /** Shared calm chat-message limit check (call before opening a write transaction). */
 async consumeMessageLimit(accountId:string):Promise<void>{
  await this.rateLimiter?.consume('chatMessages',accountId);
 }

 /** Run a transaction, then publish a change signal once it has committed (E0-5). Never publishes on rollback. */
 private async tx<T>(id:string,kind:ChatSignalKind,fn:(client:PoolClient)=>Promise<T>):Promise<T>{
  const result=await this.db.transaction(fn);await this.events?.publish(id,kind);return result;
 }
 /** For callers that own the transaction that contained {@link send}: call after their commit. */
 async announce(id:string,kind:ChatSignalKind,seq?:number){await this.events?.publish(id,kind,seq);}

 private async participantAccess(id:string,user:AuthenticatedUser,client?:PoolClient) {
  member(user);uuid(id);
  if(client && requestPlace()?.personalConversationId!==id)await lockContentActor(client);
  const result=await this.db.query(`SELECT c.* FROM chat_conversations c JOIN chat_participants p ON p.conversation_id=c.id
   WHERE c.id=$1 AND p.user_id=$2 AND p.left_at IS NULL AND p.removed_at IS NULL${chatFamilySql('c','$2')}
   AND EXISTS(SELECT 1 FROM user_accounts u WHERE u.id=p.user_id AND u.is_active=TRUE AND u.is_suspended=FALSE AND u.deleted_at IS NULL)
   AND EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=p.user_id AND r.role NOT IN ('GUEST','REGISTERED_USER')
     AND (c.branch_id IS NULL OR r.branch_id=c.branch_id OR r.role IN ('SUPER_ADMIN','CENTRAL_ADMIN'))) `+(client?' FOR UPDATE OF c':''),[id,user.id],client);
  const row=result.rows[0];if(!row)throw new NotFoundException('Conversation not found');
  branchAccess(user,row.branch_id);
  return row;
 }
 async access(id:string,user:AuthenticatedUser,client?:PoolClient) {
  const row=await this.participantAccess(id,user,client);
  if(row.conversation_type==='DIRECT'&&!await directParticipantsEligible(this.db,id,client))throw new ForbiddenException('Direct conversation is unavailable');
  return row;
 }
 // Call cleanup may need to disconnect an ineligible counterpart. This still
 // requires a current eligible caller and holds the normal conversation lock;
 // callers must recheck direct eligibility before exposing any call state.
 async lockForCallReconciliation(id:string,user:AuthenticatedUser,client:PoolClient) {
  return this.participantAccess(id,user,client);
 }
 async list(user:AuthenticatedUser) {
  member(user);
  const rows=(await this.db.query(`SELECT c.id,c.title,c.conversation_type AS type,c.branch_id AS "branchId",c.event_id AS "eventId",c.updated_at AS "updatedAt",c.version,p.group_role AS "myRole",c.description,
   p.left_at IS NULL AND p.id IS NOT NULL AS "isParticipant",
   coalesce(p.last_read_sequence,0)::float8 AS "lastReadSequence",
   coalesce(p.muted_forever,false) AS "mutedForever",
   CASE WHEN coalesce(p.muted_forever,false)=false AND p.muted_until>clock_timestamp() THEN p.muted_until ELSE NULL END AS "mutedUntil",
   (coalesce(p.muted_forever,false)=true OR (p.muted_until IS NOT NULL AND p.muted_until>clock_timestamp())) AS "isMuted",
   (SELECT count(*)::int FROM chat_messages m WHERE m.conversation_id=c.id AND m.deleted_at IS NULL AND m.sender_id<>$1 AND m.sequence>greatest(coalesce(p.last_read_sequence,0),coalesce(p.history_from_sequence,0))) AS "unreadCount",
   CASE WHEN p.left_at IS NULL AND p.id IS NOT NULL AND p.removed_at IS NULL THEN coalesce((SELECT EXISTS(SELECT 1 FROM chat_message_attachments l JOIN media_assets a ON a.id=l.asset_id WHERE l.message_id=m.id AND a.mime_type='audio/mp4' AND a.retention_status='ACTIVE' AND a.quarantine_status='CLEAN')
     FROM chat_messages m WHERE m.conversation_id=c.id AND m.deleted_at IS NULL AND m.sequence>coalesce(p.history_from_sequence,0) ORDER BY m.sequence DESC LIMIT 1),false) ELSE false END AS "lastMessageIsVoice",
   CASE WHEN p.left_at IS NULL AND p.id IS NOT NULL AND p.removed_at IS NULL THEN (SELECT json_build_object('text',left(m.message_text,160),'createdAt',m.created_at,'senderUserId',m.sender_id,
      'kind',CASE WHEN m.event_id IS NOT NULL THEN 'EVENT' ELSE coalesce((SELECT CASE WHEN a.mime_type='audio/mp4' THEN 'VOICE' WHEN a.mime_type LIKE 'image/%' THEN 'PHOTO' ELSE 'FILE' END
        FROM chat_message_attachments l JOIN media_assets a ON a.id=l.asset_id WHERE l.message_id=m.id AND a.retention_status='ACTIVE' AND a.quarantine_status='CLEAN' LIMIT 1),'TEXT') END)
     FROM chat_messages m WHERE m.conversation_id=c.id AND m.deleted_at IS NULL AND m.sequence>coalesce(p.history_from_sequence,0) ORDER BY m.sequence DESC LIMIT 1) ELSE NULL END AS "_last",
   c.conversation_type='DIRECT' AND EXISTS(SELECT 1 FROM chat_blocks b JOIN chat_participants other ON other.conversation_id=c.id AND other.user_id=b.blocked_id WHERE b.blocker_id=$1) AS "blockedByMe"
   FROM chat_conversations c LEFT JOIN chat_participants p ON p.conversation_id=c.id AND p.user_id=$1
   WHERE p.conversation_deleted_at IS NULL AND (p.id IS NOT NULL AND p.left_at IS NULL AND p.removed_at IS NULL OR c.conversation_type='FAMILY_BRANCH' AND c.branch_id=ANY($2::uuid[]) AND p.removed_at IS NULL)
     ${chatFamilySql('c','$1')} AND ($3 OR c.branch_id IS NULL OR c.branch_id=ANY($2::uuid[])) ORDER BY c.updated_at DESC,c.id LIMIT 100`,[user.id,user.branchIds,globalAdmin(user)])).rows;
  const directIds=rows.filter(row=>row.type==='DIRECT').map(row=>row.id);
  // Both reads are about the same chats, so they start together; only eligible chats are kept.
  const [eligible,others]=await Promise.all([eligibleDirectConversationIds(this.db,user.id,directIds),
   this.db.query<{conversation_id:string;user_id:string}>('SELECT conversation_id,user_id FROM chat_participants WHERE conversation_id=ANY($1::uuid[]) AND user_id<>$2',[directIds,user.id])]);
  const eligibleDirectIds=new Set(eligible);
  const allowed=rows.filter(row=>row.type!=='DIRECT'||eligibleDirectIds.has(row.id));
  const partners=new Map(others.rows.filter(row=>eligibleDirectIds.has(row.conversation_id)).map(row=>[row.conversation_id,row.user_id]));
  const [names,photos]=await Promise.all([
   memberNames(this.db,[...new Set([...partners.values(),...allowed.map(row=>row._last?.senderUserId).filter((id):id is string=>typeof id==='string')])],user.id),
   this.photos?.memberPhotos(partners.values(),user)]);
  // What the member would see on opening the chat, so the list says who wrote what last.
  const visible=allowed.map(({_last,...row})=>_last?{...row,lastMessage:{..._last,isMine:_last.senderUserId===user.id,...senderFields(names,_last.senderUserId)}}:row);
  return visible.map(row=>{
   if(row.type!=='DIRECT')return row;
   const partner=partners.get(row.id),partnerPhoto=photos?.get(partner??'');
   return {...row,...partnerFields(names,partner),...(partnerPhoto?{partnerPhoto}:{})};
  });
 }
 async create(user:AuthenticatedUser,body:any) {
  allowedFields(body,['type','personId','branchId','title','description','memberPersonIds']);member(user);
  if(body.type==='GROUP')return this.createGroup(user,body);
  if(body.memberPersonIds!==undefined||body.description!==undefined)throw new BadRequestException('Private group fields require GROUP');
  if(body.type==='DIRECT'){
   if(body.branchId||body.title)throw new BadRequestException('Direct chat title and participants are derived from profiles');
   const person=await this.genealogy.getOpenPerson(uuid(body.personId,'person'),this.viewer(user));
   const target=(await this.db.query(`SELECT p.*,u.id AS account_id FROM user_accounts u JOIN persons p ON ${requestPlace() ? 'p.claimed_user_id=u.id AND p.is_claimed' : 'p.id=u.person_id'} WHERE p.id=$1 AND u.is_active=true AND u.is_suspended=false AND u.deleted_at IS NULL AND EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=u.id AND r.role NOT IN ('GUEST','REGISTERED_USER'))`,[person.id])).rows[0];
   if(!target||target.account_id===user.id||this.privacy.isMinorOrUncertainAge(target))throw new BadRequestException('This profile is unavailable for direct chat');
   return this.db.transaction(client => this.openDirectConversation(user.id, target.account_id, client));
  }
  if(body.type!=='FAMILY_BRANCH'||body.personId)throw new BadRequestException('Choose DIRECT or FAMILY_BRANCH');
  const branch=uuid(body.branchId,'branch');branchAccess(user,branch);
  if(!canModerate(user,branch))throw new ForbiddenException('Branch administrator authority required');
  const title=textField(body.title,'Title',150);
  const work = async () => {
  return this.db.transaction(async client=>{
   await lockContentActor(client);
   const row=(await client.query(`INSERT INTO chat_conversations(conversation_type,branch_id,is_group,created_by,title${chatSourceColumnsSql()})
    VALUES('FAMILY_BRANCH',$1,true,$2,$3${chatSourceValuesSql()}) ON CONFLICT(branch_id) WHERE conversation_type='FAMILY_BRANCH' DO UPDATE SET updated_at=chat_conversations.updated_at RETURNING *`,[branch,user.id,title])).rows[0];
   const previous=(await client.query('SELECT removed_at,left_at FROM chat_participants WHERE conversation_id=$1 AND user_id=$2',[row.id,user.id])).rows[0];
   if(previous?.removed_at)throw new ForbiddenException('Group administrator must restore removed membership');
   await client.query(`INSERT INTO chat_participants(conversation_id,user_id) VALUES($1,$2)
    ON CONFLICT(conversation_id,user_id) DO UPDATE SET left_at=NULL`,[row.id,user.id]);
   if(row.created_by===user.id)await client.query(`UPDATE chat_participants SET group_role='OWNER' WHERE conversation_id=$1 AND user_id=$2
    AND NOT EXISTS(SELECT 1 FROM chat_participants WHERE conversation_id=$1 AND group_role='OWNER' AND left_at IS NULL)`,[row.id,user.id]);
   if(!previous&&row.created_by!==user.id||previous?.left_at){const changed=await this.groupChange(row,user,'CHAT_MEMBER_JOINED',{memberUserId:user.id},client);row.version=changed.version;}
   else await this.audit.recordAuditIntent({action:'CHAT_CONVERSATION_CREATED',entityType:'chat_conversation',entityId:row.id,actorId:user.id},client);
   return {id:row.id,type:'FAMILY_BRANCH',title:row.title,isParticipant:true,version:row.version};
  });
  };
  return this.rateLimiter ? this.rateLimiter.run('chatGroups', user.id, work) : work();
 }

 /** What the person page may offer: a message, my own birth date first, an invitation, or nothing. It never says why, and never anything about the other person's age. */
 async reach(personId:string,user:AuthenticatedUser):Promise<{action:'MESSAGE'|'BIRTH_DATE'|'INVITE'|'NONE'}>{
  const id=uuid(personId,'person');
  if(!user.roles.some(role=>role!==Role.GUEST&&role!==Role.REGISTERED_USER))return {action:'NONE'};
  let person;
  try{person=await this.genealogy.openPersonFacts(id,this.viewer(user));}
  catch(error){if(error instanceof NotFoundException)return {action:'NONE'};throw error;}
  if(person.livingStatus===LivingStatus.DECEASED||person.id===user.personId)return {action:'NONE'};
  // Read together: their account, whether they have not joined yet, a block either way, and my own record.
  const found=(await this.db.query(`SELECT target.account_id,mine.*,
    CASE WHEN target.account_id IS NULL THEN EXISTS(SELECT 1 FROM persons WHERE id=$1 AND is_claimed=FALSE AND claimed_user_id IS NULL AND is_archived=FALSE) END AS unjoined,
    EXISTS(SELECT 1 FROM chat_blocks WHERE (blocker_id=$2 AND blocked_id=target.account_id) OR (blocker_id=target.account_id AND blocked_id=$2)) AS blocked
   FROM (SELECT 1) one
   LEFT JOIN LATERAL (SELECT u.id AS account_id FROM user_accounts u WHERE ${requestPlace() ? 'u.id=(SELECT claimed_user_id FROM persons WHERE id=$1 AND is_claimed)' : 'u.person_id=$1'} AND u.is_active=true AND u.is_suspended=false AND u.deleted_at IS NULL AND EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=u.id AND r.role NOT IN ('GUEST','REGISTERED_USER')) LIMIT 1) target ON TRUE
   LEFT JOIN LATERAL (SELECT p.id AS my_person_id,p.is_minor_protected,p.living_status,p.birth_year_bs,p.birth_date_bs,p.birth_date_ad::text AS birth_date_ad
     FROM user_accounts u JOIN persons p ON p.id=${accountPersonSql('u')} WHERE u.id=$2) mine ON TRUE`,[person.id,user.id])).rows[0];
  if(!found.account_id)return {action:found.unjoined?'INVITE':'NONE'};
  const target={account_id:found.account_id as string};
  if(target.account_id===user.id||found.blocked)return {action:'NONE'};
  const mine=found.my_person_id?found:undefined;
  if(!mine)return {action:'NONE'};
  if(this.privacy.isMinorOrUncertainAge(mine))return {action:!mine.is_minor_protected&&!mine.birth_date_ad&&!mine.birth_date_bs?'BIRTH_DATE':'NONE'};
  return {action:await directParticipantsEligible(this.db,[user.id,target.account_id].sort())?'MESSAGE':'NONE'};
 }

 async openEventOrganizerChat(eventId: string, user: AuthenticatedUser) {
  member(user);
  const id = uuid(eventId, 'event');
  const conversation = await this.db.transaction(async client => {
   // Use the event lock shared by RSVP, edits, cancellation and audience updates.
   await client.query('SELECT id FROM calendar_events WHERE id=$1 FOR UPDATE', [id]);
   const event = (await client.query<{ host_user_id: string }>(`SELECT e.host_user_id FROM calendar_events e
     JOIN user_accounts u ON u.id=$2
     JOIN event_invitations i ON i.event_id=e.id AND i.invited_user_id=u.id
     WHERE e.id=$1 AND e.lifecycle_state='ACTIVE' AND e.host_user_id<>u.id
       AND i.revoked_at IS NULL AND i.rsvp_status<>'DECLINED' AND ${eventVisibility()}`, [id, user.id])).rows[0];
   if (!event) throw new NotFoundException('Organizer conversation is unavailable');
   return this.openDirectConversation(user.id, event.host_user_id, client, async () => {
    const organizer = (await client.query<{ person_id: string; profile_visibility: string }>(`SELECT p.id AS person_id,p.profile_visibility FROM user_accounts u JOIN persons p ON p.id=${accountPersonSql('u')} AND NOT p.is_archived WHERE u.id=$1`, [event.host_user_id])).rows[0];
    const viewer = (await client.query<{ person_id: string }>(`SELECT ${accountPersonSql('u')} AS person_id FROM user_accounts u WHERE id=$1`, [user.id])).rows[0];
    // The organizer invited them, so a distant relative may still write back; a page the organizer closed stays closed.
    const reachable = organizer?.person_id && ['PUBLIC', 'VERIFIED_COMMUNITY', 'RELATIVES'].includes(organizer.profile_visibility);
    if (!organizer?.person_id || !viewer?.person_id || !(reachable || await this.genealogy.canSeeContactRecord(organizer.person_id, {
     userId: user.id, personId: viewer.person_id, roles: user.roles, roleAssignments: user.roleAssignments,
     branchIds: user.branchIds, isVerifiedMember: true,
    }, client))) throw new ForbiddenException('Organizer conversation is unavailable');
   });
  });
  this.analytics?.record(AnalyticsEventName.CHAT_FROM_EVENT, user.id, { action: 'message_organizer' });
  return conversation;
 }

 private async openDirectConversation(userId: string, targetId: string, client: PoolClient, checkContact?: () => Promise<void>) {
  const pair = [userId, targetId].sort();
  const key = pair.join(':');
  await client.query('SELECT pg_advisory_xact_lock(hashtextextended($1,0))', [`chat:${key}`]);
  if (!await directParticipantsEligible(this.db, pair, client)) throw new ForbiddenException('Direct conversation is unavailable');
  if (checkContact) await checkContact();
  const blocks = await client.query('SELECT 1 FROM chat_blocks WHERE (blocker_id=$1 AND blocked_id=$2) OR (blocker_id=$2 AND blocked_id=$1)', pair);
  if (blocks.rows.length) throw new ForbiddenException('Direct messaging is blocked');
  let conversation = (await client.query('SELECT * FROM chat_conversations WHERE direct_key=$1', [key])).rows[0];
  const created = !conversation;
  if (created) {
   conversation = (await client.query(`INSERT INTO chat_conversations(conversation_type,direct_key,is_group,created_by,title)
     VALUES('DIRECT',$1,false,$2,'Private conversation') RETURNING *`, [key, userId])).rows[0];
  }
  for (const participant of pair) {
   await client.query(`INSERT INTO chat_participants(conversation_id,user_id) VALUES($1,$2)
     ON CONFLICT(conversation_id,user_id) DO UPDATE SET left_at=CASE WHEN chat_participants.user_id=$3
       THEN NULL ELSE chat_participants.left_at END,
       conversation_deleted_at=CASE WHEN chat_participants.user_id=$3 THEN NULL ELSE chat_participants.conversation_deleted_at END`, [conversation.id, participant, userId]);
  }
  if (created) {
   await this.audit.recordAuditIntent({ action: 'CHAT_CONVERSATION_CREATED', entityType: 'chat_conversation',
     entityId: conversation.id, actorId: userId }, client);
  }
  const names = await memberNames(this.db, [targetId], userId, client);
  return { id: conversation.id, type: 'DIRECT', title: conversation.title, isParticipant: true, ...partnerFields(names, targetId) };
 }

 /** Creates or returns the single event group conversation (EVT-10, AC-EVT-10-3). */
 async createEventGroup(eventId: string, user: AuthenticatedUser, body: unknown = {}): Promise<EventGroupResponse> {
  member(user);
  const id = uuid(eventId, 'event');
  allowedFields(body ?? {}, []);
  const work = async () => {

  const { response, created } = await this.db.transaction(async client => {
   const eventRow = (
    await client.query<{
     id: string;
     host_user_id: string;
     title: string;
     lifecycle_state: string;
     recurrence_rule_id: string | null;
    }>(
     `SELECT id,host_user_id,title,lifecycle_state,recurrence_rule_id FROM calendar_events WHERE id=$1${selectedContentFamilySql('family_id')} FOR UPDATE`,
     [id],
    )
   ).rows[0];
   if (!eventRow || eventRow.recurrence_rule_id !== null) {
    throw new NotFoundException({ errorCode: 'EVENT_GROUP_UNAVAILABLE', message: 'Event group is unavailable' });
   }

   const accessRow = (
    await client.query<{
     id: string;
     person_id: string | null;
     can_view: boolean;
     can_manage: boolean;
    }>(
     `SELECT u.id, ${accountPersonSql('u')} AS person_id,
        ${eventViewableOrSuperAdmin('e', 'u')} AS can_view,
        ${eventManageability('e', 'u')} AS can_manage
      FROM calendar_events e
      JOIN user_accounts u ON u.id=$2
      WHERE e.id=$1
        AND u.is_active=TRUE AND u.is_suspended=FALSE AND u.deleted_at IS NULL
        AND EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=u.id AND r.role NOT IN ('GUEST','REGISTERED_USER'))`,
     [id, user.id],
    )
   ).rows[0];
   if (!accessRow || !accessRow.can_view) {
    throw new NotFoundException({ errorCode: 'EVENT_GROUP_UNAVAILABLE', message: 'Event group is unavailable' });
   }
   if (!accessRow.can_manage) {
    throw new ForbiddenException({
     errorCode: 'EVENT_GROUP_FORBIDDEN',
     message: 'Only the organizer or an event manager can create an event group',
    });
   }

   const existing = (
    await client.query<{
     id: string;
     conversation_type: string;
     title: string;
     description: string;
     version: number;
    }>(
     'SELECT id,conversation_type,title,description,version FROM chat_conversations WHERE event_id=$1 FOR UPDATE',
     [id],
    )
   ).rows[0];
   if (existing) {
    const myRow = (
     await client.query<{ group_role: string; left_at: Date | null; removed_at: Date | null }>(
      'SELECT group_role,left_at,removed_at FROM chat_participants WHERE conversation_id=$1 AND user_id=$2',
      [existing.id, user.id],
     )
    ).rows[0];
    const isParticipant = Boolean(myRow && !myRow.left_at && !myRow.removed_at);
    const memberCount = (
     await client.query<{ count: number }>(
      'SELECT count(*)::int AS count FROM chat_participants WHERE conversation_id=$1 AND left_at IS NULL AND removed_at IS NULL AND NOT (user_id = ANY($2::uuid[]))',
       [existing.id, (await branchHidden(client, user.id)).accounts],
     )
    ).rows[0].count;
    return {
     created: false,
     response: {
      id: existing.id,
      type: existing.conversation_type,
      eventId: id,
      title: existing.title,
      description: existing.description,
      isParticipant,
      myRole: isParticipant ? myRow.group_role : null,
      version: existing.version,
      memberCount,
     },
    };
   }

   if (eventRow.lifecycle_state === 'CANCELLED') {
    throw new ConflictException({
     errorCode: 'EVENT_CANCELLED',
     message: 'Cancelled events cannot create an event group',
    });
   }

   if (accessRow.person_id) {
    const creatorPerson = (
     await client.query<Omit<DerivedEventMemberRow, 'user_id'> & { id: string }>(
      'SELECT id,birth_year_bs,birth_date_bs,birth_date_ad::text AS birth_date_ad,living_status,is_minor_protected,is_archived FROM persons WHERE id=$1',
      [accessRow.person_id],
     )
    ).rows[0];
    if (
     creatorPerson &&
     (creatorPerson.is_archived ||
      this.privacy.isMinorOrUncertainAge({
       is_minor_protected: creatorPerson.is_minor_protected ?? undefined,
       birth_year_bs: creatorPerson.birth_year_bs ?? undefined,
       birth_date_bs: creatorPerson.birth_date_bs ?? undefined,
       birth_date_ad: creatorPerson.birth_date_ad ?? undefined,
       living_status: creatorPerson.living_status ?? undefined,
      }))
    ) {
     throw new ForbiddenException({
      errorCode: 'EVENT_GROUP_FORBIDDEN',
      message: 'An eligible adult profile is required to create a group',
     });
    }
   }

   const candidates = (
    await client.query<DerivedEventMemberRow>(
     `SELECT DISTINCT ON (au.id)
        au.id AS user_id,
        au.resolved_person_id AS person_id,
        au.birth_year_bs,
        au.birth_date_bs,
        au.birth_date_ad,
        au.living_status,
        au.is_minor_protected,
        au.is_archived
      FROM event_invitations i
      LEFT JOIN user_accounts iu ON iu.id=i.invited_user_id
      LEFT JOIN persons ip ON ip.id=COALESCE(i.invited_person_id,${accountPersonSql('iu')})
      JOIN LATERAL (
        SELECT
          u.id,
          COALESCE(ip.id,ap.id) AS resolved_person_id,
          COALESCE(ip.birth_year_bs,ap.birth_year_bs) AS birth_year_bs,
          COALESCE(ip.birth_date_bs,ap.birth_date_bs) AS birth_date_bs,
          COALESCE(ip.birth_date_ad,ap.birth_date_ad)::text AS birth_date_ad,
          COALESCE(ip.living_status,ap.living_status) AS living_status,
          (COALESCE(ip.is_minor_protected,FALSE) OR COALESCE(ap.is_minor_protected,FALSE)) AS is_minor_protected,
          (COALESCE(ip.is_archived,FALSE) OR COALESCE(ap.is_archived,FALSE)) AS is_archived
        FROM user_accounts u
        LEFT JOIN persons ap ON ap.id=${accountPersonSql('u')}
        WHERE u.is_active=TRUE AND u.is_suspended=FALSE AND u.deleted_at IS NULL
          AND (
            (ip.id IS NOT NULL AND (${accountPersonSql('u')}=ip.id OR (ip.is_claimed=TRUE AND ip.claimed_user_id=u.id)))
            OR (ip.id IS NULL AND u.id=i.invited_user_id)
          )
          AND EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=u.id AND r.role NOT IN ('GUEST','REGISTERED_USER'))
          AND EXISTS(SELECT 1 FROM calendar_events ce WHERE ce.id=$1 AND ${eventVisibility('ce', 'u')})
        ORDER BY (u.id=i.invited_user_id) DESC,u.id
        LIMIT 1
      ) au ON TRUE
      WHERE i.event_id=$1
        AND i.revoked_at IS NULL
        AND i.rsvp_status IN ('GOING','MAYBE','ATTENDING')
        AND au.id<>$2
        AND NOT EXISTS(SELECT 1 FROM chat_blocks b WHERE (b.blocker_id=$2 AND b.blocked_id=au.id) OR (b.blocker_id=au.id AND b.blocked_id=$2))
      ORDER BY au.id`,
     [id, user.id],
    )
   ).rows;

   if (eventRow.host_user_id !== user.id) {
    const hostRows = (
     await client.query<DerivedEventMemberRow>(
      `SELECT
         u.id AS user_id,
         hp.id AS person_id,
         hp.birth_year_bs,
         hp.birth_date_bs,
         hp.birth_date_ad::text AS birth_date_ad,
         hp.living_status,
         hp.is_minor_protected,
         hp.is_archived
       FROM user_accounts u
       LEFT JOIN persons hp ON hp.id=${accountPersonSql('u')}
       WHERE u.id=$2
         AND u.is_active=TRUE AND u.is_suspended=FALSE AND u.deleted_at IS NULL
         AND EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=u.id AND r.role NOT IN ('GUEST','REGISTERED_USER'))
         AND EXISTS(SELECT 1 FROM calendar_events ce WHERE ce.id=$1 AND ${eventVisibility('ce', 'u')})
         AND NOT EXISTS(SELECT 1 FROM chat_blocks b WHERE (b.blocker_id=$3 AND b.blocked_id=u.id) OR (b.blocker_id=u.id AND b.blocked_id=$3))`,
      [id, eventRow.host_user_id, user.id],
     )
    ).rows;
    candidates.unshift(...hostRows);
   }

   const memberIds = selectEligibleEventMemberIds(candidates, user.id, this.privacy);
   const title = formatEventGroupTitle(eventRow.title);

   const createdRow = (
    await client.query<{
     id: string;
     conversation_type: string;
     title: string;
     description: string;
     version: number;
    }>(
     `INSERT INTO chat_conversations(conversation_type,is_group,created_by,title,description,event_id${chatSourceColumnsSql()})
      VALUES('GROUP',TRUE,$1,$2,'',$3${chatSourceValuesSql()}) RETURNING id,conversation_type,title,description,version`,
     [user.id, title, id],
    )
   ).rows[0];

   await client.query(
    "INSERT INTO chat_participants(conversation_id,user_id,group_role) VALUES($1,$2,'OWNER')",
    [createdRow.id, user.id],
   );
   for (const memberId of memberIds) {
    await client.query(
     'INSERT INTO chat_participants(conversation_id,user_id) VALUES($1,$2) ON CONFLICT(conversation_id,user_id) DO NOTHING',
     [createdRow.id, memberId],
    );
   }

   const leftOut = (
    await client.query<{ count: number }>(
     `SELECT count(DISTINCT COALESCE(p.id,i.invited_user_id))::int AS count
        FROM event_invitations i
        LEFT JOIN user_accounts iu ON iu.id=i.invited_user_id
        LEFT JOIN persons p ON p.id=COALESCE(i.invited_person_id,${accountPersonSql('iu')})
       WHERE i.event_id=$1 AND i.revoked_at IS NULL AND i.rsvp_status IN ('GOING','MAYBE','ATTENDING')
         AND NOT COALESCE(p.id=ANY($3::uuid[]),FALSE)
         AND NOT EXISTS(SELECT 1 FROM chat_participants m JOIN user_accounts u ON u.id=m.user_id
           WHERE m.conversation_id=$2 AND (u.id=i.invited_user_id OR ${accountPersonSql('u')}=p.id OR u.id=p.claimed_user_id))`,
     [id, createdRow.id, (await branchHidden(client, user.id)).persons],
    )
   ).rows[0];

   await this.audit.recordAuditIntent(
    {
     action: 'CHAT_GROUP_CREATED',
     entityType: 'chat_conversation',
     entityId: createdRow.id,
     actorId: user.id,
     newValue: { eventId: id, memberUserIds: memberIds, version: 1 },
    },
    client,
   );

   return {
    created: true,
    response: {
     id: createdRow.id,
     type: createdRow.conversation_type,
     eventId: id,
     title: createdRow.title,
     description: createdRow.description,
     isParticipant: true,
     myRole: 'OWNER',
     version: createdRow.version,
     memberCount: 1 + memberIds.length - (await branchHidden(client, user.id)).accounts.filter((a) => memberIds.includes(a)).length,
     leftOutCount: leftOut.count,
    },
   };
  });

  if (created) {
   await this.events?.publish(response.id, 'membership');
   this.analytics?.record(AnalyticsEventName.CHAT_FROM_EVENT, user.id, { action: 'group_created' });
  }
  return response;
  };
  return this.rateLimiter ? this.rateLimiter.run('chatGroups', user.id, work) : work();
 }
 async join(id:string,user:AuthenticatedUser) {
  member(user);uuid(id);
  return this.tx(id,'membership',async client=>{
   const row=(await client.query("SELECT * FROM chat_conversations WHERE id=$1 AND conversation_type='FAMILY_BRANCH' FOR UPDATE",[id])).rows[0];
   if(!row)throw new NotFoundException('Branch conversation not found');branchAccess(user,row.branch_id);
   const existing=(await client.query('SELECT * FROM chat_participants WHERE conversation_id=$1 AND user_id=$2',[id,user.id])).rows[0];
   if(existing?.removed_at)throw new ForbiddenException('Group administrator must restore removed membership');
   if(!existing||existing.left_at){
    await client.query(`INSERT INTO chat_participants(conversation_id,user_id) VALUES($1,$2)
      ON CONFLICT(conversation_id,user_id) DO UPDATE SET left_at=NULL,group_role='MEMBER'`,[id,user.id]);
    await this.groupChange(row,user,'CHAT_MEMBER_JOINED',{memberUserId:user.id},client);
   }
   return {success:true};
  });
 }
/** What this member may be sent: nobody a private branch hides from them. */
 shownTo<T>(userId:string,value:T):Promise<T>{return withoutBranchHidden(this.db,userId,value);}
  async messages(id:string,user:AuthenticatedUser,after=0,before=0,around=0):Promise<ChatMessageRecord[]> {
  await this.access(id,user);
  const cursors=[after>0,before>0,around>0].filter(Boolean).length;
  if(!Number.isSafeInteger(after)||after<0||!Number.isSafeInteger(before)||before<0||!Number.isSafeInteger(around)||around<0||cursors>1)throw new BadRequestException('Invalid message cursor');
  type ChatMessageQueryRow=Omit<ChatMessageRecord,'senderName'|'senderNameNepali'|'senderNameEnglish'|'replyTo'|'question'|'questionContext'>&{_eventId?:string|null;_replyToMessageId?:string|null;_questionId?:string|null};
  const selectCols=`SELECT m.id,m.conversation_id AS "conversationId",m.sender_id AS "senderUserId",m.sequence::float8 AS sequence,
   CASE WHEN m.deleted_at IS NULL THEN m.message_text ELSE '' END AS content,m.deleted_at IS NOT NULL AS "isDeleted",m.created_at AS "createdAt",
   CASE WHEN m.deleted_at IS NULL THEN (SELECT json_strip_nulls(json_build_object('id',a.id,'mimeType',a.mime_type,'byteSize',a.byte_size,'fileName',a.file_name,'durationSeconds',(SELECT u.duration_seconds FROM chat_attachment_uploads u WHERE u.asset_id=a.id))) FROM chat_message_attachments link JOIN media_assets a ON a.id=link.asset_id WHERE link.message_id=m.id AND a.retention_status='ACTIVE' AND a.quarantine_status='CLEAN') ELSE NULL END AS attachment,
   CASE WHEN m.deleted_at IS NULL THEN m.event_id ELSE NULL END AS "_eventId",
   CASE WHEN m.deleted_at IS NULL THEN m.reply_to_message_id ELSE NULL END AS "_replyToMessageId",
   CASE WHEN m.deleted_at IS NULL THEN m.question_id ELSE NULL END AS "_questionId",
   ARRAY(SELECT p.user_id FROM chat_participants p WHERE p.conversation_id=m.conversation_id AND p.left_at IS NULL AND p.removed_at IS NULL AND p.last_read_sequence>=m.sequence AND m.sequence>p.history_from_sequence
    AND NOT EXISTS(SELECT 1 FROM chat_conversations dc JOIN chat_blocks b ON (b.blocker_id=viewer.user_id AND b.blocked_id=p.user_id) OR (b.blocked_id=viewer.user_id AND b.blocker_id=p.user_id)
      WHERE dc.id=m.conversation_id AND dc.conversation_type='DIRECT')) AS "readByUserIds",
   ARRAY(SELECT p.user_id FROM chat_participants p WHERE p.conversation_id=m.conversation_id
    AND p.left_at IS NULL AND p.removed_at IS NULL AND m.sequence>p.history_from_sequence
    AND (p.last_read_sequence>=m.sequence OR EXISTS(SELECT 1 FROM chat_message_deliveries receipt WHERE receipt.message_id=m.id AND receipt.user_id=p.user_id))
    AND NOT EXISTS(SELECT 1 FROM chat_conversations dc JOIN chat_blocks b ON (b.blocker_id=viewer.user_id AND b.blocked_id=p.user_id) OR (b.blocked_id=viewer.user_id AND b.blocker_id=p.user_id)
      WHERE dc.id=m.conversation_id AND dc.conversation_type='DIRECT')) AS "deliveredToUserIds"
   FROM chat_messages m JOIN chat_participants viewer ON viewer.conversation_id=m.conversation_id AND viewer.user_id=`;
  let ordered:ChatMessageQueryRow[];
  if(around>0){
   const beforeRows=(await this.db.query<ChatMessageQueryRow>(selectCols+`$3 WHERE m.conversation_id=$1 AND viewer.left_at IS NULL AND viewer.removed_at IS NULL AND m.sequence>viewer.history_from_sequence AND m.sequence<=$2 ORDER BY m.sequence DESC LIMIT 50`,[id,around,user.id])).rows.reverse();
   const afterRows=(await this.db.query<ChatMessageQueryRow>(selectCols+`$3 WHERE m.conversation_id=$1 AND viewer.left_at IS NULL AND viewer.removed_at IS NULL AND m.sequence>viewer.history_from_sequence AND m.sequence>$2 ORDER BY m.sequence ASC LIMIT 50`,[id,around,user.id])).rows;
   ordered=[...beforeRows,...afterRows];
  }else{
   const rows=(await this.db.query<ChatMessageQueryRow>(selectCols+`$4 WHERE m.conversation_id=$1 AND viewer.left_at IS NULL AND viewer.removed_at IS NULL AND m.sequence>viewer.history_from_sequence AND ($2::bigint=0 OR m.sequence>$2) AND ($3::bigint=0 OR m.sequence<$3) ORDER BY m.sequence ${after>0?'ASC':'DESC'} LIMIT 100`,[id,after,before,user.id])).rows;
   ordered=after>0?rows:rows.reverse();
  }
  return this.hydrateMessages(id,user,ordered);
 }
 async searchMessages(id:string,user:AuthenticatedUser,rawQuery:unknown,rawPage:unknown):Promise<ChatSearchResponse>{
  await this.access(id,user);
  const query=parseChatSearchQuery(rawQuery);
  const page=parseChatSearchPage(rawPage);
  const pattern=`%${escapeLikePattern(query)}%`;
  const offset=(page-1)*CHAT_SEARCH_PAGE_SIZE;
  type SearchRow=Omit<ChatSearchResultItem,'senderName'|'senderNameNepali'|'senderNameEnglish'>;
  const rows=(await this.db.query<SearchRow>(`SELECT m.id,m.conversation_id AS "conversationId",m.sender_id AS "senderUserId",m.sequence::float8 AS sequence,
   left(m.message_text,240) AS content,m.created_at AS "createdAt",
   CASE WHEN m.event_id IS NOT NULL THEN 'EVENT' ELSE coalesce((SELECT CASE WHEN a.mime_type='audio/mp4' THEN 'VOICE' WHEN a.mime_type LIKE 'image/%' THEN 'PHOTO' ELSE 'FILE' END
     FROM chat_message_attachments l JOIN media_assets a ON a.id=l.asset_id WHERE l.message_id=m.id AND a.retention_status='ACTIVE' AND a.quarantine_status='CLEAN' LIMIT 1),'TEXT') END AS kind
   FROM chat_messages m JOIN chat_participants viewer ON viewer.conversation_id=m.conversation_id AND viewer.user_id=$2
   WHERE m.conversation_id=$1 AND viewer.left_at IS NULL AND viewer.removed_at IS NULL
     AND m.deleted_at IS NULL AND m.sequence>viewer.history_from_sequence
     AND m.message_text ILIKE $3 ESCAPE '\\'
   ORDER BY m.sequence DESC
   LIMIT $4 OFFSET $5`,[id,user.id,pattern,CHAT_SEARCH_PAGE_SIZE+1,offset])).rows;
  const hasMore=rows.length>CHAT_SEARCH_PAGE_SIZE;
  const pageRows=hasMore?rows.slice(0,CHAT_SEARCH_PAGE_SIZE):rows;
  const names=await memberNames(this.db,pageRows.map(r=>r.senderUserId),user.id);
  return {
   items:pageRows.map(row=>({...row,...senderFields(names,row.senderUserId)})),
   page,
   hasMore,
  };
 }
 private async hydrateMessages(id:string,user:AuthenticatedUser,ordered:Array<Omit<ChatMessageRecord,'senderName'|'senderNameNepali'|'senderNameEnglish'|'replyTo'|'question'|'questionContext'>&{_eventId?:string|null;_replyToMessageId?:string|null;_questionId?:string|null}>):Promise<ChatMessageRecord[]>{
  const eventIds=[...new Set(ordered.map(r=>r._eventId).filter((v):v is string=>typeof v==='string'))];
  const visibleEvents=new Map<string,VisibleEventCardRow>();
  if(eventIds.length>0){
   const visibleRows=(await this.db.query<VisibleEventCardRow&{hostUserId?:string;walled?:boolean}>(`SELECT e.host_user_id AS "hostUserId",EXISTS(SELECT 1 FROM family_branches WHERE is_private) AS walled,e.id,e.title,e.event_type AS "eventType",e.lifecycle_state AS "lifecycleState",
    e.starts_at AS "startsAt",e.date_bs AS "solarDate",${eventDaysEnabled()?'e.has_days AS "hasDays",':''}e.tithi_year_bs AS "tithiYearBs",e.tithi_month_bs AS "tithiMonthBs",
    e.tithi_paksha AS "tithiPaksha",e.tithi_number AS "tithiNumber",e.location,
    (SELECT i.rsvp_status FROM event_invitations i WHERE i.event_id=e.id AND i.revoked_at IS NULL
      AND (i.invited_user_id=u.id OR (${accountPersonSql('u')} IS NOT NULL AND i.invited_person_id=${accountPersonSql('u')}))
      ORDER BY (i.invited_user_id=u.id) DESC,i.updated_at DESC LIMIT 1) AS "myRsvp"
    FROM calendar_events e JOIN user_accounts u ON u.id=$2
    WHERE e.id=ANY($1::uuid[]) AND ${eventVisibility('e','u')}`,[eventIds,user.id])).rows;
   // A card carries no account, so the wall around a private branch is asked here (branch-wall.ts).
   const behind=visibleRows[0]?.walled?(await branchHidden(this.db,user.id,true)).accounts:[];
   // An event with several days has no date of its own: the card is drawn from the days this reader sees.
   const several=visibleRows.filter(r=>r.hasDays).map(r=>r.id);
   const readerDays=several.length?await loadReaderDays(this.db,several,user.id):null;
   for(const{hostUserId,walled:_walled,hasDays,...ev}of visibleRows)if(!hostUserId||!behind.includes(hostUserId)){
    if(!hasDays){visibleEvents.set(ev.id,ev);continue;}
    const shown=withDays({} as CalendarEventDetailDto,readerDays?.get(ev.id),false);
    visibleEvents.set(ev.id,{...ev,startsAt:shown.startsAt??null,solarDate:shown.solarDate??null,location:shown.location??null,isAllDay:shown.isAllDay,schedule:shown.schedule});
   }
  }
  const replyIds=[...new Set(ordered.map(r=>r._replyToMessageId).filter((v):v is string=>typeof v==='string'))];
  const visibleReplies=new Map<string,ReplyQuoteRow>();
  if(replyIds.length>0){
   const replyRows=(await this.db.query<ReplyQuoteRow>(`SELECT r.id,r.sequence::float8 AS sequence,r.sender_id AS "senderUserId",
    CASE WHEN r.event_id IS NOT NULL THEN 'EVENT' ELSE coalesce((SELECT CASE WHEN a.mime_type='audio/mp4' THEN 'VOICE' WHEN a.mime_type LIKE 'image/%' THEN 'PHOTO' ELSE 'FILE' END
      FROM chat_message_attachments l JOIN media_assets a ON a.id=l.asset_id WHERE l.message_id=r.id AND a.retention_status='ACTIVE' AND a.quarantine_status='CLEAN' LIMIT 1),'TEXT') END AS kind,
    left(r.message_text,160) AS content
    FROM chat_messages r JOIN chat_participants viewer ON viewer.conversation_id=r.conversation_id AND viewer.user_id=$3
    WHERE r.conversation_id=$1 AND r.id=ANY($2::uuid[]) AND viewer.left_at IS NULL AND viewer.removed_at IS NULL
      AND r.deleted_at IS NULL AND r.sequence>viewer.history_from_sequence`,[id,replyIds,user.id])).rows;
   for(const reply of replyRows)visibleReplies.set(reply.id,reply);
  }
  // Weekly question metadata for question messages and the elder's own answer messages.
  const questionIds=[...new Set(ordered.map(r=>r._questionId).filter((v):v is string=>typeof v==='string'))];
  const questionMap=new Map<string,{id:string;textNepali:string;textEnglish:string|null}>();
  const answeredByMeSet=new Set<string>();
  const questionMessageIds=ordered.filter(r=>typeof r._questionId==='string'&&r.senderUserId!==user.id).map(r=>r.id);
  const myReplyIds=ordered.filter(r=>r.senderUserId===user.id&&!r.isDeleted&&typeof r._replyToMessageId==='string').map(r=>r.id);
  const ownAnswerContexts=new Map<string,{questionMessageId:string;questionId:string;textNepali:string;textEnglish:string|null;askerUserId:string;answerId:string|null;audience:'PRIVATE'|'IMMEDIATE_FAMILY'|'RELATIVES'|null;withdrawnAt:Date|string|null;hiddenAt:Date|string|null}>();
  if(questionIds.length>0){
   const qRows=(await this.db.query<{id:string;textNepali:string;textEnglish:string|null}>(
    `SELECT id,text_nepali AS "textNepali",text_english AS "textEnglish" FROM cultural_weekly_questions WHERE id=ANY($1::uuid[])`,[questionIds])).rows;
   for(const q of qRows)questionMap.set(q.id,q);
  }
  if(questionMessageIds.length>0){
   const ansRows=(await this.db.query<{reply_to_message_id:string}>(
    `SELECT DISTINCT reply_to_message_id FROM chat_messages WHERE conversation_id=$1 AND sender_id=$2 AND deleted_at IS NULL AND reply_to_message_id=ANY($3::uuid[])
     UNION SELECT rq.id FROM chat_messages rq JOIN elder_question_answers ea ON ea.question_id=rq.question_id AND ea.conversation_id=rq.conversation_id AND ea.elder_user_id=$2
      JOIN chat_messages told ON told.id=ea.answer_message_id AND told.deleted_at IS NULL
      WHERE rq.conversation_id=$1 AND rq.sender_id<>$2 AND rq.id=ANY($3::uuid[])`,
    [id,user.id,questionMessageIds])).rows;
   for(const r of ansRows)answeredByMeSet.add(r.reply_to_message_id);
  }
  if(myReplyIds.length>0){
   const ctxRows=(await this.db.query<{
    answer_message_id:string;question_message_id:string;question_id:string;text_nepali:string;text_english:string|null;asker_user_id:string;
    ea_id:string|null;audience:'PRIVATE'|'IMMEDIATE_FAMILY'|'RELATIVES'|null;withdrawn_at:Date|string|null;hidden_at:Date|string|null;
   }>(`SELECT m.id AS answer_message_id,rq.id AS question_message_id,rq.question_id,q.text_nepali,q.text_english,rq.sender_id AS asker_user_id,
     ea.id AS ea_id,ea.audience,ea.withdrawn_at,ea.hidden_at
     FROM chat_messages m
     JOIN chat_messages rq ON rq.id=m.reply_to_message_id AND rq.conversation_id=m.conversation_id AND rq.question_id IS NOT NULL AND rq.sender_id<>$2
     JOIN cultural_weekly_questions q ON q.id=rq.question_id
     LEFT JOIN elder_question_answers ea ON ea.answer_message_id=m.id
     WHERE m.conversation_id=$1 AND m.sender_id=$2 AND m.id=ANY($3::uuid[])`,[id,user.id,myReplyIds])).rows;
   for(const c of ctxRows)ownAnswerContexts.set(c.answer_message_id,{
    questionMessageId:c.question_message_id,questionId:c.question_id,textNepali:c.text_nepali,textEnglish:c.text_english,
    askerUserId:c.asker_user_id,answerId:c.ea_id,audience:c.audience,withdrawnAt:c.withdrawn_at,hiddenAt:c.hidden_at,
   });
  }
  // One lookup for every sender, visible reply author and asker on the page.
  const nameIds=[...new Set([...ordered.map(r=>r.senderUserId),...[...visibleReplies.values()].map(r=>r.senderUserId),...[...ownAnswerContexts.values()].map(c=>c.askerUserId)])];
  const names=await memberNames(this.db,nameIds,user.id);
  const photos=await this.photos?.memberPhotos(ordered.map(r=>r.senderUserId),user);
  return ordered.map(({_eventId,_replyToMessageId,_questionId,...row}):ChatMessageRecord=>{
   const senderPhoto=photos?.get(row.senderUserId);
   const message:ChatMessageRecord={...row,...senderFields(names,row.senderUserId),...(senderPhoto?{senderPhoto}:{})};
   if(typeof _eventId==='string')message.eventCard=renderEventCard(_eventId,visibleEvents.get(_eventId)??null);
   if(typeof _replyToMessageId==='string')message.replyTo=renderReplyQuote(_replyToMessageId,visibleReplies.get(_replyToMessageId)??null,names);
   if(typeof _questionId==='string'){
    const q=questionMap.get(_questionId);
    if(q){
     const card:ChatQuestionCard={id:q.id,textNepali:q.textNepali,textEnglish:q.textEnglish};
     if(row.senderUserId!==user.id)card.answeredByMe=answeredByMeSet.has(row.id);
     message.question=card;
    }
   }
   const ctx=ownAnswerContexts.get(row.id);
   if(ctx){
    const asker=names.get(ctx.askerUserId)??HIDDEN_NAME;
    const questionContext:ChatQuestionContext={
     questionMessageId:ctx.questionMessageId,questionId:ctx.questionId,
     textNepali:ctx.textNepali,textEnglish:ctx.textEnglish,
     askerUserId:ctx.askerUserId,askerName:asker.name,askerNameNepali:asker.nepali,askerNameEnglish:asker.english,
     decided:ctx.answerId!==null,
     elderAnswer:ctx.answerId&&ctx.audience?{
      id:ctx.answerId,audience:ctx.audience,
      withdrawnAt:ctx.withdrawnAt?new Date(ctx.withdrawnAt).toISOString():null,
      hiddenAt:ctx.hiddenAt?new Date(ctx.hiddenAt).toISOString():null,
     }:null,
    };
    message.questionContext=questionContext;
   }
   return message;
  });
 }
 /** True when either side of a direct conversation has blocked the other. */
 async directBlocked(id:string,userId:string,client:PoolClient){
  return (await client.query(`SELECT 1 FROM chat_blocks b WHERE
   (b.blocker_id=$2 AND b.blocked_id IN (SELECT user_id FROM chat_participants WHERE conversation_id=$1)) OR
   (b.blocked_id=$2 AND b.blocker_id IN (SELECT user_id FROM chat_participants WHERE conversation_id=$1))`,[id,userId])).rows.length>0;
 }
 /** Whether this member's typing is passed on: not in a closed group, and not across a block. Takes no lock. */
 async mayShowTyping(id:string,user:AuthenticatedUser):Promise<boolean>{
  const conv=await this.access(id,user);
  if(conv.closed_at)return false;
  return conv.conversation_type!=='DIRECT'||!await this.db.transaction(client=>this.directBlocked(id,user.id,client));
 }
 /** Same gate as sending: current participant, eligible direct pair and no block. */
 async assertCanPost(id:string,user:AuthenticatedUser,client:PoolClient){
  const conv=await this.access(id,user,client);
  if(conv.closed_at)throw new ConflictException('Conversation is closed');
  if(conv.conversation_type==='DIRECT'&&await this.directBlocked(id,user.id,client))throw new ForbiddenException('Direct messaging is blocked');
  return conv;
 }
 async send(id:string,user:AuthenticatedUser,body:any,transactionClient?:PoolClient,voice=false) {
  allowedFields(body,['content','clientMessageId','eventId','replyToMessageId','questionId']);
  const eventId=body.eventId===undefined?null:uuid(body.eventId,'event');
  const replyToMessageId=body.replyToMessageId===undefined||body.replyToMessageId===null?null:uuid(body.replyToMessageId,'reply message');
  const questionId=body.questionId===undefined||body.questionId===null?null:uuid(body.questionId,'question');
  const content=eventId===null?textField(body.content,'Message',4000):body.content===undefined?'':textField(body.content,'Message',4000,0);
  const retry=uuid(body.clientMessageId,'client message');
  let limitError: AccountRateLimitException | undefined;
  if(!transactionClient){try{await this.consumeMessageLimit(user.id);}catch(error:unknown){if(!(error instanceof AccountRateLimitException))throw error;limitError=error;}}
  const work=async (client:PoolClient)=>{
   await this.assertCanPost(id,user,client);
   const existing=(await client.query('SELECT id,message_text,event_id,reply_to_message_id,question_id FROM chat_messages WHERE conversation_id=$1 AND sender_id=$2 AND client_message_id=$3',[id,user.id,retry])).rows[0];
   if(existing){if(existing.message_text!==content||(existing.event_id??null)!==eventId||(existing.reply_to_message_id??null)!==replyToMessageId||(existing.question_id??null)!==questionId)throw new ConflictException('A message retry must keep the original content');return {id:existing.id,alreadySent:true,...senderFields(await memberNames(this.db,[user.id],user.id,client),user.id)};}
   if(limitError)throw limitError;
   if(questionId!==null){
    const q=(await client.query('SELECT id FROM cultural_weekly_questions WHERE id=$1',[questionId])).rows[0];
    if(!q)throw new NotFoundException('Question not found');
   }
   if(eventId!==null){
    const visible=(await client.query(`SELECT e.id FROM calendar_events e JOIN user_accounts u ON u.id=$2 WHERE e.id=$1 AND ${eventVisibility('e','u')}`,[eventId,user.id])).rows[0];
    if(!visible)throw new ForbiddenException({errorCode:'EVENT_NOT_AVAILABLE',message:'Event is not available'});
   }
   if(replyToMessageId!==null){
    const replyTarget=(await client.query(`SELECT m.id FROM chat_messages m JOIN chat_participants viewer ON viewer.conversation_id=m.conversation_id AND viewer.user_id=$3
     WHERE m.id=$1 AND m.conversation_id=$2 AND viewer.left_at IS NULL AND viewer.removed_at IS NULL
       AND m.deleted_at IS NULL AND m.sequence>viewer.history_from_sequence FOR SHARE OF m`,[replyToMessageId,id,user.id])).rows[0];
    if(!replyTarget)throw new NotFoundException('Reply message is not available');
   }
   const row=(await client.query(`INSERT INTO chat_messages(conversation_id,sender_id,message_text,client_message_id,event_id,reply_to_message_id,question_id) VALUES($1,$2,$3,$4,$5,$6,$7) RETURNING id,sequence::float8 AS sequence`,[id,user.id,content,retry,eventId,replyToMessageId,questionId])).rows[0];
   await client.query('UPDATE chat_conversations SET updated_at=now() WHERE id=$1',[id]);
   // New activity brings back a conversation a member deleted for themselves; they only see messages after their cut-off.
   await client.query('UPDATE chat_participants SET conversation_deleted_at=NULL WHERE conversation_id=$1 AND conversation_deleted_at IS NOT NULL',[id]);
   await client.query('UPDATE chat_participants SET last_read_sequence=greatest(last_read_sequence,$3),last_read_at=now() WHERE conversation_id=$1 AND user_id=$2',[id,user.id,row.sequence]);
   const recipients=(await client.query('SELECT user_id FROM chat_participants WHERE conversation_id=$1 AND user_id<>$2 AND left_at IS NULL',[id,user.id])).rows.map(r=>r.user_id);
   await this.audit.recordAuditIntent({action:'CHAT_MESSAGE_CREATED',entityType:'chat_message',entityId:row.id,actorId:user.id,newValue:{conversationId:id,recipientUserIds:recipients,...(voice?{voice:true}:{})}},client);
   return {...row,alreadySent:false,...senderFields(await memberNames(this.db,[user.id],user.id,client),user.id)};
  };
  if(transactionClient)return work(transactionClient);
  const result=await this.db.transaction(work);
  if(!result.alreadySent){
   await this.events?.publish(id,'message','sequence' in result?result.sequence:undefined);
   if(eventId!==null){
    this.analytics?.record(AnalyticsEventName.CHAT_FROM_EVENT,user.id,{action:'card_shared'});
   }
  }
  return result;
 }
 /** Delivery means an authenticated client acknowledges specific received records,
  * never that a socket write or an external push provider succeeded. */
 async delivered(id:string,user:AuthenticatedUser,body:any){
  allowedFields(body,['messageIds']);
  const ids=body.messageIds;
  if(!Array.isArray(ids)||ids.length<1||ids.length>100||new Set(ids).size!==ids.length)throw new BadRequestException('Acknowledge 1 to 100 distinct messages');
  ids.forEach(value=>uuid(value,'message'));
  const work = async () => {
  return this.tx(id,'receipt',async client=>{
   await this.access(id,user,client);
   const visible=(await client.query(`SELECT m.id FROM chat_messages m JOIN chat_participants p ON p.conversation_id=m.conversation_id AND p.user_id=$2
    WHERE m.conversation_id=$1 AND m.id=ANY($3::uuid[]) AND m.sequence>p.history_from_sequence`,[id,user.id,ids])).rows;
   if(visible.length!==ids.length)throw new BadRequestException('Only received conversation history can be acknowledged');
   await client.query(`INSERT INTO chat_message_deliveries(message_id,user_id) SELECT id,$2 FROM chat_messages WHERE id=ANY($1::uuid[])
    ON CONFLICT(message_id,user_id) DO NOTHING`,[ids,user.id]);
   return {success:true};
  });
  };
  return this.rateLimiter ? this.rateLimiter.run('chatSignals', user.id, work) : work();
 }
 async read(id:string,user:AuthenticatedUser,sequence:number){
  if(!Number.isSafeInteger(sequence)||sequence<0)throw new BadRequestException('Invalid read cursor');
  const work = async () => {
  return this.tx(id,'receipt',async client=>{
   await this.access(id,user,client);
   if(sequence===0)return {success:true};
   const visible=(await client.query(`SELECT m.id FROM chat_messages m JOIN chat_participants p ON p.conversation_id=m.conversation_id AND p.user_id=$2
    WHERE m.conversation_id=$1 AND m.sequence=$3 AND m.sequence>p.history_from_sequence`,[id,user.id,sequence])).rows[0];
   if(!visible)throw new BadRequestException('Cannot acknowledge unavailable or future messages');
   // Read is a cumulative acknowledgement of authorized history through this
   // record. It also implies delivery; delivery alone never changes unread state.
   await client.query(`INSERT INTO chat_message_deliveries(message_id,user_id)
    SELECT m.id,$2 FROM chat_messages m JOIN chat_participants p ON p.conversation_id=m.conversation_id AND p.user_id=$2
    WHERE m.conversation_id=$1 AND m.sequence<=$3 AND m.sequence>p.history_from_sequence
    ON CONFLICT(message_id,user_id) DO NOTHING`,[id,user.id,sequence]);
   await client.query('UPDATE chat_participants SET last_read_sequence=greatest(last_read_sequence,$3),last_read_at=now() WHERE conversation_id=$1 AND user_id=$2',[id,user.id,sequence]);
   // Reading the chat also reads its notices.
   await client.query(`UPDATE notification_inbox SET read_at=now() WHERE recipient_user_id=$2 AND read_at IS NULL AND category='CHAT'
    AND chat_message_id IN (SELECT id FROM chat_messages WHERE conversation_id=$1 AND sequence<=$3)`,[id,user.id,sequence]);
   return {success:true};
  });
  };
  return this.rateLimiter ? this.rateLimiter.run('chatSignals', user.id, work) : work();
 }
 async removeMessage(id:string,messageId:string,user:AuthenticatedUser){
  uuid(messageId);return this.tx(id,'message',async client=>{
   await this.access(id,user,client);
   const row=(await client.query('UPDATE chat_messages SET deleted_at=coalesce(deleted_at,now()) WHERE conversation_id=$1 AND id=$2 AND sender_id=$3 RETURNING id',[id,messageId,user.id])).rows[0];
   if(!row)throw new NotFoundException('Own message not found');
   await this.audit.recordAuditIntent({action:'CHAT_MESSAGE_DELETED',entityType:'chat_message',entityId:messageId,actorId:user.id},client);return {success:true};
  });
 }
 /** MSG-08: delete a direct conversation for the caller only. Their history is cut off at the latest message; the
  * other side keeps everything. Retention hard-deletes it once both sides have deleted it. */
 async deleteConversation(id:string,user:AuthenticatedUser){
  return this.tx(id,'membership',async client=>{
   const row=await this.participantAccess(id,user,client);
   if(row.conversation_type!=='DIRECT')throw new BadRequestException('Only direct conversations can be deleted; leave a group instead');
   await client.query(`UPDATE chat_participants SET conversation_deleted_at=COALESCE(conversation_deleted_at,now()),
     history_from_sequence=greatest(history_from_sequence,(SELECT COALESCE(max(sequence),0) FROM chat_messages WHERE conversation_id=$1)),
     last_read_sequence=greatest(last_read_sequence,(SELECT COALESCE(max(sequence),0) FROM chat_messages WHERE conversation_id=$1))
     WHERE conversation_id=$1 AND user_id=$2`,[id,user.id]);
   await this.audit.recordAuditIntent({action:'CHAT_CONVERSATION_DELETED_FOR_MEMBER',entityType:'chat_conversation',entityId:id,actorId:user.id},client);
   return {success:true};
  });
 }
 /** MSG-08: the owner closes a group. It stops accepting messages; retention deletes it 90 days later. */
 async closeGroup(id:string,user:AuthenticatedUser,body:unknown){
  allowedFields(body,['version']);
  const version=(body as {version?:number}).version;
  return this.tx(id,'conversation',async client=>{
   const row=await this.groupAuthority(id,user,client,version,true);
   if(row.conversation_type==='FAMILY_BRANCH')throw new BadRequestException('A branch group cannot be closed');
   if(row.closed_at)throw new ConflictException('Group is already closed');
   await client.query('UPDATE chat_conversations SET closed_at=now() WHERE id=$1',[id]);
   return this.groupChange(row,user,'CHAT_GROUP_CLOSED',{},client);
  });
 }
 async leave(id:string,user:AuthenticatedUser){
  return this.tx(id,'membership',async client=>{
   const row=await this.access(id,user,client);
   const p=(await client.query('SELECT group_role FROM chat_participants WHERE conversation_id=$1 AND user_id=$2',[id,user.id])).rows[0];
   if(row.is_group&&p.group_role==='OWNER')throw new ConflictException('Transfer ownership before leaving the group');
   await this.media.revoke(client,id,row.is_group ? user.id : undefined);
   await client.query("UPDATE chat_participants SET left_at=NOW(),group_role='MEMBER' WHERE conversation_id=$1 AND user_id=$2",[id,user.id]);
   if(row.is_group)await this.groupChange(row,user,'CHAT_MEMBER_LEFT',{memberUserId:user.id},client);
   return {success:true};
  });
 }
 /** Lists people this member has blocked, using the same privacy-safe member names as chat. */
 async listBlocks(user:AuthenticatedUser){
  member(user);
  const rows=(await this.db.query<{blocked_id:string}>(
   'SELECT blocked_id FROM chat_blocks WHERE blocker_id=$1 ORDER BY created_at DESC, blocked_id LIMIT 200',[user.id])).rows;
  const names=await memberNames(this.db,rows.map(r=>r.blocked_id),user.id);
  return {items:rows.map(r=>{
   const found=names.get(r.blocked_id)??HIDDEN_NAME;
   return {userId:r.blocked_id,name:found.name,nameNepali:found.nepali,nameEnglish:found.english};
  })};
 }

 /** Shared block operation reused by normal chat and distant-join unplaced chat. */
 async applyBlock(blockerId:string,targetId:string){
  uuid(targetId,'member');
  if(targetId===blockerId)throw new BadRequestException('You cannot block yourself');
  return this.db.transaction(async client=>{
   const target=(await client.query('SELECT id FROM user_accounts WHERE id=$1 AND deleted_at IS NULL FOR SHARE',[targetId])).rows[0];
   if(!target)throw new NotFoundException('Member not found');
   // The same locks, in the same order, as opening a direct chat or starting a call in it.
   await client.query('SELECT pg_advisory_xact_lock(hashtextextended($1,0))',[`chat:${[blockerId,targetId].sort().join(':')}`]);
   const direct=(await client.query<{id:string}>(
    `SELECT c.id FROM chat_conversations c
     JOIN chat_participants a ON a.conversation_id=c.id AND a.user_id=$1
     JOIN chat_participants b ON b.conversation_id=c.id AND b.user_id=$2
     WHERE c.conversation_type='DIRECT' ORDER BY c.id FOR UPDATE OF c`,[blockerId,targetId])).rows;
   for(const conv of direct)await this.media.revoke(client,conv.id);
   await client.query('INSERT INTO chat_blocks(blocker_id,blocked_id) VALUES($1,$2) ON CONFLICT DO NOTHING',[blockerId,targetId]);
   return direct;
  }).then(async direct=>{
   // Open sockets and calls look again at once, as they do for a block made inside the chat.
   for(const conv of direct)await this.events?.publish(conv.id,'membership');
   return {success:true as const};
  });
 }

 /** Shared unblock operation reused by normal chat and distant-join unplaced chat. */
 async removeBlock(blockerId:string,targetIdRaw:string){
  const targetId=uuid(targetIdRaw,'member');
  await this.db.query('DELETE FROM chat_blocks WHERE blocker_id=$1 AND blocked_id=$2',[blockerId,targetId]);
  return {success:true as const};
 }

 /** Shared message report operation reused by normal chat and distant-join unplaced chat. */
 async insertMessageReport(client:PoolClient,conversationId:string,messageId:string,reporterId:string,body:unknown){
  allowedFields(body,['reason']);uuid(messageId,'message');
  const reason=textField((body as {reason?:unknown}).reason,'Report reason',1000);
  const message=(await client.query(`SELECT m.id FROM chat_messages m JOIN chat_participants p ON p.conversation_id=m.conversation_id AND p.user_id=$3
   WHERE m.conversation_id=$1 AND m.id=$2 AND m.deleted_at IS NULL AND m.sequence>p.history_from_sequence`,[conversationId,messageId,reporterId])).rows[0];
  if(!message)throw new NotFoundException('Visible message not found');
  await assertReportQuota(client,reporterId);
  const report=(await client.query(`INSERT INTO chat_message_reports(message_id,reporter_id,reason) VALUES($1,$2,$3)
   ON CONFLICT(message_id,reporter_id) DO NOTHING RETURNING id,status`,[messageId,reporterId,reason])).rows[0];
  if(!report)return {alreadyReported:true as const};
  await this.audit.recordAuditIntent({action:'CHAT_MESSAGE_REPORTED',entityType:'chat_report',entityId:report.id,actorId:reporterId},client);
  return {...report,alreadyReported:false as const};
 }

 /** Applies the existing chat block rule to another member (revoking shared direct-chat media too). */
 async blockUser(user:AuthenticatedUser,body:unknown){
  member(user);
  allowedFields(body,['userId']);
  const targetId=uuid((body as {userId?:unknown}).userId,'member');
  return this.applyBlock(user.id,targetId);
 }

 /** Removes only the caller's own block; the other person's block, if any, stays. */
 async unblockUser(user:AuthenticatedUser,targetIdRaw:string){
  member(user);
  return this.removeBlock(user.id,targetIdRaw);
 }

 async block(id:string,user:AuthenticatedUser){
  return this.tx(id,'membership',async client=>{
   const conv=await this.access(id,user,client);if(conv.conversation_type!=='DIRECT')throw new BadRequestException('Only direct conversations can be blocked');
   await this.media.revoke(client,id);
   await client.query('INSERT INTO chat_blocks(blocker_id,blocked_id) SELECT $2,user_id FROM chat_participants WHERE conversation_id=$1 AND user_id<>$2 ON CONFLICT DO NOTHING',[id,user.id]);return {success:true};
  });
 }

 /** Only removes the caller's own block; the other person's block, if any, stays. */
 async unblock(id:string,user:AuthenticatedUser){
  return this.tx(id,'membership',async client=>{
   const conv=await this.access(id,user,client);if(conv.conversation_type!=='DIRECT')throw new BadRequestException('Only direct conversations can be unblocked');
   await client.query('DELETE FROM chat_blocks WHERE blocker_id=$2 AND blocked_id IN (SELECT user_id FROM chat_participants WHERE conversation_id=$1 AND user_id<>$2)',[id,user.id]);return {success:true};
  });
 }

 /** Group authority is conversation-specific. Platform administrators cannot
  * inspect or manage a private group without active membership. */
 private viewer(user:AuthenticatedUser):ViewerContext{
  return {userId:user.id,personId:user.personId,roles:user.roles,roleAssignments:user.roleAssignments,branchIds:user.branchIds,isVerifiedMember:true};
 }
 private async eligiblePerson(personId:string,viewer:ViewerContext,client:PoolClient){
  const person=await this.genealogy.getOpenPerson(uuid(personId,'person'),viewer);
  return this.adultMember(person.id,client);
 }
 /** No family rule: used for someone who is in the group already. */
 private async adultMember(personId:string,client:PoolClient){
  const row=(await client.query(`SELECT p.*,u.id AS account_id FROM user_accounts u JOIN persons p ON p.id=${accountPersonSql('u')}
   WHERE p.id=$1 AND p.is_archived=FALSE AND u.is_active=TRUE AND u.is_suspended=FALSE AND u.deleted_at IS NULL
    AND EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=u.id AND r.role NOT IN ('GUEST','REGISTERED_USER'))`,[personId])).rows[0];
  if(!row||this.privacy.isMinorOrUncertainAge(row))throw new BadRequestException('This profile is unavailable for group chat');
  return row;
 }
 private async groupChange(row:any,user:AuthenticatedUser,action:string,value:any,client:PoolClient){
  const updated=(await client.query('UPDATE chat_conversations SET version=version+1,updated_at=NOW() WHERE id=$1 RETURNING version',[row.id])).rows[0];
  await this.audit.recordAuditIntent({action,entityType:'chat_conversation',entityId:row.id,actorId:user.id,
   newValue:{...value,version:updated.version}},client);
  return {success:true,version:updated.version};
 }
 private async groupAuthority(id:string,user:AuthenticatedUser,client:PoolClient,version?:number,ownerOnly=false){
  const row=await this.access(id,user,client);
  if(!row.is_group)throw new BadRequestException('Group action requires a group conversation');
  const role=(await client.query('SELECT group_role FROM chat_participants WHERE conversation_id=$1 AND user_id=$2',[id,user.id])).rows[0].group_role;
  if(!['OWNER','ADMIN'].includes(role)||ownerOnly&&role!=='OWNER')throw new ForbiddenException(ownerOnly?'Group owner authority required':'Group administrator authority required');
  if(!Number.isInteger(version)||version!==row.version)throw new ConflictException('Group changed; reload before managing it');
  return {...row,actor_group_role:role};
 }
 private async assertOneFamily(accounts:string[],client:PoolClient){
  if((await client.query(noSharedFamilySql('$1::uuid[]'),[accounts]))?.rows?.length)throw new ForbiddenException('One or more selected members are unavailable');
 }
 async createGroup(user:AuthenticatedUser,body:any){
  if(body.personId||body.branchId)throw new BadRequestException('Private groups use selected member profiles');
  const title=textField(body.title,'Title',150);
  const description=body.description===undefined?'':textField(body.description,'Description',1000,0);
  const ids=body.memberPersonIds;
  if(!Array.isArray(ids)||ids.length<1||ids.length>49||new Set(ids).size!==ids.length)throw new BadRequestException('Select 1 to 49 distinct other members');
  const work = async () => {
  ids.forEach(id=>uuid(id,'person'));
  return this.db.transaction(async client=>{
   await lockContentActor(client);
   const self=(await client.query(`SELECT ${accountPersonSql('u')} AS person_id FROM user_accounts u WHERE id=$1`,[user.id])).rows[0];
   if(!self?.person_id)throw new ForbiddenException('A verified adult profile is required to create a group');
   await this.adultMember(self.person_id,client);
   const viewer=await this.genealogy.withCircles(this.viewer(user),client)??this.viewer(user);
   const members=[];
   for(const id of ids){
    const target=await this.eligiblePerson(id,viewer,client);
    if(target.account_id===user.id)throw new BadRequestException('The creator is already the group owner');
    if(members.includes(target.account_id))throw new BadRequestException('Select distinct eligible members; merged profiles may identify the same account');
    if((await client.query('SELECT 1 FROM chat_blocks WHERE (blocker_id=$1 AND blocked_id=$2) OR (blocker_id=$2 AND blocked_id=$1)',[user.id,target.account_id])).rows.length)throw new ForbiddenException('Group invitation is blocked');
    members.push(target.account_id);
   }
   await this.assertOneFamily([user.id,...members],client);
   const row=(await client.query(`INSERT INTO chat_conversations(conversation_type,is_group,created_by,title,description${chatSourceColumnsSql()})
    VALUES('GROUP',TRUE,$1,$2,$3${chatSourceValuesSql()}) RETURNING *`,[user.id,title,description])).rows[0];
   await client.query("INSERT INTO chat_participants(conversation_id,user_id,group_role) VALUES($1,$2,'OWNER')",[row.id,user.id]);
   for(const id of members)await client.query("INSERT INTO chat_participants(conversation_id,user_id) VALUES($1,$2)",[row.id,id]);
   await this.audit.recordAuditIntent({action:'CHAT_GROUP_CREATED',entityType:'chat_conversation',entityId:row.id,actorId:user.id,
    newValue:{memberUserIds:members,version:1}},client);
   return {id:row.id,type:'GROUP',title:row.title,description:row.description,isParticipant:true,myRole:'OWNER',version:1};
  });
  };
  return this.rateLimiter ? this.rateLimiter.run('chatGroups', user.id, work) : work();
 }
 async info(id:string,user:AuthenticatedUser){
  const row=await this.access(id,user);
  const myState=(await this.db.query(`SELECT group_role,coalesce(last_read_sequence,0)::float8 AS last_read_sequence,
   muted_forever,muted_until,(muted_forever=TRUE OR (muted_until IS NOT NULL AND muted_until>clock_timestamp())) AS is_muted
   FROM chat_participants WHERE conversation_id=$1 AND user_id=$2`,[id,user.id])).rows[0];
  const role=myState.group_role;
  const rows=(await this.db.query<MinorFacts&{userId:string;role:string}>(`SELECT p.user_id AS "userId",p.group_role AS role,
   person.living_status,person.is_minor_protected,person.birth_date_ad,person.birth_date_bs,person.birth_year_bs
   FROM chat_participants p JOIN user_accounts u ON u.id=p.user_id LEFT JOIN persons person ON person.id=${accountPersonSql('u')}
   WHERE p.conversation_id=$1 AND p.left_at IS NULL AND p.removed_at IS NULL
   ORDER BY CASE p.group_role WHEN 'OWNER' THEN 0 WHEN 'ADMIN' THEN 1 ELSE 2 END,p.user_id LIMIT 200`,[id])).rows;
  // The same names as everywhere else in chat; a member under 18 is shown by name to nobody but themself.
  const names=await memberNames(this.db,rows.map(r=>r.userId),user.id);
  const members=rows.map(r=>{
   const found=r.userId!==user.id&&isLivingMinor(r)?HIDDEN_NAME:names.get(r.userId)??HIDDEN_NAME;
   return {userId:r.userId,role:r.role,name:found.name??'Member',nameNepali:found.nepali,nameEnglish:found.english};
  });
  // The number is of those this member may see (branch-wall.ts).
  const count=(await this.db.query('SELECT count(*)::int AS count FROM chat_participants WHERE conversation_id=$1 AND left_at IS NULL AND removed_at IS NULL AND NOT (user_id = ANY($2::uuid[]))',
   [id,(await branchHidden(this.db,user.id)).accounts])).rows[0].count;
  return {id:row.id,type:row.conversation_type,eventId:row.event_id??null,title:row.title,description:row.description,version:row.version,
   myRole:role,lastReadSequence:myState.last_read_sequence,...formatMuteState(myState),canManage:row.is_group&&['OWNER','ADMIN'].includes(role),isOwner:row.is_group&&role==='OWNER',members,memberCount:count};
 }
 async mute(id:string,user:AuthenticatedUser,body:unknown):Promise<ChatMuteState>{
  allowedFields(body,['duration']);
  const duration=parseMuteDuration((body as {duration?:unknown}).duration);
  // Private per-member preference: update inside a transaction with row lock, without notifying other members.
  return this.db.transaction(async client=>{
   await this.access(id,user,client);
   await client.query('SELECT user_id FROM chat_participants WHERE conversation_id=$1 AND user_id=$2 FOR UPDATE',[id,user.id]);
   const updated=(await client.query(`UPDATE chat_participants SET
    muted_forever=CASE WHEN $3='forever' THEN TRUE ELSE FALSE END,
    muted_until=CASE WHEN $3='8h' THEN clock_timestamp()+INTERVAL '8 hours'
      WHEN $3='1w' THEN clock_timestamp()+INTERVAL '7 days'
      ELSE NULL END
    WHERE conversation_id=$1 AND user_id=$2 AND left_at IS NULL AND removed_at IS NULL
    RETURNING muted_forever,muted_until,(muted_forever=TRUE OR (muted_until IS NOT NULL AND muted_until>clock_timestamp())) AS is_muted`,[id,user.id,duration])).rows[0];
   if(!updated)throw new NotFoundException('Conversation not found');
   return formatMuteState(updated);
  });
 }
 async updateGroup(id:string,user:AuthenticatedUser,body:any){
  allowedFields(body,['version','title','description']);
  if(body.title===undefined&&body.description===undefined)throw new BadRequestException('Group settings are required');
  const title=body.title===undefined?undefined:textField(body.title,'Title',150);
  const description=body.description===undefined?undefined:textField(body.description,'Description',1000,0);
  return this.tx(id,'conversation',async client=>{
   const row=await this.groupAuthority(id,user,client,body.version);
   await client.query('UPDATE chat_conversations SET title=$2,description=$3 WHERE id=$1',[id,title??row.title,description??row.description]);
   return this.groupChange(row,user,'CHAT_GROUP_SETTINGS_CHANGED',{},client);
  });
 }
 async addMember(id:string,user:AuthenticatedUser,body:any){
  allowedFields(body,['version','personId']);uuid(body.personId,'person');
  return this.tx(id,'membership',async client=>{
   const row=await this.groupAuthority(id,user,client,body.version);
   const target=await this.eligiblePerson(body.personId,this.viewer(user),client);
   if(row.branch_id&&!(await client.query(`SELECT 1 FROM user_roles WHERE user_id=$1 AND
    (branch_id=$2 OR role IN ('SUPER_ADMIN','CENTRAL_ADMIN')) AND role NOT IN ('GUEST','REGISTERED_USER')`,[target.account_id,row.branch_id])).rows.length)throw new ForbiddenException('Member is outside the group branch');
   if((await client.query('SELECT 1 FROM chat_blocks WHERE (blocker_id=$1 AND blocked_id=$2) OR (blocker_id=$2 AND blocked_id=$1)',[user.id,target.account_id])).rows.length)throw new ForbiddenException('Group invitation is blocked');
   const previous=(await client.query('SELECT * FROM chat_participants WHERE conversation_id=$1 AND user_id=$2',[id,target.account_id])).rows[0];
   if(previous&&!previous.left_at)throw new ConflictException('Member is already in the group');
   const current=(await client.query('SELECT user_id FROM chat_participants WHERE conversation_id=$1 AND left_at IS NULL',[id])).rows;
   await this.assertOneFamily([...current.map((m:{user_id:string})=>m.user_id),target.account_id],client);
   if(row.conversation_type==='GROUP'&&(await client.query('SELECT count(*)::int AS count FROM chat_participants WHERE conversation_id=$1 AND left_at IS NULL',[id])).rows[0].count>=50)throw new ConflictException('Private groups support up to 50 members');
   const boundary=row.conversation_type==='GROUP'?(await client.query('SELECT COALESCE(MAX(sequence),0) AS sequence FROM chat_messages WHERE conversation_id=$1',[id])).rows[0].sequence:0;
   await client.query(`INSERT INTO chat_participants(conversation_id,user_id,history_from_sequence) VALUES($1,$2,$3)
    ON CONFLICT(conversation_id,user_id) DO UPDATE SET left_at=NULL,removed_at=NULL,group_role='MEMBER',joined_at=NOW(),history_from_sequence=$3`,[id,target.account_id,boundary]);
   return this.groupChange(row,user,'CHAT_GROUP_MEMBER_ADDED',{memberUserId:target.account_id},client);
  });
 }
 async removeMember(id:string,targetId:string,user:AuthenticatedUser,body:any){
  allowedFields(body,['version']);uuid(targetId,'member');
  return this.tx(id,'membership',async client=>{
   const row=await this.groupAuthority(id,user,client,body.version);
   const target=(await client.query('SELECT * FROM chat_participants WHERE conversation_id=$1 AND user_id=$2 AND left_at IS NULL',[id,targetId])).rows[0];
   if(!target)throw new NotFoundException('Current group member not found');
   if(targetId===user.id||target.group_role==='OWNER'||row.actor_group_role==='ADMIN'&&target.group_role!=='MEMBER')throw new ForbiddenException('Cannot remove this member; transfer ownership or leave instead');
   await this.media.revoke(client,id,targetId);
   await client.query("UPDATE chat_participants SET left_at=NOW(),removed_at=NOW(),group_role='MEMBER' WHERE conversation_id=$1 AND user_id=$2",[id,targetId]);
   return this.groupChange(row,user,'CHAT_GROUP_MEMBER_REMOVED',{memberUserId:targetId},client);
  });
 }
 async setMemberRole(id:string,targetId:string,user:AuthenticatedUser,body:any){
  allowedFields(body,['version','role']);uuid(targetId,'member');
  if(!['ADMIN','MEMBER'].includes(body.role))throw new BadRequestException('Choose ADMIN or MEMBER; ownership uses transfer');
  return this.tx(id,'membership',async client=>{
   const row=await this.groupAuthority(id,user,client,body.version,true);
   if(body.role==='ADMIN'){
    const target=(await client.query(`SELECT ${accountPersonSql('u')} AS person_id FROM chat_participants p JOIN user_accounts u ON u.id=p.user_id WHERE p.conversation_id=$1 AND p.user_id=$2 AND p.left_at IS NULL`,[id,targetId])).rows[0];
    if(!target?.person_id)throw new NotFoundException('Eligible current member not found');
    await this.adultMember(target.person_id,client);
    if(row.branch_id&&!(await client.query("SELECT 1 FROM user_roles WHERE user_id=$1 AND (branch_id=$2 OR role IN ('SUPER_ADMIN','CENTRAL_ADMIN')) AND role NOT IN ('GUEST','REGISTERED_USER')",[targetId,row.branch_id])).rows.length)throw new ForbiddenException('Member is outside the group branch');
   }
   const changed=(await client.query(`UPDATE chat_participants SET group_role=$3 WHERE conversation_id=$1 AND user_id=$2
    AND left_at IS NULL AND removed_at IS NULL AND group_role<>'OWNER' RETURNING user_id`,[id,targetId,body.role])).rows[0];
   if(!changed)throw new NotFoundException('Eligible current member not found');
   return this.groupChange(row,user,'CHAT_GROUP_ROLE_CHANGED',{memberUserId:targetId,role:body.role},client);
  });
 }
 async transferOwner(id:string,user:AuthenticatedUser,body:any){
  allowedFields(body,['version','userId']);uuid(body.userId,'member');
  return this.tx(id,'membership',async client=>{
   const row=await this.groupAuthority(id,user,client,body.version,true);
   if(body.userId===user.id)throw new BadRequestException('Choose another current member');
   const target=(await client.query(`SELECT ${accountPersonSql('u')} AS person_id FROM chat_participants p JOIN user_accounts u ON u.id=p.user_id
    WHERE p.conversation_id=$1 AND p.user_id=$2 AND p.left_at IS NULL AND p.removed_at IS NULL`,[id,body.userId])).rows[0];
   if(!target?.person_id)throw new NotFoundException('Eligible current member not found');
   await this.adultMember(target.person_id,client);
   if(row.branch_id&&!(await client.query("SELECT 1 FROM user_roles WHERE user_id=$1 AND (branch_id=$2 OR role IN ('SUPER_ADMIN','CENTRAL_ADMIN')) AND role NOT IN ('GUEST','REGISTERED_USER')",[body.userId,row.branch_id])).rows.length)throw new ForbiddenException('Member is outside the group branch');
   await client.query("UPDATE chat_participants SET group_role='ADMIN' WHERE conversation_id=$1 AND user_id=$2",[id,user.id]);
   await client.query("UPDATE chat_participants SET group_role='OWNER' WHERE conversation_id=$1 AND user_id=$2",[id,body.userId]);
   return this.groupChange(row,user,'CHAT_GROUP_OWNER_TRANSFERRED',{previousOwnerUserId:user.id,ownerUserId:body.userId},client);
  });
 }
 async reportMessage(id:string,messageId:string,user:AuthenticatedUser,body:any){
  allowedFields(body,['reason']);uuid(messageId,'message');textField(body.reason,'Report reason',1000);
  return this.db.transaction(async client=>{
   await this.access(id,user,client);
   return this.insertMessageReport(client,id,messageId,user.id,body);
  });
 }
 async reviewReports(user:AuthenticatedUser,reportId?:string){
  member(user);
  const families=administeredFamilies(user),central=canModerate(user);
  if(!central&&!families.length)throw new ForbiddenException('Central moderation authority required');
  const behind=await branchHidden(this.db,user.id);
  if(reportId)return this.reportedMessage(uuid(reportId,'report'),user.id,central,families,behind);
  // Only the explicitly reported record is disclosed, never surrounding history.
  // A report whose sender or unplaced inviter is behind a private branch hidden from this moderator is withheld.
  return (await this.db.query(`SELECT r.id,r.reason,r.status,r.created_at AS "createdAt",r.resolved_at AS "resolvedAt",
   EXISTS(SELECT 1 FROM chat_message_attachments link JOIN media_assets a ON a.id=link.asset_id WHERE link.message_id=m.id AND m.deleted_at IS NULL AND a.quarantine_status='CLEAN' AND a.retention_status='ACTIVE') AS "hasAttachment",
   CASE WHEN m.deleted_at IS NULL THEN m.message_text ELSE '' END AS content,m.deleted_at IS NOT NULL AS "isDeleted"
   FROM chat_message_reports r JOIN chat_messages m ON m.id=r.message_id
   WHERE ${mayModerateMessageSql('$1::uuid','m','$2','$3')}
     AND NOT ${chatMessageHiddenByBranchSql('m','$4','$5')}
   ORDER BY r.created_at DESC,r.id LIMIT 100`,[user.id,central,families,behind.persons,behind.accounts])).rows;
 }
 /**
  * One case for the phone's review page: the reports of the same message as `reportId`, under the list's walls, without
  * the reader's own report. Beside the message itself it says who sent it and in what kind of chat, nothing around it.
  */
 private async reportedMessage(reportId:string,userId:string,central:boolean,families:string[],behind:{persons:string[];accounts:string[]}){
  const rows=(await this.db.query<{senderId:string}&Record<string,unknown>>(`SELECT r.id,r.reason,r.status,r.created_at AS "createdAt",r.resolved_at AS "resolvedAt",
   m.id AS "messageId",m.sender_id AS "senderId",m.sender_id=$1 AS "ownMessage",
   c.conversation_type AS "chatType",m.deleted_at IS NOT NULL AS "isDeleted",CASE WHEN m.deleted_at IS NULL THEN m.message_text ELSE '' END AS content,
   CASE WHEN m.deleted_at IS NULL THEN (SELECT json_strip_nulls(json_build_object('mimeType',a.mime_type,'fileName',a.file_name,
       'durationSeconds',(SELECT u.duration_seconds FROM chat_attachment_uploads u WHERE u.asset_id=a.id)))
     FROM chat_message_attachments link JOIN media_assets a ON a.id=link.asset_id
     WHERE link.message_id=m.id AND a.quarantine_status='CLEAN' AND a.retention_status='ACTIVE' LIMIT 1) END AS attachment
   FROM chat_message_reports r JOIN chat_messages m ON m.id=r.message_id JOIN chat_conversations c ON c.id=m.conversation_id
   WHERE ${mayModerateMessageSql('$1::uuid','m','$2','$3')}
     AND NOT ${chatMessageHiddenByBranchSql('m','$4','$5')}
     AND r.message_id IN (SELECT message_id FROM chat_message_reports WHERE id=$6)
     AND r.reporter_id IS DISTINCT FROM $1
   ORDER BY r.created_at,r.id LIMIT 100`,[userId,central,families,behind.persons,behind.accounts,reportId])).rows;
  const names=await memberNames(this.db,rows.map(row=>row.senderId),userId);
  return rows.map(({senderId,...row})=>{const name=names.get(senderId);return {...row,senderNameNepali:name?.nepali??null,senderNameEnglish:name?.english??null};});
 }
 async resolveReport(reportId:string,user:AuthenticatedUser,body:any,keep=false){
  member(user);uuid(reportId,'report');allowedFields(body,['decision','note']);
  const families=administeredFamilies(user),central=canModerate(user);
  if(!central&&!families.length)throw new ForbiddenException('Central moderation authority required');
  if(!['DISMISSED','REMOVED'].includes(body.decision))throw new BadRequestException('Choose DISMISSED or REMOVED');
  const note=textField(body.note,'Moderation note',1000);
  return this.db.transaction(async client=>{
   await lockContentActor(client);
   const report=(await client.query('SELECT * FROM chat_message_reports WHERE id=$1 FOR UPDATE',[reportId])).rows[0];
   if(!report)throw new NotFoundException('Report not found');
   if(report.reporter_id===user.id)throw new ForbiddenException('Another moderator must review your report');
   const message=(await client.query('SELECT sender_id,deleted_at FROM chat_messages WHERE id=$1 FOR UPDATE',[report.message_id])).rows[0];
   if(message.sender_id===user.id)throw new ForbiddenException('Another moderator must review your message');
   const behind=await branchHidden(client,user.id);
   // The main admin decides about the first family's messages, a family's admin about their own family's; any
   // other report (or one from a private branch hidden from them) does not exist for them.
   if(!(await client.query(`SELECT 1 FROM chat_messages m WHERE m.id=$1 AND ${mayModerateMessageSql('$2::uuid','m','$3','$4')} AND NOT ${chatMessageHiddenByBranchSql('m','$5','$6')}`,[report.message_id,user.id,central,families,behind.persons,behind.accounts])).rows.length)throw new NotFoundException('Report not found');
   // Only after the walls: a decided report outside them must not say that it exists.
   if(report.status!=='OPEN')throw new ConflictException('Report already resolved');
   if(keep&&body.decision==='DISMISSED'&&message.deleted_at)throw contentAlreadyRemoved();
   if(body.decision==='REMOVED'){
    await client.query('UPDATE chat_messages SET deleted_at=coalesce(deleted_at,NOW()) WHERE id=$1',[report.message_id]);
    await client.query(`UPDATE elder_question_answers SET hidden_at=coalesce(hidden_at,NOW()),hidden_by=coalesce(hidden_by,$2),
     audio_access_version=audio_access_version+1,updated_at=NOW() WHERE answer_message_id=$1`,[report.message_id,user.id]);
   }
   await client.query('UPDATE chat_message_reports SET status=$2,resolved_by=$3,resolved_at=NOW(),resolution_note=$4 WHERE id=$1',[reportId,body.decision,user.id,note]);
   await this.audit.recordAuditIntent({action:'CHAT_REPORT_RESOLVED',entityType:'chat_report',entityId:reportId,actorId:user.id,newValue:{decision:body.decision}},client);
   return {success:true};
  });
 }

}
