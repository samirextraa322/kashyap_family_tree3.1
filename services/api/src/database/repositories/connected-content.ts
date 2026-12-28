import { selectedFamilySql } from '../../common/family/request-place';
import { familiesConnectEnabled } from '../../platform/config/families-connect';
import { connectedPeopleSql } from './family-door';

/** A connected household opens only its consenting person's relatives content, never a whole family. */
export function connectedAuthorSql(account: string, author: string, family: string): string {
  if (!selectedFamilySql() || !familiesConnectEnabled()) return 'FALSE';
  return `EXISTS (SELECT 1 FROM (${connectedPeopleSql(account)}) door
    JOIN persons connected_author ON connected_author.id=door.person_id
    WHERE door.family_id=${family} AND connected_author.claimed_user_id=${author}
      AND connected_author.is_claimed)`;
}

/** Invitations are read grants only, and require the existing live household connection. */
export function connectedEventSql(event: string, account: string): string {
  return `(${connectedAuthorSql(account, `${event}.host_user_id`, `${event}.family_id`)}
    AND EXISTS (SELECT 1 FROM event_invitations connected_invite
      WHERE connected_invite.event_id=${event}.id AND connected_invite.revoked_at IS NULL
        AND (connected_invite.invited_user_id=${account} OR connected_invite.invited_person_id IN
          (SELECT person_id FROM family_memberships WHERE account_id=${account} AND status='ACTIVE'
            AND family_id=${selectedFamilySql() ?? `${event}.family_id`}))))`;
}

export const connectedPostSql = (post: string, account: string): string =>
  `(${post}.audience='RELATIVES' AND ${post}.status='PUBLISHED' AND ${post}.branch_id IS NULL
    AND ${connectedAuthorSql(account, `${post}.author_user_id`, `${post}.family_id`)})`;
