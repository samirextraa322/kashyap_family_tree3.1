-- Keeps every voice message already sent: the old type list is restored as NOT VALID, so
-- existing audio rows stay (and can still be deleted by retention) while new ones are refused.
ALTER TABLE chat_attachment_uploads DROP CONSTRAINT IF EXISTS chat_attachment_uploads_duration_check;
ALTER TABLE chat_attachment_uploads DROP COLUMN IF EXISTS duration_seconds;
ALTER TABLE chat_attachment_uploads DROP CONSTRAINT IF EXISTS chat_attachment_uploads_mime_type_check;
ALTER TABLE chat_attachment_uploads ADD CONSTRAINT chat_attachment_uploads_mime_type_check
  CHECK (mime_type IN ('image/png','image/jpeg','image/webp','application/pdf')) NOT VALID;
