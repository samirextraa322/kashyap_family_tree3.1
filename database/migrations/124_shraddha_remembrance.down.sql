-- Rollback of 124_shraddha_remembrance.sql.
DELETE FROM notification_inbox WHERE category = 'REMEMBRANCE';
ALTER TABLE notification_inbox DROP CONSTRAINT notification_inbox_category_check;
ALTER TABLE notification_inbox ADD CONSTRAINT notification_inbox_category_check
  CHECK (category IN ('WORKFLOW','CHAT','EVENT','BROADCAST','BIRTHDAY'));
DROP TRIGGER IF EXISTS trg_persons_redaction_removes_shraddha ON persons;
DROP FUNCTION IF EXISTS persons_redaction_removes_shraddha();
DROP TABLE IF EXISTS shraddha_notice_recipients;
DROP TABLE IF EXISTS shraddha_asks;
DROP TABLE IF EXISTS shraddha_reminders;
DROP TABLE IF EXISTS shraddha_replies;
DROP TABLE IF EXISTS shraddha_days;
DROP TABLE IF EXISTS shraddha_people;
