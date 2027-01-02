import { pureRequestRead, requestOtherFamilies } from '../../database/request-query-budget';
import { connectedEventSql, connectedPostSql } from '../../database/repositories/connected-content';
import { familySqlScopeEnabled, requestPlace } from '../../common/family/request-place';
import { runFamilyJob } from '../../common/family/family-job';
import { accountContextOnly } from './family-context';
import { createHmac, randomBytes } from 'crypto';
import { DatabaseService } from '../../database/database.service';
import { accountFamiliesSql, FIRST_FAMILY_ID, requestFamilySql } from '../../database/repositories/families';
import { connectedPeople } from '../../database/repositories/family-door';
import { accountsNotShown, anyPrivateBranch, BranchHidden, branchHidden, guardedAncestorsSql, hiddenChangeSql } from '../../database/repositories/branch-wall';
import { familyCodeJoinEnabled } from '../../platform/config/family-code-join';
import { isHalfApprovedRouteAllowed } from './half-approved-wall';

/**
 * The wall for everything asked for by id. Before a request is handled, each id in its address, query and body
 * that names a record of a family the caller does not belong to is swapped for an id that names nothing. So the
 * answer is the one for a record that does not exist, in status, words and work, on every route and also on one
 * added later. The answer gets the caller's own ids back, so it cannot be told apart by them either.
 *
 * Lists, counts and searches name no record; each of them asks families.ts in its own query.
 */

const UUID = /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/gi;
/** Ids come in short strings; a longer one is writing or a file. */
const LONGEST = 2000;
/**
 * The database also reads an id written without some or all of its dashes, or inside braces, so a value that is
 * one id written so is walled like the usual spelling.
 */
const SPELLED = /^\s*(?:\{(?:[0-9a-f]{4}-?){7}[0-9a-f]{4}\}|(?:[0-9a-f]{4}-?){7}[0-9a-f]{4})\s*$/i;
const usual = (text: string) => text.replace(/[^0-9a-f]/gi, '').toLowerCase().replace(/^(.{8})(.{4})(.{4})(.{4})/, '$1-$2-$3-$4-');
const idsIn = (text: string): string[] => SPELLED.test(text) ? [usual(text)] : (text.match(UUID) ?? []).map((id) => id.toLowerCase());
const secret = randomBytes(32);

/** The same id for the same record while the server runs, and one nobody can work out. */
const nothing = (id: string): string => {
  const h = createHmac('sha256', secret).update(id.toLowerCase()).digest('hex');
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-4${h.slice(13, 16)}-8${h.slice(17, 20)}-${h.slice(20, 32)}`;
};

/** Records that name their family themselves, or through the record they hang on: [table, SQL for that family]. */
const byFamily = (): ReadonlyArray<readonly [table: string, family: string]> => [
  ['persons', 't.family_id'],
  ['branches', 't.family_id'],
  ['families', 't.id'],
  ['family_branches', 't.family_id'],
  ['family_branch_changes', 't.family_id'],
  ['parent_links', 't.family_id'],
  ['spouse_links', 't.family_id'],
  ['community_posts', 't.family_id'],
  ['calendar_events', 't.family_id'],
  ['notification_broadcasts', 't.family_id'],
  ['cultural_documents', 't.family_id'],
  ['cultural_articles', 't.family_id'],
  ['cultural_weekly_questions', 't.family_id'],
  ['access_invites', 't.family_id'],
  ['community_comments', '(SELECT family_id FROM community_posts WHERE id = t.post_id)'],
  ['community_reports', '(SELECT family_id FROM community_posts WHERE id = t.post_id)'],
  ['community_post_appeals', '(SELECT family_id FROM community_posts WHERE id = t.post_id)'],
  ['calendar_event_photos', '(SELECT family_id FROM calendar_events WHERE id = t.event_id)'],
  ['content_reports', '(SELECT family_id FROM calendar_events WHERE id = t.event_id)'],
  ['calendar_recurrence_rules', '(SELECT family_id FROM calendar_events WHERE id = t.source_event_id)'],
  ['profile_claims', '(SELECT family_id FROM persons WHERE id = t.target_person_id)'],
  ['claim_disputes', '(SELECT p.family_id FROM profile_claims c JOIN persons p ON p.id = c.target_person_id WHERE c.id = t.claim_id)'],
  ['person_link_invitations', '(SELECT family_id FROM persons WHERE id = t.target_person_id)'],
  ['relative_invitations', '(SELECT family_id FROM persons WHERE id = t.target_person_id)'],
  ['qr_join_codes', '(SELECT family_id FROM persons WHERE id = t.target_person_id)'],
  ['link_requests', '(SELECT family_id FROM persons WHERE id = t.parent_person_id)'],
  ['person_removal_requests', '(SELECT family_id FROM persons WHERE id = t.person_id)'],
  ['duplicate_candidates', '(SELECT family_id FROM persons WHERE id = t.person_a_id)'],
  ['duplicate_merges', '(SELECT family_id FROM persons WHERE id = t.surviving_person_id)'],
  ['household_locations', '(SELECT family_id FROM persons WHERE id = t.person_id)'],
  ['shraddha_days', '(SELECT family_id FROM persons WHERE id = t.person_id)'],
  ['jutho_records', '(SELECT family_id FROM persons WHERE id = t.deceased_person_id)'],
  ['elder_question_answers', '(SELECT family_id FROM persons WHERE id = t.elder_person_id)'],
  ['genealogy_import_batches', '(SELECT family_id FROM branches WHERE id = t.branch_id)'],
  ['genealogy_change_requests', requestFamilySql('t')],
  ['link_samples', '(SELECT family_id FROM branches WHERE id = t.branch_id)'],
  ['distant_relative_joins', 't.family_id'],
  ['sole_admin_decisions', 't.family_id'],
  ['relation_path_drafts', 't.family_id'],
  ['unplaced_memberships', 't.family_id'],
  ['unplaced_invites', 't.family_id'],
  ['family_code_join_requests', 't.family_id'],
];

/** Records of people rather than of one family: [table, SQL for the accounts behind it]. */
const BY_ACCOUNT: ReadonlyArray<readonly [table: string, accounts: string]> = [
  ['user_accounts', 'SELECT t.id AS id'],
  ['chat_conversations', 'SELECT user_id AS id FROM chat_participants WHERE conversation_id = t.id'],
];

const buildHiddenSql = (readingContent = false) => `WITH mine AS MATERIALIZED (SELECT ARRAY(${accountFamiliesSql('$2::uuid')}) AS families)
  ${[
    ...byFamily().map(([table, family]) => `SELECT t.id FROM ${table} t, mine
      WHERE t.id = ANY($1::uuid[]) AND NOT ((${family}) = ANY(mine.families))${readingContent && table==='community_posts' ? ` AND NOT ${connectedPostSql('t','$2::uuid')}` : readingContent && table==='calendar_events' ? ` AND NOT ${connectedEventSql('t','$2::uuid')}` : ''}`),
    ...BY_ACCOUNT.map(([table, accounts]) => `SELECT t.id FROM ${table} t, mine
      WHERE t.id = ANY($1::uuid[]) AND EXISTS(${accounts})
        AND NOT EXISTS(SELECT 1 FROM (${accounts}) who CROSS JOIN LATERAL (${accountFamiliesSql('who.id')}) theirs
                        WHERE who.id = $2::uuid OR theirs.family_id = ANY(mine.families))`),
  ].join(' UNION ALL ')}`;
const hiddenSql = (readingContent = false) => buildHiddenSql(readingContent);

/**
 * Records that hang on somebody a private branch hides: $1 the ids asked, $2 the hidden persons, $3 their accounts.
 * [table, SQL that is true when the record `t` is one of theirs].
 */
const person = (column: string) => `t.${column} = ANY($2::uuid[])`;
const account = (column: string) => `t.${column} = ANY($3::uuid[])`;
const BY_BRANCH: ReadonlyArray<readonly [table: string, hidden: string]> = [
  ['persons', person('id')],
  ['user_accounts', account('id')],
  ['parent_links', `${person('parent_id')} OR ${person('child_id')}`],
  ['spouse_links', `${person('person_id')} OR ${person('spouse_id')}`],
  ['chat_conversations', `t.conversation_type = 'DIRECT' AND EXISTS(SELECT 1 FROM chat_participants c WHERE c.conversation_id = t.id AND c.user_id = ANY($3::uuid[]))`],
  ['community_posts', account('author_user_id')],
  ['community_comments', `${account('author_user_id')} OR EXISTS(SELECT 1 FROM community_posts o WHERE o.id = t.post_id AND o.author_user_id = ANY($3::uuid[]))`],
  ['community_reports', `EXISTS(SELECT 1 FROM community_posts o WHERE o.id = t.post_id AND o.author_user_id = ANY($3::uuid[]))`],
  ['community_post_appeals', `EXISTS(SELECT 1 FROM community_posts o WHERE o.id = t.post_id AND o.author_user_id = ANY($3::uuid[]))`],
  ['calendar_events', account('host_user_id')],
  ['calendar_event_photos', `EXISTS(SELECT 1 FROM calendar_events e WHERE e.id = t.event_id AND e.host_user_id = ANY($3::uuid[]))`],
  ['content_reports', `EXISTS(SELECT 1 FROM calendar_events e WHERE e.id = t.event_id AND e.host_user_id = ANY($3::uuid[]))`],
  ['calendar_recurrence_rules', `EXISTS(SELECT 1 FROM calendar_events e WHERE e.id = t.source_event_id AND e.host_user_id = ANY($3::uuid[]))`],
  ['cultural_documents', `EXISTS(SELECT 1 FROM cultural_revisions v WHERE v.document_id = t.id AND v.author_id = ANY($3::uuid[]))`],
  ['profile_claims', `${person('target_person_id')} OR ${account('claimant_user_id')}`],
  ['claim_disputes', `EXISTS(SELECT 1 FROM profile_claims c WHERE c.id = t.claim_id AND (c.target_person_id = ANY($2::uuid[]) OR c.claimant_user_id = ANY($3::uuid[])))`],
  ['person_link_invitations', person('target_person_id')],
  ['relative_invitations', person('target_person_id')],
  ['qr_join_codes', person('target_person_id')],
  ['link_requests', `${person('parent_person_id')} OR ${person('child_person_id')} OR ${account('proposer_account_id')}`],
  ['person_removal_requests', person('person_id')],
  ['duplicate_candidates', `${person('person_a_id')} OR ${person('person_b_id')}`],
  ['duplicate_merges', `${person('surviving_person_id')} OR ${person('merged_person_id')}`],
  ['household_locations', person('person_id')],
  ['shraddha_days', person('person_id')],
  ['jutho_records', person('deceased_person_id')],
  ['elder_question_answers', `${person('elder_person_id')} OR ${account('asker_user_id')}`],
  ['genealogy_change_requests', hiddenChangeSql('t', '$2::uuid[]', '$3::uuid[]')],
  ['access_invites', `${person('issuer_person_id')} OR ${account('issuer_account_id')}`],
  ['distant_relative_joins', `${person('target_person_id')} OR ${person('inviter_person_id')}`],
  ['sole_admin_decisions', `${person('person_id')} OR ${account('account_id')}`],
  ['relation_path_drafts', `${person('author_person_id')} OR ${account('author_user_id')}`],
  ['unplaced_memberships', `${person('inviter_person_id')} OR ${account('inviter_user_id')}`],
  ['unplaced_invites', `${person('inviter_person_id')} OR ${account('inviter_user_id')}`],
  ['family_code_join_requests', `${person('target_person_id')} OR ${person('relative_person_id')} OR ${person('first_approval_target_person_id')} OR ${person('first_approval_relative_person_id')}`],
];
const BRANCH_HIDDEN_SQL = BY_BRANCH.map(([table, hidden]) => `SELECT t.id FROM ${table} t WHERE t.id = ANY($1::uuid[]) AND (${hidden})`).join(' UNION ');

/** Keys under which an answer carries the person or account it is about. */
const ABOUT = /^(person|author|organizer|host|actor|user|member|requester|claimant|target|sender|creator|elder|asker|subject|relative|spouse|parent|child)$/i;

const isObject = (value: unknown): value is Record<string, unknown> => !!value && typeof value === 'object' && !Array.isArray(value);

/**
 * The second line of the branch wall, for what a list holds: an entry about somebody hidden is taken out of the
 * answer, on every route and also on one added later. Lists, counts and notices that need it also ask
 * branch-wall.ts in their own query, so that pages and numbers are right.
 */
function prune(value: unknown, gone: ReadonlySet<string>, depth = 0): unknown {
  const named = (v: unknown) => typeof v === 'string' && gone.has(v.toLowerCase());
  const about = (entry: unknown, level = 0): boolean => named(entry) || (level < 4 && isObject(entry)
    && Object.entries(entry).some(([key, v]) => named(v) || (ABOUT.test(key) && about(v, level + 1))));
  if (depth > 40) return value;
  if (Array.isArray(value)) return value.filter((entry) => !about(entry)).map((entry) => prune(entry, gone, depth + 1));
  if (!isObject(value)) return value;
  return Object.fromEntries(Object.entries(value).map(([key, v]) => [key, isObject(v) && about(v) ? null : prune(v, gone, depth + 1)]));
}

/** Takes what a private branch hides out of a JSON answer; anything else passes as it is. */
function pruneBody(body: string, hidden: BranchHidden): string {
  if (!/^\s*[[{]/.test(body)) return body;
  let parsed: unknown;
  try { parsed = JSON.parse(body); } catch { return body; }
  return JSON.stringify(prune(parsed, new Set([...hidden.persons, ...hidden.accounts].map((id) => id.toLowerCase()))));
}

/** Which of these ids a private branch of the account's own family keeps from it; for a write, also its ancestors. */
/** For an answer that does not go through a request, such as the chat socket: the same entries taken out. */
export async function withoutBranchHidden<T>(db: DatabaseService, accountId: string, value: T): Promise<T> {
  const behind = await branchHidden(db, accountId);
  return behind.persons.length || behind.accounts.length ? prune(value, new Set([...behind.persons, ...behind.accounts])) as T : value;
}

async function branchHiddenIds(db: DatabaseService, accountId: string | null, ids: string[], hidden: BranchHidden, writing: boolean): Promise<string[]> {
  if (!ids.length) return [];
  const found = hidden.persons.length
    ? (await db.query<{ id: string }>(BRANCH_HIDDEN_SQL, [ids, hidden.persons, hidden.accounts])).rows.map((r) => r.id) : [];
  if (writing && await anyPrivateBranch(db)) {
    const guarded = (await pureRequestRead(() => db.query<{ person_id: string }>(guardedAncestorsSql('$1::uuid'), [accountId]))).rows.map((r) => r.person_id);
    found.push(...ids.filter((id) => guarded.includes(id)));
  }
  return found;
}

/** Which of these ids name a record of a family the account (null: a visitor) does not belong to. */
export async function hiddenIds(db: DatabaseService, accountId: string | null, ids: readonly string[]): Promise<string[]> {
  if (!ids.length) return [];
  const behind = await branchHiddenIds(db, accountId, [...ids], await branchHidden(db, accountId), false);
  return [...new Set([...behind, ...await otherFamilyIds(db, accountId, ids)])];
}

/**
 * For notices about one Person: which of these accounts would be told "no such person" at the door of the page, by
 * the family wall or by a private branch. One statement each, however many accounts. A connected family's way
 * through (DOOR_ROUTES) is not counted here; the caller asks for it.
 */
export async function accountsWalledFrom(db: Pick<DatabaseService, 'query'>, accountIds: readonly string[], personId: string): Promise<Set<string>> {
  if (!accountIds.length) return new Set();
  const others = requestOtherFamilies() ?? (await db.query<{ others: boolean }>(
    `SELECT EXISTS(SELECT 1 FROM families WHERE id <> '${FIRST_FAMILY_ID}') AS others`)).rows[0]?.others;
  const elsewhere = !others ? [] : (await db.query<{ id: string }>(
    `SELECT a.id FROM unnest($1::uuid[]) AS a(id) WHERE NOT EXISTS (
       SELECT 1 FROM persons p WHERE p.id = $2 AND p.family_id IN (${accountFamiliesSql('a.id')}))`, [accountIds, personId])).rows.map((r) => r.id);
  return new Set([...elsewhere, ...await accountsNotShown(db, accountIds, personId)]);
}

async function otherFamilyIds(db: DatabaseService, accountId: string | null, ids: readonly string[], readingContent = false): Promise<string[]> {
  // With one family there is nothing to hide between families.
  // A GET already asked this with the sign-in; a write asks again.
  const others = requestOtherFamilies() ?? (await db.query<{ others: boolean }>(
    `SELECT EXISTS(SELECT 1 FROM families WHERE id <> '${FIRST_FAMILY_ID}') AS others`)).rows[0]?.others;
  if (!others) return [];
  return (await pureRequestRead(() => db.query<{ id: string }>(hiddenSql(readingContent), [ids, accountId]))).rows.map((r) => r.id);
}

/**
 * The only addresses through which a person of a connected family is read by id: their page, their photo and the
 * tree from them. Every other route, and every write, stays walled for them.
 */
const DOOR_ROUTES = /\/genealogy\/people\/:id(\/photo|\/tree)?$/;

type Request = {
  method?: string;
  route?: { path?: unknown };
  params?: Record<string, unknown>;
  query?: unknown;
  body?: unknown;
  res?: { send: (body: unknown) => unknown };
};

/** Every string of a request's address, query and body, in place. */
function eachString(value: unknown, change: (text: string) => string, depth = 0): unknown {
  if (typeof value === 'string') return value.length > LONGEST ? value : change(value);
  if (!value || typeof value !== 'object' || depth > 8 || Buffer.isBuffer(value)) return value;
  for (const key of Object.keys(value)) {
    const record = value as Record<string, unknown>;
    record[key] = eachString(record[key], change, depth + 1);
  }
  return value;
}

/** For a login page, where no family is chosen: what the private branches of each of the account's families hide. */
async function hiddenInEveryFamily(db: DatabaseService, accountId: string | null, anyPrivate?: boolean): Promise<BranchHidden> {
  const all: BranchHidden = { persons: [], accounts: [] };
  if (!accountId || !(anyPrivate ?? (await anyPrivateBranch(db)))) return all;
  const places = (await db.query<{ family_id: string }>(
    "SELECT family_id FROM family_memberships WHERE account_id = $1 AND status = 'ACTIVE' ORDER BY family_id", [accountId])).rows;
  for (const place of places) {
    const hidden = await runFamilyJob(place.family_id, () => branchHidden(db, accountId, true));
    all.persons.push(...hidden.persons);
    all.accounts.push(...hidden.accounts);
  }
  return all;
}

/** Puts the wall around one request. Safe to call again for the same request. `anyPrivate`: see branchHidden. */
export async function wallRequest(db: DatabaseService, accountId: string | null, request: Request, anyPrivate?: boolean): Promise<void> {
  // R13 performs independent live scope checks; never mask a second owned place.
  if (familySqlScopeEnabled() && /^\/me\/(home|events)$/.test(String(request.route?.path))) return;
  if (familySqlScopeEnabled() && /^\/families(?:\/mine)?$/.test(String(request.route?.path))) return;
  if (familySqlScopeEnabled() && /^\/families\/:id\/(leave|unlink|members\/:accountId)$/.test(String(request.route?.path))) return;
  if (familySqlScopeEnabled() && /^\/relative-invitations\/(open|answer|withdraw|progress)$/.test(String(request.route?.path))) return;
  // Stage 0 / Stage 1 family-code join routes validate family_code_uses and private branches
  // themselves inside the transaction (always returning 404 outside the code's family).
  // Skip pre-swapping requester route ids so accounts with a membership elsewhere,
  // including unplaced memberships, can use their dedicated, code-checked Family B routes.
  if (
    familyCodeJoinEnabled() &&
    typeof request.route?.path === 'string' &&
    request.route.path.startsWith('/family-code-join/') &&
    isHalfApprovedRouteAllowed(request.method, request.route.path)
  ) {
    return;
  }
  // The query is read from the address each time it is asked for, so one copy is changed and kept.
  const query = { ...(request.query as object | undefined) };
  // This private copy selector is checked against the caller's own active place inside the join transaction.
  // It is not an audience or a target-family selector.
  const joining = familySqlScopeEnabled() && /^\/(claims|person-invitations\/redeem|relative-invitations\/answer)$/.test(String(request.route?.path));
  const choice = joining && request.body && typeof request.body === 'object'
    ? (request.body as {joinProfile?: Record<string,unknown>}).joinProfile : undefined;
  const copyFromFamilyId = choice && typeof choice === 'object' ? choice.copyFromFamilyId : undefined;
  const parts = [request.params, query, request.body];
  const asked = new Set<string>();
  for (const part of parts) {
    eachString(part, (text) => {
      for (const id of idsIn(text)) asked.add(id);
      return text;
    });
  }
  const ids = [...asked];
  let hidden = ids.length ? await otherFamilyIds(db, accountId, ids, familySqlScopeEnabled() && request.method === 'GET' && /\/(community|calendar)\//.test(String(request.route?.path))) : [];
  const person = typeof request.params?.id === 'string' ? idsIn(request.params.id)[0] ?? null : null;
  if (person && hidden.includes(person) && request.method === 'GET' && typeof request.route?.path === 'string' && DOOR_ROUTES.test(request.route.path)) {
    if ((await connectedPeople(db, accountId, [person])).size) hidden = hidden.filter((id) => id.toLowerCase() !== person);
  }
  // Private branches: the same answer for what one hides (branch-wall.ts), and its people leave every list.
  // A login page (sign-out, my data, my account) has no family chosen: there is no branch wall to ask, and asking
  // would refuse the request. The pages about several families check their own family themselves.
  const behind = familySqlScopeEnabled() && !requestPlace() && accountContextOnly(request)
    ? await hiddenInEveryFamily(db, accountId, anyPrivate) : await branchHidden(db, accountId, anyPrivate);
  const writing = !!request.method && !['GET', 'HEAD', 'OPTIONS'].includes(request.method);
  hidden = [...new Set([...hidden, ...await branchHiddenIds(db, accountId, ids, behind, writing)])];
  const res = request.res;
  if (res && (behind.persons.length || behind.accounts.length)) {
    const send = res.send.bind(res);
    res.send = (body: unknown) => send(typeof body === 'string' ? pruneBody(body, behind) : body);
  }
  if (!hidden.length) return;
  const swapped = new Map(hidden.map((id) => [id.toLowerCase(), nothing(id)]));
  /** What the answer writes back in place of a stand-in: the caller's own words. */
  const own = new Map([...swapped].map(([id, stand]) => [stand, id]));
  const swap = (text: string) => {
    if (!SPELLED.test(text)) return text.replace(UUID, (id) => swapped.get(id.toLowerCase()) ?? id);
    const stand = swapped.get(usual(text));
    if (!stand) return text;
    own.set(stand, text);
    return stand;
  };
  for (const part of parts) eachString(part, swap);
  if (choice && copyFromFamilyId !== undefined) choice.copyFromFamilyId = copyFromFamilyId;
  Object.defineProperty(request, 'query', { value: query, writable: true, configurable: true, enumerable: true });
  if (!res) return;
  const send = res.send.bind(res);
  res.send = (body: unknown) => {
    if (typeof body !== 'string') return send(body);
    let text = body;
    for (const [stand, id] of own) text = text.split(stand).join(id);
    return send(text);
  };
}
