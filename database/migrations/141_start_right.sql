-- START-RIGHT: a newcomer who is not found may ask to be added, and a request left unanswered for three days
-- also goes to an admin, once. Strictly additive, so the previous app version keeps working.
ALTER TABLE link_requests ADD COLUMN IF NOT EXISTS escalated_at TIMESTAMPTZ;
ALTER TABLE relative_invitations ADD COLUMN IF NOT EXISTS escalated_at TIMESTAMPTZ;

-- One open "please add me" for each account.
CREATE UNIQUE INDEX IF NOT EXISTS uq_change_requests_open_add_me
  ON genealogy_change_requests (requester_user_id)
  WHERE request_type = 'ADD_ME' AND status = 'PENDING';
