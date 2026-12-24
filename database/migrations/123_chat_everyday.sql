-- CHAT-EVERYDAY: message replies (reference only, no copied text) and per-member conversation mute.
-- All columns are nullable or defaulted so the previous app version keeps working unchanged.

ALTER TABLE chat_messages
  ADD COLUMN IF NOT EXISTS reply_to_message_id UUID REFERENCES chat_messages(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_chat_messages_reply_to
  ON chat_messages(reply_to_message_id)
  WHERE reply_to_message_id IS NOT NULL;

ALTER TABLE chat_participants
  ADD COLUMN IF NOT EXISTS muted_until TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS muted_forever BOOLEAN NOT NULL DEFAULT FALSE;
