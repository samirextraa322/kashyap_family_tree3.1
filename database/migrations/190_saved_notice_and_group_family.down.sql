-- Rows already given a family keep it: every released reader ignores the column while the switch is off.
DROP TRIGGER group_source_family_190 ON chat_conversations;
DROP FUNCTION infer_group_family();
DROP TRIGGER notice_source_family_190 ON audit_outbox;
DROP FUNCTION infer_notice_family();
DROP FUNCTION notice_source_family(text, text, text);
DROP FUNCTION account_source_family(uuid);
