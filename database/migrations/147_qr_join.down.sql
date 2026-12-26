-- Who showed a code to whom is identity evidence, and an account made by a code counts as verified only
-- through its column: a rollback must not erase either.
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM qr_join_codes) THEN
    RAISE EXCEPTION 'Retain QR join evidence; use a reviewed forward-fix';
  END IF;
  IF EXISTS (SELECT 1 FROM user_accounts WHERE created_by_qr_at IS NOT NULL) OR EXISTS (SELECT 1 FROM qr_first_emails) THEN
    RAISE EXCEPTION 'Retain accounts made by a QR code; use a reviewed forward-fix';
  END IF;
END $$;
DROP TABLE qr_first_emails;
DROP TABLE qr_join_codes;
ALTER TABLE user_accounts DROP COLUMN created_by_qr_at;
