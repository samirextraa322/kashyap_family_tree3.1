import { familySqlScopeEnabled, selectedFamilySql } from '../../common/family/request-place';
import { liveFamilyCodeWaitingSql } from '../../database/repositories/family-code-waiting';

/** Source permissions for ordinary family notices; content and chat also check their current audience. */
export function noticeFamilyAccessSql(account: string, family: string): string {
  if (!familySqlScopeEnabled()) return 'TRUE';
  return `(EXISTS(SELECT 1 FROM family_memberships notice_place
    WHERE notice_place.account_id=${account} AND notice_place.family_id=${family} AND notice_place.status='ACTIVE')
    OR EXISTS(SELECT 1 FROM (${liveFamilyCodeWaitingSql().replaceAll('family_code_uses u','family_code_uses notice_code_use').replace(/\bu\./g,'notice_code_use.').replaceAll('$1', account)}) live_wait
      JOIN family_code_join_requests waiting ON waiting.id=live_wait.id WHERE waiting.family_id=${family}))`;
}
export function noticeSelectedSql(family: string): string {
  const selected=selectedFamilySql();
  return selected ? ` AND (${family} IS NULL OR ${family}=${selected})` : '';
}
