# REPORTS-94 — One place for open reports

Branch: `agent/REPORTS-94`. No commit. Work restricted to this checkout.
Flutter, database, browser and internet cannot be run here; manager checks those.
No migration, feature switch change or new phone notice is authorised.

## A. Existing report map

The content report kinds are comment, post, event, event photo and chat message.
A reported kept elder answer, code-join chat or unplaced/distant-join chat is a
chat-message report, not a separate moderation queue.

| Kind / table | Submit and current review routes | Existing reviewer / walls | Phone / portal | Notification |
|---|---|---|---|---|
| Comment / `community_comment_reports` | POST `/community/posts/:id/comments/:commentId/flag`; GET `/community/posts/:id/comment-reports`; POST `/community/posts/:id/comment-reports/:sequence/review` | Scoped community moderator, branch admin, family admin or central admin; visible parent post; neither post author, comment author nor report sender may review that case. Removal additionally requires independence from all open reports. Family selection and branch access apply to the parent. | Phone: small reports icon in post comments, existing comment reports page. Portal: `/community`, comment cases (`community/comment-cases.tsx`). | Submit writes audit intent; no direct phone notice in submit method. |
| Post / `community_reports` | POST `/community/posts/:id/flag`; GET `/community/posts/:id/reports`; POST moderation on the post | Independent scoped moderator; family and branch walls and parent audience apply. Post author cannot inspect evidence; report sender cannot decide. Escalated cases require central or own-family authority. | Phone: Community post menu → report evidence / moderation. Portal: `/community`, post moderation and evidence. | Audit intent; reports can hide a post after the existing threshold. No new notice proposed by this work is sent. |
| Event / `content_reports` (`EVENT`) | POST `/calendar/events/:id/report`; GET `/calendar/content-reports`; POST `/calendar/content-reports/:reportId/resolve` | Moderator/admin role; global or matching event branch (family for branchless event); list also uses `inFamilySql`. Private repeating reminders excluded; the shared by-id wall also withholds a hidden host. Reporter cannot decide; host cannot decide own event. | Phone submits only. Portal: `/reports` (`reports/page.tsx`). | Audit intent, no direct phone notice in submit method. |
| Event photo / same table (`EVENT_PHOTO`) | POST `/calendar/events/:id/photos/:photoId/report`; same review routes as event | Same list scope as event. Reporter cannot decide; host/uploader can only action photo removal, never dismiss own content. | Phone submits only. Portal: `/reports` (`reports/page.tsx`). | Audit intent, no direct phone notice in submit method. |
| Chat message / `chat_message_reports` | POST `/chat/conversations/:id/messages/:messageId/report`; GET `/chat/reports`; POST `/chat/reports/:reportId/resolve` | Central community moderation or own administered family, using `mayModerateMessageSql`; sender and unplaced inviter hidden by private branch are excluded by `chatMessageHiddenByBranchSql`. Report sender and message sender cannot decide. Only reported message is disclosed, not surrounding history. | Phone submits; portal `/chat` → Reports reviews (`chat/report-controls.tsx`). | Audit intent; no direct phone notice in report insertion. |

Other uses of “report” are not open content moderation cases:
member duplicate reports (`POST /genealogy/duplicates/reports`) annotate duplicate
candidates for the existing duplicate review workflow; community escalations and
appeals extend a post case; push receipt reports and media inventories are
operational summaries. They must not be mistaken for additional content kinds.

Sources: calendar/content-reports.service.ts; community/community.service.ts;
chat/chat.service.ts; chat/elder-answers.service.ts; genealogy/member-duplicate-report.service.ts;
auth/membership.policy.ts; database/repositories/families.ts and branch-wall.ts.
All paths above are relative to services/api/src/modules unless stated otherwise.

## Delivery status

A: source map recorded. B–E: implementation and tests added; final validation below.

## Proposed phone notice (not enabled)

After an open report commits, a neutral “There is something to review” notice
could reach only currently authorised independent reviewers. Deduplicate per
case; recheck family/branch privacy at delivery and opening. Do not include the
reporter, reported words, image, or target name on the lock screen. Requires
separate product approval and notification tests.

## Validation / hand-off

No commands requiring Flutter, database, browser or internet were run.
Final checks (all heavy commands through `~/.cache/kft-heavy.sh`):

- `services/api`: `tsc --noEmit -p tsconfig.json` — passed.
- `services/api`: `tsc --noEmit -p tsconfig.strict.json` — passed, including the new common name helper.
- Targeted Jest: **14 suites, 117 tests passed**, including every `test/architecture` spec.
  Selected files: `open-reports.spec.ts`, `review-answer.spec.ts`,
  `already-answered.spec.ts`, `claim-review-boundaries.spec.ts`,
  `change-request-disclosure.spec.ts`, `family-code-join-review.spec.ts`,
  `family-code-join.spec.ts`, and `test/architecture`.
- After adding the calendar hidden-host check, repeated normal typecheck and the report/architecture subset: **8 suites, 33 tests passed**.
- `git diff --check` — passed.
- No architecture baseline updated. No commit created.

Old-code proof: temporarily restored the old module/detail implementations from
HEAD, ran only the new regression specs, and restored all working implementations
in a `finally` block. The old community module fails the route registration test
(1 failed, 7 metadata-unit tests passed). The old claim/change/join detail methods
fail all **3 behavioral assertions** for `alreadyAnswered`. The first attempt at
that detail proof hit missing-property TypeScript errors; the tests were then
changed to property assertions and rerun to obtain behavioral failures.

The other server unit tests check projection, per-kind scoping parameters, and
privacy helpers; they do not execute SQL. Do not interpret them as database proof.

### Checks for the manager

- Run `test/open-reports.integration.spec.ts` with the hosted disposable database
  runner. It includes the privacy route matrix, every content kind, member and
  branch authority, foreign family, private branch, suspension/removal, neutral
  response keys, ordering, grouping and the 50-item cap. **Written, not run.**
- Flutter analyze and run `test/reports_94_test.dart`, `test/home_46_test.dart`,
  `test/everyday_93_test.dart`, `test/next_55_join_test.dart`,
  `test/distant_join_screens_test.dart`, plus the family-code join/service and
  review-queue suites. The new widget checks use English and Nepali, 320×640,
  text 2.0; Home/queue counts include optional endpoint 200, 404 and 500 cases.
  **Written, not run; no measured Flutter old-code proof or layout pass claimed.**
- Check actual review navigation and a two-family account on the manager's phone
  or browser. No real-server, device, browser or internet check was performed.

## Implementation checkpoint

B: `GET /me/open-reports` registered in the community module and privacy route
manifest. One grouped SQL statement uses existing family, audience and chat
branch-wall helpers; with a selected family, the existing content-actor lock is
the second statement. The calendar projection also excludes hosts hidden by the
shared by-id report wall, even though its older list did not filter them. At most 50 target cases, oldest first; `total` counts all
eligible targets. The response deliberately counts target cases, not individual
report submissions. Calendar and chat entries direct the reader to the portal;
comment and post entries carry the parent post id for existing phone pages.

C/E: phone optional loader and reported section added. Home and queue use the
same count formula, including distant confirmations restricted to this family.
Failed/old report endpoints contribute zero without affecting other cards.
Flutter checks remain with the manager. The existing family-scoped API client
adds the current family header to this route; the route is deliberately not an
account-wide aggregate across families. `id` identifies the target case,
`reviewId` is a representative existing report/case identifier, and `postId` /
`eventId` identify its existing review location. Counts count targets, not taps.

D: authorized claim, change and admin code-join detail reads now optionally return
`alreadyAnswered` with YES/NO/ASK and a visible reviewer name. The new shared helper
uses the existing name projection, family wall and private-branch SQL. Hidden,
removed or otherwise unnamed reviewers leave the existing neutral answer text.
No new reviewer ids, notes or evidence are added. The phone uses this only for a
known competing answer, including the already-answered code-join card.


## Files and ownership

Story REPORTS-94; branch `agent/REPORTS-94`; base HEAD
`b552daaa0b269adb642e22d3e3bb7e3def5c5a12`. **No new commits.**

- API new files: `src/modules/community/open-reports.controller.ts`,
  `src/modules/community/open-reports.service.ts`,
  `src/common/names/review-answer.ts`.
- API changed files: `src/modules/community/community.module.ts`,
  `src/modules/claims/claims.service.ts`,
  `src/modules/change-requests/change-requests.service.ts`,
  `src/modules/family-code-join/family-code-join.service.ts`,
  `test/support/privacy-routes.json`.
- API new tests: `test/open-reports.spec.ts`,
  `test/open-reports.integration.spec.ts`, `test/review-answer.spec.ts`,
  `test/already-answered.spec.ts`.
- Mobile new files: `lib/services/open_reports.dart`,
  `test/reports_94_test.dart`.
- Mobile changed files: `lib/widgets/review_queue.dart`,
  `lib/screens/home_dashboard.dart`, `lib/screens/home/home_feed_cards.dart`,
  `lib/services/review_queue.dart`, `lib/services/family_code_join.dart`,
  `lib/screens/family_code_join/admin_join_review_screen.dart`,
  `test/home_46_test.dart`.
- This report: `docs/redesign/REPORTS-94.md`.

No `app.module.ts`, package manifest, lockfile, `.github`, migration or generated
calendar data changed. The pre-existing untracked Windows-style pnpm-store folder
was left alone. No flags or phone notices enabled.

## Manager repair checkpoint

Server decision filtering now excludes own post reports, own prior appeal decisions,
and escalations outside global/own-family authority. Calendar groups omit the
viewer's reports; own events are excluded, but own event photos remain because
ACTIONED removal is explicitly permitted. Chat groups omit own reports and own
messages while retaining other people's reports of the same message. Comment
counts include another person's case when KEEP is possible; an own open report
still prevents REMOVE through the existing decision route.

The branch integration test restores post/event branch ids in finally, preserving
56 in the later count test. Existing rule gap: a family admin's family assignment
does not necessarily include a branched event in the calendar report list. The
matching branch admin/moderator or global admin can review it; absent a branch
admin/moderator it requires global administration. No authority rule changed.

Portal audit: `/reports` admits family admins and selected-family community
moderators, but legacy COMMUNITY_MODERATOR alone is excluded by PAGE_ROLES.
The aggregate excludes that legacy event/photo case. Chat portal local access
admits family owners/admins/community moderators; decision authority remains the
existing chat policy.

*(Finished by REPORTS-98, below.)* This checkpoint is **not the completed manager repair**: phone requests 3–6,
full conflict integration coverage (appeals/escalations and reporter/host/photo
variants), and corresponding Flutter tests remain outstanding. No Flutter or
DB execution and no commit. Added integration cases are written only.

Checkpoint validation: normal `tsc --noEmit` passed; report unit and architecture
checks passed (8 suites, 34 tests). `git diff --check` passed. All heavy commands
used the required wrapper. These results validate only this server checkpoint.

## REPORTS-98: the phone part, finished

- A reported post opened from the review list now shows the post (words,
  picture), why it was reported, and **Keep post** / **Hide post**. Each opens the
  same decision page as the post's menu, with one sentence on what happens, and
  sends the same request with the version that was read. A refusal is said and the
  post is read again. Back on the list, the result line says what was decided.
  From the post's own menu the page is as before.
- The sentences, checked in `community.service.ts` `moderate()` and
  `applyDecision()`: REJECTED leaves the post to its writer and to admins;
  PUBLISHED makes it visible again to its audience (also when reports had hidden
  it); either closes every open report, appeal and escalation.
- Events, photos and chat messages are one card. Comment and post rows are cards
  with an arrow, how long ago, and the number of reports when more than one.
- Past 50 items a line says how many are not listed yet, so the lines add up to
  the number on Home.
- **Server:** the admin website signs in only accounts with a main-admin,
  branch-admin or verifier role (`apps/admin/src/app/login/page.tsx`). A
  moderator without one was still listed chat messages (and, with several
  families, events and photos). Those are now left out of the list and the count.
  `nav-roles.ts` opens `/chat` and `/reports` to everybody else who is listed them.
- The "Write at least 5 letters" line is no longer cut off at large text, in the
  post and the comment decision pages.

Checks: `test/reports_94_test.dart` and `test/reports_98_tour_test.dart` (walk,
pictures in `~/.cache/kft-jest-cache/reports98`, Nepali light and English dark at
412×915 and at 320×640 with 2.0 text); `test/open-reports.integration.spec.ts`
26 passed on Postgres. On the code of `fecdb57c`, 18 app checks and the
website-access database check fail.

Not checked: a real phone, TalkBack, a real server, the admin website itself
(read, not run), a reel post, and a family with several families in the app.
Open: a reported comment's decision stays on the comments page, which says so
itself; the list shows no separate result line for it.
