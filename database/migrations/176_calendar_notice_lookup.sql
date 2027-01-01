-- Narrow the late-claimer lookup by event before checking its JSON version.
-- An ordinary transactional build: CONCURRENTLY deadlocks with a second server waiting for the migration lock.
CREATE INDEX IF NOT EXISTS idx_audit_outbox_calendar_notice
ON audit_outbox(entity_id, created_at DESC, id DESC)
WHERE entity_type = 'CALENDAR_EVENT'
  AND action IN ('CALENDAR_EVENT_CREATED', 'CALENDAR_EVENT_UPDATED');
