import { inAudienceSql, hiddenForReporterSql } from './community-audience';
const notBlockedSql = (me: string, other: string) =>
  `NOT EXISTS (SELECT 1 FROM chat_blocks b WHERE (b.blocker_id=${me} AND b.blocked_id=${other}) OR (b.blocker_id=${other} AND b.blocked_id=${me}))`;
/** Exact released list policy. Batch readers remap fixed parameter positions. */
export function communityFeedWhereSql():string {
  return `WHERE p.deleted_at IS NULL
         AND ($2 OR p.branch_id IS NULL OR p.branch_id = ANY($3::uuid[]))
         AND ($4::uuid IS NULL OR p.branch_id = $4)
         AND ${inAudienceSql('p', { me: '$1', near: '$16', moderatesAll: '$6', moderatedBranches: '$7' })}
         AND (p.author_user_id = $1 OR $6 OR COALESCE(p.branch_id, p.family_id) = ANY($7::uuid[]) OR NOT ${hiddenForReporterSql('p', '$1')})
         AND ($17::uuid IS NULL OR p.id = $17)
         AND (CASE WHEN $5 THEN (p.status = 'PENDING' OR (p.status = 'PUBLISHED' AND p.author_user_id <> $1 AND EXISTS(SELECT 1 FROM community_reports r WHERE r.post_id = p.id AND r.status = 'OPEN'))) AND ($6 OR COALESCE(p.branch_id, p.family_id) = ANY($7::uuid[]))
              ELSE p.status = 'PUBLISHED' OR p.author_user_id = $1 OR ($6 OR COALESCE(p.branch_id, p.family_id) = ANY($7::uuid[])) END)
         AND ($5 OR $6 OR COALESCE(p.branch_id, p.family_id) = ANY($7::uuid[]) OR ${notBlockedSql('$1', 'p.author_user_id')})
         AND (CASE WHEN $9 THEN EXISTS (
           SELECT 1 FROM community_post_media m
           JOIN media_assets a ON a.id=m.asset_id
           LEFT JOIN media_assets out_a ON out_a.id=m.reel_output_asset_id
           WHERE m.post_id=p.id AND m.removed_at IS NULL AND m.reel_status IS NOT NULL
             AND a.quarantine_status='CLEAN' AND a.retention_status IN ('ACTIVE','LEGAL_HOLD')
             AND (p.author_user_id = $1 OR (
               p.status='PUBLISHED' AND m.reel_status = 'READY'
               AND out_a.id IS NOT NULL AND out_a.quarantine_status='CLEAN' AND out_a.retention_status IN ('ACTIVE','LEGAL_HOLD')
             )))
           ELSE ($10 AND NOT EXISTS (
             SELECT 1 FROM community_post_media m
             WHERE m.post_id=p.id AND m.removed_at IS NULL AND m.reel_status IS NOT NULL
               AND m.reel_status <> 'READY' AND p.author_user_id <> $1
           )) OR NOT EXISTS (SELECT 1 FROM community_post_media m WHERE m.post_id=p.id AND m.reel_status IS NOT NULL) END)
         AND ($11::text[] IS NULL OR p.category = ANY($11::text[]))
         AND ($12::text IS NULL OR p.title ILIKE $12 ESCAPE '\\' OR p.content ILIKE $12 ESCAPE '\\')
         AND ($13::timestamp IS NULL OR (p.created_at, p.id) < ($13::timestamp AT TIME ZONE 'UTC', $14::uuid))`;
}
