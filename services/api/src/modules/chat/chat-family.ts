import { selectedFamilySql, familySqlScopeEnabled, requestPlace } from '../../common/family/request-place';

/** Personal pair chats have no family. Waiting rooms and all groups retain their one source family. */
export function chatFamilySql(chat: string, account: string): string {
  const family = requestPlace() ? selectedFamilySql() : undefined;
  if (!family && familySqlScopeEnabled()) return ` AND ${chat}.family_id IS NULL AND ${chat}.conversation_type='DIRECT' AND ${chat}.direct_key NOT LIKE 'unplaced:%' AND ${chat}.direct_key NOT LIKE 'fcjoin:%'`;
  if (!family) return '';
  return ` AND ((${chat}.conversation_type='DIRECT' AND ${chat}.family_id IS NULL
      AND ${chat}.direct_key NOT LIKE 'unplaced:%' AND ${chat}.direct_key NOT LIKE 'fcjoin:%')
    OR (${chat}.family_id=${family} AND EXISTS (SELECT 1 FROM family_memberships chat_place
      WHERE chat_place.account_id=${account} AND chat_place.family_id=${chat}.family_id AND chat_place.status='ACTIVE')))`;
}

export function chatSourceColumnsSql(): string { return selectedFamilySql() ? ',family_id,family_scope_version' : ''; }
export function chatSourceValuesSql(family?: string): string { return selectedFamilySql() ? `,${family ?? selectedFamilySql()},1` : ''; }
