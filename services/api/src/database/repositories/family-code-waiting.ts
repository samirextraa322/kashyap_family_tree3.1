import { familySqlScopeEnabled } from '../../common/family/request-place';
import { inFamilySql } from './families';

/** A waiting row whose entry code still works. History alone never prevents starting again. */
export const LIVE_FAMILY_CODE_WAITING = `SELECT r.id FROM family_code_join_requests r
  JOIN family_codes c ON c.id = r.code_id
  JOIN family_code_uses u ON u.code_id = c.id AND u.account_id = r.account_id AND u.ended_at IS NULL
  JOIN user_accounts issuer ON issuer.id = c.issuer_account_id AND issuer.person_id = c.issuer_person_id
    AND issuer.is_active = TRUE AND issuer.is_suspended = FALSE AND issuer.deleted_at IS NULL
  JOIN persons ip ON ip.id = c.issuer_person_id AND ip.is_archived = FALSE
  JOIN families f ON f.id = ip.family_id AND f.status = 'ACTIVE'
 WHERE r.account_id = $1 AND r.status = 'WAITING'
   AND c.revoked_at IS NULL AND c.expires_at > CURRENT_TIMESTAMP`;

/**
 * False only for a family this account once asked to join by code: after that ends, its own older requests must
 * not show names of that family. Everybody else keeps seeing what they asked for, in whichever family it is.
 */
export function notFormerCodeFamilySql(account: string, family: string): string {
  return `(NOT EXISTS (SELECT 1 FROM family_code_join_requests h WHERE h.account_id = ${account} AND h.family_id = ${family})
    OR ${inFamilySql(account, family)})`;
}

/** Code provenance belongs to its issuer's place, never the account's legacy pin. */
export function codeIssuerOwnsPersonSql(account = 'i'): string {
  return familySqlScopeEnabled()
    ? `EXISTS (SELECT 1 FROM family_memberships issuer_place JOIN persons issuer_person ON issuer_person.id=issuer_place.person_id AND issuer_person.family_id=issuer_place.family_id
        WHERE issuer_place.account_id=${account}.id AND issuer_place.person_id=c.issuer_person_id AND issuer_place.status='ACTIVE'
          AND issuer_person.claimed_user_id=${account}.id AND issuer_person.is_claimed)`
    : `${account}.person_id = c.issuer_person_id`;
}
export function liveFamilyCodeWaitingSql(): string {
  return LIVE_FAMILY_CODE_WAITING.replace('issuer.person_id = c.issuer_person_id', codeIssuerOwnsPersonSql('issuer'));
}
