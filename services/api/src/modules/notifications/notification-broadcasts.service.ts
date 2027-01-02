import { accountPersonSql, selectedContentFamilySql, selectedFamilySql, requestPlace } from '../../common/family/request-place';
import { branchHidden } from '../../database/repositories/branch-wall';
import { familyForWrite, FIRST_FAMILY_ID, inFamilySql } from '../../database/repositories/families';
import type { PoolClient } from 'pg';
import { BadRequestException, ConflictException, ForbiddenException, Injectable, NotFoundException } from '@nestjs/common';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { AuthenticatedUser } from '../auth/decorators/current-user.decorator';
import { allowedFields, textField, uuid } from '../../common/validation/request-fields';
import { member } from '../auth/membership.policy';
import { broadcastEligibility } from './broadcast-eligibility';

interface NoticeInput {
  requestId: string;
  title: string;
  body: string;
  scope: 'ALL' | 'BRANCH' | 'GENERATION' | 'DEFINED';
  branchId: string | null;
  generation: number | null;
  targetUserIds: string[] | null;
  familyId: string | null;
}

@Injectable()
export class NotificationBroadcastsService {
  constructor(private readonly db: DatabaseService, private readonly audit: AuditOutboxRepository) {}

  private parse(body: any, sending: boolean): NoticeInput {
    allowedFields(body, ['requestId', 'title', 'body', 'scope', 'branchId', 'generation', 'targetUserIds', 'familyId']);
    const familyId = body.familyId === undefined ? null : uuid(body.familyId, 'familyId');
    if (!['ALL', 'BRANCH', 'GENERATION', 'DEFINED'].includes(body.scope)) throw new BadRequestException('Invalid audience scope');
    const scope = body.scope as NoticeInput['scope'];
    const branchId = body.branchId === undefined ? null : uuid(body.branchId, 'branchId');
    const generation = body.generation === undefined ? null : body.generation;
    const targetUserIds = body.targetUserIds === undefined ? null : body.targetUserIds;
    if (scope === 'DEFINED') {
      if (!Array.isArray(targetUserIds) || targetUserIds.length < 1 || targetUserIds.length > 100) {
        throw new BadRequestException('Defined audience needs 1–100 selected members');
      }
      targetUserIds.forEach(id => uuid(id, 'target user ID'));
      if (new Set(targetUserIds).size !== targetUserIds.length) throw new BadRequestException('Duplicate audience member');
    } else if (targetUserIds !== null) throw new BadRequestException('Target member IDs are only valid for defined audiences');
    if ((scope === 'ALL' && (branchId || generation !== null)) ||
      (scope === 'BRANCH' && (!branchId || generation !== null)) ||
      (scope === 'GENERATION' && (!Number.isInteger(generation) || generation! < 1 || generation! > 100)) ||
      (scope === 'DEFINED' && generation !== null)) {
      throw new BadRequestException('Scope requires a branch or generation with no extra fields');
    }
    return {
      requestId: sending ? uuid(body.requestId, 'requestId') : '',
      title: sending ? textField(body.title, 'Title', 180) : '',
      body: sending ? textField(body.body, 'Notice', 4000) : '',
      scope, branchId, generation, targetUserIds: targetUserIds?.slice().sort() ?? null, familyId,
    };
  }

  // Recheck current database roles at the point of use, including before returning
  // an idempotent response. Session role claims are never authority for a send.
  /** Returns the family the notice is for: "all" means everyone in it. */
  private async authorize(user: AuthenticatedUser, input: NoticeInput, client?: PoolClient): Promise<string> {
    const authority = await this.db.query(`SELECT
      EXISTS(SELECT 1 FROM user_roles WHERE user_id=$1 AND role IN ('SUPER_ADMIN','CENTRAL_ADMIN')) AS global_admin,
      EXISTS(SELECT 1 FROM user_roles WHERE user_id=$1 AND role='BRANCH_ADMIN' AND branch_id=$2) AS branch_admin,
      ARRAY(SELECT DISTINCT b.family_id FROM user_roles r JOIN branches b ON b.id=r.branch_id
        WHERE r.user_id=$1 AND r.role='BRANCH_ADMIN' AND r.family_grant) AS own_families`,
      [user.id, input.branchId], client);
    const { global_admin: global, branch_admin: ofBranch, own_families: own } = authority.rows[0];
    if (!global && !(input.branchId ? ofBranch : own.length)) {
      throw new ForbiddenException('Broadcast authority for this audience is required');
    }
    if (input.branchId) {
      const exists = await this.db.query('SELECT 1 FROM branches WHERE id=$1', [input.branchId], client);
      if (!exists.rows.length) throw new BadRequestException('Unknown branch');
    }
    const at = client ?? { query: (sql: string, params?: unknown[]) => this.db.query(sql, params) };
    const family = await familyForWrite(at, user.id, { familyId: input.familyId, branchId: input.branchId });
    // A main admin's reach is the first family; elsewhere the family's own admins and the branch admin send.
    const reaches = (family === FIRST_FAMILY_ID && global) || ofBranch || (!input.branchId && own.includes(family));
    if (!reaches) {
      throw new ForbiddenException('Broadcast authority for this audience is required');
    }
    return family;
  }

  private get audienceSql() { return `FROM user_accounts u JOIN notification_broadcasts b ON b.id=$1
    WHERE ${broadcastEligibility()}`; }

  async preview(user: AuthenticatedUser, body: any) {
    const input = this.parse(body, false);
    const family = await this.authorize(user, input);
    const result = await this.db.query(`SELECT count(*)::int AS count FROM
      (VALUES($1::varchar,$2::uuid,$3::int,$4::uuid[],$5::uuid)) AS b(scope,branch_id,generation,target_user_ids,family_id)
      CROSS JOIN user_accounts u WHERE ${broadcastEligibility()} AND NOT (u.id = ANY($6::uuid[]))`,
      [input.scope, input.branchId, input.generation, input.targetUserIds, family, (await branchHidden(this.db, user.id)).accounts]);
    if (input.targetUserIds && result.rows[0].count !== input.targetUserIds.length) {
      throw new ForbiddenException('One or more selected members are outside the permitted audience');
    }
    return { recipientCount: result.rows[0].count, scope: input.scope, branchId: input.branchId, generation: input.generation };
  }

  async eligibleMembers(user: AuthenticatedUser, query: unknown, branchIdRaw?: string) {
    if (typeof query !== 'string' || !/^\d{3,4}$/.test(query)) {
      throw new BadRequestException('Search with the last 3–4 digits of a member phone');
    }
    const branchId = branchIdRaw === undefined ? null : uuid(branchIdRaw, 'branchId');
    const input: NoticeInput = {requestId:'',title:'',body:'',scope:'DEFINED',branchId,generation:null,targetUserIds:[],familyId:null};
    const family = await this.authorize(user,input);
    // The search is bounded and never reveals a full phone number or any person record.
    const rows = await this.db.query(`SELECT u.id, '••••' || right(u.phone_number,4) AS label
      FROM user_accounts u WHERE u.is_active=TRUE AND u.is_suspended=FALSE AND u.deleted_at IS NULL
      AND right(u.phone_number,4) LIKE '%' || $1
      AND EXISTS(SELECT 1 FROM user_roles role WHERE role.user_id=u.id AND role.role NOT IN ('GUEST','REGISTERED_USER'))
      AND ($2::uuid IS NULL OR
        EXISTS(SELECT 1 FROM user_roles role WHERE role.user_id=u.id AND role.branch_id=$2
          AND role.role NOT IN ('GUEST','REGISTERED_USER')) OR
        EXISTS(SELECT 1 FROM persons p WHERE p.id=${accountPersonSql('u')} AND p.branch_id=$2 AND p.is_archived=FALSE))
      AND ${inFamilySql('u.id', '$3::uuid')}
      ORDER BY u.id LIMIT 20`,[query,branchId,family]);
    return rows.rows.map(row=>({id:row.id,label:row.label}));
  }

  async send(user: AuthenticatedUser, body: any) {
    const input = this.parse(body, true);
    return this.db.transaction(async client => {
      const family = await this.authorize(user, input, client);
      const inserted = await client.query(`INSERT INTO notification_broadcasts
        (created_by_user_id,request_id,title,body,scope,branch_id,generation,target_user_ids,family_id)
        VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9)
        ON CONFLICT(created_by_user_id,request_id) DO NOTHING RETURNING id`,
        [user.id, input.requestId, input.title, input.body, input.scope, input.branchId, input.generation, input.targetUserIds, family]);
      if (!inserted.rows.length) {
        const old = (await client.query('SELECT * FROM notification_broadcasts WHERE created_by_user_id=$1 AND request_id=$2',
          [user.id, input.requestId])).rows[0];
        if (!old || old.family_id !== family || old.title !== input.title || old.body !== input.body || old.scope !== input.scope ||
          old.branch_id !== input.branchId || old.generation !== input.generation ||
          JSON.stringify(old.target_user_ids) !== JSON.stringify(input.targetUserIds)) {
          throw new ConflictException('requestId has already been used for a different notice');
        }
        const count = (await client.query(
          'SELECT count(*)::int AS count FROM notification_broadcast_recipients WHERE broadcast_id=$1 AND NOT (user_id = ANY($2::uuid[]))',
          [old.id, (await branchHidden(client, user.id)).accounts])).rows[0].count;
        return { id: old.id, recipientCount: count, alreadySent: true };
      }
      const id = inserted.rows[0].id;
      const recipients = await client.query(`INSERT INTO notification_broadcast_recipients(broadcast_id,user_id)
        SELECT $1,u.id ${this.audienceSql} RETURNING user_id`, [id]);
      if (input.targetUserIds && recipients.rowCount !== input.targetUserIds.length) {
        throw new ForbiddenException('One or more selected members are outside the permitted audience');
      }
      if (!recipients.rowCount) throw new BadRequestException('No currently eligible recipients in this audience');
      await this.audit.recordAuditIntent({ action: 'NOTIFICATION_BROADCAST_CREATED', entityType: 'NOTIFICATION_BROADCAST',
        entityId: id, actorId: user.id, newValue: { scope: input.scope, branchId: input.branchId,
          generation: input.generation, recipientCount: recipients.rowCount } }, client);
      // Everybody is sent it; the number told leaves out whom a private branch hides from the sender.
      const behind = new Set((await branchHidden(client, user.id)).accounts);
      return { id, recipientCount: recipients.rows.filter((r) => !behind.has(r.user_id)).length, alreadySent: false };
    });
  }

  private get visibleSql() { return `FROM notification_broadcasts b
    JOIN user_accounts u ON u.id=$1
    WHERE u.is_active=TRUE AND u.is_suspended=FALSE AND u.deleted_at IS NULL AND (
      (${broadcastEligibility()} AND EXISTS(SELECT 1 FROM notification_broadcast_recipients r
        WHERE r.broadcast_id=b.id AND r.user_id=u.id))
      OR (b.created_by_user_id=u.id AND (
        EXISTS(SELECT 1 FROM user_roles role WHERE role.user_id=u.id AND role.role IN ('SUPER_ADMIN','CENTRAL_ADMIN'))
        OR (b.branch_id IS NULL AND EXISTS(SELECT 1 FROM user_roles role JOIN branches own ON own.id=role.branch_id
          WHERE role.user_id=u.id AND role.family_grant AND own.family_id=b.family_id))
        OR (b.branch_id IS NOT NULL AND EXISTS(SELECT 1 FROM user_roles role WHERE role.user_id=u.id
          AND role.role='BRANCH_ADMIN' AND role.branch_id=b.branch_id)))))${selectedContentFamilySql('b.family_id')}`; }

  /** The newest 50, or the 50 before a notice this person can read. */
  async list(user: AuthenticatedUser, before?: string) {
    member(user);
    if (before !== undefined) {
      const known = await this.db.query(`SELECT b.id ${this.visibleSql} AND b.id=$2`, [user.id, uuid(before, 'before')]);
      if (!known.rows.length) throw new NotFoundException('Notice not found');
    }
    const rows = await this.db.query(`SELECT b.id,b.title,b.scope,b.branch_id,b.generation,b.created_at${selectedFamilySql() ? `,b.family_id,(SELECT COALESCE(f.name_english,f.name_nepali) FROM families f WHERE f.id=b.family_id) AS family_name` : ''}
      ${this.visibleSql}${before === undefined ? '' : `
        AND (b.created_at,b.id) < (SELECT c.created_at,c.id FROM notification_broadcasts c WHERE c.id=$2)`}
      ORDER BY b.created_at DESC,b.id DESC LIMIT 50`, before === undefined ? [user.id] : [user.id, before]);
    return rows.rows.map(row => ({ id: row.id, title: row.title, scope: row.scope,
      branchId: row.branch_id, generation: row.generation, ...(selectedFamilySql() ? {familyId:row.family_id,familyName:row.family_name} : {}), createdAt: row.created_at }));
  }

  async detail(user: AuthenticatedUser, id: string) {
    member(user);
    const rows = await this.db.query(`SELECT b.id,b.title,b.body,b.scope,b.branch_id,b.generation,b.created_at${selectedFamilySql() ? `,b.family_id,(SELECT COALESCE(f.name_english,f.name_nepali) FROM families f WHERE f.id=b.family_id) AS family_name` : ''}
      ${this.visibleSql} AND b.id=$2`, [user.id, uuid(id)]);
    if (!rows.rows.length) throw new NotFoundException('Notice not found');
    const b = rows.rows[0];
    return { id: b.id, title: b.title, body: b.body, scope: b.scope, branchId: b.branch_id,
      generation: b.generation, ...(requestPlace() ? {familyId:b.family_id,familyName:b.family_name} : {}), createdAt: b.created_at };
  }
}
