-- Run outside a transaction, after stopping incompatible migration runners.
DROP INDEX CONCURRENTLY IF EXISTS idx_audit_outbox_calendar_notice;
