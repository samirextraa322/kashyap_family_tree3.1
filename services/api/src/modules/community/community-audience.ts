import { hiddenPersonsSql } from '../../database/repositories/branch-wall';
import { connectedPostSql } from '../../database/repositories/connected-content';
import { accountPersonSql, selectedFamilySql } from '../../common/family/request-place';
import { BadRequestException } from '@nestjs/common';
import { inFamilySql } from '../../database/repositories/families';

export const POST_AUDIENCES = ['EVERYONE', 'RELATIVES'] as const;
export type PostAudience = (typeof POST_AUDIENCES)[number];

/** Why "My relatives" cannot be chosen: nobody would be able to read the post. */
export type NoRelativesReason = 'NOT_IN_TREE' | 'PAGE_HIDDEN';

/** An app that says nothing about the audience tells its members that everyone sees the post. */
export function postAudience(value: unknown): PostAudience {
  if (value === undefined) return 'EVERYONE';
  const chosen = POST_AUDIENCES.find((audience) => audience === value);
  if (!chosen) throw new BadRequestException({ code: 'INVALID_AUDIENCE', message: 'Choose who can see the post' });
  return chosen;
}

/** The reader, as SQL parameters: account, Persons near them, and where they moderate. */
export interface AudienceReader { me: string; near: string; moderatesAll: string; moderatedBranches: string }

const moderates = (p: string, r: AudienceReader) => `(${r.moderatesAll} OR COALESCE(${p}.branch_id, ${p}.family_id) = ANY(${r.moderatedBranches}::uuid[]))`;

/** Someone has to look at this post: it waits for a decision, or it, or a comment on it, was reported. */
export const awaitsModeratorSql = (p: string) => `(${p}.status <> 'PUBLISHED'
  OR EXISTS (SELECT 1 FROM community_reports ar WHERE ar.post_id = ${p}.id AND ar.status = 'OPEN')
  OR EXISTS (SELECT 1 FROM community_escalations ae WHERE ae.post_id = ${p}.id AND ae.status = 'OPEN')
  OR EXISTS (SELECT 1 FROM community_comment_reports ac JOIN community_comments acc ON acc.id = ac.comment_id
              WHERE acc.post_id = ${p}.id AND ac.status = 'OPEN'))`;

/**
 * The one rule for who a post is for; every way to a post asks it. A post for relatives reaches its author, the
 * people in whose circles the author stands as close family or relative, and a moderator while there is something
 * to decide. With selected families, retained content uses the immutable local person, even after departure.
 */
const authorPersonSql = (p: string, me: string): string => {
  const current = `(SELECT ap.id FROM user_accounts au JOIN persons ap ON ap.id=${accountPersonSql('au')}
      AND ap.claimed_user_id=au.id AND NOT ap.is_archived WHERE au.id=${p}.author_user_id)`;
  return selectedFamilySql()
    ? `(CASE WHEN ${p}.source_actor IS NULL THEN ${current} ELSE
        (SELECT ap.id FROM persons ap WHERE ap.id::text=${p}.source_actor->>'personId'
          AND ap.family_id=${p}.family_id AND NOT ap.is_archived
          AND ap.id NOT IN (${hiddenPersonsSql(me)})) END)` : current;
};

const localAudienceSql = (p: string, r: AudienceReader) => `${inFamilySql(r.me, `${p}.family_id`)} AND (${p}.audience = 'EVERYONE' OR ${p}.author_user_id = ${r.me}
  OR ${authorPersonSql(p,r.me)} = ANY(${r.near}::uuid[])
  OR (${moderates(p, r)} AND ${awaitsModeratorSql(p)}))`;

/** A member who reported a post does not see it again while the report is open. Author and moderators do. */
export const hiddenForReporterSql = (p: string, me: string) =>
  `EXISTS (SELECT 1 FROM community_reports mr WHERE mr.post_id = ${p}.id AND mr.reporter_user_id = ${me} AND mr.status = 'OPEN')`;

/** Reports by this many different people take a post away from everybody until an admin has looked. */
export const REPORTS_THAT_HIDE = 2;

/** Kept in the history when the author gives no reason for a change. */
export const NO_REASON_GIVEN = 'No reason given';

export { connectedPostSql } from '../../database/repositories/connected-content';

export const inAudienceSql = (p: string, r: AudienceReader): string => selectedFamilySql()
  ? `((${localAudienceSql(p,r)}) OR ${connectedPostSql(p,r.me)})` : localAudienceSql(p,r);
