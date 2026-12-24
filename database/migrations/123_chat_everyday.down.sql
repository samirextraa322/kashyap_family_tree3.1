-- Rollback for 123_chat_everyday.sql.

ALTER TABLE chat_participants
  DROP COLUMN IF EXISTS muted_forever,
  DROP COLUMN IF EXISTS muted_until;

DROP INDEX IF EXISTS idx_chat_messages_reply_to;

ALTER TABLE chat_messages
  DROP COLUMN IF EXISTS reply_to_message_id;
