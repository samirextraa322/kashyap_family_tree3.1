# DATES-79 — Nepali dates beside English ones

Branch `agent/DATES-79`. Made-up names only; no server, schema, package or calendar-data change.

## What changed

- One helper, `bothDates` (`friendly_time.dart`): "11 Poush 2083 BS · 26 Dec 2026 AD". Outside the
  BS table it says the AD day only. `accountDeadline` now uses it and reads as before.
- Join request page and review queue (sent date, "can be undone until"), culture list and story
  page (also when opened from Home), and My requests show both dates. Each keeps its clock.
- The join request page shows the sent date itself instead of "5 minutes ago" or "Yesterday".
- New branch, branch page search and rename box: label on its own line above the field
  (`widgets/label_above.dart`), read as the field's name. Other name searches are unchanged.
- Help shows the server's help email as text that can be copied, signed in or out. No address, nothing shown.

## Not changed: "You will be told once an admin is chosen"

The sentence is true. `acceptOffer` in `branches.service.ts` sends "A branch has a new admin" to every
branch member with an account, so also to those who offered and were not chosen
(`family-branches-rescue.integration.spec.ts` checks this). Only the chosen person gets the second,
"you are an admin" notice. The BRANCH-74 finding was mistaken.

## Not looked at

A real phone, TalkBack, a real keyboard, the live server (also whether it has a help email set),
pictures by eye, recorded birth and death dates in the review queue (BS or AD as typed),
applicant-side join pages, notices and chat times. Person, tree, family and relation editing pages
were not touched.
