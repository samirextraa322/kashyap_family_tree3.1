-- Rollback for 139_family_feed.sql. A post for relatives would become a post for everyone, so refuse while any exists.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM community_posts WHERE audience = 'RELATIVES' LIMIT 1) THEN
    RAISE EXCEPTION 'Cannot drop community_posts.audience while posts for relatives exist';
  END IF;
END $$;

DELETE FROM notification_inbox WHERE action = 'COMMUNITY_POST_ANSWERED';
DROP TABLE IF EXISTS community_post_answer_notices;
DROP TABLE IF EXISTS community_post_answers;
ALTER TABLE notification_preferences DROP COLUMN IF EXISTS post_answers_enabled;
ALTER TABLE community_posts DROP COLUMN IF EXISTS audience;
