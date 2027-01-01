# TARGET-78 — a branch notice opens that branch

## What changed
- The notices already stored their branch (`audit_outbox.entity_id`, type `FAMILY_BRANCH`), so old rows work too. No migration, no new route.
- `database/repositories/branch-open.ts`: the rule of `GET /family-branches/:id`, asked again on every list and tap:
  branch in use, active family, active member, more than signed in, branches switched on. Only `{kind:'branch', id, familyId}` leaves.
- All `FAMILY_BRANCH_*` notices carry it: the inbox item has `branch`, the push target is `{kind:'family', branch}`.
- A private branch counts, because the route answers outsiders with its outside page. Closed and joined branches do not.
- App: inbox and phone-notice taps open the branch page in the branch's own family (the family in view switches if needed).
  If access ends before the page loads, the page says "This branch is not available right now." in the chosen language.

## What an old app sees
`branch` is an extra field it ignores; `kind` and `destination` are unchanged, so it opens My family as before.

## When the server names no branch
Left the family, branch closed or joined, switch off, or a notice of another kind: My family, as before. No sentence is shown.

## Keep in step
`noticeBranchSql` repeats `member` and `branch` of `branches.service.ts`; change both together.

## Not looked at
- A real phone, a real push tap, TalkBack, pictures of the screens.
- With several families, a push tap for a family that is not in view still opens the inbox (the existing delivery rule).
- `packages/contracts` has no inbox or delivery types, so nothing was added there.
