import { accountPersonSql } from '../../common/family/request-place';
import { PoolClient } from 'pg';
import { eventVisibility } from '../calendar';
import type { PrivacyEngineService } from '../genealogy';
import { ChatMediaService } from './chat-media.service';

/**
 * Keeps an event's chat in step with the replies, inside the caller's transaction. Callers hold the event row
 * lock; the conversation is locked next, the same order as making the group.
 */
type Client = Pick<PoolClient, 'query'>;

const COMING = ['GOING', 'MAYBE', 'ATTENDING'];
const MAX_GROUP_MEMBERS = 50;
const media = new ChatMediaService();

async function openEventChat(client: Client, eventId: string) {
  return (await client.query(
    `SELECT c.id, c.closed_at, e.host_user_id FROM chat_conversations c JOIN calendar_events e ON e.id = c.event_id
      WHERE c.event_id = $1 FOR UPDATE OF c`, [eventId],
  )).rows[0] as { id: string; closed_at: Date | null; host_user_id: string } | undefined;
}

async function record(client: Client, action: string, conversationId: string, userId: string) {
  const version = (await client.query(
    'UPDATE chat_conversations SET version = version + 1, updated_at = NOW() WHERE id = $1 RETURNING version', [conversationId],
  )).rows[0].version;
  await client.query(
    `INSERT INTO audit_outbox(action, entity_type, entity_id, actor_id, new_value, status)
     VALUES($1, 'chat_conversation', $2, $3, $4, 'PENDING')`,
    [action, conversationId, userId, JSON.stringify({ memberUserId: userId, version })],
  );
}

async function takeOut(client: Client, conversationId: string, userId: string) {
  // The owner looks after the group, so a reply never takes them out of it.
  const left = (await client.query(
    `UPDATE chat_participants SET left_at = NOW(), group_role = 'MEMBER'
      WHERE conversation_id = $1 AND user_id = $2 AND left_at IS NULL AND group_role <> 'OWNER' RETURNING user_id`,
    [conversationId, userId],
  )).rows[0];
  if (!left) return;
  await media.revoke(client as PoolClient, conversationId, userId);
  await record(client, 'CHAT_MEMBER_LEFT', conversationId, userId);
}

/**
 * One person has just answered. Going or Maybe adds them, Can't go takes them out. Someone the organizer removed
 * by hand stays out, and someone who left stays out until their answer changes from not coming to coming.
 * The age and block rules are the ones used when the group was made.
 */
export async function followEventReply(
  client: Client,
  eventId: string,
  userId: string,
  previous: string | null,
  response: string,
  privacy: Pick<PrivacyEngineService, 'isMinorOrUncertainAge'>,
): Promise<void> {
  const chat = await openEventChat(client, eventId);
  if (!chat || chat.closed_at) return;
  if (!COMING.includes(response)) {
    // The organizer stays in their own event's chat whatever they answer.
    return userId === chat.host_user_id ? undefined : takeOut(client, chat.id, userId);
  }
  const row = (await client.query(
    'SELECT left_at, removed_at FROM chat_participants WHERE conversation_id = $1 AND user_id = $2', [chat.id, userId],
  )).rows[0] as { left_at: Date | null; removed_at: Date | null } | undefined;
  if (row && (!row.left_at || row.removed_at || COMING.includes(previous ?? ''))) return;
  const person = (await client.query(
    `SELECT ${accountPersonSql('u')} AS person_id, p.birth_year_bs, p.birth_date_bs, p.birth_date_ad::text AS birth_date_ad, p.living_status,
            p.is_minor_protected, p.is_archived
       FROM user_accounts u LEFT JOIN persons p ON p.id = ${accountPersonSql('u')}
      WHERE u.id = $2 AND u.is_active = TRUE AND u.is_suspended = FALSE AND u.deleted_at IS NULL
        AND EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id = u.id AND r.role NOT IN ('GUEST', 'REGISTERED_USER'))
        AND EXISTS(SELECT 1 FROM calendar_events ce WHERE ce.id = $1 AND ${eventVisibility('ce', 'u')})
        AND NOT EXISTS(SELECT 1 FROM chat_blocks b JOIN chat_participants o ON o.conversation_id = $3 AND o.group_role = 'OWNER'
          WHERE (b.blocker_id = o.user_id AND b.blocked_id = u.id) OR (b.blocker_id = u.id AND b.blocked_id = o.user_id))`,
    [eventId, userId, chat.id],
  )).rows[0];
  if (!person || (person.person_id && (person.is_archived || privacy.isMinorOrUncertainAge(person)))) return;
  const { count, boundary } = (await client.query(
    `SELECT (SELECT count(*)::int FROM chat_participants WHERE conversation_id = $1 AND left_at IS NULL) AS count,
            (SELECT COALESCE(MAX(sequence), 0) FROM chat_messages WHERE conversation_id = $1) AS boundary`,
    [chat.id],
  )).rows[0];
  if (count >= MAX_GROUP_MEMBERS) return;
  // A newcomer reads from where they come in, as with anyone added by hand.
  await client.query(
    `INSERT INTO chat_participants(conversation_id, user_id, history_from_sequence) VALUES($1, $2, $3)
     ON CONFLICT(conversation_id, user_id) DO UPDATE SET left_at = NULL, group_role = 'MEMBER', joined_at = NOW(),
       history_from_sequence = $3 WHERE chat_participants.removed_at IS NULL`,
    [chat.id, userId, boundary],
  );
  await record(client, 'CHAT_MEMBER_JOINED', chat.id, userId);
}

/** After guests were removed from the event: whoever is no longer invited leaves its chat. */
export async function dropRemovedGuests(client: Client, eventId: string): Promise<void> {
  const chat = await openEventChat(client, eventId);
  if (!chat) return;
  const gone = (await client.query(
    `SELECT cp.user_id FROM chat_participants cp JOIN user_accounts u ON u.id = cp.user_id
      WHERE cp.conversation_id = $2 AND cp.left_at IS NULL
        AND EXISTS(SELECT 1 FROM event_invitations i WHERE i.event_id = $1 AND i.revoked_at IS NOT NULL
          AND (i.invited_user_id = u.id OR i.invited_person_id = ${accountPersonSql('u')}))
        AND NOT EXISTS(SELECT 1 FROM event_invitations i WHERE i.event_id = $1 AND i.revoked_at IS NULL
          AND (i.invited_user_id = u.id OR i.invited_person_id = ${accountPersonSql('u')}))`,
    [eventId, chat.id],
  )).rows as Array<{ user_id: string }>;
  for (const { user_id } of gone) {
    if (user_id !== chat.host_user_id) await takeOut(client, chat.id, user_id);
  }
}
