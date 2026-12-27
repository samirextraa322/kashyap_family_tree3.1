SET LOCAL lock_timeout = '10s';

-- Joins decided alone stay joined; only their request row is closed, as the old rule cannot hold it.
UPDATE distant_relative_joins SET status = 'CANCELLED', second_decided_by = NULL, second_decided_at = NULL
 WHERE decided_alone AND second_decided_by = inviter_user_id;
ALTER TABLE distant_relative_joins DROP CONSTRAINT distant_relative_joins_second_independent;
ALTER TABLE distant_relative_joins ADD CONSTRAINT distant_relative_joins_second_independent CHECK (
  second_decided_by IS NULL OR (
    second_decided_by <> inviter_user_id
    AND (opened_by IS NULL OR second_decided_by <> opened_by)
  )
);
ALTER TABLE distant_relative_joins DROP COLUMN decided_alone;
DROP TABLE sole_admin_decisions;
