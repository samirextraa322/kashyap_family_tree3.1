-- Refuse to discard provenance once a several-family writer has used it.
DO $$ BEGIN
  IF EXISTS(SELECT 1 FROM cultural_pictures WHERE family_id IS NOT NULL)
     OR EXISTS(SELECT 1 FROM cultural_revisions WHERE source_actor IS NOT NULL)
     OR EXISTS(SELECT 1 FROM community_posts WHERE source_actor IS NOT NULL)
     OR EXISTS(SELECT 1 FROM community_comments WHERE source_actor IS NOT NULL)
     OR EXISTS(SELECT 1 FROM community_post_revisions WHERE source_actor IS NOT NULL)
     OR EXISTS(SELECT 1 FROM calendar_events WHERE source_actor IS NOT NULL)
     OR EXISTS(SELECT 1 FROM calendar_event_revisions WHERE source_actor IS NOT NULL) THEN
    RAISE EXCEPTION 'Family content source snapshots require a forward migration' USING ERRCODE = '23514';
  END IF;
END $$;
DROP INDEX calendar_events_family_starts_idx;
DROP INDEX community_posts_family_feed_idx;
DROP TRIGGER calendar_revisions_source_immutable ON calendar_event_revisions;
DROP TRIGGER calendar_events_source_immutable ON calendar_events;
DROP TRIGGER community_revisions_source_immutable ON community_post_revisions;
DROP TRIGGER community_comments_source_immutable ON community_comments;
DROP TRIGGER community_posts_source_immutable ON community_posts;
DROP FUNCTION preserve_family_content_source();
DROP FUNCTION family_content_actor(UUID, UUID);
ALTER TABLE calendar_event_revisions DROP COLUMN source_actor;
ALTER TABLE calendar_events DROP COLUMN source_actor;
ALTER TABLE community_post_revisions DROP COLUMN source_actor;
ALTER TABLE community_comments DROP COLUMN source_actor;
ALTER TABLE community_posts DROP COLUMN source_actor;

ALTER TABLE cultural_revisions DROP COLUMN source_actor;
ALTER TABLE cultural_pictures DROP COLUMN family_id;
