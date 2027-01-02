/**
 * Did this account ask for what the notice is about? What became of their own request reaches them also when the one
 * who answered is hidden from them; the sentence names nobody. Arguments are internal SQL, never request values.
 */
export function ownRequestSql(account: string, entity: string): string {
  return `(EXISTS(SELECT 1 FROM genealogy_change_requests q WHERE q.id::text=${entity} AND q.requester_user_id=${account})
    OR EXISTS(SELECT 1 FROM profile_claims q WHERE q.id::text=${entity} AND q.claimant_user_id=${account})
    OR EXISTS(SELECT 1 FROM claim_disputes q JOIN profile_claims c ON c.id=q.claim_id
         WHERE q.id::text=${entity} AND (q.disputant_user_id=${account} OR c.claimant_user_id=${account}))
    OR EXISTS(SELECT 1 FROM link_requests q WHERE q.id::text=${entity} AND q.proposer_account_id=${account})
    OR EXISTS(SELECT 1 FROM relative_invitations q WHERE q.id::text=${entity} AND q.opened_by=${account}))`;
}
