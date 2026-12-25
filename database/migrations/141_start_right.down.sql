DROP INDEX IF EXISTS uq_change_requests_open_add_me;
ALTER TABLE relative_invitations DROP COLUMN IF EXISTS escalated_at;
ALTER TABLE link_requests DROP COLUMN IF EXISTS escalated_at;
