import type { PoolClient } from 'pg';
import { FIRST_FAMILY_ID } from './families';

/** Family authority only: branch roles never grant permission to share a code. */
export function familyCodeAdminSql(account: string, family: string): string {
  return `EXISTS (SELECT 1 FROM user_accounts sharing_admin
    WHERE sharing_admin.id = ${account} AND sharing_admin.is_active = TRUE
      AND sharing_admin.is_suspended = FALSE AND sharing_admin.deleted_at IS NULL
      AND (EXISTS (SELECT 1 FROM family_memberships sharing_membership
        WHERE sharing_membership.account_id = sharing_admin.id AND sharing_membership.family_id = ${family}
          AND sharing_membership.status = 'ACTIVE' AND sharing_membership.role IN ('OWNER', 'ADMIN'))
        OR (${family} = '${FIRST_FAMILY_ID}'::uuid AND EXISTS (SELECT 1 FROM user_roles sharing_role
          WHERE sharing_role.user_id = sharing_admin.id AND sharing_role.role IN ('SUPER_ADMIN', 'CENTRAL_ADMIN')))))`;
}

/** Identical rule at every code entry. Existing waiting requests retain access. */
export function familyCodeSharingSql(issuer: string, family: string, recipient?: string): string {
  return `(EXISTS (SELECT 1 FROM families sharing_family WHERE sharing_family.id = ${family}
      AND sharing_family.code_sharing = 'EVERYBODY')
    OR ${familyCodeAdminSql(issuer, family)}${recipient ? `
    OR EXISTS (SELECT 1 FROM family_code_join_requests sharing_request
      WHERE sharing_request.account_id = ${recipient} AND sharing_request.family_id = ${family}
        AND sharing_request.status = 'WAITING')` : ''})`;
}

/** Lock before evaluating the rule in a fresh statement, including when a setting change was in flight. */
export async function lockFamilyCodeSharing(
  tx: PoolClient,
  selector: { personId: string } | { codeHash: string } | { accountId: string },
): Promise<void> {
  const join = 'personId' in selector ? '' : 'JOIN family_codes sharing_code ON sharing_code.issuer_person_id = p.id';
  const uses = 'accountId' in selector ? 'JOIN family_code_uses sharing_use ON sharing_use.code_id = sharing_code.id' : '';
  const where = 'personId' in selector ? 'p.id = $1' : 'codeHash' in selector ? 'sharing_code.code_hash = $1' : 'sharing_use.account_id = $1';
  const value = 'personId' in selector ? selector.personId : 'codeHash' in selector ? selector.codeHash : selector.accountId;
  await tx.query(`SELECT f.id FROM families f JOIN persons p ON p.family_id = f.id
    ${join} ${uses} WHERE ${where} ORDER BY f.id, p.id FOR SHARE OF f, p`, [value]);
}
