-- Takes family branches away again.
-- Refused while any branch is private: going back would show its people to the rest of the family.
DO $$
BEGIN
  IF to_regclass('family_branches') IS NOT NULL AND EXISTS (SELECT 1 FROM family_branches WHERE is_private) THEN
    RAISE EXCEPTION 'Not rolled back: a private family branch exists, and going back would show its people to others. Every private branch has to be opened first, by its own admin.';
  END IF;
END $$;
DROP TABLE IF EXISTS family_branch_admins;
DROP TABLE IF EXISTS family_branch_roots;
DROP TABLE IF EXISTS family_branches;
