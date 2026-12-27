SET LOCAL lock_timeout = '10s';
ALTER TABLE family_code_join_requests
  ADD COLUMN first_approval_by UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  ADD COLUMN first_approval_at TIMESTAMPTZ,
  ADD COLUMN first_approval_key TEXT,
  ADD COLUMN first_approval_target_person_id UUID REFERENCES persons(id) ON DELETE SET NULL,
  ADD COLUMN first_approval_relative_person_id UUID REFERENCES persons(id) ON DELETE SET NULL,
  ADD COLUMN first_approval_details JSONB;
