import { accountPersonSql, selectedFamilySql, familySqlScopeEnabled } from '../../common/family/request-place';
import { BadRequestException, ConflictException, NotFoundException } from '@nestjs/common';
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

/** Transaction-local GUC read by migration 175 release guards. */
export const SEVERAL_FAMILIES_GUARD_GUC = 'kft.several_families_enabled';

type Queryable = { query(sql: string, params?: unknown[]): Promise<unknown> };

/**
 * Opens migration 166/175 second-place guards only for the current transaction
 * when several families is genuinely enabled (flag on and backfills complete).
 * Never sets connection-wide state and never reads request input.
 */
export async function allowSeveralFamiliesInTx(tx: Queryable): Promise<void> {
  if (!familySqlScopeEnabled()) return;
  await tx.query('SELECT set_config($1, $2, true)', [SEVERAL_FAMILIES_GUARD_GUC, 'on']);
}

export function isSeveralFamiliesGuardError(error: unknown): boolean {
  const pg = error as { code?: string; message?: string } | null;
  return pg?.code === '23514'
    && typeof pg.message === 'string'
    && pg.message.includes('Several family places are not released');
}

export function rethrowSeveralFamiliesGuardError(error: unknown): never {
  if (isSeveralFamiliesGuardError(error)) {
    throw new ConflictException({
      errorCode: 'SEVERAL_FAMILIES_NOT_ENABLED',
      message: 'Joining or starting a second family is not enabled right now.',
    });
  }
  throw error;
}

const MAIN_ADMINS = `('${Role.SUPER_ADMIN}', '${Role.CENTRAL_ADMIN}')`;

/**
 * A resolved request place narrows this rule to its selected family, including when projecting other accounts.
 * With no resolved place (switch off or account-only work), keep the legacy rule below unchanged.
 * THE RULE, as SQL that selects the family ids of the account in `account` (a parameter or a column; NULL for
 * somebody not signed in):
 *  - the families it is an active member of, has its own person in, or holds a branch role in; a Super Admin or
 *    Central Admin has the first family for that, and no role of theirs gives them another;
 *  - an account with none of these sees the family that let it in (invite, family code, relative invitation);
 *  - and somebody nobody let in, who never had anything to do with another family, sees the first, as before.
 * Code-join history gives no ordinary family read access: its dedicated routes check a live code instead.
 * Whoever joined as "place not known yet" sees no family by these last two, also after leaving or being ended.
 */
export function accountFamiliesSql(account: string): string {
  const selected = selectedFamilySql();
  if (selected) return `SELECT fm.family_id FROM family_memberships fm WHERE fm.account_id = ${account} AND fm.status = 'ACTIVE' AND fm.family_id = ${selected}`;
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
         AND NOT EXISTS (SELECT 1 FROM family_code_join_requests h WHERE h.account_id = ${account})
         AND NOT EXISTS (SELECT 1 FROM family_memberships gone WHERE gone.account_id = ${account} AND gone.family_id = door.family_id AND gone.status = 'ENDED')
         AND NOT EXISTS (SELECT 1 FROM unplaced_memberships up WHERE up.account_id = ${account} AND up.family_id = door.family_id AND up.status <> 'PLACED'))
    SELECT family_id FROM own_families
    UNION SELECT family_id FROM let_in
    UNION SELECT ${first}
     WHERE NOT EXISTS (SELECT 1 FROM own_families) AND NOT EXISTS (SELECT 1 FROM let_in)
       AND NOT EXISTS (SELECT 1 FROM family_code_join_requests h WHERE h.account_id = ${account})
       AND NOT EXISTS (SELECT 1 FROM family_memberships past WHERE past.account_id = ${account} AND past.family_id <> ${first})
       AND NOT EXISTS (SELECT 1 FROM unplaced_memberships up WHERE up.account_id = ${account} AND up.status <> 'PLACED')`;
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
    (SELECT sp.family_id FROM user_accounts su JOIN persons sp ON sp.id = ${accountPersonSql('su')} WHERE su.id = ${sender}),
    ${selectedFamilySql() ? `(SELECT sf.family_id FROM (${accountFamiliesSql(sender)}) sf)` : `(SELECT sf.family_id FROM (${accountFamiliesSql(sender)}) sf ORDER BY sf.family_id LIMIT 1)`})`;
}

/** SQL: do the two accounts belong to a family together, as far as the first of them may see? */
export const sharesFamilySql = (viewer: string, account: string): string =>
  `EXISTS (SELECT 1 FROM (${accountFamiliesSql(account)}) theirs WHERE ${inFamilySql(viewer, 'theirs.family_id')})`;

/** SQL: is the sender's own person in one of the families in `families` (a uuid[] parameter)? */
export const reportedInFamiliesSql = (account: string, families: string): string =>
  `EXISTS (SELECT 1 FROM user_accounts su JOIN persons sp ON sp.id = su.person_id WHERE su.id = ${account} AND sp.family_id = ANY(${families}::uuid[]))`;

/**
 * SQL: may this moderator read and decide a report about this sender's message? The sender shares a family with
 * them, and they are the main admin (`central`, a boolean parameter) or an admin of the sender's own family.
 */
export const mayModerateSenderSql = (viewer: string, sender: string, central: string, families: string): string =>
  `(${sharesFamilySql(viewer, sender)} AND (${central} OR ${reportedInFamiliesSql(sender, families)}))`;

/**
 * SQL: may this moderator read and decide a report about this chat message (`messageAlias` on `chat_messages`)?
 * Covers both normal member chats and chats inside an unplaced membership (`direct_key = 'unplaced:<id>:...'`),
 * where the unplaced sender has no person or family membership yet.
 */
const legacyMayModerateMessageSql = (viewer: string, messageAlias: string, central: string, families: string): string =>
  `(${mayModerateSenderSql(viewer, `${messageAlias}.sender_id`, central, families)}
    OR EXISTS (
      SELECT 1 FROM chat_conversations uc
        JOIN unplaced_memberships um ON uc.direct_key LIKE 'unplaced:' || um.id::text || ':%'
       WHERE uc.id = ${messageAlias}.conversation_id
         AND ${inFamilySql(viewer, 'um.family_id')}
         AND ((${central} AND ${firstFamilySql('um.family_id')}) OR um.family_id = ANY(${families}::uuid[]))
    )
    OR EXISTS (
      SELECT 1 FROM chat_conversations fc
        JOIN family_code_join_requests fj ON fc.direct_key LIKE 'fcjoin:' || fj.id::text || ':%'
       WHERE fc.id = ${messageAlias}.conversation_id
         AND ${inFamilySql(viewer, 'fj.family_id')}
         AND ((${central} AND ${firstFamilySql('fj.family_id')}) OR fj.family_id = ANY(${families}::uuid[]))
    ))`;

/** A shared sender never gives a moderator the other family's group history. */
export const mayModerateMessageSql = (viewer:string,messageAlias:string,central:string,families:string):string => {
  const old=legacyMayModerateMessageSql(viewer,messageAlias,central,families);
  const family=selectedFamilySql();
  return family ? `(${old} AND EXISTS(SELECT 1 FROM chat_conversations source_chat WHERE source_chat.id=${messageAlias}.conversation_id
    AND (source_chat.family_id=${family} OR (source_chat.conversation_type='DIRECT' AND source_chat.family_id IS NULL
      AND source_chat.direct_key NOT LIKE 'unplaced:%' AND source_chat.direct_key NOT LIKE 'fcjoin:%'))))` : old;
};

/**
 * SQL: true when a chat message is hidden from a viewer because its sender OR the inviter of its unplaced
 * membership is behind a private branch (`hiddenPersons` and `hiddenAccounts` are uuid[] parameters).
 */
export const chatMessageHiddenByBranchSql = (messageAlias: string, hiddenPersons: string, hiddenAccounts: string): string =>
  `(${messageAlias}.sender_id = ANY(${hiddenAccounts}::uuid[])
    OR EXISTS (
      SELECT 1 FROM chat_conversations hc
        JOIN unplaced_memberships hm ON hc.direct_key LIKE 'unplaced:' || hm.id::text || ':%'
       WHERE hc.id = ${messageAlias}.conversation_id
         AND ((hm.inviter_person_id IS NOT NULL AND hm.inviter_person_id = ANY(${hiddenPersons}::uuid[]))
           OR hm.inviter_user_id = ANY(${hiddenAccounts}::uuid[]))
    )
    OR EXISTS (
      SELECT 1 FROM chat_conversations hf
        JOIN family_code_join_requests hfj ON hf.direct_key LIKE 'fcjoin:' || hfj.id::text || ':%'
       WHERE hf.id = ${messageAlias}.conversation_id
         AND ((hfj.target_person_id IS NOT NULL AND hfj.target_person_id = ANY(${hiddenPersons}::uuid[]))
           OR (hfj.relative_person_id IS NOT NULL AND hfj.relative_person_id = ANY(${hiddenPersons}::uuid[])))
    ))`;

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
  const selected = selectedFamilySql();
  const rows = async <T>(sql: string, params: unknown[]) => ((await db.query(sql, params)) as { rows: T[] }).rows;
  const [viewer] = await rows<{ families: string[]; own: string | null; of_branch: string | null }>(
    `SELECT ARRAY(${accountFamiliesSql('$1::uuid')}) AS families,
            ${selectedFamilySql() ?? '(SELECT p.family_id FROM user_accounts u JOIN persons p ON p.id = u.person_id WHERE u.id = $1::uuid)'} AS own,
            (SELECT family_id FROM branches WHERE id = $2::uuid) AS of_branch`,
    [accountId, chosen.branchId || null],
  );
  if ((chosen.familyId && !viewer.families.includes(chosen.familyId))
    || (selected && chosen.branchId && (!viewer.of_branch || !viewer.families.includes(viewer.of_branch)))) {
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
  selectedFamilySql() ? `(SELECT family_id FROM (${accountFamiliesSql(`${param}::uuid`)}) selected_place)`
    : `COALESCE((SELECT p.family_id FROM user_accounts u JOIN persons p ON p.id = u.person_id WHERE u.id = ${param}::uuid), '${FIRST_FAMILY_ID}'::uuid)`;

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
  const gone = (await tx.query(
    `UPDATE family_memberships SET status = 'ENDED', person_id = NULL, role = 'MEMBER', ended_at = NOW(), updated_at = NOW()
      WHERE person_id = $2 AND account_id <> $1 RETURNING account_id, family_id`,
    [accountId, personId],
  )) as { rows?: { account_id: string; family_id: string }[] };
  for (const was of gone.rows ?? []) {
    await syncFamilyAdminRoles(tx, was.account_id, was.family_id);
    await forgetBranchPlaces(tx, was.account_id, was.family_id);
  }
  await allowSeveralFamiliesInTx(tx);
  try {
    await tx.query(
      `INSERT INTO family_memberships AS m (account_id, family_id, person_id, role)
       SELECT $1::uuid, p.family_id, p.id, CASE WHEN p.family_id = '${FIRST_FAMILY_ID}' THEN ${firstFamilyRoleSql('$1')} ELSE 'MEMBER' END
         FROM persons p WHERE p.id = $2
       ON CONFLICT (account_id, family_id) DO UPDATE SET person_id = EXCLUDED.person_id, status = 'ACTIVE', ended_at = NULL, updated_at = NOW(),
         role = CASE WHEN m.family_id = '${FIRST_FAMILY_ID}' THEN EXCLUDED.role ELSE m.role END`,
      [accountId, personId],
    );
  } catch (error) {
    rethrowSeveralFamiliesGuardError(error);
  }
}

/** The account has just been taken off this person, so it leaves that family. Its other families stay. */
export async function endMembership(tx: Queryable, accountId: string, personId: string): Promise<void> {
  await assertNoFamilyLeftOwnerless(tx, accountId, personId);
  const gone = (await tx.query(
    `UPDATE family_memberships SET status = 'ENDED', person_id = NULL, role = 'MEMBER', ended_at = NOW(), updated_at = NOW()
      WHERE account_id = $1 AND person_id = $2 RETURNING family_id`,
    [accountId, personId],
  )) as { rows?: { family_id: string }[] };
  for (const was of gone.rows ?? []) {
    await syncFamilyAdminRoles(tx, accountId, was.family_id);
    await forgetBranchPlaces(tx, accountId, was.family_id);
  }
}

/**
 * Whoever leaves a family stops looking after its branches, and their offer to do so goes. Nothing shows such a
 * row while they are away, so nobody could remove it, and it would make them an admin again on coming back.
 */
export async function forgetBranchPlaces(tx: Queryable, accountId: string, familyId: string): Promise<void> {
  if (familySqlScopeEnabled()) {
    await tx.query(`UPDATE chat_participants p SET left_at=COALESCE(p.left_at,NOW())
      FROM chat_conversations c WHERE c.id=p.conversation_id AND c.family_id=$2 AND p.user_id=$1
        AND p.left_at IS NULL`,[accountId,familyId]);
  }
  for (const table of ['family_branch_admins', 'family_branch_admin_offers']) {
    await tx.query(`DELETE FROM ${table} t USING family_branches b WHERE b.id = t.branch_id AND t.account_id = $1 AND b.family_id = $2`,
      [accountId, familyId]);
  }
  // Nor may an undo put them back: they leave both sides of every change that can still be taken back.
  const without = (side: string) => `jsonb_set(${side}, '{admins}', COALESCE((SELECT jsonb_agg(one.a ORDER BY one.n)
    FROM jsonb_array_elements(${side}->'admins') WITH ORDINALITY AS one(a, n) WHERE one.a->>'account_id' <> $1::text), '[]'::jsonb))`;
  await tx.query(`UPDATE family_branch_changes SET before = ${without('before')}, after = ${without('after')}
    WHERE family_id = $2 AND undone_at IS NULL`, [accountId, familyId]);
}

/**
 * The owner of a family somebody else is still in does not go without handing over first. `personId` keeps to the
 * family of that record; without it every family of the account is asked about. The first family's owners are the
 * app-wide Super Admins, whose roles decide.
 */
export async function assertNoFamilyLeftOwnerless(tx: Queryable, accountId: string, personId: string | null = null): Promise<void> {
  const found = (await tx.query(
    `SELECT 1 FROM family_memberships mine
      WHERE mine.account_id = $1 AND mine.role = 'OWNER' AND mine.status = 'ACTIVE' AND mine.family_id <> '${FIRST_FAMILY_ID}'
        AND ($2::uuid IS NULL OR mine.person_id = $2::uuid)
        AND EXISTS (SELECT 1 FROM family_memberships other
              WHERE other.family_id = mine.family_id AND other.account_id <> mine.account_id AND other.status = 'ACTIVE')
      FOR UPDATE OF mine`,
    [accountId, personId],
  )) as { rows?: unknown[] };
  if (found.rows?.length) {
    throw new ConflictException({
      errorCode: 'FAMILY_HAND_OVER_FIRST',
      message: 'You own a family that others are in. Make somebody else its owner first.',
      messageNepali: 'तपाईंको परिवारमा अरू पनि हुनुहुन्छ। पहिले अर्को व्यक्तिलाई परिवारको प्रमुख बनाउनुहोस्।',
    });
  }
}

/**
 * A deletion that is due is carried out, whatever joined the family since it was asked for: each family the account
 * owns goes to its longest-standing admin, else its longest-standing member who is not a protected minor. A family
 * nobody else is in stays as it is, without an owner.
 */
export async function passOnFamilies(tx: Queryable, accountId: string): Promise<void> {
  const owned = (await tx.query(
    `SELECT family_id FROM family_memberships WHERE account_id = $1 AND role = 'OWNER' AND status = 'ACTIVE'
        AND family_id <> '${FIRST_FAMILY_ID}' FOR UPDATE`,
    [accountId],
  )) as { rows?: { family_id: string }[] };
  for (const { family_id: familyId } of owned.rows ?? []) {
    const next = (await tx.query(
      `SELECT m.account_id FROM family_memberships m JOIN persons p ON p.id = m.person_id JOIN user_accounts u ON u.id = m.account_id
        WHERE m.family_id = $1 AND m.account_id <> $2 AND m.status = 'ACTIVE' AND p.is_minor_protected = FALSE
          AND u.is_active AND NOT u.is_suspended AND u.deleted_at IS NULL AND u.deletion_effective_at IS NULL
        ORDER BY m.role = 'ADMIN' DESC, m.created_at, m.account_id LIMIT 1`,
      [familyId, accountId],
    )) as { rows?: { account_id: string }[] };
    const successor = next.rows?.[0]?.account_id;
    if (!successor) continue;
    for (const [account, role] of [[accountId, 'MEMBER'], [successor, 'OWNER']]) {
      await tx.query('UPDATE family_memberships SET role = $3, updated_at = NOW() WHERE account_id = $1 AND family_id = $2', [account, familyId, role]);
      await syncFamilyAdminRoles(tx, account, familyId);
    }
  }
}

/**
 * Keeps the branch rows of an owner or admin in step with their membership: BRANCH_ADMIN on each branch of the
 * family, marked as the family's own. So every branch rule of today answers for them, inside their family only.
 * Call it after any change of a membership's role or status.
 */
export async function syncFamilyAdminRoles(tx: Queryable, accountId: string, familyId: string): Promise<void> {
  if (familyId === FIRST_FAMILY_ID) return;
  await tx.query(
    `DELETE FROM user_roles r USING branches b
      WHERE r.user_id = $1 AND r.family_grant AND r.branch_id = b.id AND b.family_id = $2`,
    [accountId, familyId],
  );
  await tx.query(
    `INSERT INTO user_roles (user_id, role, branch_id, family_grant)
     SELECT m.account_id, '${Role.BRANCH_ADMIN}', b.id, TRUE FROM family_memberships m JOIN branches b ON b.family_id = m.family_id
      WHERE m.account_id = $1 AND m.family_id = $2 AND m.status = 'ACTIVE' AND m.role IN ('OWNER', 'ADMIN')
        AND NOT EXISTS (SELECT 1 FROM user_roles has
              WHERE has.user_id = m.account_id AND has.branch_id = b.id AND has.role = '${Role.BRANCH_ADMIN}')`,
    [accountId, familyId],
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
