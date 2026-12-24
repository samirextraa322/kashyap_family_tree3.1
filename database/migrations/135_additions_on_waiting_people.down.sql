-- The previous app cannot finish an addition that hangs on another, so those are closed, not lost.
UPDATE genealogy_change_requests SET status = 'WITHDRAWN', updated_at = NOW() WHERE status = 'ON_HOLD';
DROP INDEX IF EXISTS genealogy_change_requests_on_hold_idx;
ALTER TABLE genealogy_change_requests
  DROP COLUMN IF EXISTS closed_because,
  DROP COLUMN IF EXISTS waits_for_id;
