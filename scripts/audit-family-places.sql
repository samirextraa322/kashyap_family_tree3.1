-- Read-only preflight: counts only; safe before migration 166. No identifiers in output.
WITH conflicts AS (
SELECT u.id AS account_id, u.person_id, 'LEGACY_CONFLICT'::text AS issue
FROM user_accounts u JOIN persons p ON p.id = u.person_id
WHERE u.deleted_at IS NULL AND (
  (p.claimed_user_id IS NOT NULL AND p.claimed_user_id <> u.id)
  OR EXISTS (SELECT 1 FROM family_memberships m WHERE m.account_id = u.id
    AND m.family_id = p.family_id AND (m.status <> 'ACTIVE' OR m.person_id IS DISTINCT FROM p.id))
  OR EXISTS (SELECT 1 FROM family_memberships m WHERE m.person_id = p.id AND m.account_id <> u.id)
  OR EXISTS (SELECT 1 FROM family_memberships m WHERE m.account_id = u.id AND m.status = 'ACTIVE' AND m.family_id <> p.family_id))
UNION ALL
SELECT m.account_id, m.person_id, 'PLACE_CLAIM_CONFLICT'::text
FROM family_memberships m JOIN persons p ON p.id = m.person_id
WHERE m.status = 'ACTIVE' AND (NOT p.is_claimed OR p.claimed_user_id IS DISTINCT FROM m.account_id)
) SELECT issue, count(*) AS records FROM conflicts GROUP BY issue ORDER BY issue;

SELECT count(*) AS missing_legacy_places FROM user_accounts u JOIN persons p ON p.id=u.person_id
WHERE u.deleted_at IS NULL AND NOT EXISTS (SELECT 1 FROM family_memberships m WHERE m.account_id=u.id AND m.family_id=p.family_id);
