-- AUTH-1: Optional password credentials for email-identified accounts.
-- Both columns must be null together or set together.
-- Account deletion deletes the account_email_identities row, removing the hash.
ALTER TABLE account_email_identities
  ADD COLUMN password_hash TEXT,
  ADD COLUMN password_set_at TIMESTAMPTZ,
  ADD CONSTRAINT account_email_identities_password_pair_chk
    CHECK ((password_hash IS NULL) = (password_set_at IS NULL));
