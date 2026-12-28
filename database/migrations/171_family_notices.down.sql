DROP INDEX notification_follows_family_idx;
ALTER TABLE notification_follows DROP COLUMN family_id;
-- Migration-170 outbox/inbox metadata is retained.
