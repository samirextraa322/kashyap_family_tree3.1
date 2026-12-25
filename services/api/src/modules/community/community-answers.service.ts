import { Inject, Injectable, Optional } from '@nestjs/common';
import type { PoolClient } from 'pg';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { CALENDAR_CLOCK, calendarPushResumeAt, nptDateString } from '../calendar';
import { FamilyCirclesService } from '../genealogy';
import { POST_ANSWERED_ACTION, POST_COMMENTED_ACTION, postAnswers } from './community-notice-eligibility';

type NoticeKind = 'LINE' | 'ALERT';

/** Lets an author hear that their post was answered: one line a day in the app, one phone alert a day for comments. */
@Injectable()
export class CommunityAnswersService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditOutboxRepository,
    @Optional() private readonly circles?: FamilyCirclesService,
    @Optional() @Inject(CALENDAR_CLOCK) private readonly clock?: () => Date,
  ) {}

  /** Runs in the transaction that saved the heart or comment, while it holds the post's row lock. */
  async answered(post: { id: string; author_user_id: string | null }, userId: string, how: 'HEART' | 'COMMENT', client: PoolClient): Promise<void> {
    const author = post.author_user_id;
    if (!author || author === userId) return;
    const wants = (await client.query<{ line: boolean; alert: boolean }>(
      `SELECT COALESCE(np.in_app_enabled,TRUE) AS line,COALESCE(np.push_enabled,TRUE) AS alert
         FROM user_accounts u LEFT JOIN notification_preferences np ON np.user_id=u.id
        WHERE u.id=$1 AND COALESCE(np.post_answers_enabled,TRUE)`, [author])).rows[0];
    if (!wants) return;
    const now = this.clock ? this.clock() : new Date();
    if (wants.line) await this.line(post.id, author, userId, nptDateString(now), client);
    // A comment in the quiet hours is told the next morning, so it belongs to that day.
    if (wants.alert && how === 'COMMENT') await this.alert(post.id, author, userId, nptDateString(calendarPushResumeAt(now) ?? now), client);
  }

  private async line(postId: string, author: string, userId: string, day: string, client: PoolClient): Promise<void> {
    const first = await client.query(
      'INSERT INTO community_post_answers(post_id,answered_on,user_id) VALUES($1,$2,$3) ON CONFLICT DO NOTHING', [postId, day, userId]);
    if (!first.rowCount) return;
    const existing = await this.notice(postId, 'LINE', day, client);
    const outboxId = existing ?? await this.open(postId, 'LINE', day, client);
    // Someone who does not count (blocked, or outside the post's audience) must not bring the line back up.
    if (!await this.counts(author, userId, 'LINE', outboxId, client)) {
      if (!existing) await this.withdraw(outboxId, client);
      return;
    }
    await client.query(
      `INSERT INTO notification_inbox(outbox_id,recipient_user_id,category,action,message,destination)
       VALUES($1,$2,'WORKFLOW',$3,$4,'/community')
       ON CONFLICT(outbox_id,recipient_user_id) DO UPDATE SET read_at=NULL,created_at=NOW()`,
      [outboxId, author, POST_ANSWERED_ACTION, 'तपाईंको पोस्टमा जवाफ आएको छ। (Your post was answered.)']);
  }

  private async alert(postId: string, author: string, userId: string, day: string, client: PoolClient): Promise<void> {
    if (await this.notice(postId, 'ALERT', day, client)) return;
    const outboxId = await this.open(postId, 'ALERT', day, client);
    if (!await this.counts(author, userId, 'ALERT', outboxId, client)) await this.withdraw(outboxId, client);
  }

  private async counts(author: string, userId: string, kind: NoticeKind, outboxId: string, client: PoolClient): Promise<boolean> {
    return (await postAnswers(this.db, this.circles, author, kind, outboxId, client)).get(outboxId)?.userIds.includes(userId) ?? false;
  }

  private async notice(postId: string, kind: NoticeKind, day: string, client: PoolClient): Promise<string | undefined> {
    return (await client.query<{ outbox_id: string }>(
      'SELECT outbox_id FROM community_post_answer_notices WHERE post_id=$1 AND kind=$2 AND on_day=$3', [postId, kind, day])).rows[0]?.outbox_id;
  }

  /** No actor and no name in the record: nobody is told who answered. */
  private async open(postId: string, kind: NoticeKind, day: string, client: PoolClient): Promise<string> {
    const intent = await this.audit.recordAuditIntent({
      action: kind === 'LINE' ? POST_ANSWERED_ACTION : POST_COMMENTED_ACTION, entityType: 'community_post', entityId: postId,
      actorId: null, actorRole: 'SYSTEM', newValue: { day } }, client);
    await client.query('INSERT INTO community_post_answer_notices(post_id,kind,on_day,outbox_id) VALUES($1,$2,$3,$4)', [postId, kind, day, intent.id]);
    return intent.id;
  }

  /** Leaves the day free for the next person. The audit record stays; without its notice it reaches nobody. */
  private async withdraw(outboxId: string, client: PoolClient): Promise<void> {
    await client.query('DELETE FROM community_post_answer_notices WHERE outbox_id=$1', [outboxId]);
  }
}
