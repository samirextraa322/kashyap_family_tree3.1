-- WEAK-SIGNAL: optional client request IDs for idempotent retries on slow or
-- dropped connections. Strictly additive (nullable columns and partial unique
-- indexes), so the previous app version keeps working unchanged.

ALTER TABLE community_posts
  ADD COLUMN IF NOT EXISTS client_post_id UUID;

CREATE UNIQUE INDEX IF NOT EXISTS uq_community_posts_client_id
  ON community_posts (author_user_id, client_post_id)
  WHERE client_post_id IS NOT NULL;

ALTER TABLE community_comments
  ADD COLUMN IF NOT EXISTS client_comment_id UUID;

CREATE UNIQUE INDEX IF NOT EXISTS uq_community_comments_client_id
  ON community_comments (post_id, author_user_id, client_comment_id)
  WHERE client_comment_id IS NOT NULL;

ALTER TABLE genealogy_change_requests
  ADD COLUMN IF NOT EXISTS client_request_id UUID;

CREATE UNIQUE INDEX IF NOT EXISTS uq_change_requests_client_id
  ON genealogy_change_requests (requester_user_id, client_request_id)
  WHERE client_request_id IS NOT NULL;
