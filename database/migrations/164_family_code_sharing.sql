ALTER TABLE families ADD COLUMN code_sharing TEXT NOT NULL DEFAULT 'EVERYBODY'
  CONSTRAINT families_code_sharing_check CHECK (code_sharing IN ('EVERYBODY', 'ADMINS'));
