-- Rollback for 145_family_sending.sql. The requests themselves stay; only their grouping is lost.
DROP INDEX IF EXISTS genealogy_change_requests_family_sending;
ALTER TABLE genealogy_change_requests DROP COLUMN IF EXISTS family_sending_id;
