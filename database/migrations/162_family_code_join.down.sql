-- Roll back CODE-50 family code join + half-approved stage.
DELETE FROM notification_inbox WHERE destination = '/family-code-join';
ALTER TABLE notification_inbox DROP CONSTRAINT IF EXISTS notification_inbox_destination_check;
ALTER TABLE notification_inbox ADD CONSTRAINT notification_inbox_destination_check
  CHECK (destination IN (
    '/claims', '/change-requests', '/chat', '/calendar', '/broadcasts',
    '/community', '/link-requests', '/family', '/distant-join'
  ));

DROP TABLE IF EXISTS family_code_join_requests;

ALTER TABLE family_codes DROP COLUMN IF EXISTS revoked_by;
ALTER TABLE community_posts DROP COLUMN IF EXISTS full_members_only;
