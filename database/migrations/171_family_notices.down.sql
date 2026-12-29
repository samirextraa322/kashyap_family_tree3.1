SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '5s';
-- One timed statement bounds all metadata work, not just each individual DDL.
DO $schema$ BEGIN
  EXECUTE $ddl$
DROP TRIGGER notification_follows_source ON notification_follows;
DROP FUNCTION infer_follow_family_source();
DROP INDEX IF EXISTS notification_follows_family_idx;
ALTER TABLE notification_follows DROP COLUMN family_id;
-- Migration-170 outbox/inbox metadata is retained.
$ddl$;
END $schema$;
