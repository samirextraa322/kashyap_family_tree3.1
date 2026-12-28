import { selectedFamilySql, requestPlace } from '../../common/family/request-place';
import { accountMinorSql, livingMinorSql } from '../../common/privacy/known-minor';
import { familiesConnectEnabled } from '../../platform/config/families-connect';
import { accountFamiliesSql } from './families';

/**
 * Connected families: who of the OTHER family an account sees. This file is the only place that decides it; the
 * wall (family-wall.ts), the person page, the tree, the photo and the search all ask {@link connectedPeople}.
 * Do not write the rule a second time.
 *
 * A connection opens when both spouses said yes, the asker confirmed who answered, the admins' time is over (or an
 * admin of each side approved) and no side objects. Through it, seen from one side ("home") towards the other:
 *
 *   who looks (home)                        the other spouse   their parents   their brothers and sisters
 *   the couple                              yes                yes             yes
 *   parents of the home spouse              yes                yes             no
 *   brothers and sisters of that spouse     yes                no              no
 *   everybody else                          no                 no              no
 *
 * That is the narrowest of the decided door and of the family circles of today (family-circles.ts). Each person's
 * own choice narrows it further, a living child is never shown, a marriage that no longer stands in either family
 * shows nothing, and a block between the two accounts concerned wins. An account that is being deleted sees nobody
 * through a connection and is not shown through one, until the deletion is cancelled.
 */
export interface ConnectedPerson {
  id: string;
  connectionId: string;
  familyId: string;
  relation: 'SPOUSE' | 'PARENT' | 'SIBLING';
  /** What the person's own field settings are read with, as for a relative inside one family. */
  circle: 'CLOSE' | 'RELATIVES';
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

type Queryable = { query(sql: string, params?: unknown[]): Promise<unknown> };

/** SQL: has this connection (alias `c`) been opened and not closed again? */
export const openConnectionSql = (c: string): string => `(${c}.status = 'ANSWERED' AND ${c}.confirmed_at IS NOT NULL AND ${c}.objected_a_at IS NULL AND ${c}.objected_b_at IS NULL
  AND (${c}.opens_at <= CURRENT_TIMESTAMP OR (${c}.approved_a_by IS NOT NULL AND ${c}.approved_b_by IS NOT NULL)))`;

/** SQL: the accounts that are this person: the record is theirs, or their membership of its family is as it. */
export const accountsOfPersonsSql = (persons: string): string => `(
  SELECT claimed_user_id AS id FROM persons WHERE id IN (${persons}) AND claimed_user_id IS NOT NULL
  UNION SELECT account_id FROM family_memberships WHERE person_id IN (${persons}) AND status = 'ACTIVE')`;

/** SQL: is one of these persons an account that is waiting to be deleted? */
export const beingDeletedSql = (persons: string): string => `EXISTS (SELECT 1 FROM user_accounts del
  WHERE del.deletion_effective_at IS NOT NULL AND del.id IN ${accountsOfPersonsSql(persons)})`;

/** SQL: has either of the two sets of accounts blocked one of the other? */
export const blockedBetweenSql = (a: string, b: string): string => `EXISTS (SELECT 1 FROM chat_blocks bl
  WHERE (bl.blocker_id IN ${a} AND bl.blocked_id IN ${b}) OR (bl.blocker_id IN ${b} AND bl.blocked_id IN ${a}))`;

/** SQL: a marriage that stands, verified, in either row order. The same marriages the family circles count. */
export const standingMarriageSql = (a: string, b: string): string => `EXISTS (SELECT 1 FROM spouse_links sm
  WHERE ((sm.person_id = ${a} AND sm.spouse_id = ${b}) OR (sm.person_id = ${b} AND sm.spouse_id = ${a}))
    AND sm.confidence = 'VERIFIED' AND (sm.status IS NULL OR sm.status IN ('CURRENT', 'WIDOWED')))`;

/** Parent links the family circles count. */
const LINKS = `SELECT l.parent_id, l.child_id FROM parent_links l
  JOIN persons lp ON lp.id = l.parent_id AND lp.is_archived = FALSE
  JOIN persons lc ON lc.id = l.child_id AND lc.is_archived = FALSE
 WHERE l.confidence = 'VERIFIED' AND l.parent_type IN ('BIOLOGICAL', 'ADOPTIVE')`;

function connectedSql(): string {
  const me = '(SELECT $1::uuid AS id)';
  return `WITH links AS NOT MATERIALIZED (${LINKS}),
  open AS (
    SELECT c.* FROM family_connections c
      JOIN families fa ON fa.id = c.family_a AND fa.status = 'ACTIVE'
      JOIN families fb ON fb.id = c.family_b AND fb.status = 'ACTIVE'
     WHERE ${openConnectionSql('c')}
       AND ${standingMarriageSql('c.a_person_id', 'c.a_spouse_id')}
       AND ${standingMarriageSql('c.b_person_id', 'c.b_spouse_id')}),
  -- Each connection seen from each side: "self" and "copy" are the home family's records of the couple, "other"
  -- is the other spouse in their own family and "other_copy" that family's record of the home spouse.
  sides AS (
    SELECT id, family_a AS home, a_person_id AS self, a_spouse_id AS copy, b_person_id AS other, b_spouse_id AS other_copy FROM open
    UNION ALL
    SELECT id, family_b, b_person_id, b_spouse_id, a_person_id, a_spouse_id FROM open),
  viewing AS (
    SELECT s.*, CASE
        WHEN m.person_id IN (s.self, s.copy) THEN 'COUPLE'
        WHEN EXISTS (SELECT 1 FROM links l WHERE l.parent_id = m.person_id AND l.child_id = s.self) THEN 'PARENT'
        WHEN EXISTS (SELECT 1 FROM links mine JOIN links theirs ON theirs.parent_id = mine.parent_id
              WHERE mine.child_id = m.person_id AND theirs.child_id = s.self) THEN 'SIBLING' END AS tier
      FROM sides s
      JOIN family_memberships m ON m.family_id = s.home AND m.account_id = $1::uuid AND m.status = 'ACTIVE' AND m.person_id IS NOT NULL${requestPlace()?.purpose !== 'JOB' && selectedFamilySql() ? ` AND m.family_id = ${selectedFamilySql()}` : ''}
      JOIN user_accounts v ON v.id = m.account_id AND v.is_active AND NOT v.is_suspended AND v.deleted_at IS NULL AND v.deletion_effective_at IS NULL
     -- Somebody who has only signed in sees nothing through a family; neither does that somebody through two.
     WHERE EXISTS (SELECT 1 FROM user_roles r WHERE r.user_id = v.id AND r.role NOT IN ('GUEST', 'REGISTERED_USER'))),
  -- A block between the couple closes the connection; one between the viewer and the other spouse closes it for them.
  allowed AS (
    SELECT * FROM viewing w WHERE w.tier IS NOT NULL
       AND NOT ${blockedBetweenSql(accountsOfPersonsSql('w.self, w.other_copy'), accountsOfPersonsSql('w.other, w.copy'))}
       AND NOT ${blockedBetweenSql(me, accountsOfPersonsSql('w.other, w.copy'))}),
  found AS (
    -- "copy" is the home family's record of the same person as "other"; an account on either is that person's.
    SELECT a.id AS connection_id, a.other AS person_id, a.copy AS also, 'SPOUSE' AS relation, a.tier FROM allowed a
    UNION ALL SELECT a.id, l.parent_id, l.parent_id, 'PARENT', a.tier FROM allowed a JOIN links l ON l.child_id = a.other
     WHERE a.tier IN ('COUPLE', 'PARENT')
    UNION ALL SELECT a.id, sib.child_id, sib.child_id, 'SIBLING', a.tier FROM allowed a
      JOIN links up ON up.child_id = a.other JOIN links sib ON sib.parent_id = up.parent_id AND sib.child_id <> a.other
     WHERE a.tier = 'COUPLE')
  SELECT f.connection_id, f.person_id, f.relation, p.family_id,
         CASE WHEN f.relation = 'SPOUSE' AND f.tier = 'COUPLE' THEN 'CLOSE' ELSE 'RELATIVES' END AS circle
    FROM found f
    JOIN persons p ON p.id = f.person_id AND p.is_archived = FALSE
    LEFT JOIN user_accounts pa ON pa.id = p.claimed_user_id
   WHERE ($2::uuid[] IS NULL OR f.person_id = ANY($2::uuid[]))
     -- Whoever belongs to that family sees it by that family's own rules, not through here.
     AND p.family_id NOT IN (${accountFamiliesSql('$1::uuid')})
     AND NOT ${livingMinorSql('p')}
     AND NOT (p.living_status <> 'DECEASED' AND ${accountMinorSql('pa')})
     AND NOT ${beingDeletedSql('f.person_id, f.also')}
     AND p.profile_visibility <> 'PRIVATE'
     AND (p.profile_visibility <> 'IMMEDIATE_FAMILY' OR (f.relation = 'SPOUSE' AND f.tier = 'COUPLE'))
     AND NOT ${blockedBetweenSql(me, accountsOfPersonsSql('p.id'))}`;
}

/**
 * The people of connected families this account sees now, by person id; only these ids when `ids` is given.
 * Nothing is kept between requests, so an undo, an objection, a block or a changed setting counts at once.
 */
export async function connectedPeople(
  db: Queryable, accountId: string | null | undefined, ids?: readonly string[],
): Promise<Map<string, ConnectedPerson>> {
  const people = new Map<string, ConnectedPerson>();
  if (!familiesConnectEnabled() || !accountId || !UUID.test(accountId) || (ids && !ids.every((id) => UUID.test(id)))) return people;
  const found = (await db.query(connectedSql(), [accountId, ids ?? null])) as {
    rows: Array<{ connection_id: string; person_id: string; relation: ConnectedPerson['relation']; family_id: string; circle: ConnectedPerson['circle'] }>;
  };
  // Seen twice (two connections, or two relations): the closer one stays.
  for (const row of found.rows) {
    if (people.get(row.person_id)?.circle === 'CLOSE') continue;
    people.set(row.person_id, {
      id: row.person_id, connectionId: row.connection_id, familyId: row.family_id, relation: row.relation, circle: row.circle,
    });
  }
  return people;
}

/** The same consent/household rule embedded in content queries, before counts and paging. */
export function connectedPeopleSql(account: string): string {
  return connectedSql().replace(/\$1::uuid/g, `(${account})::uuid`).replace(/\$2::uuid\[\]/g, 'NULL::uuid[]');
}
