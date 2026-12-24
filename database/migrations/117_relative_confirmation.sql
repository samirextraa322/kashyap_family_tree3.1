-- FAMILY-ADD: a close relative may confirm the addition of a new family member.
-- All columns are nullable: requests made before this, and by older apps, keep their admin-only route.
ALTER TABLE genealogy_change_requests
  ADD COLUMN IF NOT EXISTS relative_state TEXT
    CHECK (relative_state IN ('OPEN', 'OBJECTED', 'CONFIRMED', 'ADMIN')),
  ADD COLUMN IF NOT EXISTS relative_expires_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS relative_decided_by UUID REFERENCES user_accounts(id),
  ADD COLUMN IF NOT EXISTS relative_decided_at TIMESTAMPTZ;

CREATE INDEX IF NOT EXISTS genealogy_change_requests_relative_open_idx
  ON genealogy_change_requests (target_person_id)
  WHERE relative_state = 'OPEN' AND status = 'PENDING';
