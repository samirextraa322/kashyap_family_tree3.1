import { trackedInterval, stopInterval } from '../../platform/runtime/drain';
import { eachFamilyJob } from '../../common/family/family-job';
import { accountPersonSql, selectedContentFamilySql } from '../../common/family/request-place';
import { ConflictException, Inject, Injectable, Logger, OnModuleDestroy, OnModuleInit, Optional } from '@nestjs/common';
import type { PoolClient } from 'pg';
import { randomUUID } from 'crypto';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { APP_CONFIG, AppConfig } from '../../platform/config/app-config';
import { eventVisibility, syncLateClaimerReminders } from './calendar-eligibility';
import { CALENDAR_CLOCK, calendarPushResumeAt, nptDateString } from './calendar-notification-time';
import { eventDaysEnabled } from '../../platform/config/event-days';
import { dayReminderSql, unansweredDaySql } from './calendar-eligibility';
import { runsBackgroundJobs } from '../../platform/runtime/process-role';

interface NoticeEvent {id:string;host_user_id:string;version:number;lifecycle_state:string}

/** Neither side of the pair has blocked the other. Arguments are SQL written here, never request values. */
const notBlockedSql=(a:string,b:string)=>`NOT EXISTS(SELECT 1 FROM chat_blocks cb
  WHERE (cb.blocker_id=${a} AND cb.blocked_id=${b}) OR (cb.blocker_id=${b} AND cb.blocked_id=${a}))`;

@Injectable()
export class CalendarDeliveryService implements OnModuleInit, OnModuleDestroy {
  private timer?: NodeJS.Timeout;
  private busy=false;
  private readonly logger=new Logger(CalendarDeliveryService.name);
  constructor(
    private readonly db:DatabaseService,
    private readonly audit:AuditOutboxRepository,
    @Optional() @Inject(APP_CONFIG) private readonly config?:AppConfig,
    @Optional() @Inject(CALENDAR_CLOCK) private readonly clock?:()=>Date,
  ){}

  private get reminderEdgesEnabled():boolean{
    return this.config?.calendar?.reminderEdgesEnabled??false;
  }

  private nowParam(explicit?:Date):string|null{
    const d=explicit??(this.clock?this.clock():undefined);
    return d?d.toISOString():null;
  }

  onModuleInit(){
    if(process.env.NODE_ENV!=='test'&&runsBackgroundJobs())this.timer=trackedInterval(async()=>{
      if(this.busy)return;this.busy=true;
      try{await this.emitDueReminders();await this.emitDueEventDayReminders();await this.emitDueProgramReminders();await this.emitDueRsvpNotices();}catch{this.logger.error('Calendar reminder transaction failed; pending reminders will retry');}
      finally{this.busy=false;}
    },15000);
  }
  async onModuleDestroy(){if(this.timer)await stopInterval(this.timer);}

  async recordCreationClosure(actorId:string,creationKey:string,client:any){
    // Closure is audit evidence only; no event recipients or notifications exist.
    return this.audit.recordAuditIntent({action:'CALENDAR_CREATE_ABANDONED',entityType:'CALENDAR_CREATE_RECEIPT',
      entityId:creationKey,actorId,newValue:{outcome:'ABANDONED'}},client);
  }

  async recordNotice(event:any,action:string,actorId:string,client:any,onlyUser?:string|string[],extra?:Record<string,unknown>,skipActor=false){
    const record=await this.audit.recordAuditIntent({action,entityType:'CALENDAR_EVENT',entityId:event.id,actorId,
      newValue:{eventVersion:event.version,lifecycleState:event.lifecycle_state,...(extra??{})}},client);
    await client.query(`INSERT INTO calendar_notification_recipients(outbox_id,user_id,event_id,event_version)
      SELECT $1,u.id,e.id,e.version FROM calendar_events e JOIN user_accounts u ON
        (u.id=e.host_user_id OR EXISTS(SELECT 1 FROM event_invitations i
          WHERE i.event_id=e.id AND i.revoked_at IS NULL
            AND (i.invited_user_id=u.id OR i.invited_person_id=${accountPersonSql('u')})))
      WHERE e.id=$2 AND ($3::uuid[] IS NULL OR u.id=ANY($3::uuid[])) AND ($4::uuid IS NULL OR u.id<>$4) AND ${eventVisibility('e','u',undefined,'$2::uuid')}
      ON CONFLICT DO NOTHING`,[record.id,event.id,onlyUser===undefined?null:[onlyUser].flat(),skipActor?actorId:null]);
    return record.id;
  }

  /**
   * The organizer's "Remind those who have not replied": once a Nepal day for an event, never
   * between 21:00 and 07:00 Nepal time, and only to people who can still answer and want event alerts.
   * The caller holds the event's row lock.
   */
  async remindUnanswered(event:NoticeEvent,client:PoolClient):Promise<number>{
    const now=this.clock?this.clock():new Date();
    if(calendarPushResumeAt(now))throw new ConflictException({errorCode:'REMINDER_QUIET_HOURS',message:'Reminders can be sent after 7:00 AM Nepal time'});
    const localDate=nptDateString(now);
    if((await client.query(`SELECT 1 FROM audit_outbox WHERE action='CALENDAR_EVENT_RSVP_REMINDER' AND entity_type='CALENDAR_EVENT'
      AND entity_id=$1 AND new_value->>'localDate'=$2 LIMIT 1`,[event.id,localDate])).rows.length)
      throw new ConflictException({errorCode:'REMINDER_ALREADY_SENT',message:'A reminder was already sent today'});
    const ids=(await client.query<{id:string}>(`SELECT u.id FROM calendar_events e
      JOIN user_accounts u ON u.id<>e.host_user_id
      LEFT JOIN notification_preferences np ON np.user_id=u.id
      WHERE e.id=$1 AND np.family_events_enabled IS NOT FALSE AND ${eventVisibility('e','u',undefined,'$1::uuid')}
        AND EXISTS(SELECT 1 FROM event_invitations i WHERE i.event_id=e.id AND i.revoked_at IS NULL
          AND (i.invited_user_id=u.id OR i.invited_person_id=${accountPersonSql('u')}))
        AND ${(event as {has_days?:boolean}).has_days
          // With several days: anybody who has not answered one that is still to come.
          ?unansweredDaySql('e','u','$2::date')
          :`NOT EXISTS(SELECT 1 FROM event_invitations i WHERE i.event_id=e.id AND i.revoked_at IS NULL
          AND (i.invited_user_id=u.id OR i.invited_person_id=${accountPersonSql('u')}) AND i.rsvp_status<>'INVITED')`}
        AND ${notBlockedSql('u.id','e.host_user_id')}`,(event as {has_days?:boolean}).has_days?[event.id,localDate]:[event.id])).rows.map(r=>r.id);
    // Nothing to send does not use up the day.
    if(ids.length)await this.recordNotice(event,'CALENDAR_EVENT_RSVP_REMINDER',event.host_user_id,client,ids,{localDate});
    return ids.length;
  }

  /**
   * New photos: one notice per person per event per Nepal day, to the people invited (and the
   * organizer), never to the one who added them. The caller holds the event's row lock.
   */
  async photosAdded(eventId:string,uploaderId:string,client:PoolClient):Promise<void>{
    const event=(await client.query<NoticeEvent>('SELECT * FROM calendar_events WHERE id=$1 AND recurrence_rule_id IS NULL',[eventId])).rows[0];
    if(!event)return;
    const localDate=nptDateString(this.clock?this.clock():new Date());
    const ids=(await client.query<{id:string}>(`SELECT u.id FROM calendar_events e
      JOIN user_accounts u ON u.id<>$2
      WHERE e.id=$1 AND ${eventVisibility('e','u',undefined,'$1::uuid')}
        AND (u.id=e.host_user_id OR EXISTS(SELECT 1 FROM event_invitations i WHERE i.event_id=e.id AND i.revoked_at IS NULL
          AND (i.invited_user_id=u.id OR i.invited_person_id=${accountPersonSql('u')})))
        AND ${notBlockedSql('u.id','$2::uuid')}
        AND NOT EXISTS(SELECT 1 FROM calendar_notification_recipients nr JOIN audit_outbox o ON o.id=nr.outbox_id
          WHERE nr.event_id=e.id AND nr.user_id=u.id AND o.action='CALENDAR_EVENT_PHOTOS_ADDED' AND o.new_value->>'localDate'=$3)`,
      [eventId,uploaderId,localDate])).rows.map(r=>r.id);
    if(ids.length)await this.recordNotice(event,'CALENDAR_EVENT_PHOTOS_ADDED',uploaderId,client,ids,{localDate});
  }

  async recordRsvpChange(event:any,actorId:string,previousResponse:string|null,response:string,client:any){
    // The response and its audit record share the caller's event-locked transaction.
    // Keep private notes and invitee names out of audit and notification payloads.
    const record=await this.audit.recordAuditIntent({action:'CALENDAR_EVENT_RSVP_RECORDED',entityType:'CALENDAR_EVENT',
      entityId:event.id,actorId,oldValue:{response:previousResponse},
      newValue:{eventVersion:event.version,lifecycleState:event.lifecycle_state,response}},client);
    // AC-EVT-07-2: the organizer notice is coalesced; later changes inside the open window update the same row.
    await client.query(`INSERT INTO calendar_rsvp_notice_pending(event_id,organizer_user_id,due_at,last_actor_id,last_response)
      SELECT e.id,u.id,COALESCE($3::timestamptz,NOW())+INTERVAL '2 minutes',$2::uuid,$4 FROM calendar_events e
      JOIN user_accounts u ON u.id=e.host_user_id
      WHERE e.id=$1 AND u.id<>$2::uuid AND ${eventVisibility('e','u',undefined,'$1::uuid')}
      ON CONFLICT(event_id,organizer_user_id) WHERE status='PENDING' DO UPDATE SET
        change_count=calendar_rsvp_notice_pending.change_count+1,
        last_actor_id=EXCLUDED.last_actor_id,last_response=EXCLUDED.last_response`,
      [event.id,actorId,this.nowParam(),response]);
    return record.id;
  }

  /** Emits coalesced organizer RSVP notices whose window has closed; each row is emitted at most once. */
  async emitDueRsvpNotices(now?:Date):Promise<number>{
    const scoped=await eachFamilyJob(this.db,()=>this.emitDueRsvpNotices(now));if(scoped!==undefined)return scoped;
    const ref=this.nowParam(now);
    return this.db.transaction(async client=>{
      const events=(await client.query(`SELECT e.* FROM calendar_events e WHERE e.audience_stale_since IS NULL${selectedContentFamilySql('e.family_id')} AND EXISTS(
        SELECT 1 FROM calendar_rsvp_notice_pending p WHERE p.event_id=e.id AND p.status='PENDING' AND p.due_at<=COALESCE($1::timestamptz,NOW()))
        ORDER BY e.id LIMIT 20 FOR UPDATE OF e SKIP LOCKED`,[ref])).rows;
      let emitted=0;
      for(const e of events){
        const jobs=(await client.query(`SELECT * FROM calendar_rsvp_notice_pending WHERE event_id=$1 AND status='PENDING'
          AND due_at<=COALESCE($2::timestamptz,NOW()) ORDER BY id FOR UPDATE SKIP LOCKED`,[e.id,ref])).rows;
        for(const job of jobs){
          const eligible=e.lifecycle_state==='ACTIVE'&&e.host_user_id===job.organizer_user_id&&
            (await client.query(`SELECT 1 FROM calendar_events e JOIN user_accounts u ON u.id=e.host_user_id
              WHERE e.id=$1 AND ${eventVisibility('e','u',undefined,'$1::uuid')}`,[e.id])).rows.length>0;
          if(!eligible){await client.query("UPDATE calendar_rsvp_notice_pending SET status='SKIPPED' WHERE id=$1",[job.id]);continue;}
          const record=await this.audit.recordAuditIntent({action:'CALENDAR_EVENT_RSVP_CHANGED',entityType:'CALENDAR_EVENT',
            entityId:e.id,actorId:job.last_actor_id,
            newValue:{eventVersion:e.version,lifecycleState:e.lifecycle_state,response:job.last_response,changeCount:job.change_count}},client);
          await client.query(`INSERT INTO calendar_notification_recipients(outbox_id,user_id,event_id,event_version)
            VALUES($1,$2,$3,$4) ON CONFLICT DO NOTHING`,[record.id,job.organizer_user_id,e.id,e.version]);
          await client.query("UPDATE calendar_rsvp_notice_pending SET status='EMITTED',outbox_id=$2 WHERE id=$1",[job.id,record.id]);
          emitted++;
        }
      }
      return emitted;
    });
  }

  async recordProxyRsvp(event:any,actorId:string,invitedPersonId:string,previousResponse:string|null,response:string,client:any){
    return this.audit.recordAuditIntent({action:'CALENDAR_EVENT_RSVP_PROXIED',entityType:'CALENDAR_EVENT',
      entityId:event.id,actorId,oldValue:{response:previousResponse},
      newValue:{eventVersion:event.version,response,invitedPersonId,proxyBy:actorId}},client);
  }

  async reschedule(event:any,client:any,publicationOutboxId?:string,now?:Date,isNewEvent=false){
    if(!isNewEvent){
      await client.query("UPDATE calendar_event_reminders SET status='CANCELLED' WHERE event_id=$1 AND status='PENDING'",[event.id]);
      await client.query("UPDATE calendar_event_day_reminders SET status='CANCELLED' WHERE event_id=$1 AND status='PENDING'",[event.id]);
    }
    if(event.lifecycle_state==='ACTIVE'&&event.starts_at){
      const scheduled=await this.scheduleEventDay(event,client,undefined,now,Boolean(publicationOutboxId));
      // Same-day publication (including 07:30 NPT before 08:00) emits both inbox intents
      // together and coalesces the reminder push into the publication push.
      if(publicationOutboxId&&(!isNewEvent||scheduled.dueNow))await this.emitEventDayForEvent(event,client,publicationOutboxId,now);
    }
    if(event.lifecycle_state!=='ACTIVE'||!event.starts_at||!event.reminder_offsets?.length)return;
    await client.query(`INSERT INTO calendar_event_reminders(event_id,event_version,recipient_user_id,offset_minutes,due_at)
      SELECT e.id,e.version,u.id,minutes,e.starts_at-(minutes*INTERVAL '1 minute')
      FROM calendar_events e CROSS JOIN UNNEST(e.reminder_offsets) minutes JOIN user_accounts u ON
        (u.id=e.host_user_id OR EXISTS(SELECT 1 FROM event_invitations i WHERE i.event_id=e.id
          AND i.revoked_at IS NULL AND i.rsvp_status<>'DECLINED'
          AND (i.invited_user_id=u.id OR i.invited_person_id=${accountPersonSql('u')})))
      WHERE e.id=$1 AND e.starts_at>COALESCE($2::timestamptz,NOW()) AND ${eventVisibility('e','u',undefined,'$1::uuid')}
        AND e.starts_at-(minutes*INTERVAL '1 minute')>COALESCE($2::timestamptz,NOW())
      ON CONFLICT(event_id,event_version,recipient_user_id,offset_minutes) DO NOTHING`,[event.id,this.nowParam(now)]);
  }

  async scheduleEventDay(event:any,client:any,onlyUser?:string,now?:Date,allowSameDayPublication=false):Promise<{dueNow:boolean}>{
    if(event.lifecycle_state!=='ACTIVE'||!event.starts_at||event.recurrence_rule_id)return {dueNow:false};
    const edges=this.reminderEdgesEnabled;
    const ref=this.nowParam(now);
    const res=await client.query(`INSERT INTO calendar_event_day_reminders(event_id,event_version,recipient_user_id,local_date,due_at,reminder_kind)
      SELECT
        e.id,
        e.version,
        u.id,
        (e.starts_at AT TIME ZONE 'Asia/Kathmandu')::date,
        CASE
          WHEN $3::boolean=TRUE AND COALESCE(e.provenance->>'source','')<>'SOLAR_BS'
            AND EXTRACT(HOUR FROM (e.starts_at AT TIME ZONE 'Asia/Kathmandu'))<9
          THEN ((((e.starts_at AT TIME ZONE 'Asia/Kathmandu')::date-1)+TIME '20:00') AT TIME ZONE 'Asia/Kathmandu')
          ELSE (((e.starts_at AT TIME ZONE 'Asia/Kathmandu')::date+TIME '08:00') AT TIME ZONE 'Asia/Kathmandu')
        END,
        CASE
          WHEN $3::boolean=TRUE AND COALESCE(e.provenance->>'source','')<>'SOLAR_BS'
            AND EXTRACT(HOUR FROM (e.starts_at AT TIME ZONE 'Asia/Kathmandu'))<9
          THEN 'EVENING_BEFORE'
          ELSE 'EVENT_DAY'
        END
      FROM calendar_events e JOIN user_accounts u ON (u.id=e.host_user_id OR EXISTS(
        SELECT 1 FROM event_invitations i WHERE i.event_id=e.id AND i.revoked_at IS NULL AND i.rsvp_status<>'DECLINED'
          AND (i.invited_user_id=u.id OR i.invited_person_id=${accountPersonSql('u')})))
      WHERE e.id=$1 AND e.recurrence_rule_id IS NULL AND ($2::uuid IS NULL OR u.id=$2) AND ${eventVisibility('e','u',undefined,'$1::uuid')}
        AND (COALESCE(e.provenance->>'source','')='SOLAR_BS' OR e.starts_at>COALESCE($4::timestamptz,NOW()))
        AND (e.starts_at AT TIME ZONE 'Asia/Kathmandu')::date>=(COALESCE($4::timestamptz,NOW()) AT TIME ZONE 'Asia/Kathmandu')::date
        AND (
          NOT ($3::boolean=TRUE AND COALESCE(e.provenance->>'source','')<>'SOLAR_BS'
            AND EXTRACT(HOUR FROM (e.starts_at AT TIME ZONE 'Asia/Kathmandu'))<9)
          OR ((((e.starts_at AT TIME ZONE 'Asia/Kathmandu')::date-1)+TIME '20:00') AT TIME ZONE 'Asia/Kathmandu')>COALESCE($4::timestamptz,NOW())
        )
        AND (
          $5::boolean=TRUE
          OR CASE
            WHEN $3::boolean=TRUE AND COALESCE(e.provenance->>'source','')<>'SOLAR_BS'
              AND EXTRACT(HOUR FROM (e.starts_at AT TIME ZONE 'Asia/Kathmandu'))<9
            THEN ((((e.starts_at AT TIME ZONE 'Asia/Kathmandu')::date-1)+TIME '20:00') AT TIME ZONE 'Asia/Kathmandu')
            ELSE (((e.starts_at AT TIME ZONE 'Asia/Kathmandu')::date+TIME '08:00') AT TIME ZONE 'Asia/Kathmandu')
          END > COALESCE($4::timestamptz,NOW())
        )
      ON CONFLICT(event_id,event_version,recipient_user_id) DO UPDATE SET
        local_date=EXCLUDED.local_date,
        due_at=EXCLUDED.due_at,
        reminder_kind=EXCLUDED.reminder_kind,
        status='PENDING'
        WHERE calendar_event_day_reminders.status='CANCELLED'
      RETURNING (
        due_at<=COALESCE($4::timestamptz,NOW())
        OR ($5::boolean=TRUE AND reminder_kind='EVENT_DAY' AND local_date=(COALESCE($4::timestamptz,NOW()) AT TIME ZONE 'Asia/Kathmandu')::date)
      ) AS due_now`,[event.id,onlyUser??null,edges,ref,allowSameDayPublication]);
    return {dueNow:res.rows.some((r:{due_now:boolean})=>r.due_now)};
  }

  private async emitEventDayForEvent(event:any,client:any,publicationOutboxId?:string,now?:Date):Promise<number>{
    if(event.audience_stale_since)return 0;
    const ref=this.nowParam(now);
    interface EventDayJobRow { id: string; recipient_user_id: string; event_version: number; local_date: string; reminder_kind: string | null; due_at: Date | string }
    interface EligibleEventDayRow { id: string; recipient_user_id: string; reminder_kind: string }
    const jobs: EventDayJobRow[]=(await client.query(`SELECT *,local_date::text AS local_date FROM calendar_event_day_reminders
      WHERE event_id=$1 AND status='PENDING'
        AND (due_at<=COALESCE($2::timestamptz,NOW())
          OR ($3::boolean=TRUE AND reminder_kind='EVENT_DAY' AND local_date=(COALESCE($2::timestamptz,NOW()) AT TIME ZONE 'Asia/Kathmandu')::date))
      ORDER BY id FOR UPDATE`,[event.id,ref,Boolean(publicationOutboxId)])).rows;
    if(!jobs.length)return 0;
    // Check eligibility for all locked jobs in one query, then emit in batched statements.
    const eligibleRows: EligibleEventDayRow[]=(await client.query(`WITH j AS (
      SELECT * FROM UNNEST($2::uuid[],$3::uuid[],$4::int[],$5::date[],$6::text[],$7::timestamptz[])
        AS t(job_id,recipient_user_id,event_version,local_date,reminder_kind,due_at)
    )
    SELECT j.job_id AS id,j.recipient_user_id,j.reminder_kind
    FROM j
    JOIN calendar_events e ON e.id=$1 AND e.version=j.event_version AND e.lifecycle_state='ACTIVE'
    JOIN user_accounts u ON u.id=j.recipient_user_id
    WHERE ${eventVisibility()}
      AND (
        (j.reminder_kind='EVENING_BEFORE' AND e.starts_at>COALESCE($8::timestamptz,NOW())
          AND (COALESCE($8::timestamptz,NOW()) AT TIME ZONE 'Asia/Kathmandu')::date>=(j.due_at AT TIME ZONE 'Asia/Kathmandu')::date)
        OR (j.reminder_kind<>'EVENING_BEFORE' AND (COALESCE($8::timestamptz,NOW()) AT TIME ZONE 'Asia/Kathmandu')::date=j.local_date
          AND (COALESCE(e.provenance->>'source','')='SOLAR_BS' OR e.starts_at>COALESCE($8::timestamptz,NOW())))
      )
      AND (u.id=e.host_user_id OR EXISTS(SELECT 1 FROM event_invitations i WHERE i.event_id=e.id
        AND i.revoked_at IS NULL AND i.rsvp_status<>'DECLINED'
        AND (i.invited_user_id=u.id OR i.invited_person_id=${accountPersonSql('u')})))`,
      [event.id,
        jobs.map(j=>j.id),
        jobs.map(j=>j.recipient_user_id),
        jobs.map(j=>j.event_version),
        jobs.map(j=>j.local_date),
        jobs.map(j=>j.reminder_kind??'EVENT_DAY'),
        jobs.map(j=>j.due_at),
        ref])).rows;
    const eligibleIds=new Set(eligibleRows.map(r=>r.id));
    const skippedIds=jobs.filter(j=>!eligibleIds.has(j.id)).map(j=>j.id);
    if(skippedIds.length){
      await client.query("UPDATE calendar_event_day_reminders SET status='SKIPPED' WHERE id=ANY($1::uuid[])",[skippedIds]);
    }
    if(!eligibleRows.length)return 0;
    const jobIds=eligibleRows.map(r=>r.id);
    const recipientIds=eligibleRows.map(r=>r.recipient_user_id);
    let outboxIds:string[];
    if(eligibleRows.length===1){
      const single=eligibleRows[0];
      const outbox=await this.recordNotice(event,'CALENDAR_EVENT_DAY_REMINDER',event.host_user_id,client,single.recipient_user_id,
        {reminderKind:single.reminder_kind});
      outboxIds=[outbox];
      if(publicationOutboxId){
        await client.query(`UPDATE calendar_notification_recipients nr SET suppress_push=TRUE WHERE nr.outbox_id=$1
          AND EXISTS(SELECT 1 FROM calendar_notification_recipients publication WHERE publication.outbox_id=$2 AND publication.user_id=nr.user_id)`,[outbox,publicationOutboxId]);
      }
    }else{
      outboxIds=eligibleRows.map(()=>randomUUID());
      const payloads=eligibleRows.map(r=>JSON.stringify({eventVersion:event.version,lifecycleState:event.lifecycle_state,reminderKind:r.reminder_kind}));
      await client.query(
        `INSERT INTO audit_outbox(id,action,entity_type,entity_id,actor_id,new_value,status)
         SELECT t.outbox_id,'CALENDAR_EVENT_DAY_REMINDER','CALENDAR_EVENT',$2,$3,t.new_value::jsonb,'PENDING'
         FROM UNNEST($1::uuid[],$4::text[]) AS t(outbox_id,new_value)`,
        [outboxIds,event.id,event.host_user_id,payloads],
      );
      await client.query(
        `INSERT INTO calendar_notification_recipients(outbox_id,user_id,event_id,event_version,suppress_push)
         SELECT t.outbox_id,u.id,e.id,e.version,
           ($4::uuid IS NOT NULL AND EXISTS(
             SELECT 1 FROM calendar_notification_recipients pub
             WHERE pub.outbox_id=$4 AND pub.user_id=u.id
           ))
         FROM UNNEST($1::uuid[],$2::uuid[]) AS t(outbox_id,user_id)
         JOIN calendar_events e ON e.id=$3
         JOIN user_accounts u ON u.id=t.user_id
         WHERE ${eventVisibility()}
         ON CONFLICT DO NOTHING`,
        [outboxIds,recipientIds,event.id,publicationOutboxId??null],
      );
    }
    await client.query(
      `UPDATE calendar_event_day_reminders r SET status='EMITTED',outbox_id=v.outbox_id
       FROM UNNEST($1::uuid[],$2::uuid[]) AS v(job_id,outbox_id)
       WHERE r.id=v.job_id`,
      [jobIds,outboxIds],
    );
    return eligibleRows.length;
  }

  /** E4-6: late-claimer reminder rows are created in their own short transaction, never inside the
   *  event-locked emit transactions, so the "event lock first" ordering below stays intact. */
  private async syncLateClaimers(now?:Date):Promise<void>{
    const ref=now??(this.clock?this.clock():null);
    await this.db.transaction(client=>syncLateClaimerReminders(client,undefined,{reminderEdgesEnabled:this.reminderEdgesEnabled,now:ref}));
  }

  async emitDueEventDayReminders(now?:Date):Promise<number>{
    const scoped=await eachFamilyJob(this.db,()=>this.emitDueEventDayReminders(now));if(scoped!==undefined)return scoped;
    await this.syncLateClaimers(now);
    const ref=this.nowParam(now);
    return this.db.transaction(async client=>{
      const events=(await client.query(`SELECT e.* FROM calendar_events e WHERE e.audience_stale_since IS NULL${selectedContentFamilySql('e.family_id')} AND EXISTS(
        SELECT 1 FROM calendar_event_day_reminders d WHERE d.event_id=e.id AND d.status='PENDING' AND d.due_at<=COALESCE($1::timestamptz,NOW()))
        ORDER BY e.id LIMIT 20 FOR UPDATE OF e SKIP LOCKED`,[ref])).rows;
      let emitted=0;
      for(const event of events)emitted+=await this.emitEventDayForEvent(event,client,undefined,now);
      return emitted;
    });
  }

  /**
   * DAYS-116: from 08:00 Nepal time, one reminder for each person and event with a day today that they are coming to
   * or have not answered, however many programs that is. Who is owed is read at this moment, so guests added later,
   * moved days and new answers need no scheduled rows; the ledger only says who has been told today.
   */
  async emitDueProgramReminders(now?:Date):Promise<number>{
    if(!eventDaysEnabled())return 0;
    const scoped=await eachFamilyJob(this.db,()=>this.emitDueProgramReminders(now));if(scoped!==undefined)return scoped;
    const at=now??(this.clock?this.clock():new Date());
    if(new Date(at.getTime()+(5*60+45)*60_000).getUTCHours()<8)return 0;
    const today=nptDateString(at);
    const owed=`FROM calendar_events e
      JOIN event_days d ON d.event_id=e.id AND d.date_ad=$1::date AND d.cancelled_at IS NULL
        AND (d.start_time IS NULL OR (d.date_ad+d.start_time) AT TIME ZONE 'Asia/Kathmandu'>$2::timestamptz)
      JOIN user_accounts u ON (u.id=e.host_user_id OR EXISTS(SELECT 1 FROM event_invitations i WHERE i.event_id=e.id
        AND i.revoked_at IS NULL AND (i.invited_user_id=u.id OR i.invited_person_id=${accountPersonSql('u')})))
      WHERE e.has_days AND e.lifecycle_state='ACTIVE' AND e.audience_stale_since IS NULL${selectedContentFamilySql('e.family_id')}
        AND ${dayReminderSql('d','e','u')} AND ${eventVisibility()}
        AND NOT EXISTS(SELECT 1 FROM event_day_program_reminders told WHERE told.event_id=e.id AND told.recipient_user_id=u.id AND told.local_date=$1::date)`;
    return this.db.transaction(async client=>{
      const events=(await client.query(`SELECT * FROM calendar_events WHERE id=ANY(ARRAY(SELECT DISTINCT e.id ${owed} ORDER BY e.id LIMIT 20))
        ORDER BY id FOR UPDATE SKIP LOCKED`,[today,at.toISOString()])).rows;
      let emitted=0;
      for(const event of events){
        const told=(await client.query<{recipient_user_id:string}>(`INSERT INTO event_day_program_reminders(event_id,recipient_user_id,local_date)
          SELECT DISTINCT e.id,u.id,$1::date ${owed} AND e.id=$3 ON CONFLICT DO NOTHING RETURNING recipient_user_id`,
          [today,at.toISOString(),event.id])).rows.map(r=>r.recipient_user_id);
        if(!told.length)continue;
        const outbox=await this.recordNotice(event,'CALENDAR_EVENT_DAY_REMINDER',event.host_user_id,client,told,{reminderKind:'EVENT_DAY',programDate:today});
        await client.query('UPDATE event_day_program_reminders SET outbox_id=$3 WHERE event_id=$1 AND local_date=$2::date AND recipient_user_id=ANY($4::uuid[])',
          [event.id,today,outbox,told]);
        emitted+=told.length;
      }
      return emitted;
    });
  }

  async emitDueReminders(now?:Date):Promise<number>{
    const scoped=await eachFamilyJob(this.db,()=>this.emitDueReminders(now));if(scoped!==undefined)return scoped;
    // Event lock comes first everywhere, avoiding reminder/update lock inversion.
    await this.syncLateClaimers(now);
    const ref=this.nowParam(now);
    return this.db.transaction(async client=>{
      const events=(await client.query(`SELECT e.* FROM calendar_events e
        WHERE e.audience_stale_since IS NULL${selectedContentFamilySql('e.family_id')}
          AND EXISTS(SELECT 1 FROM calendar_event_reminders s WHERE s.event_id=e.id AND s.status='PENDING' AND s.due_at<=COALESCE($1::timestamptz,NOW()))
        ORDER BY e.id LIMIT 20 FOR UPDATE OF e SKIP LOCKED`,[ref])).rows;
      let emitted=0;
      for(const e of events){
        const jobs=(await client.query("SELECT * FROM calendar_event_reminders WHERE event_id=$1 AND status='PENDING' AND due_at<=COALESCE($2::timestamptz,NOW()) ORDER BY id FOR UPDATE",[e.id,ref])).rows;
        for(const job of jobs){
          const eligible=(await client.query(`SELECT 1 FROM calendar_events e JOIN user_accounts u ON u.id=$2
            WHERE e.id=$1 AND e.version=$3 AND e.lifecycle_state='ACTIVE' AND e.starts_at>COALESCE($5::timestamptz,NOW())
              AND ${eventVisibility()} AND (u.id=e.host_user_id OR EXISTS(SELECT 1 FROM event_invitations i
                WHERE i.event_id=e.id AND i.revoked_at IS NULL AND i.rsvp_status<>'DECLINED'
                AND (i.invited_user_id=u.id OR i.invited_person_id=${accountPersonSql('u')})))
              AND NOT EXISTS(SELECT 1 FROM calendar_event_day_reminders d WHERE d.event_id=e.id AND d.event_version=e.version
                AND d.recipient_user_id=u.id AND d.due_at=(SELECT due_at FROM calendar_event_reminders WHERE id=$4::uuid))`,
            [e.id,job.recipient_user_id,job.event_version,job.id,ref])).rows.length;
          if(!eligible){await client.query("UPDATE calendar_event_reminders SET status='SKIPPED' WHERE id=$1",[job.id]);continue;}
          const outbox=await this.recordNotice(e,'CALENDAR_EVENT_REMINDER_DUE',e.host_user_id,client,job.recipient_user_id);
          await client.query("UPDATE calendar_event_reminders SET status='EMITTED',outbox_id=$2 WHERE id=$1",[job.id,outbox]);emitted++;
        }
      }
      return emitted;
    });
  }
}
