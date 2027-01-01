-- Preserve the oldest current photo before restoring the single-media constraint.
LOCK TABLE community_post_media IN ACCESS EXCLUSIVE MODE;
WITH ranked AS (
 SELECT asset_id, row_number() OVER (PARTITION BY post_id ORDER BY created_at, asset_id) AS position
 FROM community_post_media WHERE removed_at IS NULL
)
UPDATE community_post_media m SET removed_at=NOW()
FROM ranked r WHERE m.asset_id=r.asset_id AND r.position > 1;
DROP INDEX community_current_media_order;
DROP INDEX community_one_current_reel;
CREATE UNIQUE INDEX community_one_current_image ON community_post_media(post_id) WHERE removed_at IS NULL;
