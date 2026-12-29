-- Autocommit only. If interrupted, DROP INDEX CONCURRENTLY IF EXISTS notification_follows_family_idx before retry.
SET lock_timeout = '2s';
SET statement_timeout = '30s';
CREATE INDEX CONCURRENTLY IF NOT EXISTS notification_follows_family_idx ON notification_follows(user_id,family_id,id);
ALTER TABLE notification_follows VALIDATE CONSTRAINT notification_follows_family_id_fkey;
RESET lock_timeout;
RESET statement_timeout;
