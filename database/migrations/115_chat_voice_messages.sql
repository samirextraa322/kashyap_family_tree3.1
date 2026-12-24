-- Recorded voice messages in chat: audio/mp4 (AAC, .m4a) joins the attachment types.
-- duration_seconds is what the sender's phone reported, shown before the file is downloaded.
-- The table is small (one row per attachment), so revalidating the constraint is quick, and
-- the previous version keeps working: it never writes the new column or type.
ALTER TABLE chat_attachment_uploads DROP CONSTRAINT IF EXISTS chat_attachment_uploads_mime_type_check;
ALTER TABLE chat_attachment_uploads ADD CONSTRAINT chat_attachment_uploads_mime_type_check
  CHECK (mime_type IN ('image/png','image/jpeg','image/webp','application/pdf','audio/mp4'));
ALTER TABLE chat_attachment_uploads ADD COLUMN IF NOT EXISTS duration_seconds SMALLINT;
ALTER TABLE chat_attachment_uploads ADD CONSTRAINT chat_attachment_uploads_duration_check
  CHECK (duration_seconds IS NULL OR (mime_type = 'audio/mp4' AND duration_seconds BETWEEN 1 AND 300));
