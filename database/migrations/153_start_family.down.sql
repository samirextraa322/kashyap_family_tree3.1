SET LOCAL lock_timeout = '10s';

DROP INDEX IF EXISTS family_memberships_one_owner_key;
-- Without the mark these rows would read as app-wide branch admins, so they go. Memberships keep the roles.
DELETE FROM user_roles WHERE family_grant;
ALTER TABLE user_roles DROP COLUMN IF EXISTS family_grant;
DROP INDEX IF EXISTS families_start_request_key;
ALTER TABLE families DROP COLUMN IF EXISTS client_request_id, DROP COLUMN IF EXISTS origin_place;
