import { Role } from '@kashyap/contracts';

/**
 * Families, step 1 (docs/20-Many-Families-Plan.md). Every person and branch belongs to one family, and an account
 * is a member of the families it has a person in. Nothing here decides what somebody may see or do yet.
 */

/** The family of everything written before there were families. Migration 146 makes it on every server. */
export const FIRST_FAMILY_ID = '00000000-0000-4000-8000-000000000001';

type Queryable = { query(sql: string, params?: unknown[]): Promise<unknown> };

/** SQL for the family of the person, or the branch, whose id is in this parameter. */
export const familyOfPersonSql = (param: string): string => `(SELECT family_id FROM persons WHERE id = ${param}::uuid)`;
export const familyOfBranchSql = (param: string): string => `(SELECT family_id FROM branches WHERE id = ${param}::uuid)`;

/** SQL for the family of the account's own person. An account without one is in the only family there is: the first. */
export const familyOfAccountSql = (param: string): string =>
  `COALESCE((SELECT p.family_id FROM user_accounts u JOIN persons p ON p.id = u.person_id WHERE u.id = ${param}::uuid), '${FIRST_FAMILY_ID}'::uuid)`;

/**
 * SQL for the family of a new person whose branch may be missing: the branch's, else that of the account that asked.
 * An unknown branch ends there too and is then refused by its foreign key, as before.
 */
export const familyOfBranchOrAccountSql = (branchParam: string, accountParam: string): string =>
  `COALESCE(${familyOfBranchSql(branchParam)}, ${familyOfAccountSql(accountParam)})`;

/** The app-wide main admins run the first family today; no role of today says anything about another family. */
const firstFamilyRoleSql = (accountParam: string): string =>
  `CASE WHEN EXISTS (SELECT 1 FROM user_roles r WHERE r.user_id = ${accountParam}::uuid AND r.role = '${Role.SUPER_ADMIN}') THEN 'OWNER'
        WHEN EXISTS (SELECT 1 FROM user_roles r WHERE r.user_id = ${accountParam}::uuid AND r.role = '${Role.CENTRAL_ADMIN}') THEN 'ADMIN'
        ELSE 'MEMBER' END`;

/**
 * The account has just been joined to this person: it is a member of the person's family, as that person. The caller
 * holds both rows. A role already held in another family stays; one that ended starts again as a member.
 */
export async function startMembership(tx: Queryable, accountId: string, personId: string): Promise<void> {
  // Only a server version from before memberships can have left somebody else in this place.
  await tx.query(
    `UPDATE family_memberships SET status = 'ENDED', person_id = NULL, role = 'MEMBER', ended_at = NOW(), updated_at = NOW()
      WHERE person_id = $2 AND account_id <> $1`,
    [accountId, personId],
  );
  await tx.query(
    `INSERT INTO family_memberships AS m (account_id, family_id, person_id, role)
     SELECT $1::uuid, p.family_id, p.id, CASE WHEN p.family_id = '${FIRST_FAMILY_ID}' THEN ${firstFamilyRoleSql('$1')} ELSE 'MEMBER' END
       FROM persons p WHERE p.id = $2
     ON CONFLICT (account_id, family_id) DO UPDATE SET person_id = EXCLUDED.person_id, status = 'ACTIVE', ended_at = NULL, updated_at = NOW(),
       role = CASE WHEN m.family_id = '${FIRST_FAMILY_ID}' THEN EXCLUDED.role ELSE m.role END`,
    [accountId, personId],
  );
}

/** The account has just been taken off this person, so it leaves that family. Its other families stay. */
export async function endMembership(tx: Queryable, accountId: string, personId: string): Promise<void> {
  await tx.query(
    `UPDATE family_memberships SET status = 'ENDED', person_id = NULL, role = 'MEMBER', ended_at = NOW(), updated_at = NOW()
      WHERE account_id = $1 AND person_id = $2`,
    [accountId, personId],
  );
}

/** Keeps the first family's OWNER and ADMIN the same people as the app-wide main admins when such a role changes. */
export async function followMainAdminRole(tx: Queryable, accountId: string, role: Role): Promise<void> {
  if (role !== Role.SUPER_ADMIN && role !== Role.CENTRAL_ADMIN) return;
  await tx.query(
    `UPDATE family_memberships SET role = ${firstFamilyRoleSql('$1')}, updated_at = NOW()
      WHERE account_id = $1 AND family_id = '${FIRST_FAMILY_ID}' AND status = 'ACTIVE'`,
    [accountId],
  );
}
