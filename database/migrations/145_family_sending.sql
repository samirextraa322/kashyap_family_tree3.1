-- FAMILY-TONIGHT: close relatives sent together keep one number, so an admin and the sender see them as one
-- group. Nothing is checked or approved by it. The previous server version ignores the column.
ALTER TABLE genealogy_change_requests ADD COLUMN IF NOT EXISTS family_sending_id UUID;
CREATE INDEX IF NOT EXISTS genealogy_change_requests_family_sending
  ON genealogy_change_requests (requester_user_id, family_sending_id) WHERE family_sending_id IS NOT NULL;
