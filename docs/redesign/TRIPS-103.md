# TRIPS-103

Branch `agent/TRIPS-103`, from `bc80113a1`. No migration, package, phone app change. Not pushed.

## A. Report decisions and the walls of their lists

**The resolve route for event and photo reports already refused both cases over HTTP.** The route wall
(`modules/auth/family-wall.ts`) swaps a `content_reports` id of another family, or of a hidden host, for a random
one, so `POST /calendar/content-reports/:reportId/resolve` answered 404. Only the service method itself lacked the
walls. The gaps found over HTTP were elsewhere:

| Gap | Before | After |
| --- | --- | --- |
| `GET /calendar/content-reports` (whole list, the website) | A branch admin saw the event title and reason for a host a private branch hides from them | Left out. The main admin's list is unchanged |
| `resolveReport` (service) | Accepted another family's report and a hidden host's, if called without the route wall | The list's own SQL (`reviewWalls`), inside the transaction; 404 "Report not found" |
| `POST /chat/reports/:id/resolve` | An already decided report outside the walls answered 409, so said it exists | Walls first, then the state: 404 |
| `GET` and `POST …/comment-reports` | A branch or family admin read and decided a comment by somebody hidden from them (the case number is not an id, so the route wall does not see it) | Not listed; 404 "Case not found". The main admin keeps it |

Post moderation, post report evidence, chat report lists and the reported file showed no gap.

Left as it was, for the owner: the main admin's website list still shows a hidden host's report, and deciding it
answers 404, as before this change.

## B. Trips

Measured as in TRIPS-99 (`trips-99.integration.spec.ts`, 65 ms a trip, made-up family of 60, member, one family).
"In a row" is what the person waits for.

| Request | In a row | Total | ms |
| --- | --- | --- | --- |
| Event page `/calendar/events/:id` | 15 → 5 | 16 → 7 | 1027 → 399 |
| `/elder-answers/elders` | 12 → 5 | 12 → 5 | 820 → 360 |
| `/chat/reach/:id` | 12 → 4 | 16 → 4 | 825 → 287 |
| `/elder-answers/home` | 6 → 4 | 6 → 4 | 420 → 291 |
| Person (from Home) | 11 → 10 | 15 → 14 | 759 → 698 |
| Person (person page) | 10 → 9 | 14 → 13 | 688 → 627 |
| Tree, 2 up 2 down | 11 → 10 | 11 → 10 | 771 → 710 |
| Tree, 1 up 1 down | 10 → 9 | 10 → 9 | 697 → 639 |
| `/genealogy/search` | 6 → 5 | 6 → 5 | 433 → 374 |
| `/community/posts` | 7 → 6 | 7 → 6 | 498 → 440 |
| `/chat/newly-joined` | 4 → 3 | 4 → 3 | 284 → 224 |
| `/chat/conversations` (from Home) | 6 → 5 | 8 → 7 | 414 → 354 |

The admin's event page: 20 → 5 in a row. All Home statements: member 102 → 87, admin 97 → 83
(several families on: 104 → 90 and 100 → 86).

What changed:

1. **Event page**: visibility, the event and the two reach settings in one statement; everything shown about it by
   the list's one-statement projection (`loadCalendarPage`); chat and cancellation count in one statement, beside
   the change history; the two late-joiner catch-ups as the list sends them.
2. **Family reach settings**: read in the same statement as the family circles (`familyReachColumnsSql`,
   `familyReachOf`), on every request that builds circles. Nothing is kept between requests.
3. **`/chat/reach`**: `GenealogyService.openPersonFacts` asks the same door as the person page (`personDoor`, plus
   the engine's `isNameOnly`) and reads nothing else; account, block and own record in one statement.
4. **Elder list**: account and roles in one statement; answered questions, line up and down and marriages in one.

Session check, family and branch walls, audience rules, under-18 rules and write locks are as they were.

## Proof that answers did not change

A temporary spec, not committed, ran the code of `fb732c76a` (part A only) and the new code on the same database:
**10,005 answers compared, 0 differences** (7,247 × 200, 1,416 × 403, 1,342 × 404). Viewers: member, main
admin, child, no birth date, super admin, stranger, and members of another family. Rounds: as built; hidden,
blocked and archived people; narrow reach; no line limit; a second family; a private branch; several families on
with the first family, no family header and the second family.

Stored expectations changed on purpose: `several-shared-off-parity` "circles forPerson" and `calendar-page` "bulk
circles" give their pretend database the two settings with the circle row, since they are now one statement.
`chat-reports` "refuses a second resolution" answers the wall queries that now come first; `content-reports`
"removes the reported photo" answers the private-branch question.
`depth-62` loses one test of the removed `withInviters` method (the rule is still held by the calendar list and
event tests). `test/helpers/calendar-list-parity.ts` now builds its reference from the writes' own renderer
(`detail`) and the "Invited by" SQL, so it stays independent of the event page. `speed-59-counts` community feed
7 → 6. `several-off-85c854a9.json`: only call counts (relative issue 27 → 26 and answer 28 → 27, community feed 4 → 3,
post 10 → 9, comments 7 → 6, event page 19 → 10); bodies and statuses unchanged.

One difference that no stored data can reach: a reach setting holding a value that is not a number would now fail
in the SQL cast instead of in the validation (writes already validate).

## Checks

- `build:packages`; `tsc --noEmit`, normal and strict: pass.
- Unit tests (all but integration): 219 suites; three tests first failed on the changed reads, were updated as above,
  and their suites pass.
- Database tests, in pieces: calendar and speed 20 suites (three failed on the items above; rerun 6 suites, 34 passed),
  chat, elder, reports and doors 27 suites (232 passed), several, community and circles 45 suites (367 of 368, then
  the updated parity file passed), several-privacy 30 suites (1,077 passed) and its write shards 20 suites
  (372 passed). The whole database suite was not run.
- On the old code: the trip budgets fail for 8 requests (`fb732c76a`), and 4 of the 8 wall tests fail (`bc80113a1`).
  The other 4 pin what was already right.
