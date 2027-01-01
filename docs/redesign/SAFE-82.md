# SAFE-82: review of the changes since the last security check

Range: `1c1c8d72..ff5a1eff` in `services/api/src`, `packages/contracts` and `database/migrations`. Local test databases only. No migration was needed.

## Checked (read; runtime checks only where named)
- Refusal undo, the refused list and the reminder answer: rights, lock order, two at once.
- Account copy reports, member duplicate reports and their queue: own words only, section cap, walls, account deletion, merge.
- Several photos on a post: limit under parallel uploads (account row lock), ids of other posts, removed photos, reels.
- Quota counting and refunds, waiting-person chat at a used-up quota, refusal of unknown website origins.
- Password sign-in's one-statement session write, search "child of", branch notice targets and history ids.
- Batched calendar page and notice inbox: compared by reading with the per-item rules they replace.

## Proven and repaired (`test/safe-82.integration.spec.ts`)
1. Medium. Undoing a refusal did not respect a later decision the applicant had made about their own request. That now stands, and such a request is no longer offered for undo.
2. Low. The undo looked further than the admin's own family, so something outside it could block the undo and show through the answer. It now looks at this family only.

## Looked at, fine
- Two refusal undos at once: one succeeds, one is refused. A person only waiting cannot report duplicates, and their copy names no relative.

## Not proven
- Refusal undo locks the code before the applicant's account, while a join holds the account first. A deadlock looks possible in a narrow case; the existing single retry would cover it. Not reproduced.
- Refusal undo does not re-check for an open claim on the same place; ordinary approval does not either.

## Questions for the owner
- The reminder answer tells a waiting person how many admins were notified. Should it say only "somebody" or "nobody"?
- A report by one member makes another member's report of the same pair answer "already waiting". Is it fine that members can learn that much about pairs they can both see?

## Not looked at
- The app and admin portal, real phones, the live server, and the real-family startup check.
- Runtime proof for the calendar, inbox, photo, sign-in and quota changes; this review ran only the suites named in its report.
