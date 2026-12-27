-- Notices about a family (admins changed, a connection between families) point at '/family'. The inbox did not allow
-- it, so none of them was ever delivered. Additive: the previous server version writes nothing that this refuses.

SET LOCAL lock_timeout = '10s';

ALTER TABLE notification_inbox DROP CONSTRAINT IF EXISTS notification_inbox_destination_check;
ALTER TABLE notification_inbox ADD CONSTRAINT notification_inbox_destination_check
  CHECK (destination IN ('/claims', '/change-requests', '/chat', '/calendar', '/broadcasts', '/community', '/link-requests', '/family'));
