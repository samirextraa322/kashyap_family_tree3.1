-- HONEST-DOORS: the language a person chose in the app, sent with the phone's
-- push registration. Nullable and additive: unknown keeps the two-language text,
-- and the previous app version keeps working unchanged.

ALTER TABLE push_token_registrations
  ADD COLUMN IF NOT EXISTS language VARCHAR(2) CHECK (language IN ('ne', 'en'));
