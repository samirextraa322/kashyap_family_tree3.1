import { Injectable } from '@nestjs/common';
import { Role } from '@kashyap/contracts';
import { DatabaseService } from '../../database/database.service';
import { branchHiddenSql } from '../../database/repositories/branch-wall';
import { inFamilySql, mayModerateMessageSql, chatMessageHiddenByBranchSql } from '../../database/repositories/families';
import { administeredFamilies } from '../../common/authority/may-administer';
import { lockContentActor } from '../../common/family/content-actor';
import { AuthenticatedUser, canModerate, globalAdmin, member } from '../auth';
import { inAudienceSql } from './community-audience';

export type OpenReportKind = 'COMMENT' | 'POST' | 'EVENT' | 'EVENT_PHOTO' | 'CHAT_MESSAGE';
interface ReportRow {
  kind: OpenReportKind; id: string; reviewId: string; postId: string | null; eventId: string | null;
  reportedAt: Date | string; reportCount: number;
}
const descriptions: Record<OpenReportKind, string> = {
  COMMENT: 'A comment on a post', POST: 'A community post', EVENT: 'An event',
  EVENT_PHOTO: 'A photo of an event', CHAT_MESSAGE: 'A chat message',
};

@Injectable()
export class OpenReportsService {
  constructor(private readonly db: DatabaseService) {}

  async list(user: AuthenticatedUser, decidesOnPhone = false) {
    member(user);
    const families = administeredFamilies(user);
    const all = canModerate(user);
    const branches = user.roleAssignments.filter(a => a.branchId && canModerate({ ...user, roles: [a.role], roleAssignments: [a] }, a.branchId!)).map(a => a.branchId!);
    const places = [...branches, ...families];
    const calendarAll = globalAdmin(user);
    // An older app sends these to the admin website, so it is told only what that website would let this person open.
    const calendarRole = (decidesOnPhone || families.length > 0 || user.familyContext != null || user.roles.some(r => [Role.SUPER_ADMIN, Role.CENTRAL_ADMIN, Role.BRANCH_ADMIN].includes(r))) && user.roles.some(r => [Role.SUPER_ADMIN, Role.CENTRAL_ADMIN, Role.BRANCH_ADMIN, Role.COMMUNITY_MODERATOR].includes(r));
    if (!all && !places.length) return { items: [], total: 0 };
    return this.db.transaction(async client => {
      await lockContentActor(client);
      // One statement for scope, grouping, count and page. Only neutral metadata leaves this service.
      const result = await client.query<{ items: ReportRow[]; total: number }>(`
        WITH hidden AS MATERIALIZED (${branchHiddenSql('$1::uuid')}),
        -- An older app has events, photos and chat messages decided on the admin website, which lets in only an
        -- account with one of these roles (apps/admin/src/app/login). A newer one ($10) decides them itself, by the
        -- rules of the resolve routes, which the rest of this statement follows.
        website AS MATERIALIZED (
          SELECT ($10::boolean OR EXISTS(SELECT 1 FROM user_roles WHERE user_id=$1
            AND role IN ('SUPER_ADMIN','CENTRAL_ADMIN','BRANCH_ADMIN','BRANCH_VERIFIER'))) AS open
        ),
        posts AS MATERIALIZED (
          SELECT p.id FROM community_posts p CROSS JOIN hidden h
          WHERE p.deleted_at IS NULL AND p.author_user_id IS DISTINCT FROM $1
            AND ${inFamilySql('$1::uuid', 'p.family_id')}
            AND ($2 OR p.family_id=ANY($3::uuid[]) OR p.branch_id=ANY($4::uuid[]))
            AND (p.branch_id IS NULL OR $5 OR p.branch_id=ANY($6::uuid[]) OR $2 OR p.branch_id=ANY($4::uuid[]))
            AND NOT (p.author_user_id=ANY(h.accounts))
            AND ${inAudienceSql('p', { me: '$1', near: "'{}'::uuid[]", moderatesAll: '$2::boolean', moderatedBranches: '$7' })}
        ), cases AS (
          SELECT 'COMMENT'::text AS kind, c.id::text AS id, c.post_id::text AS "postId", NULL::text AS "eventId",
            min(r.created_at) AS "reportedAt", count(*)::int AS "reportCount", min(r.sequence)::text AS "reviewId"
          FROM community_comment_reports r JOIN community_comments c ON c.id=r.comment_id
          JOIN posts p ON p.id=c.post_id CROSS JOIN hidden h
          WHERE r.status='OPEN' AND c.deleted_at IS NULL AND c.author_user_id IS DISTINCT FROM $1
            AND r.reporter_user_id IS DISTINCT FROM $1 AND NOT (c.author_user_id=ANY(h.accounts))
          GROUP BY c.id,c.post_id
          UNION ALL
          SELECT 'POST', p.id::text, p.id::text, NULL::text, min(r.created_at),count(*)::int,min(r.evidence_sequence)::text
          FROM community_reports r JOIN posts p ON p.id=r.post_id WHERE r.status='OPEN'
            AND NOT EXISTS(SELECT 1 FROM community_reports own WHERE own.post_id=p.id AND own.status='OPEN' AND own.reporter_user_id=$1)
            AND NOT EXISTS(SELECT 1 FROM community_post_appeals a JOIN community_moderation_decisions d ON d.id=a.decision_id WHERE a.post_id=p.id AND a.status='OPEN' AND d.reviewer_user_id=$1)
            AND (NOT EXISTS(SELECT 1 FROM community_escalations x WHERE x.post_id=p.id AND x.status='OPEN')
              OR $5 OR EXISTS(SELECT 1 FROM community_posts source WHERE source.id=p.id AND source.family_id=ANY($3::uuid[])))
          GROUP BY p.id
          UNION ALL
          SELECT r.target_type, r.target_id::text, NULL::text,r.event_id::text,min(r.created_at),count(*)::int,min(r.id::text)
          FROM content_reports r JOIN calendar_events e ON e.id=r.event_id CROSS JOIN hidden h
          WHERE r.status='OPEN' AND (SELECT open FROM website) AND r.reporter_user_id IS DISTINCT FROM $1
            AND ((e.host_user_id IS DISTINCT FROM $1 AND NOT EXISTS(SELECT 1 FROM calendar_event_photos photo WHERE r.target_type='EVENT_PHOTO' AND photo.id=r.target_id AND photo.uploader_user_id=$1)) OR r.target_type='EVENT_PHOTO')
            AND $8 AND ($5 OR COALESCE(e.branch_id,e.family_id)=ANY($9::uuid[]))
            AND ${inFamilySql('$1::uuid', 'e.family_id')} AND e.recurrence_rule_id IS NULL
            AND NOT (e.host_user_id=ANY(h.accounts))
          GROUP BY r.target_type,r.target_id,r.event_id
          UNION ALL
          SELECT 'CHAT_MESSAGE',m.id::text,NULL::text,NULL::text,min(r.created_at),count(*)::int,min(r.id::text)
          FROM chat_message_reports r JOIN chat_messages m ON m.id=r.message_id CROSS JOIN hidden h
          WHERE r.status='OPEN' AND (SELECT open FROM website) AND r.reporter_id IS DISTINCT FROM $1 AND m.sender_id IS DISTINCT FROM $1 AND ($2 OR cardinality($3::uuid[])>0)
            AND ${mayModerateMessageSql('$1::uuid', 'm', '$2', '$3')}
            AND NOT ${chatMessageHiddenByBranchSql('m', 'h.persons', 'h.accounts')}
          GROUP BY m.id
        ), page AS (SELECT * FROM cases ORDER BY "reportedAt",kind,id LIMIT 50)
        SELECT (SELECT count(*)::int FROM cases) AS total,
          COALESCE((SELECT jsonb_agg(to_jsonb(page) ORDER BY "reportedAt",kind,id) FROM page),'[]'::jsonb) AS items`,
        [user.id, all, families, branches, calendarAll, user.branchIds, places, calendarRole,
          [...user.roleAssignments.filter(a => (a.role === Role.BRANCH_ADMIN || a.role === Role.COMMUNITY_MODERATOR) && a.branchId).map(a => a.branchId!), ...families], decidesOnPhone]);
      const row = result.rows[0];
      return { total: row.total, items: row.items.map(item => ({
        kind: item.kind, id: item.id, reviewId: item.reviewId, postId: item.postId, eventId: item.eventId,
        description: descriptions[item.kind], reportedAt: new Date(item.reportedAt).toISOString(), reportCount: item.reportCount,
      })) };
    });
  }
}
