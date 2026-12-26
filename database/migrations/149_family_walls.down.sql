-- Rollback for 149_family_walls.sql. Everything written since stays; only the family of each is lost, which with one
-- family is no loss. With a second family the previous server would show its posts and events to the first, so this
-- refuses then. The memberships belong to 146 and stay.
SET LOCAL lock_timeout = '10s';

DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM families WHERE id <> '00000000-0000-4000-8000-000000000001') THEN
    RAISE EXCEPTION 'Cannot roll back 149: more than one family exists';
  END IF;
END $$;

DROP INDEX persons_family;
DROP INDEX branches_family;
DROP INDEX access_invites_used_by;
CREATE UNIQUE INDEX access_invites_open_destination_uidx ON access_invites (destination_hash) WHERE status = 'issued';
ALTER TABLE access_invites DROP COLUMN family_id;
ALTER TABLE cultural_weekly_questions DROP COLUMN family_id;
ALTER TABLE cultural_articles DROP COLUMN family_id;
ALTER TABLE cultural_documents DROP COLUMN family_id;
ALTER TABLE notification_broadcasts DROP COLUMN family_id;
ALTER TABLE calendar_events DROP COLUMN family_id;
ALTER TABLE community_posts DROP COLUMN family_id;
