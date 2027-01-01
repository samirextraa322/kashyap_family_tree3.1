-- Indexes for late-claimer checks, and active event invitations.
-- Ordinary transactional build (no CONCURRENTLY, to avoid migration-lock deadlocks).
CREATE INDEX IF NOT EXISTS idx_calendar_notice_user_event
ON calendar_notification_recipients(user_id, event_id, event_version);

CREATE INDEX IF NOT EXISTS idx_event_invitations_person_active
ON event_invitations(invited_person_id, event_id)
WHERE revoked_at IS NULL AND invited_person_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_event_invitations_user_active
ON event_invitations(invited_user_id, event_id)
WHERE revoked_at IS NULL AND invited_user_id IS NOT NULL;
