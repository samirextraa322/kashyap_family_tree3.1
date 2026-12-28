import { familySqlScopeEnabled } from '../../common/family/request-place';
import type { PoolClient } from 'pg';

/** Person columns an account can write about "itself", and the names its audit records use for them. */
const DETAILS = { current_address: 'currentAddress', occupation: 'occupation', education: 'education', biography: 'biography' } as const;
const CHOICES = {
  profile_visibility: 'profileVisibility', phone_visibility: 'contactVisibility', address_visibility: 'addressVisibility',
  dob_visibility: 'dobVisibility', show_in_family_line: 'showInFamilyLine',
} as const;
const BIRTH_KEYS = ['birthDateAd', 'birthDateBs', 'birthYearBs'];

type Written = { old_value: Record<string, unknown> | null; new_value: Record<string, unknown> | null };

/**
 * An account was joined to the wrong Person and has just been taken off it. Whatever the join gave the account
 * stays with the Person (invitations), and whatever the account did under that name goes: its place in the family's
 * chats, its stories, its details and privacy choices. Otherwise all of it would show again after the next join.
 * The caller holds the account and the Person and has already separated them. `since` is when the join was made.
 * `samePerson`: it was the right person, who lost the account. Their stories and what they wrote about themself are
 * true and stay on their page; the account they left still loses the family's chats, posts and invitations.
 */
export async function clearAfterSeparation(
  client: PoolClient,
  join: { accountId: string; personId: string; since: Date | string; personArchived?: boolean; samePerson?: boolean },
): Promise<void> {
  const { accountId, personId, since } = join;
  await returnInvitations(client, accountId, personId, join.personArchived === true);
  await leaveChats(client, accountId, since, personId);
  if (!join.samePerson) await client.query(
    `UPDATE elder_question_answers
        SET audience = 'PRIVATE', withdrawn_at = COALESCE(withdrawn_at, NOW()), audio_access_version = audio_access_version + 1, updated_at = NOW()
      WHERE elder_user_id = $1 AND elder_person_id = $2`,
    [accountId, personId],
  );
  await removeFamilyPosts(client, accountId, since, personId);
  // Requests the account was asked, or asked, as this Person. Left open they would block asking the right one.
  await client.query(
    `UPDATE link_requests SET status = 'withdrawn', decided_at = NOW(), updated_at = NOW()
      WHERE status IN ('proposed', 'half_accepted', 'needs_review')
        AND ((parent_account_id = $1 AND parent_person_id = $2) OR (proposer_account_id = $1 AND child_person_id = $2))`,
    [accountId, personId],
  );
  if (!join.personArchived && !join.samePerson) await restoreDetails(client, accountId, personId, since);
}

/** The Person stays invited. An answer the account gave for itself was never this Person's answer. */
async function returnInvitations(client: PoolClient, accountId: string, personId: string, revoke: boolean): Promise<void> {
  await client.query(
    `UPDATE event_invitations SET invited_user_id = NULL,
            rsvp_status = CASE WHEN proxy_by IS NULL THEN 'INVITED' ELSE rsvp_status END,
            notes = CASE WHEN proxy_by IS NULL THEN NULL ELSE notes END,
            party_size = CASE WHEN proxy_by IS NULL THEN NULL ELSE party_size END,
            responded_at = CASE WHEN proxy_by IS NULL THEN NULL ELSE responded_at END,
            revoked_at = CASE WHEN $3 THEN COALESCE(revoked_at, NOW()) ELSE revoked_at END, updated_at = NOW()
      WHERE invited_user_id = $1 AND invited_person_id = $2`,
    [accountId, personId, revoke],
  );
}

/**
 * Posts "for my relatives" were written for this family. "Relatives" is read from where the account stands now, so
 * after the next join another family would read them, with this family's comments under them.
 */
async function removeFamilyPosts(client: PoolClient, accountId: string, since: Date | string, personId: string): Promise<void> {
  const ids = (await client.query<{ id: string }>(
    `UPDATE community_posts SET status = 'DELETED', deleted_at = NOW(), version = version + 1, updated_at = NOW()
      WHERE author_user_id = $1 AND audience = 'RELATIVES' AND created_at >= $2 AND deleted_at IS NULL${familySqlScopeEnabled() ? ' AND family_id=(SELECT family_id FROM persons WHERE id=$3::uuid)' : ''} RETURNING id`,
    [accountId, since, ...(familySqlScopeEnabled() ? [personId] : [])],
  )).rows.map((row) => row.id);
  if (!ids.length) return;
  await client.query("UPDATE community_post_appeals SET status = 'WITHDRAWN', resolved_at = NOW() WHERE post_id = ANY($1::uuid[]) AND status = 'OPEN'", [ids]);
  await client.query("UPDATE community_escalations SET status = 'WITHDRAWN', resolved_at = NOW() WHERE post_id = ANY($1::uuid[]) AND status = 'OPEN'", [ids]);
  await client.query(
    `UPDATE community_comment_reports SET status = 'WITHDRAWN', resolved_at = NOW()
      WHERE status = 'OPEN' AND comment_id IN (SELECT id FROM community_comments WHERE post_id = ANY($1::uuid[]))`, [ids]);
}

/** Chats entered while joined. A later chat with one of these relatives starts empty; the others keep everything. */
async function leaveChats(client: PoolClient, accountId: string, since: Date | string, personId: string): Promise<void> {
  const chats = (await client.query<{ id: string; is_group: boolean; closed_at: Date | null }>(
    `SELECT c.id, c.is_group, c.closed_at FROM chat_conversations c
      WHERE EXISTS (SELECT 1 FROM chat_participants p WHERE p.conversation_id = c.id AND p.user_id = $1 AND p.joined_at >= $2)
      ${familySqlScopeEnabled() ? `AND (
        EXISTS (SELECT 1 FROM calendar_events e WHERE e.id=c.event_id AND e.family_id=(SELECT family_id FROM persons WHERE id=$3::uuid))
        OR EXISTS (SELECT 1 FROM unplaced_memberships m WHERE c.direct_key LIKE 'unplaced:' || m.id::text || ':%' AND m.family_id=(SELECT family_id FROM persons WHERE id=$3::uuid))
        OR EXISTS (SELECT 1 FROM family_code_join_requests r WHERE c.direct_key LIKE 'fcjoin:' || r.id::text || ':%' AND r.family_id=(SELECT family_id FROM persons WHERE id=$3::uuid)))` : ''}
      ORDER BY c.id FOR UPDATE`,
    [accountId, since, ...(familySqlScopeEnabled() ? [personId] : [])],
  )).rows;
  for (const chat of chats) {
    const cut = `history_from_sequence = greatest(history_from_sequence, (SELECT COALESCE(max(sequence), 0) FROM chat_messages WHERE conversation_id = $1)),
                 last_read_sequence = greatest(last_read_sequence, (SELECT COALESCE(max(sequence), 0) FROM chat_messages WHERE conversation_id = $1))`;
    if (!chat.is_group) {
      // As when a member deletes a private chat: it is gone for them until somebody writes again.
      await client.query(
        `UPDATE chat_participants SET conversation_deleted_at = COALESCE(conversation_deleted_at, NOW()), ${cut} WHERE conversation_id = $1 AND user_id = $2`,
        [chat.id, accountId],
      );
      continue;
    }
    const before = (await client.query<{ group_role: string; left_at: Date | null }>(
      'SELECT group_role, left_at FROM chat_participants WHERE conversation_id = $1 AND user_id = $2', [chat.id, accountId],
    )).rows[0];
    await client.query(
      `UPDATE chat_participants SET left_at = COALESCE(left_at, NOW()), group_role = 'MEMBER', ${cut} WHERE conversation_id = $1 AND user_id = $2`,
      [chat.id, accountId],
    );
    if (before.left_at) continue;
    if (before.group_role === 'OWNER') await handOverGroup(client, chat.id);
    const { version } = (await client.query<{ version: number }>(
      'UPDATE chat_conversations SET version = version + 1, updated_at = NOW() WHERE id = $1 RETURNING version', [chat.id],
    )).rows[0];
    await client.query(
      `INSERT INTO audit_outbox(action, entity_type, entity_id, actor_id, new_value, status)
       VALUES('CHAT_MEMBER_LEFT', 'chat_conversation', $1, $2, $3, 'PENDING')`,
      [chat.id, accountId, JSON.stringify({ memberUserId: accountId, version })],
    );
  }
}

/** A group is never left without an owner: an administrator of it first, then whoever has been there longest. */
export async function handOverGroup(client: PoolClient, conversationId: string): Promise<void> {
  await client.query(
    `UPDATE chat_participants SET group_role = 'OWNER' WHERE conversation_id = $1 AND user_id = (
       SELECT p.user_id FROM chat_participants p JOIN user_accounts u ON u.id = p.user_id
        WHERE p.conversation_id = $1 AND p.left_at IS NULL AND p.removed_at IS NULL
          AND u.is_active AND NOT u.is_suspended AND u.deleted_at IS NULL AND ${familySqlScopeEnabled() ? `EXISTS(SELECT 1 FROM family_memberships owner_place JOIN chat_conversations owner_chat ON owner_chat.id=p.conversation_id WHERE owner_place.account_id=u.id AND owner_place.status='ACTIVE' AND owner_place.person_id IS NOT NULL AND (owner_chat.family_id IS NULL OR owner_place.family_id=owner_chat.family_id))` : 'u.person_id IS NOT NULL'}
        ORDER BY (p.group_role = 'ADMIN') DESC, p.joined_at, p.user_id LIMIT 1)`,
    [conversationId],
  );
}

/** Puts back what stood there before the account's first change, unless somebody else has changed it since. */
async function restoreDetails(client: PoolClient, accountId: string, personId: string, since: Date | string): Promise<void> {
  const written = async (action: string, entityId: string) => (await client.query<Written>(
    `SELECT old_value, new_value FROM audit_outbox
      WHERE action = $1 AND entity_id = $2 AND actor_id = $3 AND created_at >= $4 ORDER BY created_at, id`,
    [action, entityId, accountId, since],
  )).rows;
  const now = (await client.query<Record<string, unknown>>('SELECT * FROM persons WHERE id = $1', [personId])).rows[0];
  const back: Array<[string, unknown]> = [];
  const compare = (columns: Record<string, string>, records: Written[], unknownIsEmpty: boolean) => {
    for (const [column, key] of Object.entries(columns)) {
      const own = records.filter((record) => record.new_value && record.new_value[key] !== undefined);
      if (!own.length || (own[own.length - 1].new_value![key] ?? null) !== (now[column] ?? null)) continue;
      const before = own[0].old_value?.[key];
      if (before === undefined && !unknownIsEmpty) continue;
      if ((before ?? null) !== (now[column] ?? null)) back.push([column, before ?? null]);
    }
  };
  compare(DETAILS, await written('PROFILE_UPDATED', personId), true);
  if (!familySqlScopeEnabled()) compare(CHOICES, await written('PRIVACY_SETTINGS_UPDATED', accountId), false);
  if (back.length) {
    // Column names come from the two lists above, never from a request.
    await client.query(
      `UPDATE persons SET ${back.map(([column], i) => `${column} = $${i + 2}`).join(', ')}, version = version + 1, updated_at = NOW() WHERE id = $1`,
      [personId, ...back.map(([, value]) => value)],
    );
  }
  // The birth date the account gave as its own is allowed only where none was recorded. A date somebody checked
  // since stays, and so does any protection: undoing a join never makes a record more open.
  await client.query(
    `UPDATE persons p SET birth_date_ad = NULL, birth_date_bs = NULL, birth_year_bs = NULL, birth_source = 'verified', version = version + 1, updated_at = NOW()
      WHERE p.id = $1 AND p.birth_source = 'self_reported' AND EXISTS (
        SELECT 1 FROM audit_outbox own WHERE own.action = 'SELF_BIRTH_DATE_ADDED' AND own.entity_id = $1::text AND own.actor_id = $2::text AND own.created_at >= $3
          AND NOT EXISTS (SELECT 1 FROM audit_outbox o WHERE o.action = 'GENEALOGY_UPDATE_PERSON' AND o.entity_id = $1::text
                            AND o.created_at >= own.created_at AND o.new_value ?| $4::text[])
          AND NOT EXISTS (SELECT 1 FROM genealogy_change_requests r WHERE r.target_person_id = $1 AND r.status = 'APPROVED'
                            AND r.request_type NOT LIKE 'ADD%' AND r.updated_at >= own.created_at AND r.proposed_changes ?| $4::text[]))`,
    [personId, accountId, since, BIRTH_KEYS],
  );
}
