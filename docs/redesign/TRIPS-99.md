# TRIPS-99: fewer trips to the database

The test server is in Singapore and the database in Mumbai: every statement costs about 65–130 ms whatever it
asks, so what a person waits for is the number of statements **one after the other**.

## How it is measured

`services/api/test/trips-99.integration.spec.ts` starts the real application on a local test database with a
made-up family of 60 people (posts with comments, events, direct and group chats), signs in as a member and as a
family admin, and asks every request the phone makes when a page opens. `test/support/trip-record.ts` holds each
statement of a request back by 65 ms and records when it ran. "In a row" is the longest chain of statements that did
not overlap. Each request is asked once to warm up, then measured. Counts are for this family; a larger one or more
content can add some. Real trips of 130 ms double every time below.

    TRIPS99_REPORT=/some/file.json API_DIR="$PWD/services/api" ~/.cache/kft-pg/dbtest.sh trips-99   # whole table, with SQL
    TRIPS99_DELAY=65 (default)

The same spec holds the new numbers of the ten most used requests; it fails on the code before this change.

## Before and after (member, one family, 65 ms a trip)

The last column counts, after the change, statements that are part of every request: the one sign-in check, `SET`
(0: sent once per database connection, not per request), `BEGIN`/`COMMIT`, and family or private-branch lookups.

| Page | Request | In a row, before → after | Total, before → after | ms, before → after | Sign-in/SET/BEGIN-COMMIT/family after |
| --- | --- | --- | --- | --- | --- |
| Home | `/auth/mfa/status` | 1 → 1 | 1 → 1 | 74 → 74 | 1/0/0/0 |
| Home | `/profile/me` | 3 → 3 | 4 → 4 | 208 → 206 | 1/0/0/0 |
| Home | `/capabilities` | 2 → 2 | 2 → 2 | 143 → 142 | 1/0/0/0 |
| Home | `/families/mine` | 5 → 3 | 5 → 3 | 341 → 209 | 1/0/0/1 |
| Home | `/genealogy/people/:id` | 23 → 11 | 39 → 15 | 1569 → 756 | 1/0/0/0 |
| Home | `/life/birthdays/upcoming?days=30` | 1 → 1 | 1 → 1 | 74 → 73 | 1/0/0/0 |
| Home | `/calendar/events` | 4 → 4 | 6 → 6 | 332 → 338 | 1/0/0/1 |
| Home | `/genealogy/link-requests?relations=all` | 2 → 2 | 2 → 2 | 145 → 144 | 1/0/0/0 |
| Home | `/change-requests/to-confirm` | 5 → 3 | 5 → 3 | 341 → 208 | 1/0/0/0 |
| Home | `/chat/newly-joined` | 5 → 4 | 5 → 4 | 351 → 285 | 1/0/0/0 |
| Home | `/community/posts?limit=2` | 8 → 7 | 8 → 7 | 564 → 495 | 1/0/0/0 |
| Home | `/cultural/content/published` | 2 → 2 | 2 → 2 | 143 → 142 | 1/0/0/0 |
| Home | `/genealogy/people/:id/tree?up=2&down=2` | 17 → 11 | 17 → 11 | 1161 → 762 | 1/0/0/0 |
| Home | `/elder-answers/home` | 9 → 6 | 9 → 6 | 617 → 421 | 1/0/0/0 |
| Home | `/cultural/content/questions/this-week` | 2 → 2 | 2 → 2 | 142 → 141 | 1/0/0/1 |
| Home | `/community/audience` | 2 → 2 | 2 → 2 | 140 → 139 | 1/0/0/0 |
| Home | `/elder-answers/elders` | 15 → 12 | 15 → 12 | 1025 → 818 | 1/0/0/0 |
| Home | `/notifications?limit=1` | 4 → 4 | 5 → 5 | 291 → 289 | 1/0/0/1 |
| Home | `/chat/conversations` | 5 → 5 | 7 → 7 | 350 → 348 | 1/0/0/0 |
| Home | `/genealogy/search?page=1&limit=20` | 8 → 6 | 8 → 6 | 566 → 433 | 1/0/0/1 |
| Events | `/calendar/events` | 4 → 4 | 6 → 6 | 325 → 319 | 1/0/0/1 |
| Events | `/calendar/events?when=past` | 3 → 3 | 5 → 5 | 220 → 220 | 1/0/0/0 |
| Events | `/calendar/events/:id` | 16 → 15 | 17 → 16 | 1090 → 1030 | 1/0/0/4 |
| Tree | `/genealogy/people/:id` | 24 → 11 | 40 → 15 | 1623 → 759 | 1/0/0/0 |
| Tree | `/genealogy/people/:id/tree?up=2&down=2` | 17 → 11 | 17 → 11 | 1158 → 766 | 1/0/0/0 |
| Tree | `/genealogy/people/:id/tree?up=1&down=1` | 15 → 10 | 15 → 10 | 1028 → 693 | 1/0/0/0 |
| Tree | `/change-requests/my-waiting` | 5 → 3 | 5 → 3 | 345 → 212 | 1/0/0/0 |
| Person | `/genealogy/people/:id` | 22 → 10 | 35 → 14 | 1491 → 689 | 1/0/0/0 |
| Person | `/chat/reach/:id` | 24 → 12 | 37 → 16 | 1628 → 829 | 1/0/0/0 |
| Community | `/community/posts?queue=false&limit=10` | 8 → 7 | 8 → 7 | 566 → 495 | 1/0/0/0 |
| Community | `/community/audience` | 2 → 2 | 2 → 2 | 141 → 139 | 1/0/0/0 |
| Chats | `/chat/conversations` | 5 → 5 | 7 → 7 | 348 → 350 | 1/0/0/0 |
| Chats | `/profile/me` | 3 → 3 | 4 → 4 | 207 → 206 | 1/0/0/0 |
| One chat | `/chat/conversations/:id/messages` | 7 → 6 | 7 → 6 | 485 → 418 | 1/0/0/0 |
| One chat | `/chat/conversations/:id` | 7 → 6 | 7 → 6 | 476 → 410 | 1/0/0/0 |
| Notices | `/notifications` | 4 → 4 | 5 → 5 | 289 → 289 | 1/0/0/1 |
| Notices | `/notifications/broadcasts` | 2 → 2 | 2 → 2 | 141 → 142 | 1/0/0/1 |
| Profile | `/profile/me` | 3 → 3 | 4 → 4 | 206 → 206 | 1/0/0/0 |
| Profile | `/auth/mfa/status` | 1 → 1 | 1 → 1 | 72 → 76 | 1/0/0/0 |
| Profile | `/families/mine` | 5 → 3 | 5 → 3 | 340 → 210 | 1/0/0/1 |
| Profile | `/notifications/push-registration` | 9 → 9 | 9 → 9 | 605 → 604 | 1/0/2/0 |
| Profile | `/auth/email/password` | 2 → 2 | 2 → 2 | 140 → 140 | 1/0/0/0 |

Family admin and several families on (only the rows that differ from the member, switch off):

| Who | Several | Request | In a row | ms |
| --- | --- | --- | --- | --- |
| admin | off | `/chat/conversations` | 3 → 3 | 210 → 207 |
| admin | off | `/calendar/events/:id` | 22 → 20 | 1517 → 1363 |
| admin | off | `/genealogy/people/:id` | 23 → 11 | 1555 → 756 |
| admin | off | `/chat/conversations` | 3 → 3 | 208 → 216 |
| member | on | `/profile/me` | 4 → 4 | 279 → 276 |
| member | on | `/capabilities` | 3 → 3 | 210 → 209 |
| member | on | `/families/mine` | 6 → 4 | 411 → 277 |
| member | on | `/genealogy/people/:id` | 23 → 11 | 1565 → 764 |
| member | on | `/profile/me` | 4 → 4 | 276 → 277 |
| member | on | `/profile/me` | 4 → 4 | 278 → 279 |
| member | on | `/families/mine` | 6 → 4 | 414 → 280 |
| admin | on | `/profile/me` | 4 → 4 | 276 → 275 |
| admin | on | `/capabilities` | 3 → 3 | 209 → 210 |
| admin | on | `/families/mine` | 6 → 4 | 410 → 295 |
| admin | on | `/chat/conversations` | 3 → 3 | 211 → 214 |
| admin | on | `/calendar/events/:id` | 22 → 20 | 1519 → 1403 |
| admin | on | `/chat/conversations` | 3 → 3 | 213 → 213 |
| admin | on | `/profile/me` | 4 → 4 | 279 → 278 |
| admin | on | `/profile/me` | 4 → 4 | 275 → 277 |
| admin | on | `/families/mine` | 6 → 4 | 411 → 281 |

Home in total: 145 → 101 statements (member). They share a pool of 4 connections on the test server, so even with
everything asked at once Home cannot finish in less than about 145 × 65 / 4 = 2.4 s before, 101 × 65 / 4 = 1.6 s now.

`/relative-invitations` is switched off here (404, no statements). With several families on, this fixture's chats
answer 404 for one conversation, before and after alike, so "One chat" is measured with the switch off.

## What changed

1. A person's page (also "message this person"): relatives are read together (records, then names and branches of
   those the viewer may see), not one by one. A hidden person's name is still never read.
2. Family circles (most pages): the links and the facts about the people in them come in the one statement the
   calendar already used. It is marked as a pure read, so "no private branch" stays known for the rest of the request.
3. "Is there another family?" is answered by the sign-in statement for a GET, not by its own statement. It is kept for
   that request only and forgotten at any write; a write request asks again.
4. The tree: one statement per generation (links and people), the names with the last one.
5. My families, additions to confirm, my waiting additions, and the three elder-story lists read without
   `BEGIN`/`COMMIT` (`DatabaseService.reading`). These only read and lock nothing; under READ COMMITTED each statement
   saw the latest committed rows inside the transaction too.

Not touched: the session check, the family and branch walls, audience rules, locks around writes, caching between
requests (there is none).

## Proof that answers did not change

Once, in a temporary test that is not kept: the code at `6917daa2` and the new code were run side by side on the
same database, and 3264 answers (every person's page, tree and "message" answer, and the lists above; member and
admin; several families off and on; then with a hidden profile, archived relatives, a second family and a private
branch) were equal byte for byte, status included.

Stored expectations changed on purpose: `several-shared-off-parity` "circles forPerson" compared the SQL text of the
two old statements and now compares the answer with the old one and expects one statement; `several-r15` and
`several-feed` give their pretend database `reading` where it had only `transaction`; `calendar-page` "bulk circles"
answers the one bulk statement instead of the two old ones. The stored call counts of
`several-family-off-parity` (T15) are lower for six requests (7→5, 28→27, 29→28, 5→4, 11→10, 8→7); its stored
answers are unchanged. `speed-59` counts: community posts 8→7,
families mine 5→3 and 6→4 (bodies unchanged); `several-r14` families mine 8→6.

## Proposals (not done; each needs a decision)

1. **Put the database and the server in the same region.** A trip falls from 65–130 ms to about 2 ms: the person page
   from 0.7–1.4 s of waiting to under 0.05 s. Nothing in the code comes near this.
2. **More than 4 database connections on the test server** (`DB_POOL_MAX`, if the pooler allows it). At 10, Home's
   floor falls from about 1.6 s to 0.65 s.
3. **One Home request for one family**, as `/me/home` already is for several: about 20 requests each pay a sign-in
   trip and queue for the 4 connections.
4. **Read the two family-reach settings with the circle statement** (or with the sign-in): one trip less on about ten
   requests. Left alone because the setting's checks live in `ApplicationSettingsService`.
5. Still long, worth their own job: `/calendar/events/:id` (15–20 in a row), `/elder-answers/elders` (12),
   `/chat/reach/:id` (12: it builds the whole person page to answer one word), push registration (9, mostly locks,
   rarely asked), `/community/posts` (7).
