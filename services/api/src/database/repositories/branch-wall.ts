import { familiesConnectEnabled } from '../../platform/config/families-connect';
import { pureRequestRead, requestPrivateBranches, requestRead } from '../request-query-budget';
import { accountPersonSql, selectedFamilySql, requestPlace } from '../../common/family/request-place';
import { Role } from '@kashyap/contracts';
import { accountsOfPersonsSql, blockedBetweenSql, connectedPeople, connectedPeopleSql } from './family-door';

/**
 * Family branches (docs/20-Many-Families-Plan.md, "Branches"): who belongs to a branch, and whom a private branch
 * hides. This file is the only place that decides either; the wall (modules/auth/family-wall.ts) and every list
 * ask it. Do not write the rule a second time.
 *
 * WHO BELONGS. Everybody below one of the branch's starting people (its first ancestor, and lines moved in),
 * stopping where another branch starts; and their husbands and wives who have no branch by descent of their own.
 * Somebody below two branches belongs to both. It is worked out each time, so a child added later is in at once.
 *
 * WHAT A PRIVATE BRANCH HIDES. Its people from everybody who is not one of them; and from its people, the living
 * people of the family's other branches. Never hidden: a branch's first ancestor, people in no branch (the shared
 * ancestors among them), the viewer's own record, and connected households — spouse, parents, children, brothers
 * and sisters; the spouse's parents, brothers and sisters; and the same seen from their side. A block between the
 * two accounts closes that door. The rule only ever hides: what a connected relative then sees is decided as before.
 *
 * A link that is not verified puts nobody inside (it opens nothing), but does keep the person at its far end
 * private.
 */
type Queryable = { query(sql: string, params?: unknown[]): Promise<unknown> };

const SURE_PARENT = (l: string) => `(${l}.confidence = 'VERIFIED' AND ${l}.parent_type IN ('BIOLOGICAL', 'ADOPTIVE'))`;
const STANDING = (s: string) => `(${s}.status IS NULL OR ${s}.status IN ('CURRENT', 'WIDOWED'))`;

/**
 * CTEs for `WITH RECURSIVE`: broots, bdown and bmembers(branch_id, person_id, sure, private) of the families that
 * `families` selects. `sure`: by verified links only.
 * Endpoint/person probes are fenced; the PK checks deliberately add no archive or visibility filter.
 */
export const branchMembershipCtes = (families: string): string => `
  broots AS (
    SELECT r.branch_id, r.person_id, r.is_first, b.is_private, b.family_id FROM family_branch_roots r
      JOIN family_branches b ON b.id = r.branch_id AND b.status = 'ACTIVE'
     WHERE b.family_id IN (${families})),
  bdown(branch_id, person_id, sure, private) AS (
    SELECT branch_id, person_id, TRUE, is_private FROM broots
    UNION
    SELECT d.branch_id, p.id, d.sure AND ${SURE_PARENT('l')}, d.private
      FROM bdown d CROSS JOIN LATERAL (SELECT * FROM parent_links WHERE parent_id = d.person_id OFFSET 0) l
        CROSS JOIN LATERAL (SELECT id FROM persons WHERE id = l.child_id OFFSET 0) p
     WHERE NOT EXISTS (SELECT 1 FROM broots r WHERE r.person_id = l.child_id)),
  bmarried AS (
    SELECT person_id AS one, spouse_id AS other, status, confidence FROM spouse_links
    UNION ALL SELECT spouse_id, person_id, status, confidence FROM spouse_links),
  bmembers AS (
    SELECT branch_id, person_id, sure, private FROM bdown
    UNION
    SELECT d.branch_id, p.id, d.sure AND s.confidence = 'VERIFIED' AND ${STANDING('s')}, d.private
      FROM bdown d CROSS JOIN LATERAL (
        SELECT spouse_id AS other, status, confidence FROM (SELECT spouse_id, status, confidence FROM spouse_links WHERE person_id = d.person_id OFFSET 0) forward
        UNION ALL SELECT person_id, status, confidence FROM (SELECT person_id, status, confidence FROM spouse_links WHERE spouse_id = d.person_id OFFSET 0) reverse
      ) s CROSS JOIN LATERAL (SELECT id FROM persons WHERE id = s.other OFFSET 0) p
     WHERE (s.status IS NULL OR s.status NOT IN ('DIVORCED', 'CANCELLED'))
       AND NOT EXISTS (SELECT 1 FROM bdown own WHERE own.person_id = s.other AND own.sure))`;

/** One branch graph and set-based household expansion for the supplied readers. */
function hiddenReadersSql(readers: string, targets?: string, batch = false, families?: string): string {
  const family = families ? undefined : selectedFamilySql();
  return `WITH RECURSIVE
  readers AS MATERIALIZED (${readers}),
  ${targets ? `targets AS MATERIALIZED (${targets}),` : ''}
  walled AS (SELECT DISTINCT family_id FROM family_branches WHERE status='ACTIVE' AND is_private${family ? ` AND family_id = ${family}` : families ? ` AND family_id IN (${families})` : ''}),
  ${branchMembershipCtes('SELECT family_id FROM walled')},
  me AS (
    SELECT ${families ? 'r.family_id' : 'r.id'} AS viewer_id, fm.person_id AS id FROM readers r JOIN family_memberships fm ON fm.account_id=r.id
      WHERE fm.status='ACTIVE' AND fm.person_id IS NOT NULL${family ? ` AND fm.family_id = ${family}` : families ? ' AND fm.family_id=r.family_id' : ''}
    ${family || families ? '' : 'UNION SELECT r.id,u.person_id FROM readers r JOIN user_accounts u ON u.id=r.id WHERE u.person_id IS NOT NULL'}),
  mine AS (SELECT DISTINCT me.viewer_id,m.branch_id FROM bmembers m JOIN me ON me.id=m.person_id WHERE m.sure),
  closed AS (SELECT DISTINCT me.viewer_id,p.family_id FROM bmembers m JOIN me ON me.id=m.person_id
    JOIN persons p ON p.id=m.person_id WHERE m.private),
  behind AS (
    SELECT ${families ? 'r.family_id' : 'r.id'} AS viewer_id,m.person_id FROM readers r CROSS JOIN bmembers m WHERE m.private${families ? '\n      AND EXISTS(SELECT 1 FROM persons p WHERE p.id=m.person_id AND p.family_id=r.family_id)' : ''}
      ${targets ? 'AND m.person_id IN (SELECT person_id FROM targets)' : ''}
      AND NOT EXISTS(SELECT 1 FROM mine x WHERE x.viewer_id=${families ? 'r.family_id' : 'r.id'} AND x.branch_id=m.branch_id)
    UNION SELECT c.viewer_id,m.person_id FROM closed c JOIN persons p ON p.family_id=c.family_id
      JOIN bmembers m ON m.person_id=p.id WHERE p.living_status<>'DECEASED'
      ${targets ? 'AND m.person_id IN (SELECT person_id FROM targets)' : ''}
      AND NOT EXISTS(SELECT 1 FROM bmembers x JOIN mine own ON own.branch_id=x.branch_id
        WHERE own.viewer_id=c.viewer_id AND x.person_id=m.person_id)),
  plinks AS (SELECT l.parent_id,l.child_id FROM parent_links l WHERE ${SURE_PARENT('l')}),
  couples AS (SELECT s.one,s.other FROM bmarried s WHERE s.confidence='VERIFIED' AND ${STANDING('s')}),
  sp AS (SELECT me.viewer_id,c.other AS id FROM couples c JOIN me ON me.id=c.one),
  par AS (SELECT me.viewer_id,l.parent_id AS id FROM plinks l JOIN me ON me.id=l.child_id),
  kid AS (SELECT me.viewer_id,l.child_id AS id FROM plinks l JOIN me ON me.id=l.parent_id),
  sib AS (SELECT par.viewer_id,l.child_id AS id FROM plinks l JOIN par ON par.id=l.parent_id),
  near AS (
    SELECT * FROM sp UNION SELECT * FROM par UNION SELECT * FROM kid UNION SELECT * FROM sib
    UNION SELECT sp.viewer_id,l.parent_id FROM plinks l JOIN sp ON sp.id=l.child_id
    UNION SELECT sp.viewer_id,other_child.child_id FROM sp JOIN plinks up ON up.child_id=sp.id JOIN plinks other_child ON other_child.parent_id=up.parent_id
    UNION SELECT sib.viewer_id,c.other FROM couples c JOIN sib ON sib.id=c.one
    UNION SELECT kid.viewer_id,c.other FROM couples c JOIN kid ON kid.id=c.one
    UNION SELECT kid.viewer_id,l.parent_id FROM couples c JOIN kid ON kid.id=c.one JOIN plinks l ON l.child_id=c.other),
  ${batch ? `near_accounts AS MATERIALIZED (
    SELECT n.viewer_id,n.id,p.claimed_user_id AS account_id FROM near n JOIN persons p ON p.id=n.id WHERE p.claimed_user_id IS NOT NULL
    UNION SELECT n.viewer_id,n.id,m.account_id FROM near n JOIN family_memberships m ON m.person_id=n.id WHERE m.status='ACTIVE'),
  blocked_near AS MATERIALIZED (
    SELECT DISTINCT n.viewer_id,n.id FROM near_accounts n ${families ? 'JOIN readers reader ON reader.family_id=n.viewer_id ' : ''}JOIN chat_blocks bl
      ON (bl.blocker_id=${families ? 'reader.id' : 'n.viewer_id'} AND bl.blocked_id=n.account_id) OR (bl.blocker_id=n.account_id AND bl.blocked_id=${families ? 'reader.id' : 'n.viewer_id'})),
  connected AS MATERIALIZED (SELECT n.viewer_id,n.id FROM near n
    WHERE NOT EXISTS(SELECT 1 FROM blocked_near b WHERE b.viewer_id=n.viewer_id AND b.id=n.id))`
    : `connected AS (SELECT n.viewer_id,n.id FROM near n WHERE NOT ${blockedBetweenSql('(SELECT n.viewer_id AS id)', accountsOfPersonsSql('n.id'))})`}
  SELECT b.viewer_id,b.person_id FROM behind b
   WHERE b.person_id NOT IN (SELECT person_id FROM broots WHERE is_first)
     AND NOT EXISTS(SELECT 1 FROM me WHERE me.viewer_id=b.viewer_id AND me.id=b.person_id)
     AND NOT EXISTS(SELECT 1 FROM connected c WHERE c.viewer_id=b.viewer_id AND c.id=b.person_id)`;
}

/** SQL that selects the person ids a private branch hides from the account (NULL: a visitor).
 * Batch feeds materialize household accounts before checking blocks, instead of repeating correlated sets. */
export function hiddenPersonsSql(account: string, batch = false): string {
  return `SELECT person_id FROM (${hiddenReadersSql(`SELECT ${account} AS id`, undefined, batch)}) hidden_reader`;
}

/** One canonical branch/household walk for all live places, partitioned by family. */
export function feedHiddenPeopleSql(account:string, families:string):string {
  return `SELECT viewer_id AS family_id,person_id FROM (${hiddenReadersSql(
    `SELECT ${account} AS id,family_id FROM (${families}) feed_families`,undefined,true,families,
  )}) hidden_families`;
}

/** The graph SQL stays here with the other branch rules. All runtime values are
 * parameters; only this application's SQL is quoted as the function's first arg.
 * PL/pgSQL prevents the graph's estimates from inflating every caller's plan. */
function eventHostGraphSql(): string {
  const hosts = 'SELECT DISTINCT host_user_id AS id FROM calendar_events WHERE $2::uuid IS NULL OR id=$2::uuid';
  return `WITH hosts AS MATERIALIZED (${hosts}), reader_hidden AS MATERIALIZED (${hiddenReadersSql(
    `SELECT id FROM user_accounts WHERE ($1::uuid IS NULL OR id=$1::uuid) AND EXISTS(SELECT 1 FROM family_branches WHERE status='ACTIVE' AND is_private)`,
    'SELECT u.person_id FROM user_accounts u JOIN hosts h ON h.id=u.id WHERE u.person_id IS NOT NULL UNION SELECT fm.person_id FROM family_memberships fm JOIN hosts h ON h.id=fm.account_id WHERE fm.person_id IS NOT NULL',
  )})
  SELECT h.viewer_id,host.id FROM reader_hidden h JOIN user_accounts host ON host.person_id=h.person_id JOIN hosts selected ON selected.id=host.id
  UNION SELECT h.viewer_id,fm.account_id FROM reader_hidden h JOIN family_memberships fm ON fm.person_id=h.person_id JOIN hosts selected ON selected.id=fm.account_id`;
}

/** Uncorrelated: PostgreSQL hashes these pairs once per predicate, in the same
 * statement snapshot as the event rows. There is no cross-statement cache. */
export function hiddenEventHostsSql(viewer?: string, event?: string): string {
  const graph = eventHostGraphSql().replace(/'/g, "''");
  return `SELECT viewer_id,host_id FROM calendar_hidden_event_hosts('${graph}',${viewer ?? 'NULL::uuid'},${event ?? 'NULL::uuid'})`;
}

/** branchHidden asked the other way round: which of these accounts a private branch keeps this person from, in one statement. */
export async function accountsNotShown(db: Queryable, accountIds: readonly string[], personId: string): Promise<string[]> {
  if (!(await anyPrivateBranch(db))) return [];
  const found = (await db.query(
    `SELECT viewer_id FROM (${hiddenReadersSql('SELECT unnest($1::uuid[]) AS id', 'SELECT $2::uuid AS person_id', true)}) hidden_from
      WHERE person_id = $2::uuid`, [accountIds, personId])) as { rows: Array<{ viewer_id: string }> };
  return found.rows.map((r) => r.viewer_id);
}

export interface BranchHidden {
  /** Person ids. */
  persons: string[];
  /** The accounts behind them. */
  accounts: string[];
}

const NOTHING: BranchHidden = { persons: [], accounts: [] };

/** Is any branch private? While none is, nothing below does anything and every answer is as before. */
export async function anyPrivateBranch(db: Queryable): Promise<boolean> {
  const known = requestPrivateBranches();
  if (known !== undefined) return known;
  const found = (await db.query("SELECT EXISTS(SELECT 1 FROM family_branches WHERE is_private) AS found")) as { rows?: Array<{ found: boolean }> };
  return found.rows?.[0]?.found === true;
}

/**
 * Whom private branches hide from this account now. Nothing is kept between requests. `anyPrivate`: the answer of
 * anyPrivateBranch when this same request has just asked it, so that it is not a second trip to the database.
 */
export async function branchHidden(db: Queryable, accountId: string | null | undefined, anyPrivate?: boolean): Promise<BranchHidden> {
  return requestRead(`branchHidden:${accountId ?? ''}:${requestPlace()?.familyId ?? ''}`, () => readBranchHidden(db, accountId, anyPrivate));
}

async function readBranchHidden(db: Queryable, accountId: string | null | undefined, anyPrivate?: boolean): Promise<BranchHidden> {
  if (!(anyPrivate ?? (await anyPrivateBranch(db)))) return NOTHING;
  const found = (await pureRequestRead(() => db.query(
    branchHiddenRowsSql('$1::uuid'),
    [accountId || null],
  ))) as { rows: Array<{ id: string; account: boolean }> };
  if (!found.rows.length) return NOTHING;
  // The connected households of two families stay open through the wall too (family-door.ts).
  const open = new Set((await connectedPeople(db, accountId)).keys());
  if (open.size) {
    const theirs = (await db.query(
      connectedAccountsSql('$1::uuid[]'), [[...open]])) as { rows: Array<{ id: string }> };
    for (const row of theirs.rows) open.add(row.id);
  }
  return {
    persons: found.rows.filter((r) => !r.account && !open.has(r.id)).map((r) => r.id),
    accounts: found.rows.filter((r) => r.account && r.id !== accountId && !open.has(r.id)).map((r) => r.id),
  };
}

/**
 * What a change of the tree must not take away: each person a private branch of the family can hide, with that
 * branch, as "branch person". First ancestors are never hidden, so they are not in it.
 */
export async function hideable(db: Queryable, familyId: string): Promise<Array<{ branchId: string; personId: string }>> {
  return ((await db.query(
    `WITH RECURSIVE ${branchMembershipCtes('$1::uuid')}
     SELECT DISTINCT branch_id AS "branchId", person_id AS "personId" FROM bmembers
      WHERE private AND person_id NOT IN (SELECT person_id FROM broots WHERE is_first)`, [familyId])) as
    { rows: Array<{ branchId: string; personId: string }> }).rows;
}

/** The branches of the family this account belongs to by verified links. */
export async function branchesOfAccount(db: Queryable, familyId: string, accountId: string): Promise<Set<string>> {
  const found = (await db.query(
    `WITH RECURSIVE ${branchMembershipCtes('$1::uuid')}
     SELECT DISTINCT m.branch_id AS id FROM bmembers m JOIN family_memberships fm ON fm.person_id = m.person_id
      WHERE fm.account_id = $2 AND fm.status = 'ACTIVE' AND m.sure`, [familyId, accountId])) as { rows: Array<{ id: string }> };
  return new Set(found.rows.map((r) => r.id));
}

/**
 * SQL that selects the first ancestors of private branches the account is not in. They stay visible to everybody,
 * but nobody outside may write to them: a child or a marriage added there would walk into the branch.
 */
export const guardedAncestorsSql = (account: string): string => `WITH RECURSIVE
  walled AS (SELECT DISTINCT family_id FROM family_branches WHERE status = 'ACTIVE' AND is_private${selectedFamilySql() ? ` AND family_id = ${selectedFamilySql()}` : ''}),
  ${branchMembershipCtes('SELECT family_id FROM walled')}
  SELECT r.person_id FROM broots r WHERE r.is_private AND r.is_first AND r.branch_id NOT IN (
    SELECT m.branch_id FROM bmembers m JOIN family_memberships fm ON fm.person_id = m.person_id
     WHERE fm.account_id = ${account} AND fm.status = 'ACTIVE' AND m.sure)`;

/*
 * Requests that wait for somebody's decision ("this is me", additions, corrections). One is about, by or naming
 * its people; who is shown it, and who of a private branch decides it, is decided here and nowhere else.
 */

/** Keys of a change request's proposal that name a person already in the tree. */
export const NAMING_KEYS = [
  'childPersonId', 'parentPersonId', 'parentId', 'spousePersonId', 'spouseId', 'secondaryPersonId', 'mergedPersonId',
  'invitedPersonId', 'relativePersonId', 'secondParentPersonId',
] as const;

/** What the admins of a private branch may decide about their own people: what concerns those people only. */
export const BRANCH_DECIDES = [
  'EDIT_PERSON', 'RECORD_DEATH', 'ADD_PARENT', 'ADD_CHILD', 'ADD_SPOUSE', 'ADD_PARENT_LINK', 'ADD_SPOUSE_LINK',
  'REMOVE_PARENT_LINK', 'REMOVE_SPOUSE_LINK', 'MEMORIAL',
];

/** SQL, true when the change request `r` is about, by or naming somebody in these lists (uuid[] parameters). */
export const hiddenChangeSql = (r: string, persons: string, accounts: string): string =>
  `(COALESCE(${r}.target_person_id = ANY(${persons}), FALSE) OR ${r}.requester_user_id = ANY(${accounts})
    OR EXISTS(SELECT 1 FROM jsonb_each_text(COALESCE(${r}.proposed_changes, '{}'::jsonb)) named
               WHERE named.key IN (${NAMING_KEYS.map((key) => `'${key}'`).join(', ')}) AND lower(named.value) = ANY((${persons})::text[])))`;

/** The same for a change request already read. */
export const namesHidden = (
  request: { target_person_id?: string | null; requester_user_id: string; proposed_changes?: unknown }, behind: BranchHidden,
): boolean => {
  const changes = (request.proposed_changes ?? {}) as Record<string, unknown>;
  return behind.accounts.includes(request.requester_user_id) ||
    [request.target_person_id, ...NAMING_KEYS.map((key) => changes[key])]
      .some((id) => typeof id === 'string' && behind.persons.includes(id.toLowerCase()));
};

export type RequestKind = 'change' | 'claim';

export interface RequestBranch {
  /** One of its people, or the one who sent it, belongs to a private branch. */
  inside: boolean;
  /** Accounts that look after a private branch holding the person it is about, and may decide it. */
  admins: string[];
  /** The records branch and family of the person it is about. */
  recordsBranch: string | null;
  familyId: string | null;
  persons: string[];
  asker: string | null;
}

const UUID_TEXT = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const NO_BRANCH: RequestBranch = { inside: false, admins: [], recordsBranch: null, familyId: null, persons: [], asker: null };

/** Which private branches a waiting request is inside. While no branch is private: none. */
export async function requestBranch(db: Queryable, kind: RequestKind, requestId: string): Promise<RequestBranch> {
  if (!UUID_TEXT.test(requestId) || !(await anyPrivateBranch(db))) return NO_BRANCH;
  const request = kind === 'claim'
    ? `SELECT c.target_person_id AS about, c.claimant_user_id AS asker, NULL::jsonb AS changes, NULL::text AS type
         FROM profile_claims c WHERE c.id = $1`
    : `SELECT CASE WHEN r.request_type = 'ADD_ME'
                THEN COALESCE(r.proposed_changes->>'invitedPersonId', r.proposed_changes->>'relativePersonId')::uuid
                ELSE r.target_person_id END AS about,
              r.requester_user_id AS asker, r.proposed_changes AS changes, r.request_type::text AS type
         FROM genealogy_change_requests r WHERE r.id = $1`;
  const found = (await db.query(
    `WITH RECURSIVE
      req AS (${request}),
      walled AS (SELECT DISTINCT family_id FROM family_branches WHERE status = 'ACTIVE' AND is_private),
      ${branchMembershipCtes('SELECT family_id FROM walled')},
      named(id) AS (
        SELECT about::text FROM req WHERE about IS NOT NULL
        UNION SELECT lower(n.value) FROM req, jsonb_each_text(COALESCE(req.changes, '{}'::jsonb)) n
         WHERE n.key = ANY($2::text[])),
      asking AS (
        SELECT fm.person_id AS id FROM family_memberships fm, req WHERE fm.account_id = req.asker AND fm.status = 'ACTIVE'
        UNION SELECT u.person_id FROM user_accounts u, req WHERE u.id = req.asker),
      holds AS (SELECT DISTINCT m.branch_id FROM bmembers m, req
                 WHERE m.private AND m.person_id = req.about AND (req.type IS NULL OR req.type = ANY($3::text[])))
    SELECT EXISTS (SELECT 1 FROM bmembers m JOIN named ON named.id = m.person_id::text WHERE m.private)
             OR EXISTS (SELECT 1 FROM bmembers m JOIN asking ON asking.id = m.person_id WHERE m.private) AS inside,
           ARRAY(SELECT DISTINCT a.account_id::text FROM family_branch_admins a
                   JOIN holds h ON h.branch_id = a.branch_id
                   JOIN family_memberships fm ON fm.account_id = a.account_id AND fm.status = 'ACTIVE'
                   JOIN bmembers m ON m.branch_id = a.branch_id AND m.person_id = fm.person_id AND m.sure) AS admins,
           (SELECT p.branch_id FROM persons p, req WHERE p.id = req.about) AS "recordsBranch",
           (SELECT p.family_id FROM persons p, req WHERE p.id = req.about) AS "familyId",
           ARRAY(SELECT id FROM named) AS persons,
           (SELECT asker FROM req) AS asker`,
    [requestId, NAMING_KEYS, BRANCH_DECIDES],
  )) as { rows?: RequestBranch[] };
  const row = found.rows?.[0];
  if (!row) return NO_BRANCH;
  return { ...row, inside: row.inside === true, admins: row.recordsBranch ? row.admins ?? [] : [], persons: row.persons ?? [] };
}

/** May this account be shown the request at all: nobody in it, and not its sender, is hidden from them. */
export async function seesRequest(db: Queryable, accountId: string, request: RequestBranch): Promise<boolean> {
  if (!request.persons.length && !request.asker) return true;
  const behind = await branchHidden(db, accountId);
  return !request.persons.some((id) => behind.persons.includes(id)) && !(request.asker && behind.accounts.includes(request.asker));
}

/** Does the account look after a private branch (of this family, when named)? */
export async function looksAfterPrivateBranch(db: Queryable, accountId: string, familyId: string | null = null): Promise<boolean> {
  if (!(await anyPrivateBranch(db))) return false;
  const found = (await db.query(
    `SELECT 1 FROM family_branch_admins a
       JOIN family_branches b ON b.id = a.branch_id AND b.is_private AND b.status = 'ACTIVE'
       JOIN family_memberships m ON m.account_id = a.account_id AND m.family_id = b.family_id AND m.status = 'ACTIVE'
      WHERE a.account_id = $1 AND ($2::uuid IS NULL OR b.family_id = $2::uuid) LIMIT 1`,
    [accountId, familyId],
  )) as { rows?: unknown[] };
  return !!found.rows?.length;
}

export interface BranchReviewer {
  /** Set on an actor who decides this one request as an admin of the private branch it is about. */
  forBranch?: boolean;
}

/**
 * The actor for this one request: an admin of the private branch it is about holds, for it, what an admin of the
 * record's branch holds, so every rule of the review itself applies to them unchanged. Anybody else: as they are.
 * Ask it only when the actor's own roles do not already answer.
 */
export async function asBranchReviewer<T extends {
  id: string; roles: Role[]; roleAssignments?: Array<{ role: Role; branchId?: string | null; familyId?: string | null }>;
}>(db: Queryable, actor: T, kind: RequestKind, requestId: string): Promise<T & BranchReviewer> {
  const request = await requestBranch(db, kind, requestId);
  if (!request.admins.includes(actor.id) || !(await seesRequest(db, actor.id, request))) return actor;
  return {
    ...actor,
    forBranch: true,
    roles: [...new Set([...actor.roles, Role.BRANCH_ADMIN])],
    roleAssignments: [...(actor.roleAssignments ?? []),
      { role: Role.BRANCH_ADMIN, branchId: request.recordsBranch, familyId: request.familyId }],
  };
}

/** Set projection of branchHidden's exact hidden-person and connected-household rules.
 * No authority is retained beyond this statement. The account expression is internal SQL. */
export function branchHiddenSql(account: string): string {
  const connected = familiesConnectEnabled() ? connectedPeopleSql(account) :
    'SELECT NULL::uuid AS person_id WHERE FALSE';
  return `WITH found AS MATERIALIZED (SELECT * FROM (${branchHiddenRowsSql(account)}) hidden
      WHERE EXISTS(SELECT 1 FROM family_branches WHERE is_private)),
    connected AS MATERIALIZED (${connected}),
    open AS MATERIALIZED (
      SELECT person_id AS id FROM connected
      UNION ${connectedAccountsSql('ARRAY(SELECT person_id FROM connected)')})
    SELECT ARRAY(SELECT id FROM found WHERE NOT account AND id NOT IN (SELECT id FROM open)) AS persons,
      ARRAY(SELECT id FROM found WHERE account AND id<>${account} AND id NOT IN (SELECT id FROM open)) AS accounts`;
}

/** Canonical hidden Person/account identity projection for scalar and bulk readers. */
const branchHiddenRowsSql = (account:string) => `WITH gone AS MATERIALIZED (${hiddenPersonsSql(account)})
     SELECT person_id AS id, FALSE AS account FROM gone
     UNION SELECT account_id, TRUE FROM family_memberships WHERE person_id IN (SELECT person_id FROM gone)
     UNION SELECT u.id, TRUE FROM user_accounts u WHERE ${accountPersonSql('u')} IN (SELECT person_id FROM gone)`;

const connectedAccountsSql = (ids:string) => `SELECT claimed_user_id AS id FROM persons WHERE id = ANY(${ids}) AND claimed_user_id IS NOT NULL
       UNION SELECT account_id FROM family_memberships WHERE person_id = ANY(${ids})`;
