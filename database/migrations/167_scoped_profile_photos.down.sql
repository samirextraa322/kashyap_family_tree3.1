-- Keep already chosen person photos; a rollback must never resurrect an account photo.
DROP FUNCTION initialize_family_photo(UUID);
ALTER TABLE user_accounts DROP COLUMN family_photo_initialized;
