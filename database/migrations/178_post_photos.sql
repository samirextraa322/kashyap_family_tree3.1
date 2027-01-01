-- Photos share the post row lock; reels still have one current source.
DROP INDEX community_one_current_image;
CREATE UNIQUE INDEX community_one_current_reel ON community_post_media(post_id)
WHERE removed_at IS NULL AND reel_status IS NOT NULL;
CREATE INDEX community_current_media_order ON community_post_media(post_id, created_at, asset_id)
WHERE removed_at IS NULL;
