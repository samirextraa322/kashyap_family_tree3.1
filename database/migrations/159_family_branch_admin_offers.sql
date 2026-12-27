-- FAMILIES step 6b: a private branch whose admins are all gone. The owner does not look inside, so a member of the
-- branch offers to look after it, and the owner appoints one of those who offered. The previous server version never
-- reads this table.
SET LOCAL lock_timeout = '10s';

CREATE TABLE family_branch_admin_offers (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  branch_id UUID NOT NULL REFERENCES family_branches(id) ON DELETE CASCADE,
  account_id UUID NOT NULL REFERENCES user_accounts(id) ON DELETE CASCADE,
  offered_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT family_branch_admin_offers_once UNIQUE (branch_id, account_id)
);
CREATE INDEX family_branch_admin_offers_account ON family_branch_admin_offers (account_id);
