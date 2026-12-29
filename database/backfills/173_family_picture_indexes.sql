-- Autocommit only. If interrupted, DROP INDEX CONCURRENTLY IF EXISTS media_assets_family_picture before retry.
SET lock_timeout = '2s';
SET statement_timeout = '30s';
CREATE INDEX CONCURRENTLY IF NOT EXISTS media_assets_family_picture ON media_assets(family_picture_family_id) WHERE family_picture_family_id IS NOT NULL;
ALTER TABLE families VALIDATE CONSTRAINT families_picture_asset_id_fkey;
ALTER TABLE media_assets VALIDATE CONSTRAINT media_assets_family_picture_family_id_fkey;
RESET lock_timeout;
RESET statement_timeout;
