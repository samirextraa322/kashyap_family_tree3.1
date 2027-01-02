import { lockContentActor } from '../../common/family/content-actor';
import { administeredFamilies } from '../../common/authority/may-administer';
import { branchHidden } from '../../database/repositories/branch-wall';
import { inFamilySql } from '../../database/repositories/families';
import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { Role } from '@kashyap/contracts';
import type { PoolClient } from 'pg';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { contentAlreadyRemoved } from '../../common/errors/content-removed';
import { assertReportQuota } from '../../common/abuse/report-quota';
import { allowedFields, textField, uuid } from '../../common/validation/request-fields';
import { AuthenticatedUser } from '../auth';
import { dayVisibleSql, eventVisibility } from './calendar-eligibility';

export type ContentReportTargetType = 'EVENT' | 'EVENT_PHOTO';
export type ContentReportStatus = 'OPEN' | 'DISMISSED' | 'ACTIONED';

export interface ContentReportItemDto {
  id: string;
  targetType: ContentReportTargetType;
  targetId: string;
  eventId: string;
  eventTitle: string;
  reason: string;
  status: ContentReportStatus;
  reviewNotes: string | null;
  createdAt: string;
  reviewedAt: string | null;
  /** Only when one case is asked for: the event or photo is the reader's own. */
  ownContent?: boolean;
  /** An event with several days: those whoever reported it could read. */
  eventDays?: Array<{ nameNepali: string | null; nameEnglish: string | null; date: string | null; solarDate: string | null; place: string | null; note: string | null }>;
}

interface ReportRow {
  id: string;
  target_type: ContentReportTargetType;
  target_id: string;
  event_id: string;
  event_title: string;
  reason: string;
  status: ContentReportStatus;
  review_notes: string | null;
  created_at: Date | string;
  reviewed_at: Date | string | null;
  own_content?: boolean;
  has_days?: boolean;
}

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function tryUuid(value: string | undefined): string | null {
  if (typeof value !== 'string' || !UUID_PATTERN.test(value)) return null;
  return value.toLowerCase();
}

function normalizeReason(body: unknown): string {
  allowedFields(body, ['reason']);
  const raw = (body as { reason?: unknown }).reason;
  const trimmed = textField(raw, 'reason', 1000);
  if (trimmed.length < 5) {
    throw new BadRequestException('Please describe what happened in at least 5 characters');
  }
  return trimmed;
}

function isModeratorOrAdmin(user: AuthenticatedUser): boolean {
  return user.roles.some((role) =>
    [Role.SUPER_ADMIN, Role.CENTRAL_ADMIN, Role.BRANCH_ADMIN, Role.COMMUNITY_MODERATOR].includes(role),
  );
}

/** Where a moderator looks: their branches, and the families they run (for events without a branch). */
function moderatedPlaces(user: AuthenticatedUser): string[] {
  return [...user.roleAssignments
    .filter((a) => (a.role === Role.BRANCH_ADMIN || a.role === Role.COMMUNITY_MODERATOR) && a.branchId)
    .map((a) => a.branchId as string), ...administeredFamilies(user)];
}

/**
 * The walls of the review list, on `content_reports r` joined to `calendar_events e`. A decision stands behind the
 * same ones, so a report the list would not show is answered as one that does not exist. Each argument is the
 * parameter that holds: whether this is a main admin, their places, their account, the hosts hidden from them.
 */
const reviewWalls = (main: string, places: string, reviewer: string, hiddenHosts: string): string =>
  `(${main} OR COALESCE(e.branch_id, e.family_id) = ANY(${places}::uuid[]))
   AND ${inFamilySql(`${reviewer}::uuid`, 'e.family_id')}
   -- A private repeating reminder is never here.
   AND e.recurrence_rule_id IS NULL
   AND NOT (e.host_user_id = ANY(${hiddenHosts}::uuid[]))`;

@Injectable()
export class ContentReportsService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditOutboxRepository,
  ) {}

  private async ensureVisibleEvent(
    eventId: string,
    userId: string,
    client: PoolClient,
  ): Promise<void> {
    await lockContentActor(client);
    const found = await client.query<{ id: string }>(
      `SELECT e.id
       FROM calendar_events e
       JOIN user_accounts u ON u.id = $2
       WHERE e.id = $1 AND ${eventVisibility('e', 'u')}`,
      [eventId, userId],
    );
    if (!found.rows.length) {
      throw new NotFoundException('Event not found');
    }
  }

  private async insertReport(
    client: PoolClient,
    targetType: ContentReportTargetType,
    targetId: string,
    eventId: string,
    reporterUserId: string,
    reason: string,
  ): Promise<{ id: string; status: 'OPEN' }> {
    const existing = await client.query<{ id: string }>(
      `SELECT id FROM content_reports
       WHERE target_type = $1 AND target_id = $2 AND reporter_user_id = $3 AND status = 'OPEN'`,
      [targetType, targetId, reporterUserId],
    );
    if (existing.rows.length) {
      throw new ConflictException('You already have an open report for this item');
    }
    await assertReportQuota(client, reporterUserId);
    const inserted = await client.query<{ id: string }>(
      `INSERT INTO content_reports (target_type, target_id, event_id, reporter_user_id, reason)
       VALUES ($1, $2, $3, $4, $5)
       ON CONFLICT (target_type, target_id, reporter_user_id) WHERE status = 'OPEN' AND reporter_user_id IS NOT NULL
       DO NOTHING
       RETURNING id`,
      [targetType, targetId, eventId, reporterUserId, reason],
    );
    // A second tap while the first was still being saved.
    if (!inserted.rows.length) throw new ConflictException('You already have an open report for this item');
    const id = inserted.rows[0].id;
    await this.audit.recordAuditIntent(
      {
        action: 'CONTENT_REPORT_CREATED',
        entityType: targetType === 'EVENT' ? 'calendar_event' : 'calendar_event_photo',
        entityId: targetId,
        actorId: reporterUserId,
        newValue: { reportId: id, targetType, eventId },
      },
      client,
    );
    return { id, status: 'OPEN' };
  }

  async reportEvent(
    eventIdParam: string,
    user: AuthenticatedUser,
    body: unknown,
  ): Promise<{ id: string; status: 'OPEN' }> {
    const eventId = tryUuid(eventIdParam);
    if (!eventId) throw new NotFoundException('Event not found');
    const reason = normalizeReason(body);

    return this.db.transaction(async (client) => {
      await this.ensureVisibleEvent(eventId, user.id, client);
      return this.insertReport(client, 'EVENT', eventId, eventId, user.id, reason);
    });
  }

  async reportEventPhoto(
    eventIdParam: string,
    photoIdParam: string,
    user: AuthenticatedUser,
    body: unknown,
  ): Promise<{ id: string; status: 'OPEN' }> {
    const eventId = tryUuid(eventIdParam);
    const photoId = tryUuid(photoIdParam);
    if (!eventId || !photoId) throw new NotFoundException('Photo not found');
    const reason = normalizeReason(body);

    return this.db.transaction(async (client) => {
      await this.ensureVisibleEvent(eventId, user.id, client);
      const photo = await client.query<{ id: string }>(
        `SELECT p.id
         FROM calendar_event_photos p
         WHERE p.id = $1 AND p.event_id = $2 AND p.removed_at IS NULL
           AND NOT EXISTS (
             SELECT 1 FROM chat_blocks b
             WHERE (b.blocker_id = $3 AND b.blocked_id = p.uploader_user_id)
                OR (b.blocker_id = p.uploader_user_id AND b.blocked_id = $3)
           )`,
        [photoId, eventId, user.id],
      );
      if (!photo.rows.length) {
        throw new NotFoundException('Photo not found');
      }
      return this.insertReport(client, 'EVENT_PHOTO', photoId, eventId, user.id, reason);
    });
  }

  async listReports(
    user: AuthenticatedUser,
    statusParam?: string,
    idParam?: string,
  ): Promise<{ items: ContentReportItemDto[] }> {
    if (!isModeratorOrAdmin(user)) {
      throw new ForbiddenException('Moderator authority required');
    }
    const status =
      statusParam === undefined || statusParam === '' ? 'OPEN' : statusParam.toUpperCase();
    if (!['OPEN', 'DISMISSED', 'ACTIONED', 'ALL'].includes(status)) {
      throw new BadRequestException('Invalid status filter');
    }
    const global = user.roles.some((r) => r === Role.SUPER_ADMIN || r === Role.CENTRAL_ADMIN);
    const branchIds = moderatedPlaces(user);
    if (!global && branchIds.length === 0) {
      return { items: [] };
    }
    // One case: every report of the same thing as report `id`, under the walls of the list and no others. The
    // reader's own report is left out (they cannot decide it).
    const one = idParam === undefined || idParam === '' ? null : uuid(idParam, 'report').toLowerCase();
    // A host hidden from the reader is left out. The main admin's whole list stays as it was; one case never shows it.
    const behind = one === null && global ? [] : (await branchHidden(this.db, user.id)).accounts;

    const result = await this.db.query<ReportRow>(
      `SELECT r.id, r.target_type, r.target_id, r.event_id, e.title AS event_title, e.has_days,
              r.reason, r.status, r.review_notes, r.created_at, r.reviewed_at${one === null ? '' : `,
              (e.host_user_id = $4 OR EXISTS(SELECT 1 FROM calendar_event_photos ph
                 WHERE r.target_type = 'EVENT_PHOTO' AND ph.id = r.target_id AND ph.uploader_user_id = $4)) AS own_content`}
       FROM content_reports r
       JOIN calendar_events e ON e.id = r.event_id
       WHERE ($1 = 'ALL' OR r.status = $1)
         AND ${reviewWalls('$2', '$3', '$4', '$5')}
         ${one === null ? '' : `AND (r.target_type, r.target_id) IN (SELECT target_type, target_id FROM content_reports WHERE id = $6)
         AND r.reporter_user_id IS DISTINCT FROM $4`}
       ORDER BY CASE WHEN r.status = 'OPEN' THEN 0 ELSE 1 END, r.created_at DESC
       LIMIT 100`,
      [status, global, branchIds, user.id, behind, ...(one === null ? [] : [one])],
    );

    // A reported event with several days: the reviewer reads the days that whoever reported it could read.
    const several = result.rows.filter((row) => row.target_type === 'EVENT' && row.has_days).map((row) => row.id);
    const days = several.length ? (await this.db.query<{ report_id: string; name_nepali: string | null; name_english: string | null;
      date: string | null; solar_date: string | null; place: string | null; note: string | null }>(
      `SELECT r.id AS report_id, d.name_nepali, d.name_english, d.date_ad::text AS date, d.date_bs AS solar_date, d.place, d.note
         FROM content_reports r JOIN calendar_events e ON e.id = r.event_id
         JOIN event_days d ON d.event_id = e.id AND d.cancelled_at IS NULL
        WHERE r.id = ANY($1::uuid[]) AND EXISTS(SELECT 1 FROM content_reports same JOIN user_accounts u ON u.id = same.reporter_user_id
          WHERE same.target_type = r.target_type AND same.target_id = r.target_id AND ${dayVisibleSql('d', 'e', 'u')})
        ORDER BY r.id, d.position`, [several])).rows : [];

    return {
      items: result.rows.map((row) => ({
        ...(several.includes(row.id) ? { eventDays: days.filter((d) => d.report_id === row.id).map((d) => ({
          nameNepali: d.name_nepali, nameEnglish: d.name_english, date: d.date, solarDate: d.solar_date, place: d.place, note: d.note })) } : {}),
        id: row.id,
        targetType: row.target_type,
        targetId: row.target_id,
        eventId: row.event_id,
        eventTitle: row.event_title,
        reason: row.reason,
        status: row.status,
        reviewNotes: row.review_notes,
        createdAt: new Date(row.created_at).toISOString(),
        reviewedAt: row.reviewed_at ? new Date(row.reviewed_at).toISOString() : null,
        ...(one === null ? {} : { ownContent: row.own_content === true }),
      })),
    };
  }

  async resolveReport(
    reportIdParam: string,
    user: AuthenticatedUser,
    body: unknown,
    keep = false,
  ): Promise<{ id: string; status: ContentReportStatus }> {
    if (!isModeratorOrAdmin(user)) {
      throw new ForbiddenException('Moderator authority required');
    }
    const reportId = uuid(reportIdParam, 'report').toLowerCase();
    allowedFields(body, ['decision', 'notes']);
    const payload = body as { decision?: unknown; notes?: unknown };
    const decision = payload.decision;
    if (decision !== 'DISMISSED' && decision !== 'ACTIONED') {
      throw new BadRequestException('Choose DISMISSED or ACTIONED');
    }
    const notes =
      payload.notes === undefined || payload.notes === null || payload.notes === ''
        ? null
        : textField(payload.notes, 'notes', 1000);

    const global = user.roles.some((r) => r === Role.SUPER_ADMIN || r === Role.CENTRAL_ADMIN);
    const branchIds = moderatedPlaces(user);

    return this.db.transaction(async (client) => {
      // The main admin too: the route wall (family-wall.ts) already answers them "not found" for such a host.
      const behind = (await branchHidden(client, user.id)).accounts;
      const row = (
        await client.query<{
          id: string;
          target_type: ContentReportTargetType;
          target_id: string;
          event_id: string;
          status: ContentReportStatus;
          reporter_user_id: string | null;
          host_user_id: string;
          uploader_user_id: string | null;
        }>(
          `SELECT r.id, r.target_type, r.target_id, r.event_id, r.status, r.reporter_user_id, e.host_user_id,
                  (SELECT ph.uploader_user_id FROM calendar_event_photos ph
                    WHERE r.target_type = 'EVENT_PHOTO' AND ph.id = r.target_id) AS uploader_user_id
           FROM content_reports r
           JOIN calendar_events e ON e.id = r.event_id
           WHERE r.id = $1 AND ${reviewWalls('$2', '$3', '$4', '$5')}
           FOR UPDATE OF r`,
          [reportId, global, branchIds, user.id, behind],
        )
      ).rows[0];

      if (!row) {
        throw new NotFoundException('Report not found');
      }
      if (row.reporter_user_id === user.id) {
        throw new ForbiddenException({
          code: 'OWN_REPORT',
          errorCode: 'OWN_REPORT',
          message: 'You sent this report, so someone else has to decide it: another moderator or a Super Admin.',
          messageNepali: 'यो रिपोर्ट तपाईंले नै पठाउनुभएको हो, त्यसैले अर्का मोडेरेटर वा सुपर एडमिनले निर्णय गर्नुपर्छ।',
        });
      }
      // About their own event or photo, they may only agree and take the photo down, never wave it away.
      const own = row.host_user_id === user.id || row.uploader_user_id === user.id;
      if (own && !(row.target_type === 'EVENT_PHOTO' && decision === 'ACTIONED')) {
        throw new ForbiddenException({
          code: 'OWN_CONTENT',
          errorCode: 'OWN_CONTENT',
          message: 'This report is about your own event or photo, so another moderator or a Super Admin has to decide it.',
          messageNepali: 'यो रिपोर्ट तपाईंकै कार्यक्रम वा फोटोबारे हो, त्यसैले अर्का मोडेरेटर वा सुपर एडमिनले निर्णय गर्नुपर्छ।',
        });
      }
      if (row.status !== 'OPEN') {
        throw new ConflictException('This report has already been resolved');
      }
      if (keep && decision === 'DISMISSED') {
        // Held until the report is closed, so that it cannot be taken away in between.
        const gone = await client.query<{ gone: boolean }>(
          row.target_type === 'EVENT'
            ? `SELECT lifecycle_state = 'CANCELLED' AS gone FROM calendar_events WHERE id = $1 FOR SHARE`
            : `SELECT removed_at IS NOT NULL AS gone FROM calendar_event_photos WHERE id = $1 FOR SHARE`,
          [row.target_id],
        );
        if (gone.rows[0]?.gone !== false) throw contentAlreadyRemoved();
      }

      if (decision === 'ACTIONED' && row.target_type === 'EVENT_PHOTO') {
        await client.query(
          `UPDATE calendar_event_photos
           SET removed_at = COALESCE(removed_at, NOW()), removed_by = COALESCE(removed_by, $2)
           WHERE id = $1 AND event_id = $3`,
          [row.target_id, user.id, row.event_id],
        );
      }

      await client.query(
        `UPDATE content_reports
         SET status = $2, reviewed_by = $3, reviewed_at = NOW(), review_notes = $4
         WHERE id = $1`,
        [row.id, decision, user.id, notes],
      );

      await this.audit.recordAuditIntent(
        {
          action: 'CONTENT_REPORT_RESOLVED',
          entityType: row.target_type === 'EVENT' ? 'calendar_event' : 'calendar_event_photo',
          entityId: row.target_id,
          actorId: user.id,
          newValue: { reportId: row.id, decision, targetType: row.target_type },
        },
        client,
      );

      return { id: row.id, status: decision };
    });
  }
}
