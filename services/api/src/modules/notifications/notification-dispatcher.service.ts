import { envOn } from '../../platform/config/env-read';
import { registerDrainJob, isDraining } from '../../platform/runtime/drain';
import { noticeFamilyAccessSql, ownJoinResultSql } from './notice-family';
import { ownRequestSql } from '../../database/repositories/own-requests';
import { isJoinReviewNotice, joinReviewReceivers } from '../family-code-join';
import { eachFamilyJob, runFamilyJob } from '../../common/family/family-job';
import { familySqlScopeEnabled, requestPlace } from '../../common/family/request-place';
import { chatFamilySql } from '../chat';
import { anyPrivateBranch, branchHidden } from '../../database/repositories/branch-wall';
import { FAMILY_NOTICES, isFamilyNotice, OWN_RESULT_NOTICES } from '../../database/repositories/family-notices';
import { ancestorNoticeReceivers, isAncestorNotice } from '../../database/repositories/family-joins';
import { randomUUID } from 'crypto';
import { Injectable, Logger, Inject, Optional, OnModuleInit, OnModuleDestroy } from '@nestjs/common';
import { SMS_PROVIDER, ISmsProvider } from '../auth/sms/sms-provider.interface';
import { DatabaseService } from '../../database/database.service';
import { NotificationInboxService, chatNoticeMessage, FAMILY_ADD_MESSAGE, FAMILY_ADD_CONFIRMED_MESSAGE, FAMILY_ADD_NOT_RIGHT_MESSAGE, FAMILY_ADD_FOR_ADMIN_MESSAGE, FAMILY_ADD_NOT_CHECKED_MESSAGE, RELATIVE_INVITE_MESSAGES } from './notification-inbox.service';
import { isSafetyNotice, SAFETY_NOTICES } from '../../database/repositories/safety-notices';
import { ADDITION_FOR_ADMIN, ADDITION_FOR_BRANCH, ADDITION_NOT_CHECKED, additionReviewers, CLAIM_FOR_ADMIN, claimReviewers } from '../../database/repositories/addition-reviewers';
import { LINK_REMINDER, REMINDER_ACTIONS, reminderTarget } from '../../database/repositories/request-reminders';
import { NotificationFollowsService } from './notification-follows.service';
import { broadcastEligibility } from './broadcast-eligibility';
import { calendarNoticeEligibility } from '../calendar/calendar-eligibility';
import { calendarPushResumeAt, nptDateString } from '../calendar/calendar-notification-time';
import { BIRTHDAY_ACTION, BIRTHDAY_MESSAGE, CALENDAR_CLOCK, birthdayNoticeStillValid, birthdaySendWindow,
  REMEMBRANCE_MESSAGE, isRemembranceAction, remembranceNoticeStillValid, isPersonNotice, personNoticeReaders } from '../calendar';
import { communityNoticeEligibility, POST_COMMENTED_ACTION, postAnswers } from '../community/community-notice-eligibility';
import { FamilyCirclesService } from '../genealogy';
import { claimDisputeNotice, notificationCategoryEnabled } from './notification-policy';
import { notificationGatewayUrl } from './notification-gateway.policy';
import { PushTokensService } from './push-tokens.service';
import { PushDeliveryService } from './push-delivery.service';
import { MigrationService } from '../../database/migration.service';
import { directParticipantsEligible } from '../chat/direct-chat-safety';
import { IN_WORKER_PROCESS, runsBackgroundJobs } from '../../platform/runtime/process-role';
import { APP_CONFIG, AppConfig } from '../../platform/config/app-config';
import { CALENDAR_PUSH_ACTIONS, PushBatchRun, PushBatchService } from './push-batch.service';
import { CalendarPushDeferred } from './push-provider.interface';

// Never persist/log external exception text: providers may echo credentials or private payloads.
const DELIVERY_FAILURE = 'NOTIFICATION_DELIVERY_UNAVAILABLE';
class NotificationLeaseLost extends Error {}

export interface NotificationDispatchResult {
  outboxId: string;
  recipientUserId: string;
  channel: 'PUSH' | 'SMS' | 'EMAIL';
  status: 'SENT' | 'FAILED' | 'SKIPPED' | 'SIMULATED' | 'RECONCILIATION_REQUIRED' | 'PENDING';
  error?: string;
}

/** The outbox line a later sending asks its questions about. */
type SentNotice = Parameters<typeof joinReviewReceivers>[1] & { id: string };

@Injectable()
export class NotificationDispatcherService implements OnModuleInit, OnModuleDestroy {
  private readonly logger = new Logger(NotificationDispatcherService.name);
  private workerTimer: NodeJS.Timeout | null = null;
  private workerCycle: Promise<void> | null = null;
  private stopped = false;
  private lastOutboxClaimed = 0;
  private initialization?: Promise<void>;
  private lifecycle: 'STARTING'|'RUNNING'|'TEST_DISABLED'|'STOPPED'|typeof IN_WORKER_PROCESS = 'STARTING';
  private lastStartedAt: string|null = null;
  private lastCompletedAt: string|null = null;
  private lastFailureAt: string|null = null;
  private lastFailureCodes: string[] = [];

  constructor(
    private readonly db: DatabaseService,
    @Optional()
    @Inject(SMS_PROVIDER)
    private readonly smsProvider?: ISmsProvider,
    private readonly inbox?: NotificationInboxService,
    private readonly follows?: NotificationFollowsService,
    @Optional() private readonly pushTokens?: PushTokensService,
    @Optional() private readonly pushDelivery?: PushDeliveryService,
    @Optional() private readonly migrations?: MigrationService,
    @Optional() private readonly pushBatch?: PushBatchService,
    @Optional() @Inject(APP_CONFIG) private readonly config?: AppConfig,
    @Optional() @Inject(CALENDAR_CLOCK) private readonly clock?: () => Date,
    @Optional() private readonly circles?: FamilyCirclesService,
  ) {}

  private get reminderEdgesEnabled(): boolean {
    return this.config?.calendar?.reminderEdgesEnabled ?? false;
  }

  private currentClock(explicit?: Date): Date {
    return explicit ?? (this.clock ? this.clock() : new Date(Date.now()));
  }

  private get idleIntervalMs() { return this.config?.push.idleIntervalMs ?? 5000; }
  private get backlogIntervalMs() { return this.config?.push.backlogIntervalMs ?? 250; }
  /** Parallel outbox claimers. Each claims one record at a time with FOR UPDATE SKIP LOCKED, so lanes never share a record. */
  private get outboxLanes() { return this.config?.push.maxParallelBatches ?? 1; }

  onModuleInit(): Promise<void> {
    registerDrainJob(this);
    if (this.stopped) return Promise.resolve();
    if (process.env.NODE_ENV === 'test') {this.lifecycle='TEST_DISABLED';return Promise.resolve();}
    if (!runsBackgroundJobs()) {this.lifecycle=IN_WORKER_PROCESS;return Promise.resolve();}
    if (this.initialization) return this.initialization;
    this.initialization=(async()=>{
      await this.migrations?.runMigrations();
      if (this.stopped || this.workerTimer) return;
      this.scheduleCycle(this.idleIntervalMs);
      this.lifecycle='RUNNING';
    })();
    return this.initialization;
  }

  /**
   * One cycle at a time (a slow provider never overlaps cycles). The next cycle starts after the idle interval, or after the
   * much shorter backlog interval while the previous cycle found more work than it could claim (E0-6).
   */
  private scheduleCycle(delayMs: number): void {
    if (this.stopped || isDraining()) return;
    this.workerTimer = setTimeout(() => {
      this.workerTimer = null;
      if (this.stopped || isDraining()) return;
      this.workerCycle = this.runWorkerCycle().then(backlog => backlog, () => false).then(backlog => {
        this.workerCycle = null;
        this.scheduleCycle(backlog ? this.backlogIntervalMs : this.idleIntervalMs);
      });
    }, delayMs);
    this.workerTimer.unref();
  }

  /** Runs the batched push lane once. No-op unless the FCM batch provider is active. */
  async runPushBatchLane(now?: Date): Promise<PushBatchRun | null> {
    if (!this.pushBatch?.enabled()) return null;
    let last:PushBatchRun|null=null;
    const scoped=await eachFamilyJob(this.db,async()=>{last=await this.runPushBatchLane(now);return 0;});
    if(scoped!==undefined)return last;
    const explicitNow = now ?? (this.clock ? this.clock() : undefined);
    const edges = this.reminderEdgesEnabled;
    return this.pushBatch.runOnce({
      noticeEligibility: calendarNoticeEligibility('nr', 'o', 'e', 'cu'),
      resumeAt: (tz?: string | null) => calendarPushResumeAt(explicitNow ?? new Date(Date.now()), { useDeviceTimeZone: edges, timeZone: tz }),
      reminderEdgesEnabled: edges,
      now: explicitNow,
    });
  }

  private batchLaneActive(action: string): boolean {
    return !!this.pushBatch?.enabled() && CALENDAR_PUSH_ACTIONS.includes(action);
  }

  /** @returns true when work remains beyond what this cycle claimed. */
  private async runWorkerCycle(): Promise<boolean> {
    let backlog=false;
    this.lastStartedAt=new Date().toISOString();
    const failures:string[]=[];
    try { await this.pushTokens?.retireStale(); }
    catch { failures.push('PUSH_TOKEN_RETENTION_UNAVAILABLE');this.logger.error('PUSH_TOKEN_RETENTION_UNAVAILABLE'); }
    try { await this.pushDelivery?.reconcileConfirmed(); }
    catch { failures.push('PUSH_PROVIDER_RECONCILIATION_UNAVAILABLE');this.logger.error('PUSH_PROVIDER_RECONCILIATION_UNAVAILABLE'); }
    try {
      const lanes=this.outboxLanes;
      if (lanes<=1) await this.processOutboxBatch(20);
      else {
        this.lastOutboxClaimed=0;
        await Promise.all(Array.from({length:lanes},()=>this.processOutboxBatch(20)));
        if (this.lastOutboxClaimed>=20*lanes) backlog=true;
      }
      const lane=await this.runPushBatchLane();
      if (lane?.backlog) backlog=true;
      await this.recoverStrandedJobs();
      await this.retryFailedDispatches(5);
    } catch {
      failures.push('NOTIFICATION_WORKER_UNAVAILABLE');
      this.logger.error('NOTIFICATION_WORKER_UNAVAILABLE');
    }
    this.lastFailureCodes=failures;
    if (failures.length) this.lastFailureAt=new Date().toISOString();
    else this.lastCompletedAt=new Date().toISOString();
    return backlog;
  }

  async onModuleDestroy(): Promise<void> {
    this.stopped=true;this.lifecycle='STOPPED';
    if (this.workerTimer) {
      clearTimeout(this.workerTimer);
      this.workerTimer = null;
    }
    await this.workerCycle;
  }

  workerStatus() {
    return {scope:'THIS_API_PROCESS',lifecycle:this.lifecycle,inFlight:!!this.workerCycle,
      intervalSeconds:this.idleIntervalMs/1000,backlogIntervalMs:this.backlogIntervalMs,outboxBatchSize:20,retryBatchSize:5,lastStartedAt:this.lastStartedAt,
      lastCompletedAt:this.lastCompletedAt,lastFailureAt:this.lastFailureAt,lastFailureCodes:[...this.lastFailureCodes]};
  }

  /**
   * Polls audit outbox events specifically for notification delivery using the independent
   * notification_status column (decoupled from the audit logger drain).
   * Generates deduplicated, durable delivery jobs in notification_dispatches and executes delivery.
   */
  async processOutboxBatch(batchSize: number = 20): Promise<NotificationDispatchResult[]> {
    if (!Number.isInteger(batchSize) || batchSize < 1 || batchSize > 50) {
      throw new Error('Invalid notification batch size');
    }
    const results: NotificationDispatchResult[] = [];
    // Claim one event just before processing; later batch entries cannot expire while waiting.
    for (let index = 0; index < batchSize; index++) {
      const claimId = randomUUID();
      const claimed = await this.db.query(`WITH candidate AS (
        SELECT id FROM audit_outbox WHERE notification_status='PENDING'
          OR (notification_status='FAILED' AND (notification_processed_at IS NULL
            OR notification_processed_at<CURRENT_TIMESTAMP-INTERVAL '30 seconds'))
          OR (notification_status='PROCESSING' AND notification_lease_expires_at<=CURRENT_TIMESTAMP)
        ORDER BY created_at,id LIMIT 1 FOR UPDATE SKIP LOCKED
      ) UPDATE audit_outbox o SET notification_status='PROCESSING',notification_claim_id=$1,
          notification_lease_expires_at=CURRENT_TIMESTAMP+INTERVAL '2 minutes'
        FROM candidate c WHERE o.id=c.id RETURNING o.*`, [claimId]);
      const record = claimed.rows[0];
      if (!record) break;
      this.lastOutboxClaimed++;
      try {
        const dispatches = await this.processRecord(record);
        if (await this.finishNotificationClaim(record.id, claimId, 'PROCESSED')) results.push(...dispatches);
        else this.logger.warn('NOTIFICATION_CLAIM_OWNERSHIP_LOST');
      } catch {
        this.logger.error('NOTIFICATION_OUTBOX_UNAVAILABLE');
        // A lost acknowledgement must never undo a possibly committed completion or another owner's claim.
        await this.finishNotificationClaim(record.id, claimId, 'FAILED');
      }
    }
    return results;
  }

  /** Whose doing or writing a notice is about: who acted, the event's organizer, the post's author. */
  private async accountsBehind(record: { actor_id?: string | null; entity_id?: unknown }): Promise<string[]> {
    const found = await this.db.query<{ id: string }>(
      `SELECT host_user_id AS id FROM calendar_events WHERE id::text = $1
       UNION SELECT author_user_id FROM community_posts WHERE id::text = $1`, [String(record.entity_id ?? '')]);
    return [record.actor_id, ...found.rows.map((r) => r.id)].filter((id): id is string => !!id);
  }

  /**
   * What is sent in the background keeps the walls of what is asked for, as they stand at the moment of sending.
   * Every sending asks this: the first one for all its receivers at once, and again each retry, stranded job and
   * push to one device.
   */
  private async stillToBeTold(
    notice: SentNotice, userIds: string[],
  ): Promise<string[]> {
    const action = notice.action;
    let ids = userIds;
    if (!ids.length) return ids;
    if (isPersonNotice(action)) {
      const may = new Set(await personNoticeReaders(this.db, this.circles, notice.id, ids));
      return ids.filter((id) => may.has(id));
    }
    if (REMINDER_ACTIONS.includes(action)) {
      // Still waiting, not expired, still the same person asked, and no block either way.
      const still = notice.actor_id ? await reminderTarget(this.db, notice.actor_id, action === LINK_REMINDER ? 'LINK' : 'INVITE', String(notice.entity_id)) : null;
      ids = ids.filter((id) => id === still?.recipient);
    }
    if (isJoinReviewNotice(action)) ids = await joinReviewReceivers(this.db, notice, ids);
    if (isAncestorNotice(action)) ids = await ancestorNoticeReceivers(this.db, notice.id, action, ids);
    // Nothing about somebody a private branch hides reaches a person outside it. Family notices name nobody.
    if (!ids.length || isFamilyNotice(action) || action === ADDITION_NOT_CHECKED || !await anyPrivateBranch(this.db)) return ids;
    const about = await this.accountsBehind(notice);
    if (!about.length) return ids;
    const told: string[] = [];
    for (const userId of ids) {
      const hidden = new Set((await branchHidden(this.db, userId)).accounts);
      if (!about.some((id) => hidden.has(id)) || await this.askedForIt(userId, notice.entity_id)) told.push(userId);
    }
    return told;
  }

  private async askedForIt(userId: string, entityId: unknown): Promise<boolean> {
    return (await this.db.query(`SELECT 1 WHERE ${ownRequestSql('$1::uuid', '$2::text')}`, [userId, String(entityId ?? '')])).rows.length > 0;
  }

  private async finishNotificationClaim(id: string, claimId: string, status: 'PROCESSED' | 'FAILED'): Promise<boolean> {
    const updated = await this.db.query(`UPDATE audit_outbox SET notification_status=$3,
      notification_processed_at=CURRENT_TIMESTAMP,notification_claim_id=NULL,notification_lease_expires_at=NULL
      WHERE id=$1 AND notification_claim_id=$2 AND notification_status='PROCESSING'
        AND notification_lease_expires_at>CURRENT_TIMESTAMP RETURNING id`, [id, claimId, status]);
    return updated.rows.length === 1;
  }

  async processRecord(record: any, scoped = false): Promise<NotificationDispatchResult[]> {
    if (familySqlScopeEnabled() && !scoped) {
      const source=(await this.db.query<{family_id:string|null;name:string|null}>(`SELECT o.family_id,
        COALESCE(f.name_english,f.name_nepali) AS name FROM audit_outbox o LEFT JOIN families f ON f.id=o.family_id WHERE o.id=$1`,[record.id])).rows[0];
      if(source?.family_id)return runFamilyJob(source.family_id,()=>this.processRecord({...record,family_id:source.family_id,family_name:source.name},true));
      if(record.action.startsWith('CALENDAR_') || record.action===BIRTHDAY_ACTION || isRemembranceAction(record.action))return [];
    }
    const action = record.action;
    const recipientUserIds: string[] = [];

    const isUuid = (str?: string) => !!str && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(str);

    // Reconcile claim action names: CLAIM_DISPUTED, CLAIM_DISPUTE, DISPUTE_FILED
    if (action === 'COMMUNITY_POST_MODERATED') {
      const recipients=await this.db.query(`SELECT u.id FROM audit_outbox o JOIN community_posts p ON p.id::text=o.entity_id
        JOIN user_accounts u ON u.id=p.author_user_id WHERE o.id=$1 AND ${communityNoticeEligibility()}`,[record.id]);
      recipientUserIds.push(...recipients.rows.map(r=>r.id));
    } else if (action === POST_COMMENTED_ACTION) {
      if (isUuid(record.entity_id)) {
        const author = (await this.db.query<{ author_user_id: string | null }>('SELECT author_user_id FROM community_posts WHERE id=$1 AND deleted_at IS NULL', [record.entity_id])).rows[0]?.author_user_id;
        if (author && await this.commentStands(author, record.id)) recipientUserIds.push(author);
      }
    } else if (REMINDER_ACTIONS.includes(action)) {
      // Only the one chosen when it was asked; whether they may still be told is asked below, as at every sending.
      const chosen: unknown = record.new_value?.recipientIds;
      if (Array.isArray(chosen)) recipientUserIds.push(...chosen.filter((id): id is string => typeof id === 'string'));
    } else if (isSafetyNotice(action) || isFamilyNotice(action)) {
      const chosen: unknown = record.new_value?.recipientIds;
      if (Array.isArray(chosen)) recipientUserIds.push(...(await this.db.query<{ id: string }>(
        'SELECT id FROM user_accounts WHERE id::text = ANY($1::text[]) AND is_active AND NOT is_suspended AND deleted_at IS NULL', [chosen])).rows.map((r) => r.id));
    } else if (action === CLAIM_FOR_ADMIN && isUuid(record.entity_id)) {
      const chosen: unknown = record.new_value?.recipientIds;
      const allowed = await claimReviewers(this.db, record.entity_id);
      if (Array.isArray(chosen)) recipientUserIds.push(...allowed.filter((id) => chosen.includes(id)));
    } else if (action.startsWith('CLAIM_') || claimDisputeNotice(action)) {
      if (record.entity_type === 'PROFILE_CLAIM' && isUuid(record.entity_id)) {
        const claimRes = await this.db.query('SELECT claimant_user_id FROM profile_claims WHERE id = $1', [record.entity_id]);
        if (claimRes.rows[0]?.claimant_user_id) {
          recipientUserIds.push(claimRes.rows[0].claimant_user_id);
        }
      } else if (record.entity_type === 'CLAIM_DISPUTE' && isUuid(record.entity_id)) {
        const dispRes = await this.db.query(
          `SELECT d.disputant_user_id, c.claimant_user_id 
           FROM claim_disputes d 
           JOIN profile_claims c ON d.claim_id = c.id 
           WHERE d.id = $1`,
          [record.entity_id],
        );
        if (dispRes.rows[0]) {
          if (dispRes.rows[0].claimant_user_id) recipientUserIds.push(dispRes.rows[0].claimant_user_id);
          if (dispRes.rows[0].disputant_user_id && !recipientUserIds.includes(dispRes.rows[0].disputant_user_id)) {
            recipientUserIds.push(dispRes.rows[0].disputant_user_id);
          }
        }
      }
      if (record.actor_id && !recipientUserIds.includes(record.actor_id)) {
        recipientUserIds.push(record.actor_id);
      }
    } else if (action.startsWith('LINK_REQUEST_') && record.entity_type === 'LINK_REQUEST' && isUuid(record.entity_id)) {
      const linkRes = await this.db.query<{
        parent_account_id: string | null;
        child_account_id: string | null;
        linked_child_account_id: string | null;
      }>(
        `SELECT lr.parent_account_id, lr.child_account_id, cp.claimed_user_id AS linked_child_account_id
         FROM link_requests lr
         LEFT JOIN persons cp ON cp.id = lr.child_person_id
         WHERE lr.id = $1`,
        [record.entity_id],
      );
      const row = linkRes.rows[0];
      if (row) {
        const parties = [row.parent_account_id, row.child_account_id ?? row.linked_child_account_id].filter(
          (id): id is string => typeof id === 'string' && id.length > 0,
        );
        const notifyBoth = [
          'LINK_REQUEST_COMMITTED',
          'LINK_REQUEST_NEEDS_REVIEW',
          'LINK_REQUEST_EXPIRED',
          'LINK_REQUEST_REVERTED',
        ].includes(action);
        for (const partyId of parties) {
          if (notifyBoth || partyId !== record.actor_id) {
            recipientUserIds.push(partyId);
          }
        }
      }
    } else if (RELATIVE_INVITE_MESSAGES[action] && isUuid(record.entity_id)) {
      // Only while it still stands: an invitation answered or cancelled meanwhile asks nobody.
      const invited = (await this.db.query<{ inviter_user_id: string; opened_by: string | null; status: string }>(
        'SELECT inviter_user_id, opened_by, status FROM relative_invitations WHERE id = $1', [record.entity_id])).rows[0];
      if (action === 'RELATIVE_INVITE_TO_CONFIRM' && invited?.status === 'WAITING') recipientUserIds.push(invited.inviter_user_id);
      if (action === 'RELATIVE_INVITE_CONFIRMED' && invited?.status === 'JOINED' && invited.opened_by) recipientUserIds.push(invited.opened_by);
      if (action === 'RELATIVE_INVITE_DECLINED' && invited?.status === 'DECLINED' && invited.opened_by) recipientUserIds.push(invited.opened_by);
    } else if (action === 'FAMILY_ADD_TO_CONFIRM' && isUuid(record.entity_id)) {
      // The closest relatives chosen when it was sent, while it still waits for one of them.
      const waiting = await this.db.query(
        `SELECT 1 FROM genealogy_change_requests
          WHERE id = $1 AND status = 'PENDING' AND relative_state = 'OPEN' AND relative_expires_at > NOW()`,
        [record.entity_id],
      );
      const chosen: unknown = record.new_value?.recipientIds;
      if (waiting.rows.length && Array.isArray(chosen)) recipientUserIds.push(...chosen.filter((id): id is string => typeof id === 'string' && isUuid(id)));
    } else if ((action === ADDITION_FOR_ADMIN || action === ADDITION_FOR_BRANCH) && isUuid(record.entity_id)) {
      // Those chosen when it was sent who may still decide it now.
      const chosen: unknown = record.new_value?.recipientIds;
      const allowed = await additionReviewers(this.db, record.entity_id);
      if (Array.isArray(chosen)) recipientUserIds.push(...allowed.filter((id) => chosen.includes(id)));
    } else if (action === ADDITION_NOT_CHECKED && isUuid(record.entity_id)) {
      // The sender alone: it is their own addition that was ended.
      recipientUserIds.push(...(await this.db.query<{ id: string }>(
        "SELECT requester_user_id AS id FROM genealogy_change_requests WHERE id = $1 AND status = 'WITHDRAWN'", [record.entity_id])).rows.map((r) => r.id));
    } else if (action === 'FAMILY_ADD_OBJECTED' && isUuid(record.entity_id)) {
      // The sender, while it still waits after that "Not right". Never whoever said it.
      recipientUserIds.push(...(await this.db.query<{ id: string }>(
        `SELECT requester_user_id AS id FROM genealogy_change_requests
          WHERE id = $1 AND status = 'PENDING' AND relative_state = 'OBJECTED'`, [record.entity_id])).rows.map((r) => r.id));
    } else if (action.startsWith('CHANGE_REQUEST_')) {
      if (['GENEALOGY_CHANGE_REQUEST', 'CHANGE_REQUEST'].includes(record.entity_type) && isUuid(record.entity_id)) {
        const reqRes = await this.db.query('SELECT requester_user_id FROM genealogy_change_requests WHERE id = $1', [record.entity_id]);
        if (reqRes.rows[0]?.requester_user_id) {
          recipientUserIds.push(reqRes.rows[0].requester_user_id);
        }
        if (action === 'CHANGE_REQUEST_APPROVED_AND_MERGED' && reqRes.rows.length) {
          const target = await this.db.query('SELECT target_person_id FROM genealogy_change_requests WHERE id=$1', [record.entity_id]);
          if (target.rows[0]?.target_person_id) {
            recipientUserIds.push(...((await this.follows?.recipientsForPerson(target.rows[0].target_person_id)) ?? []));
          }
        }
      }
      // The relative who confirmed is not told it was "their" addition.
      if (action === 'CHANGE_REQUEST_CONFIRMED_BY_RELATIVE') {
        const confirmer = recipientUserIds.indexOf(record.actor_id);
        if (confirmer >= 0) recipientUserIds.splice(confirmer, 1);
      } else if (record.actor_id && !recipientUserIds.includes(record.actor_id)) {
        recipientUserIds.push(record.actor_id);
      }
    } else if (['CALENDAR_EVENT_CREATED','CALENDAR_EVENT_UPDATED','CALENDAR_EVENT_CANCELLED','CALENDAR_EVENT_REMINDER_DUE','CALENDAR_EVENT_RSVP_CHANGED','CALENDAR_EVENT_DAY_REMINDER','CALENDAR_EVENT_RSVP_REMINDER','CALENDAR_EVENT_PHOTOS_ADDED'].includes(action)) {
      const recipients=await this.db.query(`SELECT u.id FROM calendar_notification_recipients nr
        JOIN audit_outbox o ON o.id=nr.outbox_id JOIN calendar_events e ON e.id=nr.event_id
        JOIN user_accounts u ON u.id=nr.user_id WHERE nr.outbox_id=$1 AND ${calendarNoticeEligibility()}`, [record.id]);
      recipientUserIds.push(...recipients.rows.map(r=>r.id));
    } else if (action === 'NOTIFICATION_BROADCAST_CREATED' && record.entity_type === 'NOTIFICATION_BROADCAST' && isUuid(record.entity_id)) {
      const recipients = await this.db.query(`SELECT r.user_id FROM notification_broadcast_recipients r
        JOIN notification_broadcasts b ON b.id=r.broadcast_id
        JOIN user_accounts u ON u.id=r.user_id
        WHERE r.broadcast_id=$1 AND ${broadcastEligibility()}`, [record.entity_id]);
      recipientUserIds.push(...recipients.rows.map(r => r.user_id));
    } else if (action === 'CHAT_MESSAGE_CREATED' && isUuid(record.entity_id)) {
      // Resolve current recipients from membership; notification text never contains private message content.
      const recipients = await this.db.query(`SELECT p.user_id,c.id AS conversation_id,c.conversation_type FROM chat_messages m
        JOIN chat_conversations c ON c.id=m.conversation_id
        JOIN chat_participants p ON p.conversation_id=c.id AND p.left_at IS NULL
        JOIN user_accounts u ON u.id=p.user_id AND u.is_active=true AND u.is_suspended=false AND u.deleted_at IS NULL
        WHERE m.id=$1${chatFamilySql('c','p.user_id')} AND m.deleted_at IS NULL AND m.sequence>p.history_from_sequence AND p.user_id<>m.sender_id
          AND EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=u.id AND r.role NOT IN ('GUEST','REGISTERED_USER')
            AND (c.branch_id IS NULL OR r.branch_id=c.branch_id OR r.role IN ('SUPER_ADMIN','CENTRAL_ADMIN')))
          AND NOT EXISTS(SELECT 1 FROM chat_blocks b WHERE (b.blocker_id=p.user_id AND b.blocked_id=m.sender_id)
            OR (b.blocker_id=m.sender_id AND b.blocked_id=p.user_id))`, [record.entity_id]);
      if(recipients.rows[0]?.conversation_type!=='DIRECT'||await directParticipantsEligible(this.db,recipients.rows[0].conversation_id))recipientUserIds.push(...recipients.rows.map(r => r.user_id));
    } else if (isRemembranceAction(action)) {
      const recipients = await this.db.query(`SELECT u.id FROM shraddha_notice_recipients sr JOIN user_accounts u ON u.id=sr.user_id
        WHERE sr.outbox_id=$1 AND u.is_active=TRUE AND u.is_suspended=FALSE AND u.deleted_at IS NULL
          AND ${remembranceNoticeStillValid('sr.outbox_id', 'u.id', '$2::date')}`, [record.id, nptDateString(this.currentClock())]);
      recipientUserIds.push(...recipients.rows.map(r => r.id));
    } else if (action === BIRTHDAY_ACTION) {
      // R1-8: the roster was fixed at emission; revalidate living status, redaction and blocks at dispatch.
      const recipients = await this.db.query(`SELECT u.id FROM birthday_notification_recipients bnr
        JOIN user_accounts u ON u.id=bnr.user_id
        WHERE bnr.outbox_id=$1 AND u.is_active=TRUE AND u.is_suspended=FALSE AND u.deleted_at IS NULL
          AND ${birthdayNoticeStillValid('bnr.outbox_id', 'u.id')}`, [record.id]);
      recipientUserIds.push(...recipients.rows.map(r => r.id));
    } else if (['USER_ACCOUNT_DELETED_GENEALOGY_PRESERVED', 'FAMILY_ADD_REFERRED', 'FAMILY_ADD_ON_HOLD', 'FAMILY_ADD_CLOSED'].includes(action)) {
      return [];
    } else if (record.actor_id) {
      recipientUserIds.push(record.actor_id);
    }

    if (recipientUserIds.length === 0) {
      return [];
    }

    const results: NotificationDispatchResult[] = [];

    for (const userId of await this.stillToBeTold(record, [...new Set(recipientUserIds)])) {
      const prefRes = await this.db.query(
        'SELECT * FROM notification_preferences WHERE user_id = $1',
        [userId],
      );
      const prefs = prefRes.rows[0] || {
        push_enabled: true,
        sms_enabled: true,
        email_enabled: false,
      };

      if (!notificationCategoryEnabled(action, prefs)) continue;

      // Persist a member-facing notice before trying external gateways. A provider
      // outage cannot remove inbox history; the unique key makes replay safe.
      await this.inbox?.record(record,userId,prefs);

      // Somebody outside a family learns the result of their own request and nothing of that family.
      const placed = familySqlScopeEnabled() && record.family_id && !OWN_RESULT_NOTICES.includes(action);
      const familyPrefix = placed && record.family_name?.trim()
        ? `${record.family_name.trim()}: `
        : '';
      const payload = {
        action,
        outboxId: record.id,
        entityType: record.entity_type,
        entityId: record.entity_id,
        timestamp: new Date().toISOString(),
        message: `${familyPrefix}${this.formatNotificationMessage(action, record)}`,
        ...(placed ? {familyId:record.family_id,familyName:record.family_name} : {}),
      };

      const channels: ('PUSH' | 'SMS' | 'EMAIL')[] = [];
      if (prefs.push_enabled) channels.push('PUSH');
      // An answer to a post is worth a quiet word on the phone, never a paid message or a letter.
      if (prefs.sms_enabled && action !== POST_COMMENTED_ACTION && !isSafetyNotice(action)) channels.push('SMS');
      if (prefs.email_enabled && action !== POST_COMMENTED_ACTION) channels.push('EMAIL');

      for (const channel of channels) {
        let dispatchId:string|undefined;
        try {
          // Atomic job creation with deduplication constraint on (outbox_id, recipient_user_id, channel)
          const insRes = await this.db.query(
            `INSERT INTO notification_dispatches (
              outbox_id, recipient_user_id, channel, event_type, payload, delivery_status
            ) VALUES ($1, $2, $3, $4, $5, 'PENDING')
            ON CONFLICT (outbox_id, recipient_user_id, channel) DO NOTHING
            RETURNING id`,
            [record.id, userId, channel, action, JSON.stringify(payload)],
          );

          if (insRes.rows.length === 0) {
            // Deduplicated job already registered
            results.push({
              outboxId: record.id,
              recipientUserId: userId,
              channel,
              status: 'SKIPPED',
            });
            continue;
          }

          dispatchId = insRes.rows[0].id;

          // E0-6: calendar pushes wait for the batched lane (one set-based pass for the whole burst).
          if (channel === 'PUSH' && this.batchLaneActive(action)) {
            results.push({ outboxId: record.id, recipientUserId: userId, channel, status: 'PENDING' });
            continue;
          }

          // Perform delivery
          const refIso = this.clock ? this.clock().toISOString() : null;
          const providerOutcome = await this.deliverNotification(channel, userId, payload, dispatchId, false, undefined, undefined, false, true);
          const finalStatus = this.deliveryStatus(providerOutcome);

          const finalized = await this.db.query(
            `UPDATE notification_dispatches SET delivery_status = $1, dispatched_at = COALESCE($4::timestamptz, NOW()), provider_response = $2
             WHERE id = $3 AND (channel <> 'PUSH' OR delivery_status NOT IN ('SENT','SKIPPED')) RETURNING delivery_status`,
            [finalStatus, providerOutcome ? JSON.stringify(providerOutcome) : null, dispatchId, refIso],
          );
          const persistedStatus = finalized.rows[0]?.delivery_status ??
            (await this.db.query('SELECT delivery_status FROM notification_dispatches WHERE id=$1',[dispatchId])).rows[0]?.delivery_status;

          results.push({
            outboxId: record.id,
            recipientUserId: userId,
            channel,
            status: (persistedStatus ?? finalStatus) as NotificationDispatchResult['status'],
          });
        } catch (err) {
          if(err instanceof CalendarPushDeferred&&dispatchId){
            const deferred=await this.deferCalendarPush(dispatchId,err.resumeAt,undefined,err.message!=='EVENT_AUDIENCE_STALE');
            results.push({outboxId:record.id,recipientUserId:userId,channel,status:deferred?'PENDING':'SKIPPED'});
            continue;
          }
          this.logger.warn(DELIVERY_FAILURE);
          const finalized = await this.db.query(
            `UPDATE notification_dispatches 
             SET delivery_status = 'FAILED', retry_count = retry_count + 1, error_message = $1 
             WHERE outbox_id = $2 AND recipient_user_id = $3 AND channel = $4
               AND (channel <> 'PUSH' OR delivery_status NOT IN ('SENT','SKIPPED')) RETURNING delivery_status`,
            [DELIVERY_FAILURE, record.id, userId, channel],
          );
          const persistedStatus = finalized.rows[0]?.delivery_status ??
            (await this.db.query('SELECT delivery_status FROM notification_dispatches WHERE outbox_id=$1 AND recipient_user_id=$2 AND channel=$3',
              [record.id,userId,channel])).rows[0]?.delivery_status;

          results.push({
            outboxId: record.id,
            recipientUserId: userId,
            channel,
            status: (persistedStatus ?? 'FAILED') as NotificationDispatchResult['status'],
            ...(persistedStatus === 'SENT' || persistedStatus === 'SKIPPED' ? {} : {error: DELIVERY_FAILURE}),
          });
        }
      }
    }

    return results;
  }

  private readonly workerId = `worker-${process.pid}-${Math.floor(Math.random() * 10000)}`;

  /**
   * Independent retry worker: recovers and drains any failed or pending jobs
   * with exponential backoff, worker leases, and max 5 attempts.
   */
  async retryFailedDispatches(maxRetries: number = 5): Promise<number> {
    let retried = 0;
    // Claim immediately before each job. A slow provider must not consume the
    // leases of another 49 jobs waiting in this process's memory.
    for (let index = 0; index < 50; index++) {
      const claimId = `${this.workerId}:${randomUUID()}`;
      const claimRes = await this.db.query(
        `UPDATE notification_dispatches
         SET worker_id = $1,
             lease_expires_at = clock_timestamp() + INTERVAL '60 seconds',
             delivery_status = 'PROCESSING'
         WHERE id = ANY(ARRAY(
           SELECT id FROM notification_dispatches
           WHERE delivery_status = 'FAILED'
             AND retry_count < $2
             AND (next_retry_at IS NULL OR next_retry_at <= clock_timestamp())
             AND (lease_expires_at IS NULL OR lease_expires_at < clock_timestamp())
           ORDER BY created_at ASC,id
           LIMIT 1
           FOR UPDATE SKIP LOCKED
         ))
         RETURNING *`,
        [claimId, maxRetries],
      );
      const job = claimRes.rows[0];
      if (!job) break;
      try {
        const providerOutcome = await this.deliverNotification(job.channel, job.recipient_user_id, job.payload, job.id, false, claimId);
        const finalStatus = this.deliveryStatus(providerOutcome);
        // A known late acknowledgement may complete this exact unreplaced claim.
        // Expiry forbids starting a send; a replacement token forbids finishing it.
        const finalized = await this.db.query(
          `UPDATE notification_dispatches
           SET delivery_status = $1, dispatched_at = NOW(), worker_id = NULL, lease_expires_at = NULL, provider_response = $2
           WHERE id = $3 AND worker_id = $4 AND delivery_status = 'PROCESSING' RETURNING id`,
          [finalStatus, providerOutcome ? JSON.stringify(providerOutcome) : null, job.id, claimId],
        );
        retried += finalized.rows.length;
      } catch (err) {
        if (err instanceof NotificationLeaseLost) continue;
        if(err instanceof CalendarPushDeferred){await this.deferCalendarPush(job.id,err.resumeAt,claimId,err.message!=='EVENT_AUDIENCE_STALE');continue;}
        const newRetryCount = (job.retry_count || 0) + 1;
        const backoffSec = Math.min(Math.pow(2, newRetryCount), 300);
        await this.db.query(
          `UPDATE notification_dispatches
           SET delivery_status = $1, retry_count = $2, error_message = $3, worker_id = NULL, lease_expires_at = NULL,
               next_retry_at = NOW() + ($4 || ' seconds')::INTERVAL,
               provider_response = $5
           WHERE id = $6 AND worker_id = $7 AND delivery_status = 'PROCESSING'`,
          ['FAILED', newRetryCount, DELIVERY_FAILURE, String(backoffSec), JSON.stringify({ error: DELIVERY_FAILURE, timestamp: new Date().toISOString() }), job.id, claimId],
        );
      }
    }
    return retried;
  }

  private async requireDeliveryLease(dispatchId?: string, owner?: string): Promise<void> {
    if (!owner) return; // Initial delivery uses its existing durable insert path.
    const current = await this.db.query(`SELECT id FROM notification_dispatches
      WHERE id=$1 AND worker_id=$2 AND delivery_status='PROCESSING'
        AND lease_expires_at>clock_timestamp()`, [dispatchId, owner]);
    if (!current.rows.length) throw new NotificationLeaseLost();
  }

  private async deferCalendarPush(dispatchId:string,resumeAt:Date,owner?:string,quietDeferred=true){
    // Quiet hours are scheduling, not a failed provider attempt. Retain the job
    // and retry budget; the ordinary worker rechecks authority at 07:00 Nepal.
    const deferred=await this.db.query(`UPDATE notification_dispatches SET delivery_status='PENDING',next_retry_at=$2,
      quiet_deferred=($4::boolean OR quiet_deferred),
      worker_id=NULL,lease_expires_at=NULL,dispatched_at=NULL,error_message=NULL
      WHERE id=$1 AND (($3::text IS NULL AND delivery_status='PENDING' AND worker_id IS NULL)
        OR ($3::text IS NOT NULL AND worker_id=$3 AND delivery_status='PROCESSING' AND lease_expires_at>clock_timestamp()))
      RETURNING id`,[dispatchId,resumeAt.toISOString(),owner??null,quietDeferred]);
    return deferred.rows.length===1;
  }

  private deliveryStatus(outcome: any): NotificationDispatchResult['status'] {
    return outcome?.status==='RECONCILIATION_REQUIRED'?'RECONCILIATION_REQUIRED':outcome?.status==='SIMULATED'?'SIMULATED':outcome?.status==='SKIPPED'?'SKIPPED':'SENT';
  }

  private async deliverNotification(channel: string, userId: string, payload: any, dispatchId?: string, eligibilityOnly=false, leaseOwner?: string, explicitNow?: Date, scoped = false, justAsked = false): Promise<any> {
    if(familySqlScopeEnabled() && !scoped && payload.outboxId){
      const source=(await this.db.query<{family_id:string|null}>('SELECT family_id FROM audit_outbox WHERE id=$1',[payload.outboxId])).rows[0];
      if(source?.family_id)return runFamilyJob(source.family_id,()=>this.deliverNotification(channel,userId,payload,dispatchId,eligibilityOnly,leaseOwner,explicitNow,true,justAsked));
      if(payload.action?.startsWith('CALENDAR_') || payload.action===BIRTHDAY_ACTION || isRemembranceAction(payload.action))return {status:'SKIPPED',reason:'Source family unavailable'};
    }
    if (!['PUSH', 'SMS', 'EMAIL'].includes(channel)) throw new Error(DELIVERY_FAILURE);
    // Recheck at the last delivery boundary, including retries and stranded jobs.
    // A saved job is not continuing permission to contact a former participant.
    const current = (await this.db.query(`SELECT u.id,p.push_enabled,p.sms_enabled,p.email_enabled,
      p.workflow_enabled,p.chat_enabled,p.family_events_enabled,p.community_posts_enabled,p.birthdays_enabled,p.post_answers_enabled,
      p.quiet_hours_use_device_tz,p.quiet_hours_timezone
      FROM user_accounts u LEFT JOIN notification_preferences p ON p.user_id=u.id
      WHERE u.id=$1${familySqlScopeEnabled() && !['CALENDAR_','BIRTHDAY_','SHRADDHA_','CHAT_','COMMUNITY_'].some(prefix=>payload.action?.startsWith(prefix)) ? ` AND (${noticeFamilyAccessSql('u.id', '(SELECT family_id FROM audit_outbox WHERE id=$2::uuid)')} OR ${ownJoinResultSql('u.id', '$2::uuid')})` : ''} AND u.is_active=TRUE AND u.is_suspended=FALSE AND u.deleted_at IS NULL`, familySqlScopeEnabled() && !['CALENDAR_','BIRTHDAY_','SHRADDHA_','CHAT_','COMMUNITY_'].some(prefix=>payload.action?.startsWith(prefix)) ? [userId,payload.outboxId??null] : [userId])).rows[0];
    if (!current) return { status: 'SKIPPED', reason: 'Account is no longer active' };
    if (!notificationCategoryEnabled(payload.action, current)) return { status: 'SKIPPED', reason: 'Notification category disabled' };
    const enabled = channel === 'PUSH' ? current.push_enabled !== false
      : channel === 'SMS' ? current.sms_enabled !== false
      : channel === 'EMAIL' ? current.email_enabled === true : false;
    if (!enabled) return { status: 'SKIPPED', reason: 'Delivery channel disabled' };

    if (!justAsked && payload.outboxId) {
      const notice = (await this.db.query<SentNotice>(
        'SELECT id,action,actor_id,entity_id,new_value FROM audit_outbox WHERE id=$1', [payload.outboxId])).rows[0];
      if (notice?.action && !(await this.stillToBeTold(notice, [userId])).length) return { status: 'SKIPPED', reason: 'No longer for this account' };
    }

    if(payload.action==='COMMUNITY_POST_MODERATED'){
      const allowed=await this.db.query(`SELECT 1 FROM audit_outbox o JOIN community_posts p ON p.id::text=o.entity_id
        JOIN user_accounts u ON u.id=$2 WHERE o.id=$1 AND ${communityNoticeEligibility()}`,[payload.outboxId,userId]);
      if(!allowed.rows.length)return {status:'SKIPPED',reason:'Community decision or access changed'};
    }
    if (payload.action === POST_COMMENTED_ACTION) {
      if (channel !== 'PUSH' || !await this.commentStands(userId, payload.outboxId)) return { status: 'SKIPPED', reason: 'Comment or access changed' };
      const edges = this.reminderEdgesEnabled;
      const resume = eligibilityOnly ? null : calendarPushResumeAt(this.currentClock(explicitNow),
        { useDeviceTimeZone: edges, timeZone: edges && current.quiet_hours_use_device_tz ? current.quiet_hours_timezone : null });
      if (resume) throw new CalendarPushDeferred(resume);
    }
    if (['CALENDAR_EVENT_CREATED','CALENDAR_EVENT_UPDATED','CALENDAR_EVENT_CANCELLED','CALENDAR_EVENT_REMINDER_DUE','CALENDAR_EVENT_RSVP_CHANGED','CALENDAR_EVENT_DAY_REMINDER','CALENDAR_EVENT_RSVP_REMINDER','CALENDAR_EVENT_PHOTOS_ADDED'].includes(payload.action)) {
      const refNow=explicitNow??(this.clock?this.clock():undefined);
      const refIso=refNow?refNow.toISOString():null;
      const edges=this.reminderEdgesEnabled;
      const eligible=await this.db.query(`SELECT nr.suppress_push,e.audience_stale_since,
        CASE
          WHEN dr.reminder_kind='EVENING_BEFORE' THEN
            e.starts_at>COALESCE($3::timestamptz,clock_timestamp())
            AND (COALESCE($3::timestamptz,clock_timestamp()) AT TIME ZONE 'Asia/Kathmandu')::date>=(dr.due_at AT TIME ZONE 'Asia/Kathmandu')::date
          WHEN COALESCE(e.provenance->>'source','')='ORGANIZER_SUPPLIED_AD' THEN
            (e.starts_at AT TIME ZONE 'Asia/Kathmandu')::date=(COALESCE($3::timestamptz,clock_timestamp()) AT TIME ZONE 'Asia/Kathmandu')::date
            AND e.starts_at>COALESCE($3::timestamptz,clock_timestamp())
          ELSE
            (e.starts_at AT TIME ZONE 'Asia/Kathmandu')::date=(COALESCE($3::timestamptz,clock_timestamp()) AT TIME ZONE 'Asia/Kathmandu')::date
        END AS event_day_current,
        (
          $4::boolean=TRUE
          AND o.action='CALENDAR_EVENT_DAY_REMINDER'
          AND EXISTS(
            SELECT 1
            FROM notification_dispatches pub_d
            JOIN audit_outbox pub_o ON pub_o.id=pub_d.outbox_id AND pub_o.action='CALENDAR_EVENT_CREATED'
            JOIN calendar_notification_recipients pub_nr ON pub_nr.outbox_id=pub_d.outbox_id AND pub_nr.user_id=pub_d.recipient_user_id
            WHERE pub_d.recipient_user_id=$2
              AND pub_d.channel='PUSH'
              AND pub_d.event_type='CALENDAR_EVENT_CREATED'
              AND pub_d.quiet_deferred=TRUE
              AND pub_d.delivery_status IN ('SENT','SIMULATED','PENDING','PROCESSING')
              AND pub_nr.event_id=nr.event_id
              AND pub_nr.event_version=nr.event_version
              AND (COALESCE(pub_d.dispatched_at,pub_d.next_retry_at) AT TIME ZONE 'Asia/Kathmandu')::date=
                (COALESCE(dr.due_at,(((e.starts_at AT TIME ZONE 'Asia/Kathmandu')::date+TIME '08:00') AT TIME ZONE 'Asia/Kathmandu')) AT TIME ZONE 'Asia/Kathmandu')::date
          )
        ) AS quiet_coalesced
        FROM calendar_notification_recipients nr
        JOIN audit_outbox o ON o.id=nr.outbox_id JOIN calendar_events e ON e.id=nr.event_id
        JOIN user_accounts u ON u.id=nr.user_id
        LEFT JOIN calendar_event_day_reminders dr ON dr.outbox_id=o.id AND dr.recipient_user_id=nr.user_id
        WHERE nr.outbox_id=$1 AND nr.user_id=$2 AND ${calendarNoticeEligibility()}
        FOR SHARE OF e`,
        [payload.outboxId,userId,refIso,edges]);
      if(!eligible.rows.length)return {status:'SKIPPED',reason:'Event access or revision revoked'};
      if(eligible.rows[0].audience_stale_since)throw new CalendarPushDeferred(new Date(this.currentClock(explicitNow).getTime()+60_000),'EVENT_AUDIENCE_STALE');
      if(payload.action==='CALENDAR_EVENT_DAY_REMINDER'&&eligible.rows[0].event_day_current===false)return {status:'SKIPPED',reason:'Event day has elapsed'};
      if(channel==='PUSH'){
        if(eligible.rows[0].suppress_push||eligible.rows[0].quiet_coalesced)return {status:'SKIPPED',reason:'Coalesced with publication push'};
        // The provider's per-device callback repeats authorization, while each
        // initial/recovered provider planning attempt observes the quiet window.
        const quietTz=edges&&current.quiet_hours_use_device_tz?current.quiet_hours_timezone:null;
        const resume=eligibilityOnly?null:calendarPushResumeAt(this.currentClock(explicitNow),{useDeviceTimeZone:edges,timeZone:quietTz});
        if(resume)throw new CalendarPushDeferred(resume);
      }
    }
    if (isRemembranceAction(payload.action)) {
      // Switched off, set back to living, moved or passed: nothing more is sent.
      const valid = await this.db.query(`SELECT 1 WHERE ${remembranceNoticeStillValid('$1', '$2', '$3::date')}`,
        [payload.outboxId, userId, nptDateString(this.currentClock(explicitNow))]);
      if (!valid.rows.length) return { status: 'SKIPPED', reason: 'Remembrance changed' };
      const resume = channel === 'PUSH' && !eligibilityOnly ? calendarPushResumeAt(this.currentClock(explicitNow)) : null;
      if (resume) throw new CalendarPushDeferred(resume);
    }
    if (payload.action === BIRTHDAY_ACTION) {
      // NTF-04 / LIFE-01: still on the roster, Person still living and unredacted, no block, same Nepal day, outside quiet hours.
      const valid = await this.db.query(`SELECT bo.celebrate_on::text AS celebrate_on FROM audit_outbox o
        JOIN birthday_occurrences bo ON bo.id::text=o.entity_id
        WHERE o.id=$1 AND ${birthdayNoticeStillValid('o.id', '$2::uuid')}`, [payload.outboxId, userId]);
      if (!valid.rows.length) return { status: 'SKIPPED', reason: 'Birthday access changed' };
      if (birthdaySendWindow(valid.rows[0].celebrate_on, this.currentClock(explicitNow)) === 'EXPIRED') {
        return { status: 'SKIPPED', reason: 'Birthday window has passed' };
      }
    }
    if (payload.action === 'CHAT_MESSAGE_CREATED') {
      const eligible = await this.db.query(`SELECT c.id AS conversation_id,c.conversation_type,
          (p.muted_forever = TRUE OR (p.muted_until IS NOT NULL AND p.muted_until > clock_timestamp())) AS is_muted
        FROM chat_messages m
        JOIN chat_conversations c ON c.id=m.conversation_id
        JOIN chat_participants p ON p.conversation_id=c.id AND p.user_id=$2 AND p.left_at IS NULL
        WHERE m.id=$1${chatFamilySql('c','p.user_id')} AND m.deleted_at IS NULL AND m.sequence>p.history_from_sequence AND m.sender_id<>$2
          AND EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=$2 AND r.role NOT IN ('GUEST','REGISTERED_USER')
            AND (c.branch_id IS NULL OR r.branch_id=c.branch_id OR r.role IN ('SUPER_ADMIN','CENTRAL_ADMIN')))
          AND NOT EXISTS(SELECT 1 FROM chat_blocks b WHERE (b.blocker_id=$2 AND b.blocked_id=m.sender_id)
            OR (b.blocker_id=m.sender_id AND b.blocked_id=$2))`, [payload.entityId, userId]);
      if (!eligible.rows.length) return { status: 'SKIPPED', reason: 'Chat access revoked' };
      if(eligible.rows[0].conversation_type==='DIRECT'&&!await directParticipantsEligible(this.db,eligible.rows[0].conversation_id))return {status:'SKIPPED',reason:'Chat access revoked'};
      // Mute applies to all pushes for this conversation, including direct replies in a muted group.
      if (channel === 'PUSH' && eligible.rows[0].is_muted) return { status: 'SKIPPED', reason: 'Conversation muted' };
    }
    if (payload.action === 'NOTIFICATION_BROADCAST_CREATED') {
      const eligible = await this.db.query(`SELECT 1 FROM notification_broadcast_recipients r
        JOIN notification_broadcasts b ON b.id=r.broadcast_id JOIN user_accounts u ON u.id=r.user_id
        WHERE r.broadcast_id=$1 AND r.user_id=$2 AND ${broadcastEligibility()}`,
        [payload.entityId, userId]);
      if (!eligible.rows.length) return { status: 'SKIPPED', reason: 'Audience membership revoked' };
    }
    // Chosen at the first sending; a later one asks again, since the wall or the role may have changed.
    const again = familySqlScopeEnabled() || !justAsked;
    if (again && payload.action===CLAIM_FOR_ADMIN
      && !(await claimReviewers(this.db,payload.entityId)).includes(userId)) return {status:'SKIPPED',reason:'Review authority revoked'};
    if (again && [ADDITION_FOR_ADMIN,ADDITION_FOR_BRANCH].includes(payload.action)
      && !(await additionReviewers(this.db,payload.entityId)).includes(userId)) return {status:'SKIPPED',reason:'Review authority revoked'};
    if (again && payload.action==='CHANGE_REQUEST_APPROVED_AND_MERGED') {
      const currentRequest=(await this.db.query(`SELECT r.requester_user_id,r.target_person_id,o.actor_id
        FROM genealogy_change_requests r JOIN audit_outbox o ON o.entity_id=r.id::text WHERE o.id=$1`,[payload.outboxId])).rows[0];
      if (!currentRequest || (userId!==currentRequest.requester_user_id && userId!==currentRequest.actor_id
        && (!currentRequest.target_person_id || !(await this.follows?.recipientsForPerson(currentRequest.target_person_id))?.includes(userId))))
        return {status:'SKIPPED',reason:'Follow or visibility revoked'};
    }
    await this.requireDeliveryLease(dispatchId, leaseOwner);
    if (eligibilityOnly) return {status:'ELIGIBLE'};
    if (channel === 'SMS') {
      if (!this.smsProvider) {
        throw new Error('SMS provider is not configured. Cannot deliver SMS notification.');
      }
      const userRes = await this.db.query('SELECT phone_number FROM user_accounts WHERE id = $1', [userId]);
      const phone = userRes.rows[0]?.phone_number;
      // Someone who signed up with email has no number: nothing to send, and nothing to retry.
      if (!phone) return { status: 'SKIPPED', reason: 'No phone number' };
      // Recipient lookup may have waited on the database after the prior check.
      await this.requireDeliveryLease(dispatchId, leaseOwner);
      const result = await this.smsProvider.sendNotification(phone, payload.message);
      if (!result || !result.success) {
        throw new Error(DELIVERY_FAILURE);
      }
      this.logger.log('NOTIFICATION_SMS_ACCEPTED');
      const isSimulated = Boolean((result as any).simulated || result.provider === 'TestSmsProviderAdapter');
      return {
        status: isSimulated ? 'SIMULATED' : 'DELIVERED',
        provider: 'SMS_PROVIDER',
        simulated: isSimulated,
      };
    }

    if (channel === 'PUSH') {
      if (process.env.PUSH_PROVIDER==='fcm') {
        if (!this.pushDelivery || !dispatchId) throw new Error(DELIVERY_FAILURE);
        return this.pushDelivery.send(userId,dispatchId,async()=>
          (await this.deliverNotification('PUSH',userId,payload,dispatchId,true,leaseOwner)).status==='ELIGIBLE');
      }
      // Unverified user-ID proxy acknowledgements are not production provider evidence.
      if (['production', 'staging'].includes(process.env.NODE_ENV || '')) throw new Error(DELIVERY_FAILURE);
      const pushGateway = notificationGatewayUrl(process.env.PUSH_GATEWAY_URL, ['production', 'staging'].includes(process.env.NODE_ENV || ''));
      if (pushGateway) {
        const controller = new AbortController();
        const timeout = setTimeout(() => controller.abort(), 8000);
        try {
          const response = await fetch(pushGateway, {
            method: 'POST',
            redirect: 'error',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ userId, payload }),
            signal: controller.signal,
          });
          clearTimeout(timeout);
          if (!response.ok || response.redirected) {
            throw new Error(DELIVERY_FAILURE);
          }
          return { status: 'DELIVERED', provider: 'PUSH_GATEWAY', messageId: `push_${Date.now()}` };
        } catch {
          clearTimeout(timeout);
          throw new Error(DELIVERY_FAILURE);
        }
      }
      if (!['production', 'staging'].includes(process.env.NODE_ENV || '') && envOn('ALLOW_SIMULATED_NOTIFICATIONS')) {
        this.logger.log('NOTIFICATION_PUSH_SIMULATED');
        return { status: 'SIMULATED', provider: 'SIMULATED_PUSH_GATEWAY', messageId: `sim_push_${Date.now()}`, simulated: true };
      }
      throw new Error(DELIVERY_FAILURE);
    }

    if (channel === 'EMAIL') {
      const emailGateway = notificationGatewayUrl(process.env.EMAIL_GATEWAY_URL, ['production', 'staging'].includes(process.env.NODE_ENV || ''));
      if (emailGateway) {
        const controller = new AbortController();
        const timeout = setTimeout(() => controller.abort(), 8000);
        try {
          const response = await fetch(emailGateway, {
            method: 'POST',
            redirect: 'error',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ userId, payload }),
            signal: controller.signal,
          });
          clearTimeout(timeout);
          if (!response.ok || response.redirected) {
            throw new Error(DELIVERY_FAILURE);
          }
          return { status: 'DELIVERED', provider: 'EMAIL_GATEWAY', messageId: `email_${Date.now()}` };
        } catch {
          clearTimeout(timeout);
          throw new Error(DELIVERY_FAILURE);
        }
      }
      if (!['production', 'staging'].includes(process.env.NODE_ENV || '') && envOn('ALLOW_SIMULATED_NOTIFICATIONS')) {
        this.logger.log('NOTIFICATION_EMAIL_SIMULATED');
        return { status: 'SIMULATED', provider: 'SIMULATED_EMAIL_GATEWAY', messageId: `sim_email_${Date.now()}`, simulated: true };
      }
      throw new Error(DELIVERY_FAILURE);
    }
    throw new Error(DELIVERY_FAILURE);
  }

  /**
   * Recovers stranded PROCESSING or PENDING jobs whose lease has expired
   * and resets or retries them.
   */
  async recoverStrandedJobs(now?: Date): Promise<number> {
    const refNow = now ?? (this.clock ? this.clock() : undefined);
    const refIso = refNow ? refNow.toISOString() : null;
    let recovered = 0;
    for (let index = 0; index < 50; index++) {
      const claimId = `${this.workerId}:${randomUUID()}`;
      const strandedRes = await this.db.query(
        `UPDATE notification_dispatches
         SET worker_id = $1,
             lease_expires_at = clock_timestamp() + INTERVAL '60 seconds',
             delivery_status = 'PROCESSING'
         WHERE id = ANY(ARRAY(
           SELECT id FROM notification_dispatches
           WHERE (delivery_status = 'PROCESSING' AND lease_expires_at < clock_timestamp())
              OR (delivery_status = 'PENDING' AND (next_retry_at IS NULL OR next_retry_at<=COALESCE($2::timestamptz,clock_timestamp()))
                AND (next_retry_at IS NOT NULL OR created_at < clock_timestamp() - INTERVAL '2 minutes')
                AND (lease_expires_at IS NULL OR lease_expires_at < clock_timestamp()))
           ORDER BY created_at ASC,id
           LIMIT 1
           FOR UPDATE SKIP LOCKED
         ))
         RETURNING *`,
        [claimId, refIso],
      );
      const job = strandedRes.rows[0];
      if (!job) break;
      try {
        const providerOutcome = await this.deliverNotification(job.channel, job.recipient_user_id, job.payload, job.id, false, claimId, refNow);
        const finalStatus = this.deliveryStatus(providerOutcome);
        // A known late acknowledgement may complete this exact unreplaced claim.
        // Expiry forbids starting a send; a replacement token forbids finishing it.
        const finalized = await this.db.query(
          `UPDATE notification_dispatches SET delivery_status = $1, dispatched_at = COALESCE($5::timestamptz, NOW()), worker_id = NULL, lease_expires_at = NULL, provider_response = $2
           WHERE id = $3 AND worker_id = $4 AND delivery_status = 'PROCESSING' RETURNING id`,
          [finalStatus, providerOutcome ? JSON.stringify(providerOutcome) : null, job.id, claimId, refIso],
        );
        recovered += finalized.rows.length;
      } catch (err) {
        if (err instanceof NotificationLeaseLost) continue;
        if(err instanceof CalendarPushDeferred){await this.deferCalendarPush(job.id,err.resumeAt,claimId,err.message!=='EVENT_AUDIENCE_STALE');continue;}
        const nextRetry = (job.retry_count || 0) + 1;
        const backoffSec = Math.min(Math.pow(2, nextRetry), 300);
        await this.db.query(
          `UPDATE notification_dispatches
           SET delivery_status = $1, retry_count = $2, error_message = $3, worker_id = NULL, lease_expires_at = NULL,
               next_retry_at = NOW() + ($4 || ' seconds')::INTERVAL
           WHERE id = $5 AND worker_id = $6 AND delivery_status = 'PROCESSING'`,
          ['FAILED', nextRetry, DELIVERY_FAILURE, String(backoffSec), job.id, claimId],
        );
      }
    }
    return recovered;
  }

  /** Someone's comment is still there, and the author may still hear about it. */
  private async commentStands(authorId: string, outboxId: string): Promise<boolean> {
    return (await postAnswers(this.db, this.circles, authorId, 'ALERT', outboxId)).has(outboxId);
  }

  private formatNotificationMessage(action: string, record: any): string {
    if(action==='COMMUNITY_POST_MODERATED') return 'A community post review update is available. Open the app to review it.';
    if (isSafetyNotice(action)) return `${SAFETY_NOTICES[action].ne} (${SAFETY_NOTICES[action].en})`;
    switch (action) {
      case POST_COMMENTED_ACTION:
        return 'तपाईंको पोस्टमा नयाँ टिप्पणी आएको छ। (There is a new comment on your post)';
      case 'NOTIFICATION_BROADCAST_CREATED':
        return 'प्रशासनिक सूचना उपलब्ध छ। (An official notice is available)';
      case 'CLAIM_SUBMIT':
      case 'CLAIM_SUBMITTED':
        return 'तपाईंको प्रोफाइल दाबी दर्ता गरिएको छ। (Your profile claim has been submitted)';
      case 'CLAIM_TIER1_VOUCHED':
        return 'पहिलो जाँचमा तपाईंको अनुरोध अघि बढाउन सिफारिस भयो। (Claim vouched at Tier 1)';
      case 'CLAIM_CORRECTION_REQUESTED':
      case 'CLAIM_TIER1_CORRECTION_REQUESTED':
      case 'CLAIM_TIER1_CORRECTION_REQUIRED':
      case 'CLAIM_TIER2_CORRECTION_REQUIRED':
        return 'तपाईंको अनुरोधमा केही सच्याउनुपर्छ। (Correction requested for your claim)';
      case 'CLAIM_TIER1_REJECTED':
      case 'CLAIM_TIER2_REJECTED':
        return 'तपाईंको अनुरोध स्वीकार भएन। (Your claim was rejected)';
      case 'CLAIM_TIER1_ESCALATED':
        return 'तपाईंको दाबी उच्च तहमा पठाइएको छ। (Your claim has been escalated)';
      case 'CLAIM_APPROVED_AND_LINKED':
        return 'बधाई छ! तपाईंको प्रोफाइल दाबी स्वीकृत भई खाता जोडिएको छ। (Profile claim approved and linked)';
      case 'DISPUTE_RESOLVED':
      case 'DISPUTE_DISMISSED':
        return 'अनुरोधबारेको उजुरी जाँचमा नयाँ जानकारी छ। (A claim dispute review update is available)';
      case 'CLAIM_DISPUTED':
      case 'CLAIM_DISPUTE':
      case 'DISPUTE_FILED':
        return 'प्रोफाइल दाबी विरुद्ध उजुरी परेको छ। (A dispute has been filed regarding this claim)';
      case 'CHANGE_REQUEST_SUBMIT':
      case 'CHANGE_REQUEST_SUBMITTED':
        return 'वंशवृक्ष संशोधन अनुरोध दर्ता भएको छ। (Genealogy change request submitted)';
      case 'CHANGE_REQUEST_APPROVED_AND_APPLIED':
      case 'CHANGE_REQUEST_APPROVED_AND_MERGED':
        return 'वंशवृक्ष संशोधन स्वीकृत भई लागू भएको छ। (An approved genealogy change was applied)';
      case 'FAMILY_ADD_TO_CONFIRM':
        return FAMILY_ADD_MESSAGE;
      case 'RELATIVE_INVITE_REMINDER':
      case 'RELATIVE_INVITE_TO_CONFIRM':
      case 'RELATIVE_INVITE_CONFIRMED':
      case 'RELATIVE_INVITE_DECLINED':
        return RELATIVE_INVITE_MESSAGES[action];
      case 'CHANGE_REQUEST_CONFIRMED_BY_RELATIVE':
        return FAMILY_ADD_CONFIRMED_MESSAGE;
      case 'FAMILY_ADD_OBJECTED':
        return FAMILY_ADD_NOT_RIGHT_MESSAGE;
      case 'FAMILY_ADMIN_ADDED':
      case 'FAMILY_ADMIN_REMOVED':
      case 'FAMILY_OWNER_CHANGED':
      case 'FAMILY_CONNECTION_ANSWERED':
      case 'FAMILY_CONNECTION_TO_REVIEW':
      case 'FAMILY_CONNECTION_DECLINED':
      case 'FAMILY_CONNECTION_OBJECTED':
      case 'FAMILY_CONNECTION_OBJECTION_WITHDRAWN':
      case 'FAMILY_CONNECTION_OPENED':
      case 'FAMILY_CONNECTION_ENDED':
      case 'FAMILY_JOIN_ASKED':
      case 'FAMILY_JOIN_ANSWERED':
      case 'FAMILY_JOIN_TO_APPROVE':
      case 'FAMILY_JOIN_TO_OBJECT':
      case 'FAMILY_JOIN_OBJECTED':
      case 'FAMILY_JOIN_ENDED':
      case 'FAMILY_JOIN_ACTIVATED':
      case 'FAMILY_JOIN_RESET':
      case 'FAMILY_JOIN_SEPARATION_ASKED':
      case 'FAMILY_JOIN_SEPARATION_CANCELLED':
      case 'FAMILY_JOIN_SEPARATED':
      case 'FAMILY_GROUP_PROPOSAL_MADE':
      case 'FAMILY_GROUP_PROPOSAL_DECIDED':
        return `${FAMILY_NOTICES[action].ne} (${FAMILY_NOTICES[action].en})`;
      case ADDITION_FOR_ADMIN:
        return FAMILY_ADD_FOR_ADMIN_MESSAGE;
      case ADDITION_FOR_BRANCH:
        return FAMILY_ADD_MESSAGE;
      case ADDITION_NOT_CHECKED:
        return FAMILY_ADD_NOT_CHECKED_MESSAGE;
      case 'CHANGE_REQUEST_REJECTED':
        return 'वंशवृक्ष संशोधन अनुरोध अस्वीकृत भएको छ। (Change request rejected)';
      case 'CHAT_MESSAGE_CREATED':
        return chatNoticeMessage(record?.new_value);
      case 'REMEMBRANCE_WEEK':
      case 'REMEMBRANCE_DAY':
      case 'REMEMBRANCE_CHANGED':
      case 'REMEMBRANCE_ASK':
        return REMEMBRANCE_MESSAGE;
      case BIRTHDAY_ACTION:
        return BIRTHDAY_MESSAGE;
      case 'CALENDAR_EVENT_UPDATED':
        return 'कार्यक्रममा केही फेरिएको छ। (An event update is available)';
      case 'CALENDAR_EVENT_CANCELLED':
        return 'कार्यक्रम रद्द भएको छ। (An event was cancelled)';
      case 'CALENDAR_EVENT_DAY_REMINDER':
        if (record?.new_value?.reminderKind === 'EVENING_BEFORE') {
          return 'भोलि बिहान पारिवारिक कार्यक्रम छ। (Tomorrow morning: family ceremony)';
        }
        return 'कार्यक्रमको सम्झना उपलब्ध छ। (An event reminder is available)';
      case 'CALENDAR_EVENT_REMINDER_DUE':
        return 'कार्यक्रमको सम्झना उपलब्ध छ। (An event reminder is available)';
      case 'CALENDAR_EVENT_RSVP_CHANGED':
        return 'कार्यक्रममा आउनेबारेको जवाफ फेरिएको छ। (An event attendance response was updated)';
      case 'CALENDAR_EVENT_RSVP_REMINDER':
        return 'कार्यक्रमको जवाफ दिनुहोस्। (Please reply to a family event)';
      case 'CALENDAR_EVENT_PHOTOS_ADDED':
        return 'कार्यक्रममा नयाँ फोटो थपिए। (New event photos were added)';
      case 'CALENDAR_EVENT_CREATED':
        return 'नयाँ पारिवारिक कार्यक्रम थपिएको छ। (A new family event was added)';
      case 'LINK_REQUEST_REMINDER':
        return 'एक आफन्तले अझै तपाईंको जवाफ पर्खिरहनुभएको छ। कृपया हेर्नुहोस्। (A relative is still waiting for your answer. Please look.)';
      case CLAIM_FOR_ADMIN:
        return 'कोही परिवारमा जोडिन पर्खिरहनुभएको छ। व्यवस्थापकले हेर्नुपर्नेछ। (Someone is waiting to join the family. A family admin needs to check.)';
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
        return `सूचना: ${action}`;
    }
  }
}
