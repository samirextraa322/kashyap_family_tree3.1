import { connectedPeopleSql } from '../../database/repositories/family-door';
import { familiesConnectEnabled } from '../../platform/config/families-connect';
import { selectedFamilySql, familySqlScopeEnabled, requestPlace } from '../../common/family/request-place';

function personalReachSql(chat:string,account:string):string {
  const connection = requestPlace() && familiesConnectEnabled() ? `OR EXISTS(SELECT 1 FROM (${connectedPeopleSql(account)}) door JOIN persons person ON person.id=door.person_id
    JOIN chat_participants peer ON peer.user_id=person.claimed_user_id WHERE peer.conversation_id=${chat}.id AND peer.user_id<>${account})` : '';
  return `(EXISTS(SELECT 1 FROM chat_messages history WHERE history.conversation_id=${chat}.id)
    OR EXISTS(SELECT 1 FROM chat_participants peer JOIN family_memberships theirs ON theirs.account_id=peer.user_id AND theirs.status='ACTIVE'
      JOIN family_memberships mine ON mine.family_id=theirs.family_id AND mine.account_id=${account} AND mine.status='ACTIVE'
      WHERE peer.conversation_id=${chat}.id AND peer.user_id<>${account}) ${connection})`;
}

/** Personal pair chats have no family. Waiting rooms and all groups retain their one source family. */
export function chatFamilySql(chat: string, account: string): string {
  const family = requestPlace() ? selectedFamilySql() : undefined;
  if (!family && familySqlScopeEnabled()) return ` AND ${chat}.family_id IS NULL AND ${chat}.conversation_type='DIRECT' AND ${chat}.direct_key NOT LIKE 'unplaced:%' AND ${chat}.direct_key NOT LIKE 'fcjoin:%' AND ${personalReachSql(chat,account)}`;
  if (!family) return '';
  return ` AND ((${chat}.conversation_type='DIRECT' AND ${chat}.family_id IS NULL
      AND ${chat}.direct_key NOT LIKE 'unplaced:%' AND ${chat}.direct_key NOT LIKE 'fcjoin:%' AND ${personalReachSql(chat,account)})
    OR (${chat}.family_id=${family} AND EXISTS (SELECT 1 FROM family_memberships chat_place
      WHERE chat_place.account_id=${account} AND chat_place.family_id=${chat}.family_id AND chat_place.status='ACTIVE')))`;
}

export function chatSourceColumnsSql(): string { return selectedFamilySql() ? ',family_id,family_scope_version' : ''; }
export function chatSourceValuesSql(family?: string): string { return selectedFamilySql() ? `,${family ?? selectedFamilySql()},1` : ''; }
