import { createHmac, randomBytes } from 'crypto';
import { DatabaseService } from '../../database/database.service';
import { accountFamiliesSql, FIRST_FAMILY_ID, requestFamilySql } from '../../database/repositories/families';
import { connectedPeople } from '../../database/repositories/family-door';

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
const secret = randomBytes(32);

/** The same id for the same record while the server runs, and one nobody can work out. */
const nothing = (id: string): string => {
  const h = createHmac('sha256', secret).update(id.toLowerCase()).digest('hex');
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-4${h.slice(13, 16)}-8${h.slice(17, 20)}-${h.slice(20, 32)}`;
};

/** Records that name their family themselves, or through the record they hang on: [table, SQL for that family]. */
const BY_FAMILY: ReadonlyArray<readonly [table: string, family: string]> = [
  ['persons', 't.family_id'],
  ['branches', 't.family_id'],
  ['families', 't.id'],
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
];

/** Records of people rather than of one family: [table, SQL for the accounts behind it]. */
const BY_ACCOUNT: ReadonlyArray<readonly [table: string, accounts: string]> = [
  ['user_accounts', 'SELECT t.id AS id'],
  ['chat_conversations', 'SELECT user_id AS id FROM chat_participants WHERE conversation_id = t.id'],
];

const HIDDEN_SQL = `WITH mine AS MATERIALIZED (SELECT ARRAY(${accountFamiliesSql('$2::uuid')}) AS families)
  ${[
    ...BY_FAMILY.map(([table, family]) => `SELECT t.id FROM ${table} t, mine
      WHERE t.id = ANY($1::uuid[]) AND NOT ((${family}) = ANY(mine.families))`),
    ...BY_ACCOUNT.map(([table, accounts]) => `SELECT t.id FROM ${table} t, mine
      WHERE t.id = ANY($1::uuid[]) AND EXISTS(${accounts})
        AND NOT EXISTS(SELECT 1 FROM (${accounts}) who CROSS JOIN LATERAL (${accountFamiliesSql('who.id')}) theirs
                        WHERE who.id = $2::uuid OR theirs.family_id = ANY(mine.families))`),
  ].join(' UNION ALL ')}`;

/** Which of these ids name a record of a family the account (null: a visitor) does not belong to. */
export async function hiddenIds(db: DatabaseService, accountId: string | null, ids: readonly string[]): Promise<string[]> {
  if (!ids.length) return [];
  // With one family there is nothing to hide, and every request stays as it was.
  const others = await db.query<{ others: boolean }>(`SELECT EXISTS(SELECT 1 FROM families WHERE id <> '${FIRST_FAMILY_ID}') AS others`);
  if (!others.rows[0]?.others) return [];
  return (await db.query<{ id: string }>(HIDDEN_SQL, [ids, accountId])).rows.map((r) => r.id);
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

/** Puts the wall around one request. Safe to call again for the same request. */
export async function wallRequest(db: DatabaseService, accountId: string | null, request: Request): Promise<void> {
  // The query is read from the address each time it is asked for, so one copy is changed and kept.
  const query = { ...(request.query as object | undefined) };
  const parts = [request.params, query, request.body];
  const asked = new Set<string>();
  for (const part of parts) {
    eachString(part, (text) => {
      for (const id of text.match(UUID) ?? []) asked.add(id.toLowerCase());
      return text;
    });
  }
  let hidden = await hiddenIds(db, accountId, [...asked]);
  const person = typeof request.params?.id === 'string' ? request.params.id.toLowerCase() : null;
  if (person && hidden.includes(person) && request.method === 'GET' && typeof request.route?.path === 'string' && DOOR_ROUTES.test(request.route.path)) {
    if ((await connectedPeople(db, accountId, [person])).size) hidden = hidden.filter((id) => id.toLowerCase() !== person);
  }
  if (!hidden.length) return;
  const swapped = new Map(hidden.map((id) => [id.toLowerCase(), nothing(id)]));
  const swap = (text: string) => text.replace(UUID, (id) => swapped.get(id.toLowerCase()) ?? id);
  for (const part of parts) eachString(part, swap);
  Object.defineProperty(request, 'query', { value: query, writable: true, configurable: true, enumerable: true });
  const res = request.res;
  if (!res) return;
  const send = res.send.bind(res);
  res.send = (body: unknown) => {
    if (typeof body !== 'string') return send(body);
    let text = body;
    for (const [id, stand] of swapped) text = text.split(stand).join(id);
    return send(text);
  };
}
