DROP INDEX IF EXISTS genealogy_change_requests_relative_open_idx;
ALTER TABLE genealogy_change_requests
  DROP COLUMN IF EXISTS relative_state,
  DROP COLUMN IF EXISTS relative_expires_at,
  DROP COLUMN IF EXISTS relative_decided_by,
  DROP COLUMN IF EXISTS relative_decided_at;
