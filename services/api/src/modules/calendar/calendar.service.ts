import { loadCalendarPage, inviterHostsSql, type CalendarDetailData } from './calendar-page';
import { invitationSql, countsSql, proxiesSql, calendarManagementGrantSql, selectionSql, invitedIdsSql } from './calendar-detail-sql';
import { lockContentActor } from '../../common/family/content-actor';
import { accountPersonSql, selectedContentFamilySql, selectedRoleSql, requestPlace, contentSourceColumnsSql, contentSourceValueSql, selectedAccountRolesSql } from '../../common/family/request-place';
import { branchHiddenSql, branchHidden } from '../../database/repositories/branch-wall';
import { accountFamiliesSql, familyForWrite, inFamilySql } from '../../database/repositories/families';
import { searchPattern } from '../../common/search/feed-search';
import type { PoolClient, QueryResultRow } from 'pg';
import { createHash } from 'crypto';
import { ApplicationSettingsService } from '../application-settings/application-settings.service';
import { familyReachColumnsSql, familyReachOf } from '../application-settings';
import { CalendarAudienceService } from './calendar-audience.service';
import { dropRemovedGuests, followEventReply } from '../chat';
import { bsInstantRange,calendarPeriod,periodCursor } from './calendar-period';
import { validateViewerTimeZone,withDeviceLocal } from './calendar-local-time';
import { BS_CALENDAR_DATASET_VERSION, adToBs, bsToAd, bsToAdApproved, getBsYearConfidence, isValidBsDate } from '@kashyap/localization';
import { Injectable, Optional, BadRequestException, NotFoundException, ForbiddenException, ConflictException } from '@nestjs/common';
import { DatabaseService } from '../../database/database.service';
import { AuthenticatedUser } from '../auth/decorators/current-user.decorator';
import { AnalyticsAudiencePreset, AnalyticsEventName, AnalyticsRecipientBucket, AnalyticsRsvpFirstOrChange, AnalyticsRsvpVia, CreateCalendarEventDto, ResolveCalendarCreationDto, CalendarCreationResolutionDto, CalendarEventDetailDto, CalendarEventRosterDto, CalendarEventRsvpDto, EventAudienceScope, ErrorCode, LivingStatus, PrivacyVisibility, Role, EventType } from '@kashyap/contracts';
import { AnalyticsService, recipientBucket } from '../analytics';
import { FamilyCirclesService, PersonPhotoService, PrivacyEngineService, type ViewerContext } from '../genealogy';
import { accountMinorSql } from '../../common/privacy/known-minor';
import { CalendarDeliveryService } from './calendar-delivery.service';
import {
  eventVisibility,
  eventViewableOrSuperAdmin,
  eventListVisibility,
  recurrenceVisibility,
  syncLateClaimerCalendarInbox,
  syncLateClaimerReminders,
} from './calendar-eligibility';
import { SqlQueryExecutor } from './calendar-late-claimer';
import { assertMemberForWideScope, assertOrganizerLinkedForFamilyScope, isFamilyAudienceScope } from './calendar-organizer-policy';
import {
  LoadedEventProxyContext,
  activeAccountExistsSql,
  canProxyForInviteeSql,
  checkProxyAllowed,
  extractProxyActorRow,
  isPersonVisibleForProxy,
  loadDualNamesMap,
  loadProxyTargetsForEvents,
  loadProxyViewerContext,
  notDeceasedSql,
} from './calendar-proxy';
import { EVENT_DAYS_ERROR_CODES, EventDayRsvpDto, EventDaysDto, EventDaysRosterDto, EventDaysRsvpResultDto, EventDayResponse } from '@kashyap/contracts';
import { assertEventDaysEnabled, eventDaysEnabled } from '../../platform/config/event-days';
import { dayVisibleSql } from './calendar-eligibility';
import {
  ParsedDay, ReaderEventDays, answerDays, dayNotFound, daysOver, forgetRemovedGuests, loadReaderDays, markRemindedToday,
  parseDays, syncEventAnswers, withDays, writeDays,
} from './event-days';
import { buildCalendarEventRoster, CalendarRosterRow, detectPossibleDoubleCount } from './calendar-roster';
import { allowedFields, textField, uuid } from '../../common/validation/request-fields';

const keys=['familyId','title','description','eventType','audienceScope','branchId','location','solarDate','tithiYearBs','tithiMonthBs','tithiPaksha','tithiNumber','invitedUserIds','startsAt','reminderOffsets','version','audienceSelection','audiencePreviewId','askPartySize'];
/** While events of several days are off, their fields are as unexpected as any other. */
const createKeys=()=>eventDaysEnabled()?[...keys,'days','manner']:keys;
/** Added for events of several days; not part of what is kept as the history of an event. */
const storedEvent=(row:Record<string,unknown>)=>{const{has_days:_a,days_version:_b,manner:_c,...event}=row;return event;};
const celebrationOnly=(manner:unknown)=>{
  if(manner!==undefined&&manner!=='CELEBRATION')throw new BadRequestException({errorCode:EVENT_DAYS_ERROR_CODES.MANNER_NOT_AVAILABLE,message:'Only a celebration can be made'});
};
const hasDaysError=()=>new ConflictException({errorCode:EVENT_DAYS_ERROR_CODES.HAS_DAYS,message:'This event has a list of days; set date, time and place on each day'});

interface GuestChange {audienceSelection?:unknown;audiencePreviewId?:unknown;removePersonIds?:unknown}
interface GuestEvent {id:string;version:number;host_user_id:string;audience_scope:string;audience_preview_id:string|null;audience_stale_since:Date|null;recurrence_rule_id:string|null;starts_at:Date|string|null}
interface InvitationIds {invited_user_id:string|null;invited_person_id:string|null}
interface InviteeRow {id:string;userId:string;personId:string;name:string;invited:boolean;branch_id:string|null;claimed_user_id:string|null}

import { eventChanges, namesByPerson } from './calendar-event-view';
@Injectable()
export class CalendarService {
  private readonly privacy = new PrivacyEngineService();
  constructor(private readonly db:DatabaseService,private readonly delivery:CalendarDeliveryService,private readonly audiences:CalendarAudienceService,private readonly settings:ApplicationSettingsService,@Optional() private readonly analytics?:AnalyticsService,@Optional() private readonly circles?:FamilyCirclesService,@Optional() private readonly photos?:PersonPhotoService){}
  private validateBsYear(year?:number|null){
    if(year!==undefined&&year!==null&&(!Number.isInteger(year)||year<2000||year>2090))
      throw new BadRequestException(`Bikram Sambat year ${year} is outside supported range (BS 2000 - BS 2090)`);
  }
  private validateDate(dto:any,bsConversionApproved=false){
    if(dto.startsAt){
      if(dto.solarDate||dto.tithiYearBs||dto.tithiMonthBs||dto.tithiPaksha||dto.tithiNumber)
        throw new BadRequestException('Use an explicit Gregorian time or a BS/Tithi source date; no inferred conversion is supported');
      const date=validateGregorianInstant(dto.startsAt);
      return {dateBs:null,startsAt:date,provenance:{source:'ORGANIZER_SUPPLIED_AD',originalValue:dto.startsAt,conversionStatus:'NOT_CONVERTED'}};
    }
    if(dto.solarDate){
      if(typeof dto.solarDate!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(dto.solarDate))throw new BadRequestException('Invalid solarDate format. Expected YYYY-MM-DD');
      const [year,month,day]=dto.solarDate.split('-').map(Number);this.validateBsYear(year);
      if(!isValidBsDate(year,month,day))throw new BadRequestException(`Invalid Bikram Sambat date: ${dto.solarDate}`);
      if(bsConversionApproved){
        const confidence=getBsYearConfidence(year);
        const converted=confidence==='verified'?bsToAdApproved(year,month,day):null;
        if(converted){
          return {dateBs:dto.solarDate,startsAt:converted.toISOString(),provenance:{source:'SOLAR_BS',dateBs:dto.solarDate,conversionStatus:'CONVERTED',datasetVersion:BS_CALENDAR_DATASET_VERSION,confidence}};
        }
      }
      return {dateBs:dto.solarDate,startsAt:null,provenance:{source:'SOLAR_BS',dateBs:dto.solarDate}};
    }
    if(!dto.tithiYearBs||!dto.tithiMonthBs||!dto.tithiPaksha||!dto.tithiNumber)throw new BadRequestException('Complete valid Tithi metadata is mandatory when solarDate is not provided');
    this.validateBsYear(dto.tithiYearBs);
    if(!Number.isInteger(dto.tithiMonthBs)||dto.tithiMonthBs<1||dto.tithiMonthBs>12)throw new BadRequestException('tithiMonthBs must be between 1 and 12');
    if(typeof dto.tithiPaksha!=='string'||!['SHUKLA','KRISHNA'].includes(dto.tithiPaksha.toUpperCase()))throw new BadRequestException('Must be SHUKLA or KRISHNA');
    if(!Number.isInteger(dto.tithiNumber)||dto.tithiNumber<1||dto.tithiNumber>15)throw new BadRequestException('tithiNumber: Must be between 1 and 15');
    return {dateBs:null,startsAt:null,provenance:{source:'TITHI_ONLY',conversionStatus:'UNAVAILABLE',reason:'Authority-approved HG-004 conversion is required'}};
  }
  /** The same BS day is converted for a day of a list as for the date of an event. */
  private async bsConverter(client?:PoolClient){
    const approved=typeof this.settings?.bsConversionApproved==='function'?await this.settings.bsConversionApproved(client):false;
    return approved?(y:number,m:number,d:number)=>getBsYearConfidence(y)==='verified'?bsToAdApproved(y,m,d):null:null;
  }
  private async validate(dto:any,client?:PoolClient,hasDays=false):Promise<{dateBs:string|null;startsAt:string|null;provenance:Record<string,unknown>;offsets:number[];days?:ParsedDay[]}>{
    allowedFields(dto,createKeys());
    celebrationOnly(dto.manner);
    if(dto.audienceSelection!==undefined){
      this.audiences.selection(dto.audienceSelection);
      if(dto.invitedUserIds!==undefined)throw new BadRequestException('Use genealogy selection or explicit invitees, not both');
    }else if(dto.audiencePreviewId!==undefined)throw new BadRequestException('Audience selection required with its preview');
    textField(dto.title,'Title',255);if(dto.description!==undefined&&dto.description!==null&&dto.description!=='')textField(dto.description,'Description',10000);
    if(!Object.values(EventType).includes(dto.eventType))throw new BadRequestException('Unsupported event type');
    if(!Object.values(EventAudienceScope).includes(dto.audienceScope))throw new BadRequestException('Invalid event audience');
    if(dto.branchId)uuid(dto.branchId,'branch');
    if(dto.location!==undefined&&dto.location!==null&&dto.location!=='')textField(dto.location,'Venue',255);
    if(hasDays||dto.days!==undefined){
      if(dto.startsAt||dto.solarDate||dto.tithiYearBs||dto.tithiMonthBs||dto.tithiPaksha||dto.tithiNumber||dto.location||dto.reminderOffsets?.length)
        throw hasDaysError();
      const days=dto.days===undefined?undefined:parseDays(dto.days,await this.bsConverter(client));
      return {dateBs:null,startsAt:null,provenance:{},offsets:[],days};
    }
    const bsApproved=Boolean(dto.solarDate)&&typeof this.settings?.bsConversionApproved==='function'
      ?await this.settings.bsConversionApproved(client)
      :false;
    const date=this.validateDate(dto,bsApproved);
    const offsets=dto.reminderOffsets??[];
    if(!Array.isArray(offsets)||offsets.length>3||new Set(offsets).size!==offsets.length||offsets.some((x:any)=>![30,60,1440,10080].includes(x)))throw new BadRequestException('Choose up to three distinct reminder offsets: 30, 60, 1440 or 10080 minutes');
    if(offsets.length&&(!date.startsAt||new Date(date.startsAt).getTime()<=Date.now()))throw new BadRequestException('Reminders require an explicit future Gregorian event time; BS/Tithi conversion is unavailable');
    return {...date,offsets};
  }
  private async actor(userId:string,client?:any){
    if(client)await lockContentActor(client);
    const u=(await this.db.query(`SELECT u.*,${requestPlace() ? `${accountPersonSql('u')} AS person_id,` : ''}
      ${selectedAccountRolesSql('u.id') ?? 'ARRAY(SELECT role FROM user_roles r WHERE r.user_id=u.id)'} roles,
      p.id AS linked_person_id,
      p.is_archived AS linked_person_archived,
      p.is_claimed AS linked_person_claimed,
      p.claimed_user_id AS linked_person_claimed_user_id
      FROM user_accounts u
      LEFT JOIN persons p ON p.id=${accountPersonSql('u')}
      WHERE u.id=$1 AND u.is_active=TRUE AND u.is_suspended=FALSE AND u.deleted_at IS NULL`,[userId],client)).rows[0];
    if(!u)throw new ForbiddenException('Active account required');return u;
  }
  private async authorizeScope(userId:string,dto:any,client:any){
    const u=await this.actor(userId,client);
    assertOrganizerLinkedForFamilyScope(dto?.audienceScope,dto?.audienceSelection!==undefined,{
      accountId:u.id,
      personId:u.linked_person_id??null,
      personArchived:u.linked_person_archived??null,
      personClaimed:u.linked_person_claimed??null,
      personClaimedUserId:u.linked_person_claimed_user_id??null,
    });
    assertMemberForWideScope(dto?.audienceScope,u.roles??[]);
    if(dto.audienceScope===EventAudienceScope.BRANCH){
      if(!dto.branchId)throw new BadRequestException('Branch audience requires a branch');
      if(!(await client.query(`SELECT 1 FROM branches b WHERE b.id=$1 AND
        (EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=$2 AND r.role IN ('SUPER_ADMIN','CENTRAL_ADMIN'))
        OR EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=$2 AND r.branch_id=b.id AND r.role NOT IN ('GUEST','REGISTERED_USER')))`,[dto.branchId,userId])).rows.length)
        throw new ForbiddenException('Branch is outside current membership');
    }
    return u;
  }
  /** The invited list carries both names, so each app shows its own language. */
  async previewWithNames(userId:string,body:unknown){
    type Recipient={personId?:string|null;name?:string};
    type Preview={recipients:Recipient[];groups?:Array<{recipients:Recipient[]}>};
    const preview=await this.previewInvitations(userId,body) as unknown as Preview;
    const lists=[preview.recipients,...(preview.groups??[]).map(g=>g.recipients)].flat();
    const names=await namesByPerson(this.db,lists.filter(r=>r.personId&&r.name!=='Member').map(r=>r.personId!));
    const named=(rows:Recipient[])=>rows.map(r=>r.name==='Member'||!r.personId?r:{...r,...names.get(r.personId)});
    return {...preview,recipients:named(preview.recipients),...(preview.groups?{groups:preview.groups.map(g=>({...g,recipients:named(g.recipients)}))}:{})};
  }
  async previewInvitations(userId:string,body:any,client?:any,preAuthorizedActor?:any,eventId?:string){
    if(body?.audienceSelection!==undefined)return this.audiences.preview(userId,body);
    if(!body||typeof body!=='object'||Array.isArray(body))throw new BadRequestException('Unexpected request fields');
    if(body.invitedUserIds===undefined&&(body.audienceScope===undefined||isFamilyAudienceScope(body.audienceScope))){
      allowedFields(body,['audienceScope','branchId']);
      return this.audiences.preview(userId,{...body,audienceSelection:{type:'DEFAULT'}});
    }
    allowedFields(body,['invitedUserIds','audienceScope','branchId']);
    const ids=body.invitedUserIds??[];
    if(!Array.isArray(ids)||ids.length>100||new Set(ids).size!==ids.length)throw new BadRequestException('Select up to 100 distinct invitees');
    for(const id of ids)uuid(id,'invitee');
    if(body.audienceScope!==undefined&&!Object.values(EventAudienceScope).includes(body.audienceScope))throw new BadRequestException('Invalid event audience');
    if(body.branchId)uuid(body.branchId,'branch');
    const run=async(tx:any)=>{
      const actor=preAuthorizedActor??await this.authorizeScope(userId,body,tx);
      const policy=await this.settings.calendarPolicy(tx);
      if(ids.length>policy.maxInvitees)throw new BadRequestException(`Select up to ${policy.maxInvitees} distinct invitees`);
      if(!ids.length)return {recipientCount:0,recipients:[]};
      if(!actor.roles.some((r:string)=>!['GUEST','REGISTERED_USER'].includes(r)))throw new ForbiddenException('Verified membership required to send invitations');
      const found:InviteeRow[]=(await tx.query(`SELECT u.id AS "userId",p.id AS "personId",COALESCE(n.full_name,'Member') AS name,
          p.id,p.branch_id,p.profile_visibility,p.claimed_user_id,p.living_status,p.birth_date_ad,p.birth_date_bs,p.birth_year_bs,EXISTS(SELECT 1 FROM event_invitations i WHERE i.event_id=$5::uuid AND i.invited_user_id=u.id AND i.revoked_at IS NULL) AS invited
        FROM user_accounts u JOIN persons p ON p.id=${accountPersonSql('u')}
        LEFT JOIN LATERAL(SELECT full_name FROM person_names WHERE person_id=p.id ORDER BY is_primary DESC,id LIMIT 1)n ON TRUE
        WHERE u.id=ANY($1::uuid[]) AND u.is_active=TRUE AND u.is_suspended=FALSE AND u.deleted_at IS NULL
          AND p.is_archived=FALSE AND p.is_minor_protected=FALSE
          AND EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=u.id AND r.role NOT IN ('GUEST','REGISTERED_USER'))
          AND (p.profile_visibility IN ('PUBLIC','VERIFIED_COMMUNITY','RELATIVES','IMMEDIATE_FAMILY') OR u.id=$2)
          AND ($3::text<>'BRANCH' OR EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=u.id AND r.branch_id=$4 AND r.role NOT IN ('GUEST','REGISTERED_USER')))
        ORDER BY u.id`,[ids,userId,body.audienceScope??'PRIVATE',body.branchId??null,eventId??null])).rows;
      // Someone already invited to this event stays on its list when the organizer edits it.
      const seen=new Set((await this.audiences.invitable({userId,personId:actor.linked_person_id??null,roles:actor.roles},found.filter(r=>!r.invited),tx)).map(p=>p.id));
      const rows=found.filter(r=>r.invited||seen.has(r.id)).map(({userId:id,personId,name})=>({userId:id,personId,name}));
      if(rows.length!==ids.length)throw new ForbiddenException('One or more selected invitees are unavailable in this scope');
      return {recipientCount:rows.length,recipients:rows};
    };
    return client?run(client):this.db.transaction(run);
  }
  async availableInvitees(userId:string,query:any){
    allowedFields(query,['q','audienceScope','branchId']);
    const q=textField(query.q,'Search',100,2);
    const actor=await this.actor(userId);
    if(!actor.roles.some((r:string)=>!['GUEST','REGISTERED_USER'].includes(r)))throw new ForbiddenException('Verified membership required');
    const body={audienceScope:query.audienceScope??'PRIVATE',branchId:query.branchId};
    if(!Object.values(EventAudienceScope).includes(body.audienceScope))throw new BadRequestException('Invalid event audience');
    if(body.branchId)uuid(body.branchId,'branch');
    return this.db.transaction(async client=>{
      const organizer=await this.authorizeScope(userId,body,client);
      const policy=await this.settings.calendarPolicy(client);
      const params:unknown[]=['%'+q.replace(/[\\%_]/g,'\\$&')+'%',body.audienceScope,body.branchId??null,Math.min(20,policy.maxInvitees)];
      const seen=await this.audiences.invitableSql({userId,personId:organizer.linked_person_id??null,roles:organizer.roles},params,client);
      const candidates=(await client.query(`SELECT DISTINCT u.id FROM user_accounts u JOIN persons p ON p.id=${accountPersonSql('u')}
        JOIN person_names n ON n.person_id=p.id WHERE n.full_name ILIKE $1
        AND u.is_active=TRUE AND u.is_suspended=FALSE AND u.deleted_at IS NULL AND p.is_archived=FALSE AND p.is_minor_protected=FALSE
        AND p.profile_visibility IN ('PUBLIC','VERIFIED_COMMUNITY','RELATIVES','IMMEDIATE_FAMILY') AND ${seen}
        AND EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=u.id AND r.role NOT IN ('GUEST','REGISTERED_USER'))
        AND ($2::text<>'BRANCH' OR EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=u.id AND r.branch_id=$3 AND r.role NOT IN ('GUEST','REGISTERED_USER')))
        ORDER BY u.id LIMIT $4`,params)).rows;
      return (await this.previewInvitations(userId,{...body,invitedUserIds:candidates.map((r:any)=>r.id)},client)).recipients;
    });
  }
  private async saveInvitations(
    eventId:string,
    recipients:ReadonlyArray<{userId:string;personId?:string|null}>,
    client:SqlQueryExecutor,
    unclaimedPersonIds:ReadonlyArray<string>=[],
    isNewEvent=false,
  ){
    const userIds=recipients.map(r=>r.userId);
    const recipientPersonIds=recipients.map(r=>r.personId??null);
    // An organizer of two families cannot put somebody of one on an event of the other.
    const outsiders=await client.query(`SELECT 1 FROM unnest($2::uuid[]) AS a(id) CROSS JOIN calendar_events e
      WHERE e.id=$1 AND NOT ${inFamilySql('a.id','e.family_id')} LIMIT 1`,[eventId,userIds]);
    if(outsiders?.rows?.length)throw new ForbiddenException('One or more selected invitees are unavailable in this scope');
    if(!isNewEvent){
      const personIds=[...new Set([...recipientPersonIds.filter((id):id is string=>Boolean(id)),...unclaimedPersonIds])];
      // An organizer's edit never takes off the list somebody they are not shown (branch-wall.ts).
      const host=(await client.query('SELECT host_user_id FROM calendar_events WHERE id=$1',[eventId])).rows[0]?.host_user_id;
      const behind=await branchHidden(client,host);
      await client.query(
        `UPDATE event_invitations SET revoked_at=NOW(),updated_at=NOW()
         WHERE event_id=$1 AND revoked_at IS NULL
           AND NOT COALESCE(invited_user_id=ANY($4::uuid[]),FALSE) AND NOT COALESCE(invited_person_id=ANY($5::uuid[]),FALSE)
           AND NOT EXISTS(SELECT 1 FROM calendar_events e WHERE e.id=$1 AND e.host_user_id=event_invitations.invited_user_id)
           AND NOT((invited_user_id IS NOT NULL AND invited_user_id=ANY($2::uuid[]))
             OR (invited_person_id IS NOT NULL AND invited_person_id=ANY($3::uuid[])))`,
        [eventId,userIds,personIds,behind.accounts,behind.persons],
      );
      if(recipients.length){
        await client.query(
          `WITH incoming AS (
             SELECT r.user_id,r.person_id
             FROM UNNEST($2::uuid[],$3::uuid[]) AS r(user_id,person_id)
           ), matched AS (
             SELECT DISTINCT ON (i.user_id) ei.id,i.user_id,i.person_id
             FROM incoming i
             JOIN event_invitations ei
               ON ei.event_id=$1 AND ei.revoked_at IS NULL
               AND (ei.invited_user_id=i.user_id OR (i.person_id IS NOT NULL AND ei.invited_person_id=i.person_id))
             ORDER BY i.user_id,(ei.invited_user_id=i.user_id) DESC,ei.updated_at DESC
           ), updated AS (
             UPDATE event_invitations ei
             SET invited_user_id=COALESCE(ei.invited_user_id,m.user_id),
                 invited_person_id=COALESCE(ei.invited_person_id,m.person_id),
                 updated_at=NOW()
             FROM matched m WHERE ei.id=m.id
             RETURNING m.user_id
           )
           INSERT INTO event_invitations(event_id,invited_user_id,invited_person_id,rsvp_status)
           SELECT $1,i.user_id,i.person_id,'INVITED'
           FROM incoming i
           WHERE NOT EXISTS(SELECT 1 FROM matched m WHERE m.user_id=i.user_id)
           ON CONFLICT(event_id,invited_user_id) DO UPDATE SET
             rsvp_status=CASE WHEN event_invitations.revoked_at IS NOT NULL THEN 'INVITED' ELSE event_invitations.rsvp_status END,
             invited_person_id=COALESCE(event_invitations.invited_person_id,EXCLUDED.invited_person_id),
             revoked_at=NULL,updated_at=NOW()`,
          [eventId,userIds,recipientPersonIds],
        );
      }
    }else if(recipients.length){
      await client.query(
        `INSERT INTO event_invitations(event_id,invited_user_id,invited_person_id,rsvp_status)
         SELECT $1,r.user_id,r.person_id,'INVITED'
         FROM UNNEST($2::uuid[],$3::uuid[]) AS r(user_id,person_id)
         ON CONFLICT(event_id,invited_user_id) DO UPDATE SET
           rsvp_status=CASE WHEN event_invitations.revoked_at IS NOT NULL THEN 'INVITED' ELSE event_invitations.rsvp_status END,
           invited_person_id=COALESCE(event_invitations.invited_person_id,EXCLUDED.invited_person_id),
           revoked_at=NULL,updated_at=NOW()`,
        [eventId,userIds,recipientPersonIds],
      );
    }
    if(unclaimedPersonIds.length){
      await client.query(
        `INSERT INTO event_invitations(event_id,invited_person_id,rsvp_status)
         SELECT $1,p_id,'INVITED'
         FROM UNNEST($2::uuid[]) AS p_id
         WHERE NOT EXISTS(
           SELECT 1 FROM event_invitations ei
           WHERE ei.event_id=$1 AND ei.invited_person_id=p_id AND ei.revoked_at IS NULL
         )
         ON CONFLICT DO NOTHING`,
        [eventId,unclaimedPersonIds],
      );
    }
    // Whoever this change took off the list leaves the event's chat.
    if(!isNewEvent)await dropRemovedGuests(client as PoolClient,eventId);
  }
  private async revision(event:any,action:string,actorId:string,client:any,knownInvitedUserIds?:string[],isNewEvent=false){
    const ids=knownInvitedUserIds??(await client.query('SELECT invited_user_id FROM event_invitations WHERE event_id=$1 AND revoked_at IS NULL AND invited_user_id IS NOT NULL ORDER BY invited_user_id',[event.id])).rows.map((x:any)=>x.invited_user_id);
    await client.query(`INSERT INTO calendar_event_revisions(event_id,version,actor_id,action,snapshot${contentSourceColumnsSql()}) VALUES($1,$2,$3,$4,$5${contentSourceValueSql('$3')})`,
      [event.id,event.version,actorId,action,JSON.stringify({...storedEvent(event),invitedUserIds:ids})]);
    const notice=await this.delivery.recordNotice(event,action,actorId,client,undefined,undefined,true);
    await this.delivery.reschedule(event,client,action==='CALENDAR_EVENT_CREATED'?notice:undefined,undefined,isNewEvent);
  }
  private async selectionTransaction<T>(run:(client:any)=>Promise<T>):Promise<T>{
    try{return await this.db.transaction(async client=>{
      await client.query('SET TRANSACTION ISOLATION LEVEL REPEATABLE READ');
      await client.query("SET LOCAL statement_timeout='5s'");return run(client);
    });}catch(error:any){if(error.code==='40001'||error.code==='40P01')throw new ConflictException('Concurrent change; reload and preview again');throw error;}
  }
  async createEvent(userId:string,dto:CreateCalendarEventDto):Promise<CalendarEventDetailDto>{
    if(!dto||typeof dto!=='object'||Array.isArray(dto))throw new BadRequestException('Calendar event body required');
    const {creationKey,...payload}=dto;
    if(creationKey!==undefined)uuid(creationKey,'creation key');
    allowedFields(payload,createKeys());
    if(payload.askPartySize!==undefined&&typeof payload.askPartySize!=='boolean')throw new BadRequestException('askPartySize must be true or false');
    const fingerprint=calendarCreateFingerprint(payload);
    // A unique receipt participates in the SAME transaction as all effects.
    // Under repeatable read a concurrent winner can cause 40001; retry the
    // complete transaction with a fresh snapshot, never just the INSERT.
    for(let attempt=0;;attempt++){
      try{
      let publishedMeta: { type: EventType; audience_preset: AnalyticsAudiencePreset; recipient_bucket: AnalyticsRecipientBucket } | null = null;
      const created = await this.selectionTransaction(async client=>{
      const authorizedActor=await this.authorizeScope(userId,payload,client);
      if(creationKey){
        const receipt=(await client.query(`INSERT INTO calendar_create_receipts(account_id,operation,creation_key,payload_hash)
          VALUES($1,'CREATE_EVENT',$2,$3) ON CONFLICT DO NOTHING RETURNING creation_key`,[userId,creationKey,fingerprint])).rows[0];
        if(!receipt){
          const saved=(await client.query(`SELECT payload_hash,event_id,abandoned FROM calendar_create_receipts
            WHERE account_id=$1 AND operation='CREATE_EVENT' AND creation_key=$2`,[userId,creationKey])).rows[0];
          if(!saved||saved.payload_hash!==fingerprint)throw new ConflictException('Creation key already used with another payload');
          if(saved.abandoned)throw new ConflictException('Creation attempt is permanently closed');
          const event=(await client.query(`SELECT * FROM calendar_events WHERE id=$1 AND host_user_id=$2${selectedContentFamilySql('family_id')}`,[saved.event_id,userId])).rows[0];
          if(!event)throw new ConflictException('Creation receipt unavailable');
          return this.detail(event,userId,client);
        }
      }
      // Replay precedes time-sensitive validation and preview consumption.
      const date=await this.validate(payload,client);
      // D-03: the default audience is offered as a preview the organizer sees and confirms
      // (POST /calendar/events/preview without a selection). Publishing never invites an
      // unreviewed default audience on its own.
      const confirmed=dto.audienceSelection!==undefined?await this.audiences.confirm(userId,dto,client):null;
      const preview=confirmed??await this.previewInvitations(userId,{invitedUserIds:dto.invitedUserIds??[],audienceScope:dto.audienceScope,branchId:dto.branchId},client,authorizedActor);
      const family=await familyForWrite(client,userId,{familyId:dto.familyId?uuid(dto.familyId,'family'):null,branchId:dto.branchId});
      const e=(await client.query(`INSERT INTO calendar_events(host_user_id,title,description,event_type,audience_scope,branch_id,location,
        date_bs,tithi_year_bs,tithi_month_bs,tithi_paksha,tithi_number,is_public,provenance,starts_at,reminder_offsets,audience_preview_id,ask_party_size,family_id${date.days?',has_days':''}${contentSourceColumnsSql()})
        VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19${date.days?',TRUE':''}${contentSourceValueSql('$1')}) RETURNING *`,
        [userId,dto.title.trim(),dto.description??null,dto.eventType,dto.audienceScope,dto.branchId??null,dto.location??null,date.dateBs,
          dto.tithiYearBs??null,dto.tithiMonthBs??null,dto.tithiPaksha?.toUpperCase()??null,dto.tithiNumber??null,dto.audienceScope==='PUBLIC',JSON.stringify(date.provenance),date.startsAt,date.offsets,confirmed?.id??null,Boolean(dto.askPartySize),family])).rows[0];
      const unclaimedPersonIds=confirmed?.unclaimedPersonIds??[];
      await this.saveInvitations(e.id,preview.recipients,client,unclaimedPersonIds,true);
      if(confirmed){
        await this.audiences.consume(confirmed,e,userId,client);
      }
      const invitedUserIds=preview.recipients.map((r:{userId:string})=>r.userId).sort();
      if(date.days)await writeDays(client,e,date.days,userId);
      await this.revision(e,'CALENDAR_EVENT_CREATED',userId,client,invitedUserIds,true);
      if(date.days)await markRemindedToday(client,e.id,new Date());
      if(creationKey)await client.query(`UPDATE calendar_create_receipts SET event_id=$3
        WHERE account_id=$1 AND operation='CREATE_EVENT' AND creation_key=$2`,[userId,creationKey,e.id]);
      const effectiveSelection = dto.audienceSelection;
      const audiencePreset: AnalyticsAudiencePreset = effectiveSelection
        ? (`GENEALOGY_${effectiveSelection.type}` as AnalyticsAudiencePreset)
        : dto.audienceScope;
      const totalRecipients = preview.recipients.length + unclaimedPersonIds.length;
      publishedMeta = {
        type: dto.eventType as EventType,
        audience_preset: audiencePreset,
        recipient_bucket: recipientBucket(totalRecipients),
      };
      if(date.days){
        const stored=(await client.query('SELECT * FROM calendar_events WHERE id=$1',[e.id])).rows[0];
        return this.detail(stored,userId,client);
      }
      return {
        recurrenceRuleId:e.recurrence_rule_id??null,recurrenceYear:e.recurrence_year??null,
        audienceSelection:confirmed?confirmed.selection:undefined,id:e.id,createdByUserId:e.host_user_id,title:e.title,
        description:e.description??undefined,eventType:e.event_type,audienceScope:e.audience_scope,branchId:e.branch_id,
        location:e.location,isAllDay:!e.starts_at||e.provenance?.source==='SOLAR_BS',solarDate:e.date_bs,
        tithiYearBs:e.tithi_year_bs,tithiMonthBs:e.tithi_month_bs,tithiPaksha:e.tithi_paksha,tithiNumber:e.tithi_number,
        startsAt:e.starts_at?new Date(e.starts_at).toISOString():null,reminderOffsets:e.reminder_offsets,version:e.version,
        lifecycleState:e.lifecycle_state,invitedUserIds,rsvpProxies:[],canManage:true,canMessageOrganizer:false,
        rsvpCounts:{going:0,maybe:0,declined:0,awaiting:totalRecipients},
        askPartySize:Boolean(e.ask_party_size),
        myRsvp:invitedUserIds.includes(userId)?'INVITED':undefined,createdAt:e.created_at,updatedAt:e.updated_at,
      };
    });
      if (publishedMeta) {
        this.analytics?.record(AnalyticsEventName.EVENT_PUBLISHED, userId, publishedMeta);
      }
      return created;
    }catch(error:any){
      // selectionTransaction maps only serialization/deadlock errors to this
      // fixed conflict. Other conflicts (including payload reuse) never retry.
      if(creationKey&&attempt<2&&error instanceof ConflictException&&error.message==='Concurrent change; reload and preview again')continue;
      throw error;
    }}
  }
  async resolveCreation(userId:string,dto:ResolveCalendarCreationDto):Promise<CalendarCreationResolutionDto>{
    if(!dto||typeof dto!=='object'||Array.isArray(dto))throw new BadRequestException('Calendar event body required');
    const {creationKey,...payload}=dto;
    uuid(creationKey,'creation key');allowedFields(payload,createKeys());
    const fingerprint=calendarCreateFingerprint(payload);
    const keyOnly=Object.keys(payload).length===0;
    for(let attempt=0;;attempt++){
      try{return await this.selectionTransaction(async client=>{
        // Account ownership is authoritative even after original scope membership
        // is lost. Resolution exposes only the owned result ID, never a roster.
        await this.actor(userId,client);
        const inserted=(await client.query(`INSERT INTO calendar_create_receipts(account_id,operation,creation_key,payload_hash,abandoned)
          VALUES($1,'CREATE_EVENT',$2,$3,TRUE) ON CONFLICT DO NOTHING RETURNING creation_key`,[userId,creationKey,fingerprint])).rows[0];
        if(inserted){
          await this.delivery.recordCreationClosure(userId,creationKey,client);
          return {outcome:'ABANDONED'} as const;
        }
        const receipt=(await client.query(`SELECT payload_hash,event_id,abandoned FROM calendar_create_receipts
          WHERE account_id=$1 AND operation='CREATE_EVENT' AND creation_key=$2`,[userId,creationKey])).rows[0];
        if(!receipt)throw new ConflictException('Creation receipt unavailable');
        // A key-only close may not have the original fingerprint; its terminal
        // no-event outcome remains recoverable with the original full intent.
        if(receipt.abandoned)return {outcome:'ABANDONED'} as const;
        if(!keyOnly&&receipt.payload_hash!==fingerprint)throw new ConflictException('Creation key already used with another payload');
        const owned=(await client.query(`SELECT id FROM calendar_events WHERE id=$1 AND host_user_id=$2${selectedContentFamilySql('family_id')}`,[receipt.event_id,userId])).rows[0];
        if(!owned)throw new ConflictException('Creation receipt unavailable');
        return {outcome:'CREATED',eventId:owned.id} as const;
      });}catch(error:any){
        if(attempt<2&&error instanceof ConflictException&&error.message==='Concurrent change; reload and preview again')continue;
        throw error;
      }
    }
  }
  private async manageable(e:any,userId:string,client?:any){
    if(requestPlace() && requestPlace()!.familyId!==e.family_id)return false;
    if(e.host_user_id===userId)return true;
    return !!(await this.db.query(`SELECT 1 WHERE ${calendarManagementGrantSql('$1','$2','$3')}`,[userId,e.branch_id,e.family_id],client)).rows.length;
  }
  private async locked(eventId:string,actor:AuthenticatedUser,client:any,version?:number){
    const e=(await client.query(`SELECT * FROM calendar_events WHERE id=$1${selectedContentFamilySql('family_id')} FOR UPDATE`,[uuid(eventId)])).rows[0];
    if(!e)throw new NotFoundException('Calendar event not found');
    await this.actor(actor.id,client);
    // An admin who may not see this event gets the same answer as for one that does not exist.
    if(e.host_user_id!==actor.id&&!await this.canViewEvent(e,actor,client))throw new NotFoundException('Calendar event not found');
    if(!await this.manageable(e,actor.id,client))throw new ForbiddenException({errorCode:ErrorCode.FORBIDDEN,message:'Only the host or scoped administrator may edit this event'});
    if(version!==undefined&&(!Number.isInteger(version)||version!==e.version))throw new ConflictException('Event changed; reload before editing');
    if(e.lifecycle_state==='CANCELLED')throw new ConflictException('Cancelled events cannot be changed');return e;
  }
  async updateEvent(eventId:string,actor:AuthenticatedUser,dto:Partial<CreateCalendarEventDto>):Promise<CalendarEventDetailDto>{
    allowedFields(dto,keys);
    if(dto.askPartySize!==undefined&&typeof dto.askPartySize!=='boolean')throw new BadRequestException('askPartySize must be true or false');
    return this.selectionTransaction(async client=>{
      const e=await this.locked(eventId,actor,client,dto.version);
      if(e.recurrence_rule_id)throw new ConflictException('Annual occurrences cannot be edited or shared; withdraw the recurring rule');
      if(e.has_days){
        // An app that knows one date sends the first day back as the event's own: that is not a change.
        const own=(await loadReaderDays(this.exec(client),[e.id],actor.id)).get(e.id);
        const shown=withDays({} as CalendarEventDetailDto,own,false);
        const same=(sent:unknown,day:string|null|undefined)=>sent===undefined||sent===null||sent===''||sent===day
          ||(typeof sent==='string'&&typeof day==='string'&&Date.parse(sent)===Date.parse(day));
        if(!same(dto.startsAt,shown.startsAt)||!same(dto.solarDate,shown.solarDate)||!same(dto.location,shown.location))throw hasDaysError();
        dto={...dto};delete dto.startsAt;delete dto.solarDate;delete dto.location;
        if(!dto.reminderOffsets?.length)delete dto.reminderOffsets;
      }
      const isDerivedBsStart=Boolean(e.date_bs)&&e.provenance?.source==='SOLAR_BS';
      const current={title:e.title,description:e.description,eventType:e.event_type,audienceScope:e.audience_scope,branchId:e.branch_id,
        location:e.location,solarDate:e.date_bs,tithiYearBs:e.tithi_year_bs,tithiMonthBs:e.tithi_month_bs,tithiPaksha:e.tithi_paksha,tithiNumber:e.tithi_number,
        startsAt:!isDerivedBsStart&&e.starts_at?new Date(e.starts_at).toISOString():undefined,reminderOffsets:e.reminder_offsets};
      const next={...current,...dto};
      if(dto.familyId||dto.branchId)await familyForWrite(client,actor.id,{familyId:dto.familyId??e.family_id,branchId:next.branchId});
      if(dto.familyId&&dto.familyId!==e.family_id)throw new BadRequestException('An event stays in its family');
      const date=await this.validate(next,client,Boolean(e.has_days));await this.authorizeScope(actor.id,next,client);
      if(e.audience_preview_id&&(dto.audienceScope!==undefined||dto.branchId!==undefined)&&dto.audienceSelection===undefined&&dto.invitedUserIds===undefined)
        throw new BadRequestException('Visibility changed; preview the genealogy audience again');
      const confirmed=dto.audienceSelection!==undefined?await this.audiences.confirm(actor.id,next,client):null;
      if(confirmed)await this.saveInvitations(e.id,confirmed.recipients,client,confirmed.unclaimedPersonIds);
      if(dto.invitedUserIds!==undefined){
        const preview=await this.previewInvitations(actor.id,{invitedUserIds:dto.invitedUserIds,audienceScope:next.audienceScope,branchId:next.branchId},client,undefined,e.id);
        await this.saveInvitations(e.id,preview.recipients,client,[]);
      }
      const nextAskPartySize=dto.askPartySize!==undefined?dto.askPartySize:Boolean(e.ask_party_size);
      if(e.has_days&&(confirmed||dto.invitedUserIds!==undefined)){
        await forgetRemovedGuests(client,e.id);await syncEventAnswers(client,e.id);await markRemindedToday(client,e.id,new Date());
      }
      const updated=(await client.query(`UPDATE calendar_events SET title=$2,description=$3,event_type=$4,audience_scope=$5,branch_id=$6,location=$7,
        date_bs=$8,tithi_year_bs=$9,tithi_month_bs=$10,tithi_paksha=$11,tithi_number=$12,is_public=$13,provenance=$14,starts_at=$15,reminder_offsets=$16,
        ask_party_size=$17,version=version+1,updated_at=NOW() WHERE id=$1 RETURNING *`,
        [e.id,next.title.trim(),next.description??null,next.eventType,next.audienceScope,next.branchId??null,next.location??null,date.dateBs,
          next.tithiYearBs??null,next.tithiMonthBs??null,next.tithiPaksha?.toUpperCase()??null,next.tithiNumber??null,next.audienceScope==='PUBLIC',JSON.stringify(date.provenance),date.startsAt,date.offsets,nextAskPartySize])).rows[0];
      if(confirmed||dto.invitedUserIds!==undefined){
        updated.audience_preview_id=confirmed?.id??null;
        await client.query('UPDATE calendar_events SET audience_preview_id=$2,audience_stale_since=NULL,audience_stale_alerted_at=NULL WHERE id=$1',[e.id,updated.audience_preview_id]);
        await client.query('DELETE FROM calendar_audience_reresolve_jobs WHERE event_id=$1',[e.id]);
        if(confirmed)await this.audiences.consume(confirmed,updated,actor.id,client);
      }
      await this.revision(updated,'CALENDAR_EVENT_UPDATED',actor.id,client);return this.detail(updated,actor.id,client);
    });
  }
  /**
   * The organizer adds or removes guests after publishing. The event itself is unchanged (no new
   * version), so replies already given stay. Only the people added are told; the people removed are
   * not told anything and lose access through the ordinary invitation rules.
   */
  async changeGuests(eventId:string,actor:AuthenticatedUser,body:GuestChange):Promise<{added:number;removed:number}>{
    allowedFields(body,['audienceSelection','audiencePreviewId','removePersonIds']);
    const listed=body.removePersonIds??[];
    if(!Array.isArray(listed)||listed.length>200)throw new BadRequestException('Select up to 200 guests to remove');
    const removeIds=[...new Set(listed.map((id:unknown)=>uuid(id,'person').toLowerCase()))];
    const adding=body.audienceSelection!==undefined;
    if(adding&&(body.audienceSelection as {type?:unknown}|null)?.type!=='PEOPLE')throw new BadRequestException('Add guests by choosing people');
    if(!adding&&!removeIds.length)throw new BadRequestException('Choose guests to add or remove');
    return this.selectionTransaction(async client=>{
      const e:GuestEvent=await this.locked(eventId,actor,client);
      if(e.recurrence_rule_id||e.audience_scope!==EventAudienceScope.INVITED_ONLY)throw new ConflictException('This event has no guest list to change');
      // A family change is still being applied to the list; the next try sees the result.
      if(e.audience_stale_since)throw new ConflictException('Concurrent change; reload and preview again');
      // Two changes to one guest list may not both start from the same list.
      await client.query('UPDATE calendar_events SET updated_at=NOW() WHERE id=$1',[e.id]);
      const confirmed=adding?await this.audiences.confirm(actor.id,{audienceSelection:body.audienceSelection,audiencePreviewId:body.audiencePreviewId,audienceScope:e.audience_scope},client):null;
      const removed=removeIds.length?(await client.query(`UPDATE event_invitations i SET revoked_at=NOW(),updated_at=NOW()
        WHERE i.event_id=$1 AND i.revoked_at IS NULL AND i.invited_user_id IS DISTINCT FROM $3::uuid
          AND COALESCE(i.invited_person_id,(SELECT ${accountPersonSql('u')} FROM user_accounts u WHERE u.id=i.invited_user_id))=ANY($2::uuid[])
        RETURNING i.invited_user_id,i.invited_person_id`,[e.id,removeIds,e.host_user_id])).rows as InvitationIds[]:[];
      if(removed.length){
        const gone=(await client.query(`SELECT id FROM user_accounts WHERE id<>$3 AND (id=ANY($1::uuid[]) OR person_id=ANY($2::uuid[]))`,
          [removed.map(r=>r.invited_user_id).filter(Boolean),removed.map(r=>r.invited_person_id).filter(Boolean),e.host_user_id])).rows.map((r:{id:string})=>r.id);
        await client.query("UPDATE calendar_event_reminders SET status='CANCELLED' WHERE event_id=$1 AND recipient_user_id=ANY($2::uuid[]) AND status='PENDING'",[e.id,gone]);
        await client.query("UPDATE calendar_event_day_reminders SET status='CANCELLED' WHERE event_id=$1 AND recipient_user_id=ANY($2::uuid[]) AND status='PENDING'",[e.id,gone]);
      }
      let addedUsers:string[]=[];let addedPeople=0;
      if(confirmed){
        const current=(await client.query(`SELECT i.invited_user_id AS "userId",COALESCE(i.invited_person_id,${accountPersonSql('u')}) AS "personId"
          FROM event_invitations i LEFT JOIN user_accounts u ON u.id=i.invited_user_id WHERE i.event_id=$1 AND i.revoked_at IS NULL`,[e.id])).rows as Array<{userId:string|null;personId:string|null}>;
        const hasUser=new Set(current.map(r=>r.userId)),hasPerson=new Set(current.map(r=>r.personId));
        const users=confirmed.recipients.filter((r:{userId:string;personId:string})=>!hasUser.has(r.userId)&&!hasPerson.has(r.personId));
        const waiting=confirmed.unclaimedPersonIds.filter((id:string)=>!hasPerson.has(id));
        addedUsers=users.map((r:{userId:string})=>r.userId);addedPeople=users.length+waiting.length;
        const policy=await this.settings.calendarPolicy(client);
        if(current.filter(r=>r.userId!==e.host_user_id).length+addedPeople>policy.maxInvitees)
          throw new BadRequestException(`Select up to ${policy.maxInvitees} distinct invitees`);
        await this.saveInvitations(e.id,users,client,waiting,true);
        await this.audiences.consume(confirmed,e,actor.id,client);
      }
      if(removed.length)await dropRemovedGuests(client,e.id);
      if((e as {has_days?:boolean}).has_days){
        if(removed.length)await forgetRemovedGuests(client,e.id);
        await syncEventAnswers(client,e.id);
        if(addedUsers.length)await markRemindedToday(client,e.id,new Date(),addedUsers);
      }
      if(e.audience_preview_id)await this.rememberGuests(e,client);
      if(addedUsers.length){
        for(const userId of addedUsers)await this.applyRsvpReminders(e,client,userId,'INVITED');
        if(!e.starts_at||nepalDay(new Date(e.starts_at))>=nepalDay(new Date()))
          await this.delivery.recordNotice(e,'CALENDAR_EVENT_CREATED',actor.id,client,addedUsers,undefined,true);
      }
      await this.audiences.recordGuestChange(actor.id,e,addedPeople,removed.length,client);
      return {added:addedPeople,removed:removed.length};
    });
  }
  /**
   * The list was chosen by a family rule; it is now this list of people, so a later family change is
   * checked against them and neither drops a guest added by hand nor counts a removed one again.
   */
  private async rememberGuests(e:GuestEvent,client:PoolClient){
    const ids=(await client.query(`SELECT DISTINCT COALESCE(i.invited_person_id,${accountPersonSql('u')}) AS id FROM event_invitations i
      LEFT JOIN user_accounts u ON u.id=i.invited_user_id WHERE i.event_id=$1 AND i.revoked_at IS NULL AND i.invited_user_id IS DISTINCT FROM $2`,
      [e.id,e.host_user_id])).rows.map((r:{id:string|null})=>r.id).filter(Boolean) as string[];
    const previewId=ids.length?await this.audiences.rememberPeople(e,ids.sort(),client):null;
    await client.query('UPDATE calendar_events SET audience_preview_id=$2 WHERE id=$1',[e.id,previewId]);
    e.audience_preview_id=previewId;
  }
  /** Organizer only: asks those who have not answered to reply. */
  async remindUnanswered(eventId:string,actor:AuthenticatedUser):Promise<{sent:number}>{
    const id=uuid(eventId,'event');
    return this.db.transaction(async client=>{
      await lockContentActor(client);
      const e=(await client.query(`SELECT * FROM calendar_events WHERE id=$1${selectedContentFamilySql('family_id')} FOR UPDATE`,[id])).rows[0];
      if(!e||e.recurrence_rule_id||!await this.canViewEvent(e,actor,client))throw new NotFoundException('Calendar event not found');
      await this.actor(actor.id,client);
      if(e.host_user_id!==actor.id)throw new ForbiddenException({errorCode:ErrorCode.FORBIDDEN,message:'Only the organizer may send a reminder'});
      if(e.lifecycle_state!=='ACTIVE')throw new ConflictException({errorCode:'EVENT_CANCELLED',message:'Event is cancelled'});
      if(e.starts_at&&nepalDay(new Date(e.starts_at))<nepalDay(new Date()))throw new ConflictException({errorCode:'EVENT_OVER',message:'Event is over'});
      if(e.has_days&&await daysOver(this.exec(client),e.id))throw new ConflictException({errorCode:'EVENT_OVER',message:'Event is over'});
      if(e.audience_stale_since)throw new ConflictException('Concurrent change; reload and preview again');
      return {sent:await this.delivery.remindUnanswered(e,client)};
    });
  }
  async cancelEvent(id:string,actor:AuthenticatedUser,body:any){
    allowedFields(body,['version','reason']);
    const reason=body.reason===undefined||body.reason===null?'':textField(body.reason,'Cancellation reason',1000,0).trim();
    if(!Number.isInteger(body.version))throw new BadRequestException('Current event version required');
    return this.db.transaction(async client=>{
      const e=await this.locked(id,actor,client,body.version);
      const updated=(await client.query("UPDATE calendar_events SET lifecycle_state='CANCELLED',version=version+1,updated_at=NOW(),provenance=provenance||jsonb_build_object('cancellationReason',$2::text) WHERE id=$1 RETURNING *",[e.id,reason||null])).rows[0];
      await this.revision(updated,'CALENDAR_EVENT_CANCELLED',actor.id,client);return this.detail(updated,actor.id,client);
    });
  }
  async history(id:string,actor:AuthenticatedUser){
    return this.db.transaction(async client=>{
      await lockContentActor(client);
      const e=(await client.query(`SELECT * FROM calendar_events WHERE id=$1${selectedContentFamilySql('family_id')}`,[uuid(id)])).rows[0];
      if(!e||!await this.canViewEvent(e,actor,client)||!await this.manageable(e,actor.id,client))throw new NotFoundException('Event history unavailable');
      const account=await this.actor(actor.id,client);
      const rows=(await client.query(`SELECT r.version,r.action,r.actor_id AS "actorId",r.actor_kind AS "actorKind",r.reason,r.snapshot,r.created_at AS "createdAt",
        CASE WHEN p.id IS NOT NULL THEN jsonb_build_object('previewId',p.id,'basis',p.basis,'previewContext',p.preview_context,'sendContext',p.send_context,'eventVersion',p.event_version) END AS "audienceEvidence"
        FROM calendar_event_revisions r LEFT JOIN calendar_audience_previews p ON p.id::text=r.snapshot->>'audience_preview_id'
        WHERE r.event_id=$1 ORDER BY r.version DESC,r.created_at DESC,r.id DESC LIMIT 100`,[id])).rows;
      for(const row of rows)if(row.audienceEvidence)await this.audiences.historyAccess(actor.id,row.audienceEvidence.basis,client,e.host_user_id===actor.id);
      if(rows.some(r=>r.audienceEvidence))await this.audiences.recordHistoryRead(actor.id,e,client);
      return this.withHistoryActorNames(rows,actor,account.person_id??null,(account.roles??[]) as Role[],client);
    });
  }
  /** Adds display names for history actors who are still active, in the viewer's family, and visible under privacy rules. */
  private async withHistoryActorNames<T extends { actorId: string | null; actorKind: string | null }>(
    rows: T[],
    actor: AuthenticatedUser,
    viewerPersonId: string | null,
    viewerRoles: Role[],
    client: PoolClient,
  ): Promise<Array<T & { actorNameNepali?: string; actorNameEnglish?: string }>> {
    const actorIds = [...new Set(
      rows
        .filter(r => r.actorKind !== 'SYSTEM' && typeof r.actorId === 'string' && r.actorId.length > 0)
        .map(r => r.actorId as string),
    )];
    if (!actorIds.length) return rows;
    interface HistoryActorPersonRow {
      account_id: string;
      id: string;
      branch_id: string | null;
      profile_visibility: PrivacyVisibility;
      is_minor_protected: boolean;
      is_archived: boolean;
      claimed_user_id: string | null;
      living_status: LivingStatus;
      birth_date_ad: string | Date | null;
      birth_date_bs: string | null;
      birth_year_bs: number | null;
      account_minor: boolean;
    }
    const actorRows = (await client.query<HistoryActorPersonRow>(
      `SELECT u.id AS account_id, p.id, p.branch_id, p.profile_visibility,
              p.is_minor_protected, p.is_archived, p.claimed_user_id,
              p.living_status, p.birth_date_ad, p.birth_date_bs, p.birth_year_bs,
              (p.living_status IS DISTINCT FROM 'DECEASED' AND ${accountMinorSql('a')}) AS account_minor
         FROM user_accounts u
         JOIN persons p ON p.id = ${accountPersonSql('u')}
         LEFT JOIN user_accounts a ON a.id = p.claimed_user_id
        WHERE u.id = ANY($1::uuid[])
          AND u.deleted_at IS NULL
          AND ${inFamilySql('$2::uuid', 'p.family_id')}`,
      [actorIds, actor.id],
    )).rows;
    if (!actorRows.length) return rows;
    const roleAssignments = (actor.roleAssignments ?? []).filter(r => viewerRoles.includes(r.role));
    const branchIds = actor.roleAssignments
      ? roleAssignments.map(r => r.branchId).filter((b): b is string => Boolean(b))
      : (actor.branchIds ?? []);
    const baseViewer: ViewerContext = {
      userId: actor.id,
      personId: viewerPersonId ?? undefined,
      roles: viewerRoles,
      roleAssignments,
      branchId: branchIds[0] || undefined,
      branchIds,
      isVerifiedMember: viewerRoles.includes(Role.VERIFIED_MEMBER)
        || viewerRoles.includes(Role.SUPER_ADMIN)
        || viewerRoles.includes(Role.BRANCH_ADMIN),
    };
    const viewer = this.circles ? await this.circles.withCircles(baseViewer, client) : baseViewer;
    const allowedPersonByAccount = new Map<string, string>();
    for (const p of actorRows) {
      const visible = this.privacy.isRecordVisible({
        id: p.id,
        branch_id: p.branch_id ?? undefined,
        profile_visibility: p.profile_visibility,
        is_minor_protected: Boolean(p.is_minor_protected || p.account_minor),
        is_archived: p.is_archived,
        claimed_user_id: p.claimed_user_id ?? undefined,
        living_status: p.living_status,
        birth_date_ad: p.birth_date_ad,
        birth_date_bs: p.birth_date_bs,
        birth_year_bs: p.birth_year_bs,
      }, viewer);
      if (visible) allowedPersonByAccount.set(p.account_id, p.id);
    }
    if (!allowedPersonByAccount.size) return rows;
    const names = await namesByPerson(client, [...allowedPersonByAccount.values()]);
    return rows.map(row => {
      if (row.actorKind === 'SYSTEM' || !row.actorId) return row;
      const personId = allowedPersonByAccount.get(row.actorId);
      const both = personId ? names.get(personId) : undefined;
      if (!both?.nameNepali && !both?.nameEnglish) return row;
      return {
        ...row,
        ...(both.nameNepali ? { actorNameNepali: both.nameNepali } : {}),
        ...(both.nameEnglish ? { actorNameEnglish: both.nameEnglish } : {}),
      };
    });
  }
  async getEventRoster(id:string,actor:AuthenticatedUser):Promise<CalendarEventRosterDto>{
    const eventId=uuid(id,'event');
    return this.db.transaction(async client=>{
      await lockContentActor(client);
      const e=(await client.query(`SELECT * FROM calendar_events WHERE id=$1${selectedContentFamilySql('family_id')}`,[eventId])).rows[0];
      if(!e||e.recurrence_rule_id||!await this.canViewEvent(e,actor,client)||!await this.manageable(e,actor.id,client))throw new NotFoundException('Event roster unavailable');
      await this.actor(actor.id,client);
      interface RosterQueryRow extends CalendarRosterRow {
        nameVisible: boolean;
        p_id: string | null;
        p_branch_id: string | null;
        p_living_status: LivingStatus | null;
        p_birth_date_ad: string | Date | null;
        p_birth_date_bs: string | null;
        p_birth_year_bs: number | null;
        p_is_minor_protected: boolean | null;
        p_is_archived: boolean | null;
        p_profile_visibility: PrivacyVisibility | null;
        p_claimed_user_id: string | null;
        pp_id: string | null;
        pp_branch_id: string | null;
        pp_living_status: LivingStatus | null;
        pp_birth_date_ad: string | Date | null;
        pp_birth_date_bs: string | null;
        pp_birth_year_bs: number | null;
        pp_is_minor_protected: boolean | null;
        pp_is_archived: boolean | null;
        pp_profile_visibility: PrivacyVisibility | null;
        pp_claimed_user_id: string | null;
        proxyByPersonId: string | null;
        proxyRuleAllowed: boolean;
        notDeceased: boolean;
      }
      let rows=(await client.query<RosterQueryRow>(
        `SELECT
           i.id AS "invitationId",
           COALESCE(i.invited_person_id,${accountPersonSql('iu')}) AS "personId",
           au.id AS "userId",
           COALESCE(NULLIF(BTRIM(pn.full_name),''),'Member') AS "displayName",
           i.rsvp_status AS "response",
           i.party_size AS "partySize",
           (au.id IS NOT NULL) AS "hasApp",
           i.proxy_by AS "proxyBy",
           ${accountPersonSql('pu')} AS "proxyByPersonId",
           CASE WHEN i.proxy_by IS NOT NULL THEN COALESCE(NULLIF(BTRIM(ppn.full_name),''),'Member') END AS "proxyByName",
           i.responded_at AS "respondedAt",
           p.id AS "p_id",
           p.branch_id AS "p_branch_id",
           p.living_status AS "p_living_status",
           p.birth_date_ad AS "p_birth_date_ad",
           p.birth_date_bs AS "p_birth_date_bs",
           p.birth_year_bs AS "p_birth_year_bs",
           p.is_minor_protected AS "p_is_minor_protected",
           p.is_archived AS "p_is_archived",
           p.profile_visibility AS "p_profile_visibility",
           p.claimed_user_id AS "p_claimed_user_id",
           pp.id AS "pp_id",
           pp.branch_id AS "pp_branch_id",
           pp.living_status AS "pp_living_status",
           pp.birth_date_ad AS "pp_birth_date_ad",
           pp.birth_date_bs AS "pp_birth_date_bs",
           pp.birth_year_bs AS "pp_birth_year_bs",
           pp.is_minor_protected AS "pp_is_minor_protected",
           pp.is_archived AS "pp_is_archived",
           pp.profile_visibility AS "pp_profile_visibility",
           pp.claimed_user_id AS "pp_claimed_user_id",
           (p.id IS NOT NULL AND ${canProxyForInviteeSql({
             eventAlias: 'e',
             actorIdParam: 'actor_u.id',
             actorPersonParam: accountPersonSql('actor_u'),
             personExpr: 'p.id',
           })}) AS "proxyRuleAllowed",
           (p.id IS NOT NULL AND ${notDeceasedSql('p')}) AS "notDeceased"
         FROM calendar_events e
         JOIN user_accounts actor_u ON actor_u.id=$2
         JOIN event_invitations i ON i.event_id=e.id AND i.revoked_at IS NULL
         LEFT JOIN user_accounts iu ON iu.id=i.invited_user_id
         LEFT JOIN persons p ON p.id=COALESCE(i.invited_person_id,${accountPersonSql('iu')})
         LEFT JOIN LATERAL(
           SELECT u.id
           FROM user_accounts u
           WHERE u.is_active=TRUE
             AND u.is_suspended=FALSE
             AND u.deleted_at IS NULL
             AND (
               (p.id IS NOT NULL AND (${accountPersonSql('u')}=p.id OR (p.is_claimed=TRUE AND p.claimed_user_id=u.id)))
               OR (p.id IS NULL AND u.id=i.invited_user_id)
             )
           ORDER BY (u.id=i.invited_user_id) DESC,u.id
           LIMIT 1
         ) au ON TRUE
         LEFT JOIN LATERAL(
           SELECT full_name
           FROM person_names
           WHERE person_id=p.id AND NULLIF(BTRIM(full_name),'') IS NOT NULL
           ORDER BY is_primary DESC,id
           LIMIT 1
         ) pn ON TRUE
         LEFT JOIN user_accounts pu ON pu.id=i.proxy_by
         LEFT JOIN persons pp ON pp.id=${accountPersonSql('pu')}
         LEFT JOIN LATERAL(
           SELECT full_name
           FROM person_names
           WHERE person_id=pp.id AND NULLIF(BTRIM(full_name),'') IS NOT NULL
           ORDER BY is_primary DESC,id
           LIMIT 1
         ) ppn ON TRUE
         WHERE e.id=$1`,
        [eventId,actor.id],
      )).rows;
      // When the start time last moved: an answer from before it was given for the old time.
      const moved = (await client.query<{ at: Date | null }>(
        `SELECT max(created_at) AS at FROM (
           SELECT created_at, snapshot->>'starts_at' AS starts, row_number() OVER w AS n, lag(snapshot->>'starts_at') OVER w AS before
           FROM calendar_event_revisions WHERE event_id=$1 WINDOW w AS (ORDER BY version, created_at)
         ) r WHERE n>1 AND starts IS DISTINCT FROM before`,
        [eventId],
      )).rows[0]?.at;
      const needsViewer = e.lifecycle_state === 'ACTIVE' && rows.some((r) => !r.hasApp && r.p_id !== null && r.proxyRuleAllowed && r.notDeceased);
      const viewer = needsViewer ? await loadProxyViewerContext(this.db, actor.id, this.circles, client) : undefined;
      // The person page's own decision: the organizer reads close relatives' names, and nobody else's
      // that they could not read there. Everyone else stays "Member".
      const ids = [...new Set(rows.flatMap((r) => [r.personId, r.proxyByPersonId]).filter((id): id is string => Boolean(id)))];
      const account = await this.actor(actor.id, client);
      const shown = await this.audiences.namesShownTo(
        { userId: actor.id, personId: account.person_id ?? null, roles: actor.roles }, ids, client);
      for (const r of rows) {
        r.nameVisible = Boolean(r.userId === actor.id || (r.personId && shown.has(r.personId)));
        if (!r.nameVisible) r.displayName = 'Member';
        if (r.proxyByName && !(r.proxyBy === actor.id || (r.proxyByPersonId && shown.has(r.proxyByPersonId)))) r.proxyByName = 'Member';
      }
      // Replies of people a private branch hides from this viewer are neither listed nor counted.
      const behind = await branchHidden(client, actor.id);
      rows = rows.filter((r) => !(r.userId && behind.accounts.includes(r.userId)) && !(r.personId && behind.persons.includes(r.personId)));
      const photos = await this.photos?.personPhotos(ids.filter((id) => shown.has(id)), actor);
      const nameIds = new Set<string>();
      for (const r of rows) {
        if (r.nameVisible && r.personId) nameIds.add(r.personId);
        if (r.proxyBy && r.proxyBy !== actor.id && r.proxyByPersonId && r.proxyByName && r.proxyByName !== 'Member') {
          nameIds.add(r.proxyByPersonId);
        }
      }
      const namesMap = await loadDualNamesMap(this.db, nameIds, client);
      const enrichedRows: CalendarRosterRow[] = rows.map((r) => {
        const pRow = extractProxyActorRow({
          pp_id: r.p_id,
          pp_branch_id: r.p_branch_id,
          pp_living_status: r.p_living_status,
          pp_birth_date_ad: r.p_birth_date_ad,
          pp_birth_date_bs: r.p_birth_date_bs,
          pp_birth_year_bs: r.p_birth_year_bs,
          pp_is_minor_protected: r.p_is_minor_protected,
          pp_is_archived: r.p_is_archived,
          pp_profile_visibility: r.p_profile_visibility,
          pp_claimed_user_id: r.p_claimed_user_id,
        });
        const canAnswerFor = Boolean(
          e.lifecycle_state === 'ACTIVE'
          && !r.hasApp
          && r.proxyRuleAllowed
          && r.notDeceased
          && pRow !== null
          && isPersonVisibleForProxy(this.privacy, viewer, pRow),
        );
        const personNames = r.nameVisible && r.personId ? namesMap.get(r.personId) : undefined;
        const proxyNames = r.proxyBy && r.proxyBy !== actor.id && r.proxyByPersonId && r.proxyByName && r.proxyByName !== 'Member'
          ? namesMap.get(r.proxyByPersonId)
          : undefined;
        return {
          invitationId: r.invitationId,
          personId: r.personId,
          userId: r.userId,
          displayName: r.displayName,
          displayNameNepali: personNames?.displayNameNepali ?? null,
          displayNameEnglish: personNames?.displayNameEnglish ?? null,
          photoVersion: (r.personId && photos?.get(r.personId)) || null,
          response: r.response,
          hasApp: r.hasApp,
          proxyBy: r.proxyBy,
          proxyByName: r.proxyByName,
          proxyByNameNepali: proxyNames?.displayNameNepali ?? null,
          proxyByNameEnglish: proxyNames?.displayNameEnglish ?? null,
          answeredByMe: Boolean(r.proxyBy && r.proxyBy === actor.id),
          canAnswerFor,
          respondedAt: r.respondedAt,
          partySize: typeof r.partySize === 'number' ? r.partySize : null,
          answeredForOldTime: Boolean(moved && r.respondedAt && r.response !== 'INVITED' && new Date(r.respondedAt) < new Date(moved)),
        };
      });
      const countedGoing = enrichedRows.filter(
        (r) => r.response === 'GOING' && typeof r.partySize === 'number' && r.partySize >= 1 && r.partySize <= 20,
      );
      let sharedHousePairs: Array<[string, string]> = [];
      if (countedGoing.length >= 2 && countedGoing.some((r) => (r.partySize ?? 0) > 1)) {
        const personIds = [...new Set(countedGoing.map((r) => r.personId).filter((v): v is string => !!v))];
        if (personIds.length >= 2) {
          const links = await client.query<{ a: string; b: string }>(
            `SELECT person_id AS a, spouse_id AS b
               FROM spouse_links
              WHERE confidence = 'VERIFIED' AND status = 'CURRENT'
                AND person_id = ANY($1::uuid[]) AND spouse_id = ANY($1::uuid[])
             UNION
             SELECT parent_id AS a, child_id AS b
               FROM parent_links
              WHERE confidence = 'VERIFIED' AND parent_type IN ('BIOLOGICAL','ADOPTIVE')
                AND parent_id = ANY($1::uuid[]) AND child_id = ANY($1::uuid[])`,
            [personIds],
          );
          sharedHousePairs = links.rows.map((l) => [l.a, l.b]);
        }
      }
      const possibleDoubleCount = detectPossibleDoubleCount(enrichedRows, sharedHousePairs);
      return buildCalendarEventRoster(e.id, enrichedRows, {
        askPartySize: Boolean(e.ask_party_size),
        possibleDoubleCount,
      });
    });
  }
  async listEvents(actor:AuthenticatedUser,options?:{yearBs?:number;monthBs?:number;branchId?:string;audienceScope?:EventAudienceScope;tz?:string;when?:string}):Promise<CalendarEventDetailDto[]>{
    const viewerTz=validateViewerTimeZone(options?.tz);
    this.validateBsYear(options?.yearBs);
    if(options?.monthBs!==undefined&&(!Number.isInteger(options.monthBs)||options.monthBs<1||options.monthBs>12))throw new BadRequestException('monthBs must be 1..12');
    if(options?.branchId)uuid(options.branchId,'branch');
    if(options?.audienceScope&&!Object.values(EventAudienceScope).includes(options.audienceScope))throw new BadRequestException('Invalid event audience');
    const preparation=Promise.all([
      syncLateClaimerCalendarInbox(this.db,actor.id),
      syncLateClaimerReminders(this.db,actor.id,{combineStatements:true}),
      this.settings.familyReach(),
    ]);
    preparation.catch(()=>undefined); // Still awaited below; a refusal before that must not go unhandled.
    // A day is over once Nepal's calendar has moved past it. Tithi-only events have no day to judge.
    const today=nepalDay(new Date()),todayBs=adToBs(new Date());
    const past=options?.when==='past';
    const days=eventDaysEnabled();
    const over=`COALESCE(CASE ${days?'WHEN e.has_days THEN rd.last_day<($8::timestamptz AT TIME ZONE \'Asia/Kathmandu\')::date ':''}WHEN e.starts_at IS NOT NULL THEN e.starts_at<$8::timestamptz ELSE e.date_bs<$9::text END,false)`;
    const actorCte=`actor AS MATERIALIZED (SELECT u.id, ARRAY(${accountFamiliesSql('$1::uuid')}) AS families, EXISTS(SELECT 1 FROM family_branches WHERE status='ACTIVE' AND is_private) AS has_private_branch FROM user_accounts u WHERE u.id=$1)`;
    const eventVis=eventListVisibility('e','u','$1::uuid',undefined,{
      inFamily:(family)=>`${family}=ANY(actor.families)`,
      hasPrivateBranch:'actor.has_private_branch',
    });
    // The reader's own days of an event with several: never cancelled ones for "next", all of them for "over".
    const ownDays=`LEFT JOIN LATERAL (SELECT max(d.day) AS last_day,
        min((d.day+COALESCE(d.start_time,'00:00')) AT TIME ZONE 'Asia/Kathmandu') FILTER (WHERE d.cancelled_at IS NULL AND d.day>=($8::timestamptz AT TIME ZONE 'Asia/Kathmandu')::date) AS next_at,
        min((d.day+COALESCE(d.start_time,'00:00')) AT TIME ZONE 'Asia/Kathmandu') AS first_at
        FROM event_days d WHERE e.has_days AND d.event_id=e.id AND ${dayVisibleSql('d','e','u')}) rd ON TRUE`;
    const matching=`WITH ${actorCte} SELECT e.*${days?',rd.last_day::text AS days_last,rd.last_day,rd.next_at,rd.first_at':''} FROM actor JOIN user_accounts u ON u.id=actor.id CROSS JOIN calendar_events e
      ${days?ownDays:''}
      WHERE ${recurrenceVisibility()} AND ${eventVis}
      AND (($2::int IS NULL OR left(e.date_bs,4)=$2::text OR e.tithi_year_bs=$2)
        AND ($3::int IS NULL OR substring(e.date_bs,6,2)=$3::text OR substring(e.date_bs,6,2)=LPAD($3::text,2,'0') OR e.tithi_month_bs=$3)
        OR (e.date_bs IS NULL AND e.starts_at>=$6::timestamptz AND e.starts_at<$7::timestamptz)${days?` OR ${daysInMonthSql('$2','$3','$6','$7')}`:''})
      AND ($4::uuid IS NULL OR e.branch_id=$4)
      AND ($5::text IS NULL OR e.audience_scope=$5)`;
    const key=days?'COALESCE(e.starts_at::text,e.date_bs,rd.next_at::text,rd.first_at::text,e.created_at::text)':'COALESCE(e.starts_at::text,e.date_bs,e.created_at::text)';
    const params=[actor.id,options?.yearBs??null,options?.monthBs??null,options?.branchId??null,options?.audienceScope??null,...bsInstantRange(options?.yearBs,options?.monthBs),
      new Date(`${today}T00:00:00+05:45`).toISOString(),todayBs?`${todayBs.year}-${String(todayBs.month).padStart(2,'0')}-${String(todayBs.day).padStart(2,'0')}`:null];
    // Newest first. A BS-only day is placed by its real day, which SQL cannot work out.
    const day=(e:{starts_at?:string|Date|null;date_bs?:string|null;days_last?:string|null})=>{
      if(e.days_last)return e.days_last;
      if(e.starts_at)return nepalDay(new Date(e.starts_at));
      const [y,m,d]=String(e.date_bs).split('-').map(Number);
      const ad=bsToAd(y,m,d);
      return ad?nepalDay(ad):'';
    };
    // Old events must never push a coming one out of the hundred.
    const [result,[,,reach]]=await Promise.all([
      past
        ?this.db.query(`${matching} AND e.lifecycle_state<>'CANCELLED' AND ${over} ORDER BY e.browse_sequence DESC LIMIT 500`,params)
        :this.db.query(days
          // Sorted outside by the same key, which the inner statement hands out under one name.
          ?`SELECT e.* FROM (${matching.replace('SELECT e.*',()=>`SELECT ${key} AS list_key,${over} AS list_over,e.*`)} ORDER BY list_over,list_key,e.id LIMIT 100) e ORDER BY list_key,e.id`
          :`SELECT e.* FROM (${matching} ORDER BY ${over},${key},e.id LIMIT 100) e ORDER BY ${key},e.id`,params),
      preparation,
    ]);
    const rows=past?result.rows.sort((a,b)=>day(b).localeCompare(day(a))).slice(0,100):result.rows;
    return this.pageDetails(rows,actor,reach,true,viewerTz);
  }
  async browseEvents(actor:AuthenticatedUser,options?:{yearBs?:number;monthBs?:number;branchId?:string;audienceScope?:EventAudienceScope;before?:string;q?:string}){
    const before=options?.before;
    const pattern=searchPattern(options?.q);
    if(before!==undefined&&(!/^[1-9][0-9]{0,18}$/.test(before)||BigInt(before)>9223372036854775807n))throw new BadRequestException('Invalid calendar cursor');
    this.validateBsYear(options?.yearBs);
    if(options?.monthBs!==undefined&&(!Number.isInteger(options.monthBs)||options.monthBs<1||options.monthBs>12))throw new BadRequestException('monthBs must be 1..12');
    if(options?.branchId)uuid(options.branchId,'branch');
    if(options?.audienceScope&&!Object.values(EventAudienceScope).includes(options.audienceScope))throw new BadRequestException('Invalid event audience');
    const preparation=Promise.all([
      syncLateClaimerCalendarInbox(this.db,actor.id),
      syncLateClaimerReminders(this.db,actor.id,{combineStatements:true}),
      this.settings.familyReach(),
    ]);
    preparation.catch(()=>undefined); // Still awaited below; a refusal before that must not go unhandled.
    const [result,[,,reach]]=await Promise.all([this.db.query(`SELECT e.* FROM calendar_events e JOIN user_accounts u ON u.id=$1
      WHERE ${recurrenceVisibility()} AND ${eventListVisibility('e','u','$1::uuid')}
      AND (($2::int IS NULL OR left(e.date_bs,4)=$2::text OR e.tithi_year_bs=$2)
        AND ($3::int IS NULL OR substring(e.date_bs,6,2)=$3::text OR substring(e.date_bs,6,2)=LPAD($3::text,2,'0') OR e.tithi_month_bs=$3)
        OR (e.date_bs IS NULL AND e.starts_at>=$8::timestamptz AND e.starts_at<$9::timestamptz)${eventDaysEnabled()?` OR ${daysInMonthSql('$2','$3','$8','$9')}`:''})
      AND ($4::uuid IS NULL OR e.branch_id=$4)
      AND ($5::text IS NULL OR e.audience_scope=$5)
      AND ($6::bigint IS NULL OR e.browse_sequence<$6)
      AND ($7::text IS NULL OR e.title ILIKE $7 ESCAPE '\\' OR e.description ILIKE $7 ESCAPE '\\')
      ORDER BY e.browse_sequence DESC LIMIT 51`,
      [actor.id,options?.yearBs??null,options?.monthBs??null,options?.branchId??null,options?.audienceScope??null,before??null,pattern,...bsInstantRange(options?.yearBs,options?.monthBs)]),preparation]);
    const rows=result.rows;
    const page=rows.slice(0,50);
    return {items:await this.pageDetails(page,actor,reach),nextBefore:rows.length>50?String(rows[49].browse_sequence):null};
  }
  async periodEvents(actor:AuthenticatedUser,options:{source?:string;view?:string;date?:string;before?:string}){
    const period=calendarPeriod(options.source,options.view,options.date),cursor=periodCursor(options.before,period);
    const preparation=Promise.all([
      syncLateClaimerCalendarInbox(this.db,actor.id),
      syncLateClaimerReminders(this.db,actor.id,{combineStatements:true}),
      this.settings.familyReach(),
    ]);
    preparation.catch(()=>undefined); // Still awaited below; a refusal before that must not go unhandled.
    const dateFilter=period.source==='AD'?"e.starts_at>=(bounds.period_start::date::timestamp AT TIME ZONE 'Asia/Kathmandu') AND e.starts_at<(bounds.period_end::date::timestamp AT TIME ZONE 'Asia/Kathmandu')":
      period.view==='DAY'?"e.date_bs=bounds.period_start":"left(e.date_bs,7)=bounds.period_start OR (e.date_bs IS NULL AND e.tithi_year_bs=bounds.period_year AND e.tithi_month_bs=bounds.period_month)";
    const displayDate=period.source==='AD'?"to_char(e.starts_at AT TIME ZONE 'Asia/Kathmandu','YYYY-MM-DD')":"e.date_bs";
    const eligibleSql=(display:string,joined:string,filter:string)=>`SELECT e.*,${display} AS display_date FROM calendar_events e JOIN user_accounts u ON u.id=$1
      CROSS JOIN (SELECT $2::text AS period_start,$3::text AS period_end,$4::int AS period_year,$5::int AS period_month) bounds
      ${joined}WHERE ${recurrenceVisibility()} AND ${eventListVisibility('e','u','$1::uuid')} AND (${filter})`;
    const several=eventDaysEnabled();
    // An event with several days is marked on each of the reader's days, and listed once, at the first in this period.
    const dayFilter=period.source==='AD'?'d.date_ad>=bounds.period_start::date AND d.date_ad<bounds.period_end::date':
      period.view==='DAY'?'d.date_bs=bounds.period_start':'left(d.date_bs,7)=bounds.period_start';
    const eligible=several?`${eligibleSql(displayDate,'',dateFilter)} UNION ALL ${eligibleSql(period.source==='AD'?"to_char(d.date_ad,'YYYY-MM-DD')":'d.date_bs',
      `JOIN event_days d ON d.event_id=e.id AND d.cancelled_at IS NULL AND ${dayVisibleSql('d','e','u')} `,`e.has_days AND ${dayFilter}`)}`
      :eligibleSql(displayDate,'',dateFilter);
    const counted=several?'count(DISTINCT id)':'count(*)';
    const listed=several?'one_each AS (SELECT DISTINCT ON (id) * FROM eligible ORDER BY id,display_date)':null;
    const params=[actor.id,period.source==='AD'?period.start:period.view==='DAY'?period.date:period.prefix,period.end,period.year,period.month];
    // A dot promises something to go to; a cancelled event stays in the list, marked, but is not counted.
    const [countResult,rowResult,[,,reach]]=await Promise.all([this.db.query(`WITH eligible AS (${eligible}) SELECT display_date,${counted} FILTER (WHERE lifecycle_state<>'CANCELLED')::int AS count FROM eligible GROUP BY display_date`,params),
      this.db.query(`WITH eligible AS (${eligible})${listed?`,${listed}`:''} SELECT * FROM ${listed?'one_each':'eligible'}
      WHERE ($6::text IS NULL OR ($6='UNDATED' AND display_date IS NULL AND browse_sequence<$7::bigint)
        OR ($6<>'UNDATED' AND (display_date>$6 OR (display_date=$6 AND browse_sequence<$7::bigint) OR display_date IS NULL)))
      ORDER BY display_date ASC NULLS LAST,browse_sequence DESC LIMIT 51`,[...params,cursor.date,cursor.sequence]),preparation]);
    const counts=countResult.rows,rows=rowResult.rows;
    const days=(period.view==='DAY'?[period.day]:Array.from({length:period.daysInMonth},(_,i)=>i+1)).map(day=>{
      const date=`${period.prefix}-${String(day).padStart(2,'0')}`;return {date,count:counts.find(r=>r.display_date===date)?.count??0};
    });
    const page=rows.slice(0,50);
    const details=await this.pageDetails(page,actor,reach);
    return {period,days,undatedCount:counts.find(r=>r.display_date===null)?.count??0,
      items:details.map((e,i)=>({...e,displayDate:page[i].display_date})),
      nextBefore:rows.length>50?`${rows[49].display_date??'UNDATED'}|${rows[49].browse_sequence}`:null};
  }
  private async pageDetails(
    rows:ReadonlyArray<{id:string;host_user_id:string;lifecycle_state:string;recurrence_rule_id:string|null}>,
    actor:AuthenticatedUser,reach:{relativesGenerations:number;lineGenerations:number|null},withInviters=false,viewerTz?:string,full=false,
  ):Promise<CalendarEventDetailDto[]>{
    if(!rows.length)return [];
    const page=await loadCalendarPage(this.db,rows.map(e=>e.id),actor,this.audiences,reach,Boolean(this.circles));
    const proxyContext=await loadProxyTargetsForEvents({executor:this.db,events:rows,userId:actor.id,
      privacy:this.privacy,preloaded:page.proxy});
    // One statement more for the whole page, and only where an event on it has several days.
    const several=eventDaysEnabled()?rows.filter(e=>(e as {has_days?:boolean}).has_days).map(e=>e.id):[];
    const readerDays=several.length?await loadReaderDays(this.db,several,actor.id,
      [...new Set(several.flatMap(id=>proxyContext.answerForByEvent.get(id)?.items.map(i=>i.personId)??[]))]):new Map<string,ReaderEventDays>();
    return Promise.all(rows.map(async e=>{
      const data=page.details.get(e.id);
      if(!data)throw new Error('Calendar page projection missing event');
      const detail=withDeviceLocal(await this.detail(e,actor.id,undefined,proxyContext,data,full,readerDays),viewerTz);
      const invitedBy=withInviters?page.invitedBy.get(e.host_user_id):undefined;
      return invitedBy?{...detail,invitedBy}:detail;
    }));
  }
  async getEventById(id:string,actor:AuthenticatedUser,tz?:string){
    const zone=validateViewerTimeZone(tz);
    const event=await this.eventPage(id,actor,true);
    return withDeviceLocal({...event,...await this.pageExtras(event,actor.id)},zone);
  }
  private async pageExtras(event:CalendarEventDetailDto,userId:string){
    // The chat of the event, and how many a cancellation reaches (the same people the notice goes to), in one read.
    // Whom a private branch hides from the reader is not counted (the set form of branchHidden, as the lists use it).
    const chatAndCount=this.db.query(`SELECT
        (SELECT row_to_json(chat) FROM (SELECT c.id,c.title,c.conversation_type AS type FROM chat_conversations c
           JOIN chat_participants p ON p.conversation_id=c.id AND p.user_id=$2 AND p.left_at IS NULL AND p.removed_at IS NULL
          WHERE c.event_id=$1 LIMIT 1) chat) AS chat,
        CASE WHEN $3::boolean THEN (SELECT count(*)::int FROM calendar_events e JOIN user_accounts u ON
            (u.id=e.host_user_id OR EXISTS(SELECT 1 FROM event_invitations i WHERE i.event_id=e.id AND i.revoked_at IS NULL
              AND (i.invited_user_id=u.id OR i.invited_person_id=${accountPersonSql('u')})))
          WHERE e.id=$1 AND u.id<>$2 AND ${eventVisibility()} AND NOT (u.id=ANY(ARRAY(SELECT unnest(hidden.accounts) FROM (${branchHiddenSql('$2::uuid')}) hidden)))) END AS notice_count`,
      [event.id,userId,Boolean(event.canManage)]);
    const [changes,found]=await Promise.all([
      event.lifecycleState==='ACTIVE'
        ?eventChanges(this.db,{id:event.id,version:event.version!,host_user_id:event.createdByUserId},userId):Promise.resolve({} as Awaited<ReturnType<typeof eventChanges>>),
      chatAndCount,
    ]);
    const {chat,notice_count:noticeCount}=found.rows[0];
    return {
      ...(changes.startsAt||changes.location?{changes}:{}),
      ...(chat?{eventChat:chat}:{}),
      ...(event.canManage?{noticeCount}:{}),
    };
  }
  async getEvent(id:string,actor:AuthenticatedUser):Promise<CalendarEventDetailDto>{
    return this.eventPage(id,actor,false);
  }
  /** One event by the list's own one-statement projection: after the same late-joiner catch-up and visibility rule. */
  private async eventPage(id:string,actor:AuthenticatedUser,withInviter:boolean):Promise<CalendarEventDetailDto>{
    const eventId=uuid(id);
    await Promise.all([
      syncLateClaimerCalendarInbox(this.db,actor.id),
      syncLateClaimerReminders(this.db,actor.id,{combineStatements:true}),
    ]);
    // Whether this member may open it, and how far they see, in the statement that reads it.
    const found=(await this.db.query(`SELECT e.*,reach.rows AS family_reach FROM calendar_events e JOIN user_accounts u ON u.id=$2
      CROSS JOIN (SELECT ${familyReachColumnsSql()}) reach WHERE e.id=$1 AND ${eventViewableOrSuperAdmin()}`,[eventId,actor.id])).rows[0];
    if(!found)throw new NotFoundException('Calendar event not found');
    const {family_reach:reach,...e}=found;
    return (await this.pageDetails([e as Parameters<CalendarService['pageDetails']>[0][number]],actor,familyReachOf(reach),withInviter,undefined,true))[0];
  }
  private async canViewEvent(e:any,actor:AuthenticatedUser,client?:any){
    return !!(await this.db.query(`SELECT 1 FROM calendar_events e JOIN user_accounts u ON u.id=$2 WHERE e.id=$1 AND ${eventViewableOrSuperAdmin()}`,[e.id,actor.id],client)).rows.length;
  }
  /** `perDay`: one of the days routes. The old route answers every day of an event that has several. */
  async rsvpEvent(id:string,userId:string,dto:CalendarEventRsvpDto,perDay?:{dayId:string|null;answered?:{dayIds:string[];total:EventDayResponse}}):Promise<{success:boolean;myRsvp:string}>{
    allowedFields(dto,['response','note','onBehalfOfPersonId','seenVersion','partySize']);
    if(dto.seenVersion!==undefined&&!Number.isInteger(dto.seenVersion))throw new BadRequestException('Invalid event version');
    if(!['GOING','MAYBE','DECLINED'].includes(dto.response))throw new BadRequestException('Invalid RSVP');
    if(dto.note!==undefined)textField(dto.note,'RSVP note',1000);
    if(dto.partySize!==undefined&&dto.partySize!==null&&(!Number.isInteger(dto.partySize)||dto.partySize<1||dto.partySize>20))
      throw new BadRequestException('Choose a number from 1 to 20');
    const onBehalf=dto.onBehalfOfPersonId===undefined?null:uuid(dto.onBehalfOfPersonId,'person').toLowerCase();
    let rsvpMeta: { via: AnalyticsRsvpVia; first_or_change: AnalyticsRsvpFirstOrChange } | null = null;
    let lateClaimerSyncNeeded = false;
    const result = await this.db.transaction(async client=>{
      await lockContentActor(client);
      const e=(await client.query(`SELECT * FROM calendar_events WHERE id=$1${selectedContentFamilySql('family_id')} FOR UPDATE`,[uuid(id)])).rows[0];
      if(!e)throw new NotFoundException('Event not found');
      // Combine visibility check and active actor lookup in one query under the event lock.
      const actorRow=(await client.query(`SELECT u.id,${accountPersonSql('u')} AS person_id,(${eventVisibility()}) AS can_view
        FROM calendar_events e JOIN user_accounts u ON u.id=$2
        WHERE e.id=$1 AND u.is_active=TRUE AND u.is_suspended=FALSE AND u.deleted_at IS NULL`,[e.id,userId])).rows[0];
      if(!actorRow)throw new ForbiddenException('Active account required');
      if(!actorRow.can_view)throw new ForbiddenException({errorCode:ErrorCode.FORBIDDEN,message:'Cannot RSVP to an event you cannot view'});
      if(e.lifecycle_state==='CANCELLED')throw new ConflictException({errorCode:'EVENT_CANCELLED',message:'Event is cancelled'});
      if(e.starts_at&&nepalDay(new Date(e.starts_at))<nepalDay(new Date()))throw new ConflictException({errorCode:'EVENT_OVER',message:'Event is over'});
      // The app says which edit the person was looking at; a reply to an old time or venue is not kept.
      if(!perDay&&dto.seenVersion!==undefined&&dto.seenVersion!==e.version)throw new ConflictException({errorCode:'EVENT_CHANGED',message:'Event changed; look again before replying'});
      if(dto.response==='GOING'&&typeof dto.partySize==='number'&&!e.ask_party_size)
        throw new BadRequestException('This event does not ask for a head count');
      // Changing away from Going always clears party_size; omitted on Going preserves the previous count for older apps.
      const keepExistingParty=dto.response==='GOING'&&dto.partySize===undefined;
      const nextPartySize=dto.response==='GOING'?(dto.partySize??null):null;
      const actor={id:actorRow.id,person_id:actorRow.person_id};
      const several=Boolean(e.has_days)&&eventDaysEnabled();
      if(perDay&&!several)throw dayNotFound();
      if(several){
        let target:{id:string;rsvp_status:string}|undefined;
        if(onBehalf){
          await this.assertProxyAllowed(e,actor,onBehalf,client);
          target=(await client.query(
            `SELECT i.id,i.rsvp_status FROM event_invitations i LEFT JOIN user_accounts iu ON iu.id=i.invited_user_id
             WHERE i.event_id=$1 AND i.revoked_at IS NULL AND (i.invited_person_id=$2 OR ${accountPersonSql('iu')}=$2)
             ORDER BY (i.invited_person_id=$2) DESC,i.updated_at DESC LIMIT 1`,[e.id,onBehalf])).rows[0];
          if(!target)throw new ForbiddenException({errorCode:ErrorCode.FORBIDDEN,message:'Person is not invited to this event'});
          if((await client.query(`SELECT p.id FROM persons p WHERE p.id=$1 AND ${activeAccountExistsSql('p')} LIMIT 1`,[onBehalf])).rows.length)
            throw new ConflictException('This person uses the app and answers for themselves');
        }else{
          target=(await client.query(`SELECT id,rsvp_status FROM event_invitations WHERE event_id=$1 AND revoked_at IS NULL
            AND (invited_person_id=$2 OR invited_user_id=$3) ORDER BY (invited_person_id=$2) DESC,updated_at DESC LIMIT 1`,[e.id,actor.person_id,userId])).rows[0];
          lateClaimerSyncNeeded=!target;
          if(target)await client.query(`UPDATE event_invitations SET invited_person_id=COALESCE(invited_person_id,$2),
              invited_user_id=COALESCE(invited_user_id,$3) WHERE id=$1`,[target.id,actor.person_id,userId]);
          else target=(await client.query(`INSERT INTO event_invitations(event_id,invited_person_id,invited_user_id,rsvp_status)
              VALUES($1,$2,$3,'INVITED') ON CONFLICT(event_id,invited_user_id) DO UPDATE SET revoked_at=NULL,
              invited_person_id=COALESCE(event_invitations.invited_person_id,$2) RETURNING id,rsvp_status`,[e.id,actor.person_id,userId])).rows[0];
        }
        const answered=await answerDays(client,e.id,userId,{response:dto.response,dayId:perDay?.dayId??null,seenVersion:dto.seenVersion,
          partySize:dto.partySize,invitationId:target!.id,forPersonId:onBehalf});
        if(perDay)perDay.answered=answered;
        else await client.query('UPDATE event_invitations SET notes=$2 WHERE id=$1',[target!.id,dto.note??null]);
        await this.recordRsvpHistory(e.id,client,onBehalf??actor.person_id??null,onBehalf?null:userId,dto.response,dto.note??null,onBehalf?userId:null);
        if(!onBehalf){
          await markRemindedToday(client,e.id,new Date(),[userId]);
          // No answer yet on the rest is not "not coming": the chat is left only by somebody who is coming to nothing.
          if(answered.total!=='INVITED')await followEventReply(client,e.id,userId,target!.rsvp_status,answered.total,this.privacy);
        }
        if(answered.changed){
          await this.delivery.recordRsvpChange(e,userId,target!.rsvp_status,dto.response,client);
          if(onBehalf)await this.delivery.recordProxyRsvp(e,userId,onBehalf,target!.rsvp_status,dto.response,client);
        }
        rsvpMeta={via:onBehalf?'proxy':'self',first_or_change:['GOING','MAYBE','DECLINED'].includes(target!.rsvp_status)?'change':'first'};
        return {success:true,myRsvp:dto.response};
      }
      if(onBehalf){
        await this.assertProxyAllowed(e,actor,onBehalf,client);
        const target=(await client.query(
          `SELECT i.id,i.rsvp_status,i.notes,i.proxy_by FROM event_invitations i
           LEFT JOIN user_accounts iu ON iu.id=i.invited_user_id
           WHERE i.event_id=$1 AND i.revoked_at IS NULL AND (i.invited_person_id=$2 OR ${accountPersonSql('iu')}=$2)
           ORDER BY (i.invited_person_id=$2) DESC,i.updated_at DESC LIMIT 1`,[e.id,onBehalf])).rows[0];
        if(!target)throw new ForbiddenException({errorCode:ErrorCode.FORBIDDEN,message:'Person is not invited to this event'});
        // EVT-12 covers invitees without the app. Someone with an active account answers for themselves;
        // a proxy answer would otherwise change their reminders without telling them.
        const claimed=(await client.query(`SELECT p.id FROM persons p WHERE p.id=$1 AND ${activeAccountExistsSql('p')} LIMIT 1`,[onBehalf])).rows[0];
        if(claimed)throw new ConflictException('This person uses the app and answers for themselves');
        await client.query(`UPDATE event_invitations SET rsvp_status=$2,notes=$3,proxy_by=$4,
          invited_person_id=COALESCE(invited_person_id,$5),
          party_size=CASE WHEN $6 THEN party_size ELSE $7::smallint END,
          responded_at=NOW(),updated_at=NOW() WHERE id=$1`,[target.id,dto.response,dto.note??null,userId,onBehalf,keepExistingParty,nextPartySize]);
        await this.recordRsvpHistory(e.id,client,onBehalf,null,dto.response,dto.note??null,userId);
        if(target.rsvp_status!==dto.response){
          await this.delivery.recordRsvpChange(e,userId,target.rsvp_status??null,dto.response,client);
        }
        if(target.rsvp_status!==dto.response||target.proxy_by!==userId||(target.notes??null)!==(dto.note??null)){
          await this.delivery.recordProxyRsvp(e,userId,onBehalf,target.rsvp_status??null,dto.response,client);
        }
        rsvpMeta = {
          via: 'proxy',
          first_or_change: target.rsvp_status && ['GOING', 'MAYBE', 'DECLINED'].includes(target.rsvp_status) ? 'change' : 'first',
        };
        return {success:true,myRsvp:dto.response};
      }
      let previous:any;
      if(actor.person_id){
        const target=(await client.query(
          `SELECT id,rsvp_status,notes,proxy_by,invited_user_id FROM event_invitations
           WHERE event_id=$1 AND revoked_at IS NULL AND (invited_person_id=$2 OR invited_user_id=$3)
           ORDER BY (invited_person_id=$2) DESC,updated_at DESC LIMIT 1`,[e.id,actor.person_id,userId])).rows[0];
        previous=target;
        lateClaimerSyncNeeded=!target||target.invited_user_id===null;
        if(target){
          await client.query(`UPDATE event_invitations SET rsvp_status=$2,notes=$3,proxy_by=NULL,responded_at=NOW(),
            invited_person_id=COALESCE(invited_person_id,$4),invited_user_id=COALESCE(invited_user_id,$5),
            party_size=CASE WHEN $6 THEN party_size ELSE $7::smallint END,
            revoked_at=NULL,updated_at=NOW() WHERE id=$1`,[target.id,dto.response,dto.note??null,actor.person_id,userId,keepExistingParty,nextPartySize]);
        }else{
          await client.query(`INSERT INTO event_invitations(event_id,invited_person_id,invited_user_id,rsvp_status,notes,proxy_by,party_size,responded_at)
            VALUES($1,$2,$3,$4,$5,NULL,$6::smallint,NOW())
            ON CONFLICT(event_id,invited_user_id) DO UPDATE SET rsvp_status=$4,notes=$5,proxy_by=NULL,
              invited_person_id=COALESCE(event_invitations.invited_person_id,$2),
              party_size=CASE WHEN $7 THEN event_invitations.party_size ELSE $6::smallint END,
              responded_at=NOW(),revoked_at=NULL,updated_at=NOW()`,
            [e.id,actor.person_id,userId,dto.response,dto.note??null,nextPartySize,keepExistingParty]);
        }
        await this.recordRsvpHistory(e.id,client,actor.person_id,userId,dto.response,dto.note??null,null);
      }else{
        previous=(await client.query('SELECT rsvp_status FROM event_invitations WHERE event_id=$1 AND invited_user_id=$2 AND revoked_at IS NULL',[e.id,userId])).rows[0];
        await client.query(`INSERT INTO event_invitations(event_id,invited_user_id,rsvp_status,notes,party_size,responded_at) VALUES($1,$2,$3,$4,$5::smallint,NOW())
          ON CONFLICT(event_id,invited_user_id) DO UPDATE SET rsvp_status=$3,notes=$4,
            party_size=CASE WHEN $6 THEN event_invitations.party_size ELSE $5::smallint END,
            revoked_at=NULL,responded_at=NOW(),updated_at=NOW()`,[e.id,userId,dto.response,dto.note??null,nextPartySize,keepExistingParty]);
      }
      await this.applyRsvpReminders(e,client,userId,dto.response);
      await followEventReply(client,e.id,userId,previous?.rsvp_status??null,dto.response,this.privacy);
      if(previous?.rsvp_status!==dto.response){
        await this.delivery.recordRsvpChange(e,userId,previous?.rsvp_status??null,dto.response,client);
      }
      rsvpMeta = {
        via: 'self',
        first_or_change: previous?.rsvp_status && ['GOING', 'MAYBE', 'DECLINED'].includes(previous.rsvp_status) ? 'change' : 'first',
      };
      return {success:true,myRsvp:dto.response};
    });
    // Catch up late claimers outside the event lock so ordinary RSVPs don't hold locks or run extra scans.
    if (lateClaimerSyncNeeded) {
      // The reply is already saved; the same catch-up also runs when the inbox and calendar are opened.
      try {
        await syncLateClaimerCalendarInbox(this.db, userId);
        await syncLateClaimerReminders(this.db, userId);
      } catch {
        // Nothing to undo.
      }
    }
    if (rsvpMeta) {
      this.analytics?.record(AnalyticsEventName.RSVP_SUBMITTED, userId, {
        response: dto.response,
        via: rsvpMeta.via,
        first_or_change: rsvpMeta.first_or_change,
      });
    }
    return result;
  }
  /** DAYS-116: one day, or with `dayId` null every day of the reader that is not past. */
  async answerEventDays(id:string,userId:string,dto:EventDayRsvpDto,dayId:string|null):Promise<EventDaysRsvpResultDto>{
    assertEventDaysEnabled();
    allowedFields(dto,['response','partySize','onBehalfOfPersonId','seenVersion']);
    const perDay:{dayId:string|null;answered?:{dayIds:string[];total:EventDayResponse}}={dayId:dayId===null?null:uuid(dayId,'day').toLowerCase()};
    await this.rsvpEvent(id,userId,dto,perDay);
    const answered=perDay.answered!;
    // For a relative only the answered days are spoken of: their other days may be none of the caller's.
    return {success:true,myRsvp:dto.onBehalfOfPersonId===undefined?answered.total:dto.response,
      days:answered.dayIds.map(day=>({dayId:day,response:dto.response}))};
  }
  async getEventDays(id:string,actor:AuthenticatedUser):Promise<EventDaysDto>{
    assertEventDaysEnabled();
    const event=await this.getEvent(id,actor);
    return this.daysOf(event.id,Boolean(event.canManage),actor.id,(event.answerFor??[]).map(a=>a.personId));
  }
  private async daysOf(eventId:string,canManage:boolean,userId:string,relatives:string[],client?:PoolClient):Promise<EventDaysDto>{
    const found=(await loadReaderDays(this.exec(client),[eventId],userId,relatives)).get(eventId);
    return {eventId,canManage,...(canManage?{scheduleVersion:found?.scheduleVersion??0}:{}),days:found?.days??[]};
  }
  /** The whole list at once; at most one notice, to the guests of the days that changed. */
  async saveEventDays(id:string,actor:AuthenticatedUser,input:unknown):Promise<EventDaysDto>{
    assertEventDaysEnabled();
    allowedFields(input,['scheduleVersion','days','manner']);
    const body=input as {scheduleVersion?:unknown;days?:unknown;manner?:unknown};
    celebrationOnly(body.manner);
    if(!Number.isInteger(body.scheduleVersion))throw new BadRequestException({errorCode:EVENT_DAYS_ERROR_CODES.INVALID,message:'scheduleVersion required'});
    return this.db.transaction(async client=>{
      await lockContentActor(client);
      const e=await this.locked(id,actor,client);
      if(e.recurrence_rule_id)throw new ConflictException('Annual occurrences cannot be edited or shared; withdraw the recurring rule');
      if(body.scheduleVersion!==e.days_version)throw new ConflictException({errorCode:EVENT_DAYS_ERROR_CODES.LIST_CHANGED,message:'The days were changed meanwhile; load them again'});
      const saved=await writeDays(client,e,parseDays(body.days,await this.bsConverter(client)),actor.id);
      const told=saved.told.filter(userId=>userId!==actor.id);
      if(told.length){
        await this.delivery.recordNotice(e,'CALENDAR_EVENT_UPDATED',actor.id,client,told,{days:true},true);
        await markRemindedToday(client,e.id,new Date(),told);
      }
      return this.daysOf(e.id,true,actor.id,[],client);
    });
  }
  /** The organizer's guest list, once for each day, with the names exactly as the guest list shows them. */
  async getEventDaysRoster(id:string,actor:AuthenticatedUser):Promise<EventDaysRosterDto>{
    assertEventDaysEnabled();
    const roster=await this.getEventRoster(id,actor);
    const rows=(await this.db.query<{day_id:string;ask:boolean;person_id:string|null;user_id:string|null;response:string|null;party_size:number|null;proxy_by:string|null;responded_at:Date|null;old_time:boolean|null}>(
      `SELECT d.id AS day_id,e.ask_party_size AS ask,COALESCE(i.invited_person_id,${accountPersonSql('iu')}) AS person_id,i.invited_user_id AS user_id,
          a.response,a.party_size,a.proxy_by,a.responded_at,a.responded_at<d.moved_at AS old_time
        FROM calendar_events e JOIN event_days d ON d.event_id=e.id AND d.cancelled_at IS NULL
        LEFT JOIN event_invitations i ON i.event_id=e.id AND i.revoked_at IS NULL
          AND (d.everybody OR EXISTS(SELECT 1 FROM event_day_guests g WHERE g.day_id=d.id AND g.invitation_id=i.id))
        LEFT JOIN user_accounts iu ON iu.id=i.invited_user_id
        LEFT JOIN event_day_answers a ON a.day_id=d.id AND a.invitation_id=i.id
        WHERE e.id=$1 ORDER BY d.position,d.id`,[roster.eventId])).rows;
    const dayIds=[...new Set(rows.map(r=>r.day_id))];
    const askPartySize=Boolean(rows[0]?.ask);
    return {eventId:roster.eventId,askPartySize,days:dayIds.map(dayId=>{
      const guests=rows.filter(r=>r.day_id===dayId);
      const people=roster.people.flatMap(person=>{
        const row=guests.find(r=>(person.personId&&r.person_id===person.personId)||(person.userId&&r.user_id===person.userId));
        if(!row)return [];
        const{marker:_marker,answeredByLabel:_label,...rest}=person;
        return [{...rest,response:row.response??'INVITED',proxyBy:row.proxy_by,
          proxyByName:row.proxy_by?(row.proxy_by===person.proxyBy?person.proxyByName:'Member'):null,
          ...(row.proxy_by===person.proxyBy?{}:{proxyByNameNepali:null,proxyByNameEnglish:null}),
          answeredByMe:row.proxy_by===actor.id,respondedAt:row.responded_at,partySize:row.party_size,answeredForOldTime:Boolean(row.old_time)}];
      });
      const built=buildCalendarEventRoster(roster.eventId,people,{askPartySize});
      return {dayId,counts:built.counts,people:built.people};
    })};
  }
  /** Who may keep a list for the family: whoever may make a family event. */
  async assertMayMakeFamilyEvents(userId:string,client:PoolClient){
    await this.authorizeScope(userId,{audienceScope:EventAudienceScope.INVITED_ONLY},client);
  }
  private async assertProxyAllowed(e:any,actor:any,inviteePersonId:string,client:any){
    const outcome=await checkProxyAllowed(client,{
      eventHostUserId:e.host_user_id,
      actorUserId:actor.id,
      actorPersonId:actor.person_id??null,
      inviteePersonId,
    });
    if(outcome==='NO_PERSON')throw new ForbiddenException({errorCode:ErrorCode.FORBIDDEN,message:'Only the organizer or a verified-linked relative can answer for another invitee'});
    if(outcome==='SELF')throw new BadRequestException('Answer for yourself without onBehalfOfPersonId');
    if(outcome==='NOT_LINKED')throw new ForbiddenException({errorCode:ErrorCode.FORBIDDEN,message:'Only the organizer or a verified-linked relative within one step can answer for this invitee'});
  }
  private async recordRsvpHistory(eventId:string,client:any,personId:string|null,accountId:string|null,response:string,note:string|null,proxyBy:string|null){
    await client.query('INSERT INTO event_rsvp_history(event_id,invited_person_id,invited_user_id,rsvp_status,notes,proxy_by) VALUES($1,$2,$3,$4,$5,$6)',[eventId,personId,accountId,response,note,proxyBy]);
  }
  private async applyRsvpReminders(e:any,client:any,recipientUserId:string,response:string){
    if(response==='DECLINED'){
      await client.query("UPDATE calendar_event_reminders SET status='CANCELLED' WHERE event_id=$1 AND recipient_user_id=$2 AND status='PENDING'",[e.id,recipientUserId]);
      await client.query("UPDATE calendar_event_day_reminders SET status='CANCELLED' WHERE event_id=$1 AND recipient_user_id=$2 AND status='PENDING'",[e.id,recipientUserId]);
      return;
    }
    // Re-enabled attendance must not replay reminders already emitted.
    await this.delivery.scheduleEventDay(e,client,recipientUserId);
    if(!e.reminder_offsets?.length)return;
    await client.query(`WITH revived AS (
      UPDATE calendar_event_reminders SET status='PENDING'
      WHERE event_id=$1 AND recipient_user_id=$2 AND event_version=$3
        AND status='CANCELLED' AND due_at>NOW()
      RETURNING offset_minutes
    )
    INSERT INTO calendar_event_reminders(event_id,event_version,recipient_user_id,offset_minutes,due_at)
    SELECT e.id,e.version,$2,minutes,e.starts_at-(minutes*INTERVAL '1 minute')
    FROM calendar_events e CROSS JOIN UNNEST(e.reminder_offsets) minutes
    WHERE e.id=$1 AND e.starts_at-(minutes*INTERVAL '1 minute')>NOW()
      AND NOT EXISTS(SELECT 1 FROM revived r WHERE r.offset_minutes=minutes)
    ON CONFLICT DO NOTHING`,[e.id,recipientUserId,e.version]);
  }

  private exec(client?:PoolClient):SqlQueryExecutor{return {query:<R extends QueryResultRow>(text:string,params?:unknown[])=>this.db.query<R>(text,params,client)};}
  private async detail(e:any,userId:string,client?:any,existingProxyContext?:LoadedEventProxyContext,data?:CalendarDetailData,full=true,readerDays?:Map<string,ReaderEventDays>):Promise<CalendarEventDetailDto>{
    const invitation=data?data.invitation:(await this.db.query(
      invitationSql('$1','$2'),[e.id,userId],client)).rows[0];
    const proxyContext=existingProxyContext??await loadProxyTargetsForEvents({
      executor:this.db,events:[e],userId,privacy:this.privacy,circles:this.circles,client,
    });
    const proxySummary=proxyContext.answerForByEvent.get(e.id);
    let myRsvpProxyBy:string|null=null;
    let myRsvpProxyByName:string|null=null;
    let myRsvpProxyByNameNepali:string|null=null;
    let myRsvpProxyByNameEnglish:string|null=null;
    if(invitation?.proxy_by){
      myRsvpProxyBy=invitation.proxy_by;
      const ppRow=extractProxyActorRow(invitation);
      if(ppRow){
        const viewer=await proxyContext.loadViewer();
        if(proxyContext.isVisible(viewer,ppRow)){
          const namesMap=data?.dualNames??await loadDualNamesMap(this.db,[ppRow.id],client);
          const names=namesMap.get(ppRow.id);
          if(names){
            myRsvpProxyByName=names.displayName;
            myRsvpProxyByNameNepali=names.displayNameNepali;
            myRsvpProxyByNameEnglish=names.displayNameEnglish;
          }
        }
      }
    }
    const canManage=data?data.canManage:!e.recurrence_rule_id&&await this.manageable(e,userId,client);
    let counts:any;
    const behind=data?data.behind:canManage||e.host_user_id===userId?await branchHidden(client??this.db,userId):{accounts:[],persons:[]};
    const selection=data?data.selection:canManage&&e.audience_preview_id?(await this.db.query(selectionSql('$1'),[e.audience_preview_id],client)).rows[0]?.selection:undefined;
    if(data)counts=data.counts;
    else if(e.host_user_id===userId&&!e.recurrence_rule_id)counts=(await this.db.query(countsSql('$1','$2','$3'),[e.id,behind.accounts,behind.persons],client)).rows[0];
    const rsvpProxies=data?data.proxies:canManage?(await this.db.query(
      proxiesSql('$1'),[e.id],client)).rows:undefined;
    if(rsvpProxies?.length&&!data){
      // The same name rule as the guest list: who answered is named only to somebody who may see that person.
      const viewer=(await this.db.query(`SELECT ${accountPersonSql('u')} AS person_id,ARRAY(SELECT r.role FROM user_roles r WHERE r.user_id=u.id${selectedRoleSql('r')}) AS roles FROM user_accounts u WHERE u.id=$1`,[userId],client)).rows[0];
      const shown=await this.audiences.namesShownTo({userId,personId:viewer?.person_id??null,roles:viewer?.roles??[]},
        [...new Set(rsvpProxies.flatMap(r=>r.byPersonId?[r.byPersonId as string]:[]))],client??this.db);
      for(const r of rsvpProxies){if(r.proxyBy!==userId&&!(r.byPersonId&&shown.has(r.byPersonId)))r.proxyByName='Member';delete r.byPersonId;}
    }
    const dto:CalendarEventDetailDto={...(requestPlace() ? {familyId:e.family_id} : {}),recurrenceRuleId:e.recurrence_rule_id??null,recurrenceYear:e.recurrence_year??null,audienceSelection:selection,id:e.id,createdByUserId:e.host_user_id,title:e.title,description:e.description??undefined,eventType:e.event_type,
      audienceScope:e.audience_scope,branchId:e.branch_id,location:e.location,isAllDay:!e.starts_at||e.provenance?.source==='SOLAR_BS',solarDate:e.date_bs,
      tithiYearBs:e.tithi_year_bs,tithiMonthBs:e.tithi_month_bs,tithiPaksha:e.tithi_paksha,tithiNumber:e.tithi_number,
      startsAt:e.starts_at?new Date(e.starts_at).toISOString():null,reminderOffsets:e.reminder_offsets,version:e.version,lifecycleState:e.lifecycle_state,
      invitedUserIds:data?data.invitedUserIds:canManage?(await this.db.query(invitedIdsSql('$1'),[e.id],client)).rows.map(r=>r.invited_user_id).filter((v:any)=>v):undefined,
      rsvpProxies,
      ...(e.lifecycle_state==='CANCELLED'&&e.provenance?.cancellationReason?{cancellationReason:e.provenance.cancellationReason}:{}),
      ...(myRsvpProxyBy?{myRsvpProxyBy,myRsvpProxyByName,myRsvpProxyByNameNepali,myRsvpProxyByNameEnglish}:{}),
      answerFor:proxySummary?.items??[],
      answerForTotal:proxySummary?.total??0,
      canManage,canMessageOrganizer:e.lifecycle_state==='ACTIVE'&&e.host_user_id!==userId&&!!invitation&&invitation.rsvp_status!=='DECLINED',
      askPartySize:Boolean(e.ask_party_size),
      ...(e.ask_party_size||invitation?.party_size!=null?{myPartySize:invitation?.rsvp_status==='GOING'?(invitation?.party_size??null):null}:{}),
      rsvpCounts:counts,myRsvp:invitation?.rsvp_status,createdAt:e.created_at,updatedAt:e.updated_at};
    if(!e.has_days||!eventDaysEnabled())return dto;
    const found=(readerDays??await loadReaderDays(this.exec(client),[e.id],userId,(proxySummary?.items??[]).map(i=>i.personId))).get(e.id);
    return withDays(dto,found,full);
  }
}

/** The month filter of a list, for an event with several days: any day of the reader in that month. */
const daysInMonthSql=(year:string,month:string,from:string,to:string)=>`(e.has_days AND EXISTS(SELECT 1 FROM event_days d
  WHERE d.event_id=e.id AND d.cancelled_at IS NULL AND ${dayVisibleSql('d','e','u')}
    AND (d.date_bs IS NOT NULL AND (${year}::int IS NULL OR left(d.date_bs,4)=${year}::text) AND (${month}::int IS NULL OR substring(d.date_bs,6,2)=LPAD(${month}::text,2,'0'))
      OR d.date_bs IS NULL AND (d.date_ad::timestamp AT TIME ZONE 'Asia/Kathmandu')>=${from}::timestamptz AND (d.date_ad::timestamp AT TIME ZONE 'Asia/Kathmandu')<${to}::timestamptz)))`;

/** The calendar day in Nepal, for comparing whole days. */
const nepalDay=(instant:Date)=>new Date(instant.getTime()+(5*60+45)*60_000).toISOString().slice(0,10);

export function validateGregorianInstant(value:unknown):string{
  if(typeof value!=='string'||!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,3})?(?:Z|[+-]\d{2}:\d{2})$/.test(value))throw new BadRequestException('Gregorian event time requires an ISO timestamp with timezone');
  const [hour,minute,second]=value.slice(11,19).split(':').map(Number);
  if(hour>23||minute>59||second>59)throw new BadRequestException('Invalid Gregorian event time');
  const [y,m,d]=value.slice(0,10).split('-').map(Number);
  const check=new Date(Date.UTC(y,m-1,d));
  if(y<1900||y>2100||check.getUTCFullYear()!==y||check.getUTCMonth()!==m-1||check.getUTCDate()!==d||!Number.isFinite(Date.parse(value)))throw new BadRequestException('Invalid Gregorian event time');
  return new Date(value).toISOString();
}

// Stable JSON object ordering; arrays intentionally retain their submitted order.
// Persist only the digest, never a second copy of private event content.
export function calendarCreateFingerprint(value:unknown):string{
  const canonical=(v:any):any=>Array.isArray(v)?v.map(canonical):v&&typeof v==='object'?
    Object.fromEntries(Object.keys(v).sort().filter(k=>v[k]!==undefined).map(k=>[k,canonical(v[k])])):v;
  return createHash('sha256').update(JSON.stringify(canonical(value))).digest('hex');
}
