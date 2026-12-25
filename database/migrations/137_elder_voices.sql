-- ELDER-VOICES: link weekly questions asked in chat, and keep elder answers
-- explicitly chosen for the family.
-- Strictly additive: nullable column on chat_messages and a new table, so the
-- previous app version keeps working unchanged.

ALTER TABLE chat_messages
  ADD COLUMN IF NOT EXISTS question_id UUID REFERENCES cultural_weekly_questions(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_chat_messages_question_id
  ON chat_messages(question_id)
  WHERE question_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS elder_question_answers (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  question_id UUID NOT NULL REFERENCES cultural_weekly_questions(id) ON DELETE RESTRICT,
  question_message_id UUID NOT NULL REFERENCES chat_messages(id) ON DELETE CASCADE,
  answer_message_id UUID NOT NULL UNIQUE REFERENCES chat_messages(id) ON DELETE CASCADE,
  conversation_id UUID NOT NULL REFERENCES chat_conversations(id) ON DELETE CASCADE,
  elder_user_id UUID NOT NULL REFERENCES user_accounts(id) ON DELETE CASCADE,
  elder_person_id UUID NOT NULL REFERENCES persons(id) ON DELETE CASCADE,
  asker_user_id UUID NOT NULL REFERENCES user_accounts(id) ON DELETE CASCADE,
  audience TEXT NOT NULL CHECK (audience IN ('PRIVATE', 'IMMEDIATE_FAMILY', 'RELATIVES')),
  audio_access_version INT NOT NULL DEFAULT 1,
  kept_at TIMESTAMPTZ,
  withdrawn_at TIMESTAMPTZ,
  hidden_at TIMESTAMPTZ,
  hidden_by UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT chk_elder_answers_kept_audience
    CHECK (audience = 'PRIVATE' OR kept_at IS NOT NULL)
);

CREATE INDEX IF NOT EXISTS idx_elder_answers_person_kept
  ON elder_question_answers(elder_person_id, kept_at DESC)
  WHERE audience <> 'PRIVATE' AND withdrawn_at IS NULL AND hidden_at IS NULL;

CREATE INDEX IF NOT EXISTS idx_elder_answers_question_message
  ON elder_question_answers(question_message_id);

CREATE INDEX IF NOT EXISTS idx_elder_answers_home_kept
  ON elder_question_answers(kept_at DESC, id)
  WHERE audience <> 'PRIVATE' AND withdrawn_at IS NULL AND hidden_at IS NULL;
