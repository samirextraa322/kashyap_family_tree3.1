-- Accounts made by a QR code have no email or phone: without the column they stay joined but count as unverified.
DROP TABLE IF EXISTS qr_join_codes;
ALTER TABLE user_accounts DROP COLUMN IF EXISTS created_by_qr_at;
