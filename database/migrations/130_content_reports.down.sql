-- Rollback for 130_content_reports.sql. Refuse to drop if report evidence exists.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM content_reports LIMIT 1) THEN
    RAISE EXCEPTION 'Cannot drop content_reports while report evidence exists';
  END IF;
END $$;

DROP INDEX IF EXISTS idx_content_reports_event;
DROP INDEX IF EXISTS idx_content_reports_status_created;
DROP INDEX IF EXISTS idx_content_reports_open_once;
DROP TABLE IF EXISTS content_reports;
