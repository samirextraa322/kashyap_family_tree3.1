export const confirmationEdgesSql = `
  SELECT e.a, e.b, e.rel FROM (
    SELECT child_id AS a, parent_id AS b, 'PARENT' AS rel FROM parent_links WHERE confidence = 'VERIFIED'
    UNION ALL SELECT parent_id, child_id, 'CHILD' FROM parent_links WHERE confidence = 'VERIFIED'
    UNION ALL SELECT person_id, spouse_id, 'SPOUSE' FROM spouse_links WHERE confidence = 'VERIFIED' AND status <> 'DIVORCED'
    UNION ALL SELECT spouse_id, person_id, 'SPOUSE' FROM spouse_links WHERE confidence = 'VERIFIED' AND status <> 'DIVORCED'
  ) e
  JOIN persons pa ON pa.id = e.a AND pa.is_archived = FALSE
  JOIN persons pb ON pb.id = e.b AND pb.is_archived = FALSE`;

/** The released list keeps its parameter order, ordering and candidate bounds. */
export function confirmationCandidatesSql(person: string, account: string, family?: string): string {
  return `SELECT r.* FROM genealogy_change_requests r
          WHERE r.status = 'PENDING' AND r.request_type IN ('ADD_PARENT', 'ADD_CHILD', 'ADD_SPOUSE')
            AND (r.relative_state IS NULL OR (r.relative_state = 'OPEN' AND r.relative_expires_at > NOW()))
            AND r.requester_user_id <> ${account}
            AND r.target_person_id IN (
              WITH edges AS (${confirmationEdgesSql}),
                   near AS (SELECT b AS id FROM edges WHERE a = ${person})
              SELECT ${person}::uuid UNION SELECT id FROM near UNION SELECT e.b FROM edges e JOIN near n ON e.a = n.id)${family ? `
          AND EXISTS(SELECT 1 FROM persons target WHERE target.id=r.target_person_id AND target.family_id=${family})` : ''}
          ORDER BY r.relative_state IS NULL, r.created_at LIMIT 100`;
}

export function confirmationBranchCandidatesSql(account: string, family?: string): string {
  return `SELECT * FROM genealogy_change_requests
            WHERE status = 'PENDING' AND request_type IN ('ADD_PARENT', 'ADD_CHILD', 'ADD_SPOUSE') AND requester_user_id <> ${account}${family ? `
            AND EXISTS(SELECT 1 FROM persons target WHERE target.id=target_person_id AND target.family_id=${family})` : ''}
            ORDER BY created_at LIMIT 200`;
}
