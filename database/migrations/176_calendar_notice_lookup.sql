-- Run as one autocommit statement (MigrationService explicitly handles 176).
-- Narrow the late-claimer lookup by event before checking its JSON version.
CREATE INDEX CONCURRENTLY idx_audit_outbox_calendar_notice
ON audit_outbox(entity_id, created_at DESC, id DESC)
WHERE entity_type = 'CALENDAR_EVENT'
  AND action IN ('CALENDAR_EVENT_CREATED', 'CALENDAR_EVENT_UPDATED');
