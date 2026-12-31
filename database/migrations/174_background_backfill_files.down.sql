SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '5s';
DROP TABLE background_backfill_files;
DROP TRIGGER backfill_inbox_source ON notification_inbox;
DROP FUNCTION infer_backfill_inbox_source();
DROP TRIGGER backfill_notice_source ON audit_outbox;
DROP FUNCTION infer_backfill_notice_source();
