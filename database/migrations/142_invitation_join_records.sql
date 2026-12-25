-- BUG-HUNT-2. Someone who joined with an administrator's invitation got no record of that join (an approved claim),
-- so a join to the wrong person could be neither reported nor undone. New joins write it; this adds it for joins that still stand.
INSERT INTO profile_claims (target_person_id, claimant_user_id, status, via, relationship_description, statement_of_truth,
                            reviewed_by, reviewed_at, created_at, updated_at)
SELECT DISTINCT ON (i.target_person_id) i.target_person_id, i.consumed_by, 'APPROVED', 'verifier', 'Invited by an administrator', TRUE,
       i.issuer_user_id, i.consumed_at, i.consumed_at, i.consumed_at
  FROM person_link_invitations i
  JOIN persons p ON p.id = i.target_person_id AND p.is_claimed AND p.claimed_user_id = i.consumed_by
  JOIN user_accounts u ON u.id = i.consumed_by AND u.person_id = p.id AND u.deleted_at IS NULL
 WHERE i.consumed_at IS NOT NULL
   AND NOT EXISTS (SELECT 1 FROM profile_claims c WHERE c.target_person_id = p.id AND c.claimant_user_id = u.id AND c.status IN ('APPROVED', 'DISPUTED'))
 ORDER BY i.target_person_id, i.consumed_at DESC;
