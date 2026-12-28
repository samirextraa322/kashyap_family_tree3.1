DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM chat_conversations WHERE family_scope_version IS NOT NULL) THEN
    RAISE EXCEPTION 'Scoped chat data requires a compatible application; rollback refused';
  END IF;
END $$;
DROP TRIGGER chat_family_source_infer ON chat_conversations;
DROP FUNCTION infer_chat_family_source();
DROP TRIGGER chat_family_source_immutable ON chat_conversations;
DROP FUNCTION preserve_chat_family_source();
ALTER TABLE chat_conversations DROP CONSTRAINT chat_family_scope_valid;
DROP INDEX chat_conversations_family_idx;
ALTER TABLE chat_conversations DROP COLUMN family_scope_version, DROP COLUMN family_id;

DROP INDEX audit_outbox_family_idx;
ALTER TABLE audit_outbox DROP COLUMN family_id;
DROP INDEX notification_inbox_family_idx;
ALTER TABLE notification_inbox DROP COLUMN family_id;

DROP FUNCTION calendar_recurrence_current(uuid,uuid);
