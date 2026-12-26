/**
 * The one rule for who counts as a close relative: parents, children, current spouse, and brothers and
 * sisters who share a parent. Only verified links between records that are not archived.
 */
export const CLOSE_RELATIVES_SQL = `
  WITH parents AS (
    SELECT l.parent_id AS id FROM parent_links l JOIN persons p ON p.id = l.parent_id AND p.is_archived = FALSE
     WHERE l.child_id = $1 AND l.confidence = 'VERIFIED'
  ), near AS (
    SELECT id, 'PARENT' AS relation, 1 AS place FROM parents
    UNION ALL SELECT child_id, 'CHILD', 2 FROM parent_links WHERE parent_id = $1 AND confidence = 'VERIFIED'
    UNION ALL SELECT spouse_id, 'SPOUSE', 3 FROM spouse_links WHERE person_id = $1 AND confidence = 'VERIFIED' AND status = 'CURRENT'
    UNION ALL SELECT person_id, 'SPOUSE', 3 FROM spouse_links WHERE spouse_id = $1 AND confidence = 'VERIFIED' AND status = 'CURRENT'
    UNION ALL SELECT l.child_id, 'SIBLING', 4 FROM parent_links l JOIN parents ON parents.id = l.parent_id
      WHERE l.child_id <> $1 AND l.confidence = 'VERIFIED'
  )
  SELECT DISTINCT ON (n.id) n.id AS person_id, n.relation, n.place
    FROM near n JOIN persons p ON p.id = n.id AND p.is_archived = FALSE
   WHERE ($2::uuid IS NULL OR n.id = $2)
   ORDER BY n.id, n.place`;
