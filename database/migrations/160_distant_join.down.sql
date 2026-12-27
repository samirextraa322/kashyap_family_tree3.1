-- Roll back PLACE-46 distant relative and unplaced member tables.
DELETE FROM notification_inbox WHERE destination = '/distant-join';
ALTER TABLE notification_inbox DROP CONSTRAINT IF EXISTS notification_inbox_destination_check;
ALTER TABLE notification_inbox ADD CONSTRAINT notification_inbox_destination_check
  CHECK (destination IN ('/claims', '/change-requests', '/chat', '/calendar', '/broadcasts', '/community', '/link-requests', '/family'));

DROP TABLE IF EXISTS post_direct_invites;
DROP TABLE IF EXISTS relation_path_drafts;
DROP TABLE IF EXISTS distant_relative_joins;
DROP TABLE IF EXISTS unplaced_invites;
DROP TABLE IF EXISTS unplaced_memberships;
