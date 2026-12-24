/**
 * TREE-CIRCLES: a marriage counts only once it is verified, because it opens each family to the other.
 * It is kept as one or two rows of spouse_links; one VERIFIED row is enough.
 */

/** Somebody disputes this marriage: an open request to remove it, or a disputed claim on either person. Also in migration 120. */
export const disputedMarriageSql = (a: string, b: string) => `(EXISTS (
    SELECT 1 FROM genealogy_change_requests r
     WHERE r.request_type = 'REMOVE_SPOUSE_LINK' AND r.status NOT IN ('APPROVED', 'REJECTED', 'SUPERSEDED', 'WITHDRAWN')
       AND (r.target_person_id, COALESCE(r.proposed_changes->>'spousePersonId', r.proposed_changes->>'spouseId'))
        IN ((${a}, ${b}::text), (${b}, ${a}::text)))
  OR EXISTS (SELECT 1 FROM profile_claims c WHERE c.status = 'DISPUTED' AND c.target_person_id IN (${a}, ${b})))`;

/**
 * FROM and WHERE of the marriages waiting to be verified, once per couple: $1 = every branch, $2 = the branches
 * otherwise in reach. Both people must be in reach, as for adding a marriage. `a` and `b` are the two people.
 */
export const WAITING_MARRIAGES_SQL = `FROM (
    SELECT LEAST(person_id, spouse_id) AS a_id, GREATEST(person_id, spouse_id) AS b_id,
           MIN(created_at) AS added_at, MAX(status) AS status, MAX(marriage_date_bs) AS marriage_date_bs
      FROM spouse_links GROUP BY 1, 2 HAVING BOOL_AND(confidence = 'UNVERIFIED')) m
  JOIN persons a ON a.id = m.a_id AND a.is_archived = FALSE
  JOIN persons b ON b.id = m.b_id AND b.is_archived = FALSE
  WHERE ($1::boolean OR (a.branch_id = ANY($2::uuid[]) AND b.branch_id = ANY($2::uuid[])))`;
