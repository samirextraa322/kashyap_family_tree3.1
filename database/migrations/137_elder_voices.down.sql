-- Rollback for 137_elder_voices.sql. Refuse to drop if elder answer decisions exist.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM elder_question_answers LIMIT 1) THEN
    RAISE EXCEPTION 'Cannot drop elder_question_answers while answer records exist';
  END IF;
END $$;

DROP INDEX IF EXISTS idx_elder_answers_home_kept;
DROP INDEX IF EXISTS idx_elder_answers_question_message;
DROP INDEX IF EXISTS idx_elder_answers_person_kept;
DROP TABLE IF EXISTS elder_question_answers;

DROP INDEX IF EXISTS idx_chat_messages_question_id;
ALTER TABLE chat_messages DROP COLUMN IF EXISTS question_id;
