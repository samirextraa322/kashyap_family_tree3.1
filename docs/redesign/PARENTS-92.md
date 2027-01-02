# PARENTS-92: a child with both parents, and a returned birth date

Branch `agent/PARENTS-92`, from `b6087d85`. No migration, no new route.

## Before

A son or daughter added under one parent was linked to that parent only, so the other
parent's side of the tree missed the child. A birth date returned for correction could not
be changed on the phone.

## The question

Adding a child (single form, "add my close family", and a brother or sister through a
parent) shows **Other parent** / «अर्को अभिभावक» when that parent has a recorded husband or
wife: each one as a choice, plus "Not recorded / somebody else". Nothing is chosen
beforehand. Not answering does not block; one line says it can be added later. An answer
naming somebody no longer listed is not sent.

## Server

One optional field, `secondParentPersonId`, on `ADD_CHILD` only. Without it nothing
changes. With it, both links are made in one transaction or neither:

- at submit and approval: same family, recorded husband or wife of the first parent, not
  archived or merged, seen by the sender, no third birth parent, no loop;
- the approving admin needs the same authority over the second link as over the first;
- close family of the second parent do not decide it, and are not counted as able to;
- behind a private branch it is treated as any other named relative;
- the same child asked under the other parent is "already waiting";
- where no admin looks (founder), the age and same-name rules apply to both parents;
- refusals: `SECOND_PARENT_UNAVAILABLE`, `CHILD_HAS_TWO_PARENTS`. The request stays, and
  can be declined (the app also offers "Ask for more").

The admin reads both names in the app and the portal. A name that admin may not read is
said as "another parent you cannot see"; the request is still listed.

## Who decides, and ways back

- A request naming a second parent goes to a **family admin**, not to a relative: the
  relative rule only takes new records with plain facts. Letting a relative say yes for
  two parents would widen who may approve; that is the owner's decision.
- There is no undo for an approval or a relative's yes. Links are removed one at a time,
  as any link.
- Undoing what one admin decided alone removes every link of the record it made, so both.
  No current join path writes a second parent into such a decision.
- Undoing a join takes an account off a record; it removes no family link.

## Returned birth date

A returned correction that holds a birth date shows it with the date boxes used
elsewhere: Nepali or English calendar, Nepali year alone allowed. A wrong date is said by
the send button. Pull to refresh keeps what was typed; leaving asks first.

## Limits

- An app older than this shows an admin the usual "child of" sentence, without the second
  parent, and approving there makes both links.
- A returned child request whose marriage link is gone cannot be sent again as it is;
  the member withdraws it and adds the child again.

## Tests

- `services/api/test/parents-92.spec.ts`, `parents-92.integration.spec.ts`
- `apps/mobile/test/parents_92_test.dart`
- `e2e/parents92.spec.ts`
