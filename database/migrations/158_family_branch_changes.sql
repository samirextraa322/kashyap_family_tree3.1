-- FAMILIES step 6b: what was done to the branches, so it can be shown and undone for 7 days. `before` and `after`
-- hold the touched branches, where they start and who looks after them: ids, names of branches and no person's name.
-- Undo restores `before` only while the branches are still exactly as `after` says, so later work is never lost.
-- The previous server version never reads this table.
SET LOCAL lock_timeout = '10s';

CREATE TABLE family_branch_changes (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  family_id UUID NOT NULL REFERENCES families(id),
  kind VARCHAR(10) NOT NULL CONSTRAINT family_branch_changes_kind_check CHECK (kind IN ('CREATE', 'MOVE', 'JOIN', 'ARCHIVE')),
  branch_id UUID NOT NULL REFERENCES family_branches(id) ON DELETE CASCADE,
  other_branch_id UUID REFERENCES family_branches(id) ON DELETE CASCADE,
  actor_id UUID REFERENCES user_accounts(id) ON DELETE SET NULL,
  made_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
  moved INT NOT NULL,
  before JSONB NOT NULL,
  after JSONB NOT NULL,
  undone_at TIMESTAMPTZ,
  undone_by UUID REFERENCES user_accounts(id) ON DELETE SET NULL
);
CREATE INDEX family_branch_changes_family ON family_branch_changes (family_id, made_at DESC);
