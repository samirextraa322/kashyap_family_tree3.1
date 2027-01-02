import { closeEndedRequests, endRequestsWithoutPlace } from './family-code-ended';
import type { PoolClient } from 'pg';
import { isLivingMinor } from '../../common/privacy/known-minor';

/**
 * What a merge of two records does with everything that points at a person.
 *
 * MOVE: it goes to the record that stays; where only one may exist, the survivor's is kept and the other is left
 * on the closed record (for privacy and consent the stricter of the two is kept).
 * HISTORY: it stays on the closed record, which is never deleted.
 *
 * A new column that points at a person must be added here, with what `moveRecordsForMerge` does about it. A test
 * compares this list with the migrated schema.
 */
export const PERSON_REFERENCES: Readonly<Record<string, 'MOVE' | 'HISTORY'>> = {
  'access_invites.issuer_person_id': 'MOVE',
  'birthday_occurrences.person_id': 'MOVE',
  'distant_relative_joins.inviter_person_id': 'MOVE',
  'distant_relative_joins.target_person_id': 'MOVE',
  'duplicate_candidates.person_a_id': 'MOVE',
  'duplicate_candidates.person_b_id': 'MOVE',
  'duplicate_merges.merged_person_id': 'HISTORY',
  'duplicate_merges.surviving_person_id': 'HISTORY',
  'elder_question_answers.elder_person_id': 'MOVE',
  'event_invitations.invited_person_id': 'MOVE',
  'event_rsvp_history.invited_person_id': 'HISTORY',
  'family_code_uses.account_person_id': 'MOVE',
  'family_code_uses.issuer_person_id': 'MOVE',
  'family_codes.issuer_person_id': 'MOVE',
  'family_code_join_requests.first_approval_target_person_id': 'MOVE',
  'family_code_join_requests.first_approval_relative_person_id': 'MOVE',
  'family_code_join_requests.issuer_person_id': 'MOVE',
  'family_code_join_requests.target_person_id': 'MOVE',
  'family_code_join_requests.relative_person_id': 'MOVE',
  'family_code_join_requests.placed_person_id': 'MOVE',
  'family_branch_roots.person_id': 'MOVE',
  'family_connections.a_person_id': 'MOVE',
  'family_connections.a_spouse_id': 'MOVE',
  'family_connections.b_person_id': 'MOVE',
  'family_connections.b_spouse_id': 'MOVE',
  'family_memberships.person_id': 'MOVE',
  'family_suggestion_queries.issuer_person_id': 'HISTORY',
  'genealogy_change_requests.target_person_id': 'MOVE',
  'genealogy_import_match_decisions.target_person_id': 'MOVE',
  // What migration 156 changed, kept for its down file.
  'generation_repair_156.person_id': 'HISTORY',
  'household_locations.person_id': 'MOVE',
  'jutho_records.deceased_person_id': 'MOVE',
  'link_requests.child_person_id': 'MOVE',
  'link_requests.created_person_id': 'HISTORY',
  'link_requests.parent_person_id': 'MOVE',
  'member_dispute_closures.target_person_id': 'HISTORY',
  'member_dispute_receipts.target_person_id': 'HISTORY',
  'notification_follows.person_id': 'MOVE',
  'parent_links.child_id': 'MOVE',
  'parent_links.parent_id': 'MOVE',
  'person_guardians.minor_person_id': 'MOVE',
  'person_link_invitations.target_person_id': 'MOVE',
  'person_memorials.person_id': 'MOVE',
  'person_names.person_id': 'MOVE',
  'person_removal_requests.person_id': 'MOVE',
  'profile_claims.target_person_id': 'MOVE',
  'qr_join_codes.inviter_person_id': 'MOVE',
  'qr_join_codes.target_person_id': 'MOVE',
  'relation_path_drafts.author_person_id': 'MOVE',
  'relative_invitations.inviter_person_id': 'MOVE',
  'relative_invitations.target_person_id': 'MOVE',
  'shraddha_asks.person_id': 'MOVE',
  'shraddha_days.person_id': 'MOVE',
  'shraddha_notice_recipients.person_id': 'MOVE',
  'shraddha_people.person_id': 'MOVE',
  'sole_admin_decisions.person_id': 'MOVE',
  'spouse_links.person_id': 'MOVE',
  'spouse_links.spouse_id': 'MOVE',
  'unplaced_invites.inviter_person_id': 'MOVE',
  'unplaced_memberships.inviter_person_id': 'MOVE',
  'unplaced_memberships.placed_person_id': 'MOVE',
  'user_accounts.person_id': 'MOVE',
};

/** Claim statuses of which a record may have only one (idx_profile_claims_active_target). */
export const OPEN_CLAIM_STATUSES = ['PENDING_TIER1', 'PENDING_TIER2', 'CORRECTION_REQUESTED', 'RESUBMITTED', 'ESCALATED', 'DISPUTED'];

/** Narrowest first. */
const VISIBILITY = ['PRIVATE', 'IMMEDIATE_FAMILY', 'RELATIVES', 'VERIFIED_COMMUNITY', 'PUBLIC'];
const stricter = (a: string, b: string) => (VISIBILITY.indexOf(b) < VISIBILITY.indexOf(a) ? b : a);

/** Columns that describe one fact together: they are taken from the other record only when the survivor has none. */
const FACTS = [
  ['birth_year_bs', 'birth_date_bs', 'birth_date_ad'],
  ['death_year_bs', 'death_date_bs', 'death_date_ad'],
  ['birth_place'], ['death_place'], ['gotra', 'gotra_checked_at'], ['kuldevata'], ['mool_ghar'],
  ['current_address'], ['occupation'], ['education'], ['biography'], ['avatar_asset_id'],
];
const empty = (v: unknown) => v === null || v === undefined || v === '';

type Row = Record<string, unknown>;

/**
 * The columns of the record that stays, after the merge: what only the other record knew is added, the narrower
 * visibility of the two holds, and a child's protection stays. `resolved` are the reviewer's own choices, which
 * win over the facts but never widen visibility. Null when the dates of the two records contradict each other.
 */
export function mergedPersonColumns(survivor: Row, merged: Row, resolved: Row): { copy: string[]; set: Row } | null {
  const after: Row = { ...survivor, ...resolved };
  const copy: string[] = [];
  const set: Row = {};
  for (const fact of FACTS) {
    const [first] = fact;
    if (first.startsWith('death_') && after.living_status !== 'DECEASED') continue;
    if (fact.some((c) => c in resolved) || fact.some((c) => c !== 'gotra_checked_at' && !empty(survivor[c]))) continue;
    if (fact.every((c) => empty(merged[c]))) continue;
    copy.push(...fact);
    if (first === 'birth_year_bs') copy.push('birth_source');
  }
  for (const column of ['profile_visibility', 'phone_visibility', 'address_visibility', 'dob_visibility']) {
    set[column] = stricter(survivor[column] as string, merged[column] as string);
    if (column in resolved) set[column] = stricter(set[column] as string, resolved[column] as string);
  }
  set.show_in_family_line = Boolean(survivor.show_in_family_line && merged.show_in_family_line);
  const result: Row = { ...after, ...set, ...Object.fromEntries(copy.map((c) => [c, merged[c]])) };
  set.is_minor_protected = Boolean(survivor.is_minor_protected || merged.is_minor_protected)
    || ((isLivingMinor(survivor) || isLivingMinor(merged)) && result.living_status !== 'DECEASED' && !isLivingMinor(result));
  const before = (a: unknown, b: unknown) => !empty(a) && !empty(b) && new Date(b as string) < new Date(a as string);
  if (before(result.birth_date_ad, result.death_date_ad)
    || (result.birth_year_bs && result.death_year_bs && Number(result.death_year_bs) < Number(result.birth_year_bs))) return null;
  return { copy, set };
}

/** Writes {@link mergedPersonColumns}. The column names come from that function, never from a request. */
export async function writeMergedColumns(
  client: PoolClient, ids: { from: string; to: string }, { copy, set }: { copy: string[]; set: Row },
): Promise<void> {
  const values = Object.keys(set);
  const columns = [...copy.map((c) => `${c} = m.${c}`), ...values.map((c, i) => `${c} = $${i + 3}`)];
  await client.query(`UPDATE persons k SET ${columns.join(', ')} FROM persons m WHERE k.id = $2 AND m.id = $1`,
    [ids.from, ids.to, ...values.map((c) => set[c])]);
}

/** The person ids among these that were merged away, with the record that stayed. */
export async function survivorsOf(
  db: { query(sql: string, params?: unknown[]): Promise<{ rows: unknown[] }> }, personIds: string[],
): Promise<Map<string, string>> {
  if (!personIds.length) return new Map();
  const rows = (await db.query(
    `SELECT id, substr(archive_reason, 13) AS survivor FROM persons
      WHERE id = ANY($1::uuid[]) AND is_archived AND archive_reason LIKE 'MERGED_INTO:%'`, [personIds])).rows as { id: string; survivor: string }[];
  return new Map(rows.map((r) => [r.id, r.survivor]));
}

/**
 * Where a family branch starts. A person starts at most one, so the survivor's own place stays; where both are in
 * one branch and only the merged record was its first ancestor, the survivor is that now. Two different branches
 * are settled before this (merge-branches.ts).
 */
export async function moveBranchRoot(client: PoolClient, from: string, to: string): Promise<void> {
  const dropped = (await client.query<{ branch_id: string; is_first: boolean }>(
    `DELETE FROM family_branch_roots WHERE person_id = $1 AND EXISTS (SELECT 1 FROM family_branch_roots WHERE person_id = $2)
      RETURNING branch_id, is_first`, [from, to]))?.rows?.[0];
  if (dropped?.is_first) {
    await client.query('UPDATE family_branch_roots SET is_first = TRUE WHERE person_id = $1 AND branch_id = $2', [to, dropped.branch_id]);
  }
  await client.query('UPDATE family_branch_roots SET person_id = $2 WHERE person_id = $1', [from, to]);
}

/**
 * Everything that points at the merged record and is not handled by the link migration, the account move, the
 * names, the claims and the change requests of the merge itself. The caller holds the graph lock and both persons.
 * `account` is the one account of the two records, if there is one.
 */
export async function moveRecordsForMerge(
  client: PoolClient,
  m: { from: string; to: string; actorId: string; account?: string; accountMoved: boolean },
): Promise<void> {
  const run = (sql: string, params: unknown[] = [m.from, m.to]) => client.query(sql, params);
  /** $1 is the merged record, $2 the one that stays. */
  const move = (table: string, column: string, where = 'TRUE') =>
    run(`UPDATE ${table} t SET ${column} = $2 WHERE t.${column} = $1 AND ${where}`);

  // Where the family lives. The owner's choices, consent and audience branch stay exactly as they were.
  await move('household_locations', 'person_id');
  await moveBranchRoot(client, m.from, m.to);

  // Memorial: one for each person. The survivor's words win; what it lacks is taken from the other.
  await run(`UPDATE person_memorials k SET
      biography = COALESCE(k.biography, d.biography),
      death_tithi_text = COALESCE(k.death_tithi_text, d.death_tithi_text),
      death_tithi_source = CASE WHEN k.death_tithi_text IS NULL THEN d.death_tithi_source ELSE k.death_tithi_source END,
      death_tithi_note = CASE WHEN k.death_tithi_text IS NULL THEN d.death_tithi_note ELSE k.death_tithi_note END,
      death_tithi_verified = CASE WHEN k.death_tithi_text IS NULL THEN d.death_tithi_verified ELSE k.death_tithi_verified END,
      death_tithi_verified_by = CASE WHEN k.death_tithi_text IS NULL THEN d.death_tithi_verified_by ELSE k.death_tithi_verified_by END,
      death_tithi_verified_at = CASE WHEN k.death_tithi_text IS NULL THEN d.death_tithi_verified_at ELSE k.death_tithi_verified_at END,
      updated_at = NOW()
    FROM person_memorials d WHERE d.person_id = $1 AND k.person_id = $2`);
  await move('person_memorials', 'person_id', 'NOT EXISTS (SELECT 1 FROM person_memorials k WHERE k.person_id = $2)');

  // Remembrance. Switched off on either record means off. A year both have keeps the survivor's day, shown to
  // the narrower audience of the two; the other day stays, unseen, on the closed record.
  await run(`UPDATE shraddha_people k SET remember = k.remember AND d.remember, updated_at = NOW()
    FROM shraddha_people d WHERE d.person_id = $1 AND k.person_id = $2`);
  await move('shraddha_people', 'person_id', 'NOT EXISTS (SELECT 1 FROM shraddha_people k WHERE k.person_id = $2)');
  await run(`UPDATE shraddha_days k SET audience = d.audience, version = k.version + 1, updated_at = NOW()
    FROM shraddha_days d WHERE d.person_id = $1 AND k.person_id = $2 AND k.year_bs = d.year_bs
      AND array_position(ARRAY['CLOSE','RELATIVES','LINE']::varchar[], d.audience) < array_position(ARRAY['CLOSE','RELATIVES','LINE']::varchar[], k.audience)`);
  // Notices first, while the days that move are still told apart from the ones that stay.
  await move('shraddha_notice_recipients', 'person_id', `(t.day_id IS NULL OR EXISTS (SELECT 1 FROM shraddha_days d WHERE d.id = t.day_id
    AND NOT EXISTS (SELECT 1 FROM shraddha_days k WHERE k.person_id = $2 AND k.year_bs = d.year_bs)))`);
  await move('shraddha_days', 'person_id', 'NOT EXISTS (SELECT 1 FROM shraddha_days k WHERE k.person_id = $2 AND k.year_bs = t.year_bs)');
  await move('shraddha_asks', 'person_id', `NOT EXISTS (SELECT 1 FROM shraddha_asks k WHERE k.person_id = $2 AND k.year_bs = t.year_bs
    AND (k.step = t.step OR k.user_id = t.user_id))`);

  // Guardians. A record with an account is that person's own, so nobody stays its guardian through a merge.
  if (m.account) {
    await run(`UPDATE person_guardians SET status = 'ended', ended_reason = 'MERGED_CLAIMED', ended_at = NOW(), ended_by = $3
      WHERE status = 'active' AND (minor_person_id = $1 OR ($4 AND minor_person_id = $2))`,
    [m.from, m.to, m.actorId, m.accountMoved]);
  }
  await run(`UPDATE person_guardians t SET status = 'ended', ended_reason = 'MERGED_DUPLICATE', ended_at = NOW(), ended_by = $3
    WHERE t.minor_person_id = $1 AND t.status = 'active' AND EXISTS (SELECT 1 FROM person_guardians k
      WHERE k.minor_person_id = $2 AND k.status = 'active' AND k.guardian_account_id = t.guardian_account_id)`,
  [m.from, m.to, m.actorId]);
  await move('person_guardians', 'minor_person_id');

  // Invitations to events. Where both records were invited to one event, one invitation stays; an answer given
  // only on the other one is carried over.
  const twice = (await run(`SELECT d.id AS drop_id, k.id AS keep_id, d.invited_user_id AS user_id
    FROM event_invitations d JOIN event_invitations k ON k.event_id = d.event_id AND k.invited_person_id = $2 AND k.revoked_at IS NULL
    WHERE d.invited_person_id = $1 AND d.revoked_at IS NULL FOR UPDATE`)).rows;
  for (const pair of twice) {
    await run(`UPDATE event_invitations k SET rsvp_status = d.rsvp_status, notes = d.notes, party_size = d.party_size,
        responded_at = d.responded_at, proxy_by = d.proxy_by, updated_at = NOW()
      FROM event_invitations d WHERE k.id = $2 AND d.id = $1 AND k.rsvp_status = 'INVITED' AND d.rsvp_status <> 'INVITED'`,
    [pair.drop_id, pair.keep_id]);
    // The days they were chosen for, and answered, go with the invitation that stays.
    await run(`INSERT INTO event_day_guests(day_id, invitation_id) SELECT day_id, $2::uuid FROM event_day_guests WHERE invitation_id = $1
      ON CONFLICT DO NOTHING`, [pair.drop_id, pair.keep_id]);
    await run(`INSERT INTO event_day_answers(day_id, invitation_id, response, party_size, proxy_by, responded_at)
      SELECT day_id, $2::uuid, response, party_size, proxy_by, responded_at FROM event_day_answers WHERE invitation_id = $1
      ON CONFLICT DO NOTHING`, [pair.drop_id, pair.keep_id]);
    await run('UPDATE event_invitations SET revoked_at = NOW(), invited_user_id = NULL, updated_at = NOW() WHERE id = $1', [pair.drop_id]);
    if (pair.user_id) {
      await run(`UPDATE event_invitations k SET invited_user_id = $2 WHERE k.id = $1 AND k.invited_user_id IS NULL
        AND NOT EXISTS (SELECT 1 FROM event_invitations o WHERE o.event_id = k.event_id AND o.invited_user_id = $2)`,
      [pair.keep_id, pair.user_id]);
    }
  }
  await move('event_invitations', 'invited_person_id', `(t.revoked_at IS NOT NULL OR NOT EXISTS (SELECT 1 FROM event_invitations k
    WHERE k.event_id = t.event_id AND k.invited_person_id = $2 AND k.revoked_at IS NULL))`);

  // Invitations to join. One that still opens the closed record is stopped: its sender saw that record, not this
  // one, and may send a new one. Used and old ones move, as undoing a join looks for them.
  await run(`UPDATE person_link_invitations SET revoked_at = NOW(), revoked_by = $2, revocation_reason = 'Record merged into another'
    WHERE target_person_id = $1 AND consumed_at IS NULL AND revoked_at IS NULL`, [m.from, m.actorId]);
  await move('person_link_invitations', 'target_person_id');
  await run(`UPDATE relative_invitations SET status = 'CANCELLED' WHERE target_person_id = $1 AND status IN ('OPEN', 'WAITING')`, [m.from]);
  await move('relative_invitations', 'target_person_id');
  await move('relative_invitations', 'inviter_person_id');
  // The same for distant-relative joins, path drafts, and unplaced invitations/memberships.
  await run(`UPDATE distant_relative_joins SET status = 'CANCELLED' WHERE target_person_id = $1 AND status IN ('OPEN', 'WAITING_SECOND')`, [m.from]);
  await move('distant_relative_joins', 'target_person_id');
  await move('distant_relative_joins', 'inviter_person_id');
  // Undo follows the claim and account to the survivor. created_persons is HISTORY, not a set of live
  // references: keep its original ids AND versions. Undo stops at an archived/changed record, so neither
  // a merged-away record nor a survivor that absorbed another record can be removed as an unused creation.
  await move('sole_admin_decisions', 'person_id');
  await move('relation_path_drafts', 'author_person_id');
  await move('unplaced_invites', 'inviter_person_id');
  await move('unplaced_memberships', 'inviter_person_id');
  await move('unplaced_memberships', 'placed_person_id');
  // The same for a code on somebody's screen. A used one moves, so the family can still undo that join.
  await run(`UPDATE qr_join_codes SET status = 'CANCELLED' WHERE target_person_id = $1 AND status IN ('OPEN', 'WAITING', 'MATCHED')`, [m.from]);
  await move('qr_join_codes', 'target_person_id');
  await move('qr_join_codes', 'inviter_person_id');
  // Two families connected: one not yet answered is taken back, as its code named the closed record; an answered
  // one is about the same two people under the surviving id.
  await run(`UPDATE family_connections SET status = 'WITHDRAWN', ended_at = NOW() WHERE status = 'ASKED' AND $1::uuid IN (a_person_id, a_spouse_id)`, [m.from]);
  for (const column of ['a_person_id', 'a_spouse_id', 'b_person_id', 'b_spouse_id']) await move('family_connections', column);
  // What the member had given out keeps working.
  await move('access_invites', 'issuer_person_id');
  await move('family_codes', 'issuer_person_id');
  await move('family_code_uses', 'issuer_person_id');
  await move('family_code_uses', 'account_person_id');
  const doubled = await run(
    `UPDATE family_code_join_requests
        SET status = 'ENDED_PLACE_TAKEN', ended_at = COALESCE(ended_at, NOW()), updated_at = NOW()
      WHERE status = 'WAITING' AND kind = 'CLAIM_EXISTING' AND target_person_id = $1
        AND EXISTS (
          SELECT 1 FROM family_code_join_requests k
           WHERE k.status = 'WAITING' AND k.kind = 'CLAIM_EXISTING' AND k.target_person_id = $2
        )
      RETURNING id, account_id, code_id`,
    [m.from, m.to],
  );
  await closeEndedRequests(client, doubled.rows as Array<{ id: string; account_id: string; code_id: string }>);
  // A merge changes the proposed placement: require two fresh reviewers.
  await run(`UPDATE family_code_join_requests SET first_approval_by = NULL, first_approval_at = NULL, first_approval_key = NULL, first_approval_target_person_id = NULL, first_approval_relative_person_id = NULL, first_approval_details = NULL
    WHERE status = 'WAITING' AND $1::uuid IN (target_person_id, relative_person_id, first_approval_target_person_id, first_approval_relative_person_id)`, [m.from]);
  await move('family_code_join_requests', 'first_approval_target_person_id');
  await move('family_code_join_requests', 'first_approval_relative_person_id');
  await move('family_code_join_requests', 'issuer_person_id');
  await move('family_code_join_requests', 'target_person_id');
  await move('family_code_join_requests', 'relative_person_id');
  await move('family_code_join_requests', 'placed_person_id');
  // The record that stays may already be somebody's: whoever waited for either is then without a place.
  await endRequestsWithoutPlace(client, [m.to]);

  // Follows. A follower who already follows the survivor in the same way needs one.
  await run(`DELETE FROM notification_follows t WHERE t.person_id = $1::uuid AND EXISTS (SELECT 1 FROM notification_follows k
    WHERE k.user_id = t.user_id AND k.target_type = t.target_type AND k.target_key = replace(t.target_key, $1::uuid::text, $2::uuid::text))`);
  await run(`UPDATE notification_follows SET person_id = $2::uuid, target_key = replace(target_key, $1::uuid::text, $2::uuid::text)
    WHERE person_id = $1::uuid`);
  await move('birthday_occurrences', 'person_id',
    'NOT EXISTS (SELECT 1 FROM birthday_occurrences k WHERE k.person_id = $2 AND k.occurrence_year = t.occurrence_year)');

  // Relationship requests still waiting are about the same two people under the surviving id. One that would now
  // join a record to itself, or repeats another, is withdrawn. Decided ones stay as they were decided.
  const waiting = `status IN ('proposed', 'half_accepted', 'committing', 'needs_review')`;
  await run(`UPDATE link_requests t SET status = 'withdrawn', decided_at = NOW(), updated_at = NOW()
    WHERE ${waiting} AND (t.parent_person_id = $1 OR t.child_person_id = $1) AND (
      (t.parent_person_id IN ($1, $2) AND t.child_person_id IN ($1, $2))
      OR EXISTS (SELECT 1 FROM link_requests k WHERE k.id <> t.id AND k.${waiting}
        AND k.parent_person_id = CASE WHEN t.parent_person_id = $1 THEN $2 ELSE t.parent_person_id END
        AND COALESCE(k.child_person_id, k.child_account_id) = COALESCE(CASE WHEN t.child_person_id = $1 THEN $2 ELSE t.child_person_id END, t.child_account_id)))`);
  await move('link_requests', 'parent_person_id', `t.${waiting}`);
  await move('link_requests', 'child_person_id', `t.${waiting}`);
  // Requests to change the tree that are still open and name the closed record name the survivor instead.
  await run(`UPDATE genealogy_change_requests SET proposed_changes = replace(proposed_changes::text, $1::text, $2::text)::jsonb, updated_at = NOW()
    WHERE request_type <> 'MERGE_PERSON' AND status NOT IN ('APPROVED','REJECTED','WITHDRAWN','REVOKED','EXPIRED','SUPERSEDED')
      AND strpos(proposed_changes::text, $1::text) > 0`);

  // Stories told, mourning records and a request to be removed belong to the person, not to one row of them.
  await move('elder_question_answers', 'elder_person_id');
  await move('jutho_records', 'deceased_person_id');
  await move('person_removal_requests', 'person_id', `t.status IN ('received', 'first_approved')`);
  await move('genealogy_import_match_decisions', 'target_person_id', `NOT EXISTS (SELECT 1 FROM genealogy_import_promotions p
      WHERE p.batch_id = t.batch_id AND p.state IN ('PROMOTED', 'ROLLED_BACK'))
    AND NOT EXISTS (SELECT 1 FROM genealogy_import_match_decisions k WHERE k.batch_id = t.batch_id AND k.target_person_id = $2)`);

  // "These two are different people" and pairs still to be reviewed hold for the surviving id too.
  await run(`INSERT INTO duplicate_candidates (person_a_id, person_b_id, confidence_score, detection_signals, status, review_notes, reviewed_by, reviewed_at, reported_by, reported_at, report_note)
    SELECT LEAST($2::uuid, o.other), GREATEST($2::uuid, o.other), c.confidence_score, c.detection_signals, c.status, c.review_notes, c.reviewed_by, c.reviewed_at, c.reported_by, c.reported_at, c.report_note
      FROM duplicate_candidates c
      CROSS JOIN LATERAL (SELECT CASE WHEN c.person_a_id = $1 THEN c.person_b_id ELSE c.person_a_id END AS other) o
     WHERE (c.person_a_id = $1 OR c.person_b_id = $1) AND o.other <> $2 AND c.status <> 'MERGED'
       AND NOT EXISTS (SELECT 1 FROM duplicate_candidates k WHERE (k.person_a_id = $2 AND k.person_b_id = o.other) OR (k.person_b_id = $2 AND k.person_a_id = o.other))`);
}
