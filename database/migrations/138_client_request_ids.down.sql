-- Rollback for 138_client_request_ids.sql.
DROP INDEX IF EXISTS uq_change_requests_client_id;
ALTER TABLE genealogy_change_requests DROP COLUMN IF EXISTS client_request_id;

DROP INDEX IF EXISTS uq_community_comments_client_id;
ALTER TABLE community_comments DROP COLUMN IF EXISTS client_comment_id;

DROP INDEX IF EXISTS uq_community_posts_client_id;
ALTER TABLE community_posts DROP COLUMN IF EXISTS client_post_id;
