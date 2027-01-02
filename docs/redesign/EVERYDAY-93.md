# EVERYDAY-93: a family admin's evening

Bishnu, 52, made up, looks after a family of 60. Nepali at text 1.3; once more in
English, dark, 2.0. Phone 320×640, real screens, made-up server.

- Walk: `apps/mobile/test/everyday_93_tour_test.dart`
- Repairs: `apps/mobile/test/everyday_93_test.dart`
- Pictures: `~/.cache/kft-jest-cache/everyday93/before` and `/after`

Waiting: "this is me" and "add me" by family code, somebody refused before and
asking again, a child with both parents, a name correction, a recorded passing, a
change that went stale, one answer on a weak line, one join another admin answered
first, and a reported comment.

## Step by step (before)

Picture stems exist as `ne-*` and `en-*`.

| Step | Picture | What goes wrong | How serious | |
|---|---|---|---|---|
| Home | 01 | Says 7 to review; My family then says "To review (4)": code joins are not counted | High | Repaired |
| Home, large text | en-01 | "3 join reque…": the second half of the line is cut off | Medium | Repaired |
| Child, passing: yes question | 06, 12 | "This change to Ram Test is made…" when a child Anu is added; a passing is only "this change". Nothing says there is no undo button | High | Repaired |
| No / Ask for more | (dialog) | Nothing says the asker reads the words | High | Repaired |
| After any answer | 07, 10, 18 | "The tree is updated", or why nothing changed, is said far above the screen | High | Repaired |
| Stale change | 18, 19 | "The sender has to send it again": sounds like Bishnu must tell them, though the server already does. The old sentence stays over later, unrelated requests | Medium | Repaired |
| Join page, large text | en-21 | The two faces overflow the card (layout error) | High | Repaired |
| Join page | 21, 24, 29 | Does not say that a yes lets the person see the family's things | High | Repaired |
| Refused, asking again | 28, 29 | Looks like a stranger. The old card says the refusal can be undone; the server refuses that while a new request waits | High | Repaired |
| After the second refusal | ne-32, en-32 | Two identical "Nabin's request was declined" cards | Medium | Repaired |
| Just refused | 31 | "This request has already been answered" for Bishnu's own answer | Medium | Repaired |
| Reported comment, decision | 38 | "Review report / Send review" does not say whether the comment goes or stays | High | Repaired |
| Reported comments title | 37 | Cut off | Low | Repaired: smaller when it does not fit |
| Reported comment, finding it | 35–37 | Not on Home or in "To review". Only Community → comments → a small icon | High | Proposed 1 |
| Asking for an event to change | — | No such request in the app. A member can only report the event; that report is read on the admin website | High | Proposed 2 |
| "Already answered" | 26 | Does not say by whom or what the answer was | Low | Proposed 4 |

## Taps for one decision (from My family)

| Decision | Taps |
|---|---|
| Home → the list | 1 |
| Yes to a change | 2 (Yes, confirm) |
| No or Ask for more | 3 (button, a ready sentence, Send) |
| Weak line | 1 more (Check again), then 2 if it had not arrived |
| Approve a code join | 2 (card, Approve); returns to the list |
| Refuse a code join | 4 (card, No, Decline, Go back) |
| Reported comment, from Home | 5 (Community, comments, reports, Keep/Remove, Send) and at least 5 typed letters |

The next request is under the result after every answer. The whole walk was 28 taps.

## Undo, as the app now says it

- Code join yes or no: 7 days, from My family. True (server keeps both).
- A refusal of somebody who has asked again: not offered.
- Approved change: no undo button, said before the yes.
- Removed comment: can be put back from the list of reports.

## Proposals

1. Server: one list of reported comments, event and photo reports waiting for this
   family, counted on Home with the rest, with a notice.
2. A member's "ask to change this event" that reaches the organiser or an admin on
   the phone.
3. Server: tell the admin that a person asking was refused before. The app can only
   know this while the refusal can still be undone (7 days).
4. Server: on "already answered", say which admin answered and how.
5. Count "confirm distant relative" cards on Home too; the list shows them, neither
   number includes them (distant joining was off in this walk).

## What was run

From `apps/mobile`, each command through `kft-heavy.sh`.

- `flutter analyze --no-pub`: no issues.
- `everyday_93_test.dart`: 26 passed. With `lib` put back to `1861bb03`: **24 failed,
  2 passed** (the two that keep another person's refusal undoable, which was already so).
- 59 test files (the new one, every one naming a changed screen or opening the whole app,
  help and the theme guard): 1534 passed, 2 skipped, 1 failed. The failure: the two new
  lines on the join page pushed "No, not our family" below an 800×600 screen. The card
  above was made less tall.
- After that change and the "the sender reads this" line, 12 files (the new one, join,
  review, reason, help and guard tests): **413 passed, none failed.** The other 47 were
  not run again.
- The walk: both looks passed on the final code; 28 taps each.
- The full suite was not run.

## Not checked

- No real phone, TalkBack, real server, push or admin website.
- English light and Nepali dark; text sizes other than 1.3 and 2.0.
- A branch admin (not a family admin), under-18 two-admin joins, "confirm distant
  relative", and "I am this person" claims made without a family code.
- The made-up server does not apply permissions. A made-up refusal stands in for the
  two changes under Bishnu's eyes, and a dropped call for the weak line.
- That the sender of a stale change is told was read in the server code
  (`request-notices.ts`), not run.
- The ready refusal sentences ("I do not know this person.") were left as they are;
  the asker reads them.
