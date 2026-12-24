ALTER TABLE account_email_identities
  DROP CONSTRAINT IF EXISTS account_email_identities_password_pair_chk,
  DROP COLUMN IF EXISTS password_set_at,
  DROP COLUMN IF EXISTS password_hash;
