-- FILL-TREE: a relative may be added onto one of the member's own additions that is still waiting.
-- Such a request has status ON_HOLD and no target person until the first one is in the tree.
-- Nullable columns and a status the previous app does not act on, so it keeps working.
ALTER TABLE genealogy_change_requests
  ADD COLUMN IF NOT EXISTS waits_for_id UUID REFERENCES genealogy_change_requests(id)
    CHECK (waits_for_id <> id),
  ADD COLUMN IF NOT EXISTS closed_because TEXT
    CHECK (closed_because IN ('FIRST_REFUSED', 'FIRST_TAKEN_BACK', 'NOT_POSSIBLE'));

CREATE INDEX IF NOT EXISTS genealogy_change_requests_on_hold_idx
  ON genealogy_change_requests (waits_for_id)
  WHERE status = 'ON_HOLD';
