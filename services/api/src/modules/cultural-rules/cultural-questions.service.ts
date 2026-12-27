import { familyForWrite, inFamilySql } from '../../database/repositories/families';
import { Injectable, BadRequestException, ForbiddenException, NotFoundException } from '@nestjs/common';
import { PoolClient } from 'pg';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import type { AuthenticatedUser } from '../auth';
import { allowedFields, textField, uuid } from '../../common/validation/request-fields';
import { isAdmin, standings } from './cultural-people';
import { type FamilyTopic, isFamilyTopic } from './family-texts';

/** Nepal is UTC+05:45 all year. */
const NEPAL_OFFSET_MS = (5 * 60 + 45) * 60 * 1000;
const DAY_MS = 24 * 60 * 60 * 1000;

/** Weeks start on Sunday at midnight in Nepal. 1 January 1970 was a Thursday, four days after a Sunday. */
export function nepalWeek(now: Date): number {
  return Math.floor((Math.floor((now.getTime() + NEPAL_OFFSET_MS) / DAY_MS) + 4) / 7);
}

export interface Question {
  id: string;
  textNepali: string;
  textEnglish: string | null;
  isActive: boolean;
  /** Where answers to it appear on "Our roots"; null for an ordinary question. */
  topic: FamilyTopic | null;
}
/** A question with no family came with the app and is everybody's. */
const forReader = (account: string) => `(family_id IS NULL OR ${inFamilySql(account, 'family_id')})`;
const COLUMNS = 'id, text_nepali AS "textNepali", text_english AS "textEnglish", is_active AS "isActive", topic';

@Injectable()
export class CulturalQuestionsService {
  constructor(private readonly db: DatabaseService, private readonly audit: AuditOutboxRepository) {}

  /**
   * The same question for everyone all week, moving through the questions that are on, in order. A reader
   * names the ones already answered in `skip` and gets the next one after this week's; none when all are done.
   */
  async thisWeek(now = new Date(), skip?: unknown, userId?: string) {
    const on = (await this.db.query<Question>(`SELECT ${COLUMNS} FROM cultural_weekly_questions WHERE is_active AND ${forReader('$1::uuid')} ORDER BY sort_order, id`, [userId ?? null])).rows;
    if (!on.length) return { question: null };
    const done = new Set(typeof skip === 'string' ? skip.split(',', 200) : []);
    const week = nepalWeek(now);
    const next = on.map((_, i) => on[(week + i) % on.length]).find((q) => !done.has(q.id));
    if (!next) return { question: null };
    const { id, textNepali, textEnglish } = next;
    return { question: { id, textNepali, textEnglish } };
  }

  async list(u: AuthenticatedUser) {
    if (!isAdmin(u.roles)) throw new ForbiddenException('Only an admin can change the weekly questions');
    const items = (await this.db.query<Question>(`SELECT ${COLUMNS} FROM cultural_weekly_questions WHERE ${forReader('$1::uuid')} ORDER BY sort_order, id`, [u.id])).rows;
    return { items, currentId: (await this.thisWeek(new Date(), undefined, u.id)).question?.id ?? null };
  }

  /** One admin change at a time, so order numbers stay sensible. */
  private async change<T>(u: AuthenticatedUser, work: (c: PoolClient) => Promise<T>): Promise<T> {
    if (!isAdmin(u.roles)) throw new ForbiddenException('Only an admin can change the weekly questions');
    return this.db.transaction(async (c) => {
      await c.query("SELECT pg_advisory_xact_lock(hashtext('cultural_weekly_questions'))");
      const me = (await standings(c, [u.id])).get(u.id);
      if (!me?.ready || !isAdmin(me.roles)) throw new ForbiddenException('Only an admin can change the weekly questions');
      return work(c);
    });
  }

  private record(c: PoolClient, u: AuthenticatedUser, action: string, id: string, value: Record<string, unknown>) {
    return this.audit.recordAuditIntent({ action, entityType: 'CULTURAL_QUESTION', entityId: id, actorId: u.id, newValue: value }, c);
  }

  private text(b: Record<string, unknown>) {
    const english = b.textEnglish === undefined || b.textEnglish === '' ? null : textField(b.textEnglish, 'English question', 300);
    const topic = b.topic === undefined || b.topic === null || b.topic === '' ? null : b.topic;
    if (topic !== null && !isFamilyTopic(topic)) throw new BadRequestException('Unknown topic');
    return { textNepali: textField(b.textNepali, 'Nepali question', 300), textEnglish: english, topic };
  }

  async add(u: AuthenticatedUser, b: Record<string, unknown>) {
    allowedFields(b, ['textNepali', 'textEnglish', 'topic']);
    const { textNepali, textEnglish, topic } = this.text(b);
    return this.change(u, async (c) => {
      const row = (await c.query<Question>(
        `INSERT INTO cultural_weekly_questions(text_nepali,text_english,sort_order,updated_by,topic,family_id)
         VALUES($1,$2,(SELECT coalesce(max(sort_order),0)+1 FROM cultural_weekly_questions),$3,$4,$5) RETURNING ${COLUMNS}`,
        [textNepali, textEnglish, u.id, topic, await familyForWrite(c, u.id)],
      )).rows[0];
      await this.record(c, u, 'CULTURAL_QUESTION_ADDED', row.id, { textNepali, textEnglish, topic });
      return row;
    });
  }

  /**
   * Whose question it is never changes. A main admin may change the app's own questions, which every family
   * reads, and their own family's; another family's does not exist for them.
   */
  async edit(id: string, u: AuthenticatedUser, b: Record<string, unknown>) {
    allowedFields(b, ['textNepali', 'textEnglish', 'isActive', 'topic']);
    uuid(id);
    if (typeof b.isActive !== 'boolean') throw new BadRequestException('Say whether the question is on');
    const { textNepali, textEnglish, topic } = this.text(b);
    return this.change(u, async (c) => {
      const row = (await c.query<Question>(
        `UPDATE cultural_weekly_questions SET text_nepali=$2,text_english=$3,is_active=$4,updated_by=$5,updated_at=NOW(),
           topic=CASE WHEN $6 THEN $7 ELSE topic END
         WHERE id=$1 AND ${forReader('$5::uuid')} RETURNING ${COLUMNS}`,
        [id, textNepali, textEnglish, b.isActive, u.id, b.topic !== undefined, topic],
      )).rows[0];
      if (!row) throw new NotFoundException('Question not found');
      await this.record(c, u, 'CULTURAL_QUESTION_CHANGED', id, { textNepali, textEnglish, isActive: b.isActive, topic: row.topic });
      return row;
    });
  }

  async move(id: string, u: AuthenticatedUser, b: Record<string, unknown>) {
    allowedFields(b, ['direction']);
    uuid(id);
    if (b.direction !== 'up' && b.direction !== 'down') throw new BadRequestException('Move up or down');
    return this.change(u, async (c) => {
      const ids = (await c.query<{ id: string }>(`SELECT id FROM cultural_weekly_questions WHERE ${forReader('$1::uuid')} ORDER BY sort_order, id FOR UPDATE`, [u.id])).rows.map((r) => r.id);
      const from = ids.indexOf(id);
      if (from < 0) throw new NotFoundException('Question not found');
      const to = from + (b.direction === 'up' ? -1 : 1);
      if (to >= 0 && to < ids.length) {
        [ids[from], ids[to]] = [ids[to], ids[from]];
        await c.query(
          `UPDATE cultural_weekly_questions q SET sort_order=o.n, updated_by=$2, updated_at=NOW()
           FROM unnest($1::uuid[]) WITH ORDINALITY AS o(id,n) WHERE q.id=o.id AND q.sort_order<>o.n`,
          [ids, u.id],
        );
        await this.record(c, u, 'CULTURAL_QUESTION_MOVED', id, { position: to + 1 });
      }
      return { ok: true };
    });
  }
}
