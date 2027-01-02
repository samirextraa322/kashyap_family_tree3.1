import { familySqlScopeEnabled, selectedFamilySql } from '../../common/family/request-place';
import { OWN_RESULT_NOTICES } from '../../database/repositories/family-notices';
import { liveFamilyCodeWaitingSql } from '../../database/repositories/family-code-waiting';

/** Source permissions for ordinary family notices; content and chat also check their current audience. */
export function noticeFamilyAccessSql(account: string, family: string): string {
  if (!familySqlScopeEnabled()) return 'TRUE';
  return `(EXISTS(SELECT 1 FROM family_memberships notice_place
    WHERE notice_place.account_id=${account} AND notice_place.family_id=${family} AND notice_place.status='ACTIVE')
    OR EXISTS(SELECT 1 FROM (${liveFamilyCodeWaitingSql().replaceAll('family_code_uses u','family_code_uses notice_code_use').replace(/\bu\./g,'notice_code_use.').replaceAll('$1', account)}) live_wait
      JOIN family_code_join_requests waiting ON waiting.id=live_wait.id WHERE waiting.family_id=${family}))`;
}
/**
 * The two notices of no one family that their addressee may still read:
 * the applicant's own refused or ended join request (they hold no place there, so the notice itself is all they get:
 * no family name, and nothing else of that family), and a connection between two families, told to an account that
 * is still in one of the two or asked or answered it.
 */
export function ownJoinResultSql(account: string, outbox: string): string {
  if (!familySqlScopeEnabled()) return 'FALSE';
  return `(EXISTS(SELECT 1 FROM audit_outbox own_result JOIN family_code_join_requests own_request
    ON own_request.family_id=own_result.family_id AND own_request.account_id=${account}
    WHERE own_result.id=${outbox} AND own_result.action IN (${OWN_RESULT_NOTICES.map((a) => `'${a}'`).join(',')})
      AND own_result.new_value->'recipientIds' ? own_request.account_id::text
      AND (own_request.status IN ('DECLINED','WITHDRAWN','ENDED_CODE_REVOKED','ENDED_PLACE_TAKEN')
        OR EXISTS(SELECT 1 FROM family_codes own_code WHERE own_code.id=own_request.code_id AND own_code.revoked_at IS NOT NULL)))
    OR EXISTS(SELECT 1 FROM audit_outbox link_notice JOIN family_connections link ON link.id::text=link_notice.entity_id
      WHERE link_notice.id=${outbox} AND link_notice.entity_type='FAMILY_CONNECTION' AND link_notice.family_id IS NULL
        AND link_notice.new_value->'recipientIds' ? (${account})::text
        AND (${account} IN (link.asked_by, link.answered_by) OR EXISTS(SELECT 1 FROM family_memberships link_place
          WHERE link_place.account_id=${account} AND link_place.family_id IN (link.family_a, link.family_b) AND link_place.status='ACTIVE'))))`;
}
export function noticeSelectedSql(family: string, orElse = 'FALSE'): string {
  const selected=selectedFamilySql();
  return selected ? ` AND (${family} IS NULL OR ${family}=${selected} OR ${orElse})` : '';
}
