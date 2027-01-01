import { accountPersonSql } from '../../common/family/request-place';
import { branchHidden } from '../../database/repositories/branch-wall';
import { inFamilySql } from '../../database/repositories/families';
import type { PoolClient } from 'pg';
import type { DatabaseService } from '../../database/database.service';
import type { FamilyCirclesService } from '../genealogy';

const mayReadBranch = (user: string, post: string) => `EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=${user}
    AND r.role NOT IN ('GUEST','REGISTERED_USER')
    AND (${post}.branch_id IS NULL OR r.branch_id=${post}.branch_id OR r.role IN ('SUPER_ADMIN','CENTRAL_ADMIN')
      OR (r.role='COMMUNITY_MODERATOR' AND r.branch_id IS NULL)))`;
const active = (user: string) => `${user}.is_active=TRUE AND ${user}.is_suspended=FALSE AND ${user}.deleted_at IS NULL`;

// Automatic publication is the author's own action, so it notifies nobody. Nor does a report an admin
// found nothing in: the post never went away, and the author is not told that somebody reported it.
// Aliases: p=post, o=outbox, u=recipient. Recheck the current decision and authority.
export interface CommunityNoticeEligibilityOptions {
  inFamily?: (family: string) => string;
  actorActive?: string;
}

export function communityNoticeEligibility(opts?: CommunityNoticeEligibilityOptions): string {
 const activeCheck = opts?.actorActive ?? active('u');
 const inFamily = opts?.inFamily ?? ((family: string) => inFamilySql('u.id', family));
 return `o.action='COMMUNITY_POST_MODERATED' AND o.entity_type='community_post'
  AND o.entity_id=p.id::text AND p.author_user_id=u.id AND p.deleted_at IS NULL
  AND (o.new_value->>'version')=p.version::text
  AND (o.new_value->>'automatic') IS DISTINCT FROM 'true'
  AND NOT (COALESCE(o.old_value->>'status','')='PUBLISHED' AND COALESCE(o.new_value->>'status','')='PUBLISHED')
  AND ${activeCheck} AND ${mayReadBranch('u.id', 'p')} AND ${inFamily('p.family_id')}`;
}

/** One quiet line in the app for each post and day; the number is counted when it is read. */
export const POST_ANSWERED_ACTION = 'COMMUNITY_POST_ANSWERED';
/** One phone alert for each post and day, for comments only. */
export const POST_COMMENTED_ACTION = 'COMMUNITY_POST_COMMENTED';

interface AnswerRow { outbox_id: string; post_id: string; title: string; audience: string; user_id: string; person_id: string | null; walled: boolean }
export interface AnsweredLine { postId: string; title: string; userIds: string[] }

/**
 * Who answered this author's posts, by notice. A person counts while their heart or comment is there, they are an active
 * member, neither has blocked the other, and they can still see the post. The author is never told who they are.
 * `only` keeps to one notice.
 */
export async function postAnswers(
  db: Pick<DatabaseService, 'query'>, circles: FamilyCirclesService | undefined, authorId: string,
  kind: 'LINE' | 'ALERT', only?: string, client?: PoolClient,
): Promise<Map<string, AnsweredLine>> {
  let rows = (await db.query<AnswerRow>(postAnswerRowsSql(kind),
  [authorId, kind, only ?? null], client)).rows;

  // Somebody a private branch hides from the author does not count (branch-wall.ts).
  if (rows[0]?.walled) {
    const scoped = { query: (sql: string, params?: unknown[]) => db.query(sql, params, client) };
    const behind = new Set((await branchHidden(scoped, authorId, true)).accounts);
    rows = rows.filter((row) => !behind.has(row.user_id));
  }

  const forRelatives = rows.filter((row) => row.audience !== 'EVERYONE');
  let near = new Set<string>();
  if (forRelatives.length && circles) {
    const me = (await db.query<{ id: string }>(
      `SELECT p.id FROM user_accounts u JOIN persons p ON p.id=${accountPersonSql('u')} AND p.claimed_user_id=u.id AND p.is_archived=FALSE WHERE u.id=$1`,
      [authorId], client)).rows[0]?.id;
    if (me) near = new Set((await circles.viewersOf(me, [...new Set(forRelatives.flatMap((row) => row.person_id ?? []))], client)).keys());
  }
  const lines = new Map<string, AnsweredLine>();
  for (const row of rows) {
    if (row.audience !== 'EVERYONE' && !(row.person_id && near.has(row.person_id))) continue;
    const line = lines.get(row.outbox_id) ?? { postId: row.post_id, title: row.title, userIds: [] };
    line.userIds.push(row.user_id);
    lines.set(row.outbox_id, line);
  }
  return lines;
}

/** Shared batch projection; parameters are author, LINE/ALERT, optional outbox id. */
export function postAnswerRowsSql(kind:'LINE'|'ALERT'):string {
  const answered = kind === 'LINE'
    ? `JOIN community_post_answers a ON a.post_id=n.post_id AND a.answered_on=n.on_day
       JOIN user_accounts who ON who.id=a.user_id AND (
         EXISTS(SELECT 1 FROM community_reactions h WHERE h.post_id=p.id AND h.user_id=who.id)
         OR EXISTS(SELECT 1 FROM community_comments c WHERE c.post_id=p.id AND c.author_user_id=who.id AND c.deleted_at IS NULL))`
    // The comment that asked for the alert, or one written since.
    : `JOIN user_accounts who ON EXISTS(SELECT 1 FROM community_comments c WHERE c.post_id=p.id AND c.author_user_id=who.id
         AND c.deleted_at IS NULL AND c.created_at>=n.created_at)`;
  return `SELECT EXISTS(SELECT 1 FROM family_branches WHERE is_private) AS walled,n.outbox_id,p.id AS post_id,p.title,p.audience,who.id AS user_id,
      (SELECT wp.id FROM persons wp WHERE wp.id=${accountPersonSql('who')} AND wp.claimed_user_id=who.id AND wp.is_archived=FALSE) AS person_id
    FROM community_post_answer_notices n JOIN community_posts p ON p.id=n.post_id AND p.deleted_at IS NULL
    JOIN user_accounts u ON u.id=p.author_user_id ${answered}
    WHERE p.author_user_id=$1 AND n.kind=$2 AND ($3::uuid IS NULL OR n.outbox_id=$3) AND who.id<>u.id
      AND ${active('u')} AND ${mayReadBranch('u.id', 'p')} AND ${active('who')} AND ${mayReadBranch('who.id', 'p')}
      AND ${inFamilySql('u.id', 'p.family_id')} AND ${inFamilySql('who.id', 'p.family_id')}
      AND NOT EXISTS(SELECT 1 FROM chat_blocks b WHERE (b.blocker_id=u.id AND b.blocked_id=who.id) OR (b.blocker_id=who.id AND b.blocked_id=u.id))`;
}
