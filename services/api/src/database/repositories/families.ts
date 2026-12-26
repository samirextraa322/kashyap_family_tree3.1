import { BadRequestException, NotFoundException } from '@nestjs/common';
import { Role } from '@kashyap/contracts';

/**
 * Families, step 1 (docs/20-Many-Families-Plan.md). Every person and branch belongs to one family, and an account
 * is a member of the families it has a person in.
 *
 * This file is the one place that decides which families an account may see ({@link accountFamiliesSql}). Every
 * list, count, search and recipient query asks it; records asked for by id are walled by family-wall.ts, which
 * asks it too. Do not write the rule a second time.
 */

/** The family of everything written before there were families. Migration 146 makes it on every server. */
export const FIRST_FAMILY_ID = '00000000-0000-4000-8000-000000000001';

type Queryable = { query(sql: string, params?: unknown[]): Promise<unknown> };

const MAIN_ADMINS = `('${Role.SUPER_ADMIN}', '${Role.CENTRAL_ADMIN}')`;

/**
 * THE RULE, as SQL that selects the family ids of the account in `account` (a parameter or a column; NULL for
 * somebody not signed in):
 *  - the families it is an active member of, has its own person in, or holds a branch role in; a Super Admin or
 *    Central Admin has the first family for that, and no role of theirs gives them another;
 *  - an account with none of these sees the family that let it in (invite, family code, relative invitation);
 *  - and somebody nobody let in, who never had anything to do with another family, sees the first, as before.
 */
export function accountFamiliesSql(account: string): string {
  const first = `'${FIRST_FAMILY_ID}'::uuid`;
  return `WITH own_families AS (
      SELECT fm.family_id FROM family_memberships fm WHERE fm.account_id = ${account} AND fm.status = 'ACTIVE'
      UNION SELECT fp.family_id FROM user_accounts fu JOIN persons fp ON fp.id = fu.person_id WHERE fu.id = ${account}
      UNION SELECT fb.family_id FROM user_roles fr JOIN branches fb ON fb.id = fr.branch_id
             WHERE fr.user_id = ${account} AND fr.role NOT IN ('GUEST', 'REGISTERED_USER')
      UNION SELECT ${first} FROM user_roles fa WHERE fa.user_id = ${account} AND fa.role IN ${MAIN_ADMINS}),
    let_in AS (
      SELECT door.family_id FROM (
          SELECT ai.family_id FROM access_invites ai WHERE ai.used_by = ${account} AND ai.status = 'used'
          UNION SELECT code_issuer.family_id FROM family_code_uses cu JOIN persons code_issuer ON code_issuer.id = cu.issuer_person_id WHERE cu.account_id = ${account} AND cu.ended_at IS NULL
          UNION SELECT rp.family_id FROM relative_invitations ri JOIN persons rp ON rp.id = ri.target_person_id WHERE ri.opened_by = ${account}
        ) door
       WHERE NOT EXISTS (SELECT 1 FROM own_families)
         AND NOT EXISTS (SELECT 1 FROM family_memberships gone WHERE gone.account_id = ${account} AND gone.family_id = door.family_id AND gone.status = 'ENDED'))
    SELECT family_id FROM own_families
    UNION SELECT family_id FROM let_in
    UNION SELECT ${first}
     WHERE NOT EXISTS (SELECT 1 FROM own_families) AND NOT EXISTS (SELECT 1 FROM let_in)
       AND NOT EXISTS (SELECT 1 FROM family_memberships past WHERE past.account_id = ${account} AND past.family_id <> ${first})`;
}

/** SQL: may the account see what belongs to the family in `family`? */
export const inFamilySql = (account: string, family: string): string => `${family} IN (${accountFamiliesSql(account)})`;

/** SQL: the family of the change request in this alias: its target's, else its sender's. */
export function requestFamilySql(request: string): string {
  const sender = `${request}.requester_user_id`;
  return `COALESCE((SELECT family_id FROM persons WHERE id = ${request}.target_person_id),
    (SELECT rp.family_id FROM persons rp WHERE rp.id::text = COALESCE(${request}.proposed_changes->>'invitedPersonId', ${request}.proposed_changes->>'relativePersonId')),
    (SELECT sb.family_id FROM branches sb WHERE sb.id::text = ${request}.proposed_changes->>'branchId'
        OR sb.id::text = ${request}.proposed_changes->'newPerson'->>'branchId' LIMIT 1),
    (SELECT sp.family_id FROM user_accounts su JOIN persons sp ON sp.id = su.person_id WHERE su.id = ${sender}),
    (SELECT sf.family_id FROM (${accountFamiliesSql(sender)}) sf ORDER BY sf.family_id LIMIT 1))`;
}

/** SQL: do the two accounts belong to a family together, as far as the first of them may see? */
export const sharesFamilySql = (viewer: string, account: string): string =>
  `EXISTS (SELECT 1 FROM (${accountFamiliesSql(account)}) theirs WHERE ${inFamilySql(viewer, 'theirs.family_id')})`;

/**
 * SQL that finds a row when these accounts (a uuid[] parameter) have no family all of them belong to. A group of
 * them would show people of one family to people of another.
 */
export const noSharedFamilySql = (accounts: string): string =>
  `SELECT 1 WHERE NOT EXISTS (SELECT 1 FROM families shared WHERE NOT EXISTS (
     SELECT 1 FROM unnest(${accounts}) AS who(id) WHERE shared.id NOT IN (${accountFamiliesSql('who.id')})))`;

/** SQL: is the account one of the first family's? */
export const firstFamilyAccountSql = (account: string): string =>
  `'${FIRST_FAMILY_ID}'::uuid IN (${accountFamiliesSql(account)})`;

/** SQL: is this the first family? What an app-wide role may do, it may do there and nowhere else. */
export const firstFamilySql = (family: string): string => `${family} = '${FIRST_FAMILY_ID}'::uuid`;

/**
 * The family a new post, event, notice or text goes to: the branch's; else the one chosen; else that of the
 * writer's own person; else the only one the writer has. The old app sends no family.
 */
export async function familyForWrite(
  db: Queryable, accountId: string, chosen: { familyId?: string | null; branchId?: string | null } = {},
): Promise<string> {
  const rows = async <T>(sql: string, params: unknown[]) => ((await db.query(sql, params)) as { rows: T[] }).rows;
  const [viewer] = await rows<{ families: string[]; own: string | null; of_branch: string | null }>(
    `SELECT ARRAY(${accountFamiliesSql('$1::uuid')}) AS families,
            (SELECT p.family_id FROM user_accounts u JOIN persons p ON p.id = u.person_id WHERE u.id = $1::uuid) AS own,
            (SELECT family_id FROM branches WHERE id = $2::uuid) AS of_branch`,
    [accountId, chosen.branchId || null],
  );
  if (chosen.familyId && !viewer.families.includes(chosen.familyId)) {
    throw new NotFoundException({ errorCode: 'FAMILY_NOT_FOUND', message: 'Family not found' });
  }
  if (viewer.of_branch && chosen.familyId && chosen.familyId !== viewer.of_branch) {
    throw new BadRequestException({ errorCode: 'FAMILY_BRANCH_MISMATCH', message: 'This branch belongs to another family' });
  }
  const one = viewer.of_branch ?? chosen.familyId ?? viewer.own ?? (viewer.families.length === 1 ? viewer.families[0] : null);
  if (!one) throw new BadRequestException({ errorCode: 'FAMILY_NOT_CHOSEN', message: 'Choose which family this is for' });
  return one;
}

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
