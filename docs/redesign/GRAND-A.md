# GRAND-A: joining families under a shared ancestor (server, docs/22 J1 to J4)

Switch `FAMILY_COMMON_ANCESTOR_ENABLED`, off by default; it needs several families on and back-filled. Off, every
route below answers 404 and `/capabilities` has no `familyCommonAncestor`. The shared ancestor may be anybody, woman
or man.

## What exists

- Contracts: `packages/contracts/src/family-joins.ts`. The shapes for J7, J8 and J9 are there; their server is not.
- Migration `180_common_ancestor` (the down refuses when there is data).
- Group rules and circle checks that count one person recorded in two families once.
- Invite, look, accept, agree to compare, compare, preview, two approvals by different people, seven days to object
  for an upward join, activation, separation with seven days' notice and the cut, cancel, reset on a change of owner.
- A shared name or picture: one owner proposes, an owner of another family agrees.
- Notices with their targets (`familyJoin`, `familyGroup`), `joinId` on the inbox line, push kind `family_join`.

## Routes

- `POST /family-joins`, `POST /family-joins/look`, `POST /family-joins/accept`
- `GET /family-joins?familyId=`, `GET /family-joins/:id`, `…/:id/compare`, `…/:id/preview`
- `POST /family-joins/:id/` `compare-consent`, `approve`, `object`, `cancel`, `separate`, `cancel-separation`
- `GET /family-groups?familyId=`, `POST /family-groups/:id/proposals`, `…/proposals/:proposalId/approve`, `…/reject`
- `POST /family-groups/:id/picture`, `GET /family-groups/:id/picture?familyId=&assetId=&variant=`

## Where it differs from the plan, and why

- The hierarchy is rebuilt by replaying the joins that still stand, so no node is ever marked SEPARATING; the time of
  a separation is on the join (`separates_at`). This keeps the cut of a higher or lower join to one rule.
- A new big family takes the name of the inviting side until its families agree on another.
- `family_joins.answered_by` was added, so that the same press twice is known.
- Several marriages: nothing labels them. Families of one ancestor record are close to each other; a different set of
  spouses only warns.

## Limits

- One big family per origin family follows from a family having one root; there is no separate refusal.
- Either side can cancel a separation during its seven days, as the plan says; so one side can keep the other from
  leaving by cancelling again and again.
- With the switch off, waiting objections and separations are not carried out until it is on again.
- Pictures of rejected or outdated proposals, and of a dissolved big family, stay in storage; only a replaced
  picture is removed.
- `push-text.ts` was not touched: a phone gets the generic push sentence, and the inbox line has its own.
