SET LOCAL lock_timeout = '10s';

-- The older rule refuses these rows, so they are removed; the events stay in the audit record.
DELETE FROM notification_inbox WHERE destination = '/family';
ALTER TABLE notification_inbox DROP CONSTRAINT IF EXISTS notification_inbox_destination_check;
ALTER TABLE notification_inbox ADD CONSTRAINT notification_inbox_destination_check
  CHECK (destination IN ('/claims', '/change-requests', '/chat', '/calendar', '/broadcasts', '/community', '/link-requests'));
