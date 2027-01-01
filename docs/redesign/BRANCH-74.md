# BRANCH-74 — looking after a household

Branch `agent/BRANCH-74`. Hari is 58; then his brother takes care of his household; then a cousin meets a closed branch. No commit.

Read builder-rules and all eleven requested reviews, including the manager's changes. Earlier findings are not counted again. Looked at **all 126 before PNGs** with the image tool, whole on fourteen labelled sheets, from `~/.cache/kft-jest-cache/branch74/before/`.

Read `test/branch_74_tour_test.dart`. Its stops are independent tests, not one continuous journey. Picture stems below include every supplied variant: Nepali light 1.6/2.0 and English dark 2.0.

| Step | Picture | What goes wrong for this person | How serious |
|---|---|---|---|
| 01–03 · BRANCH-74-01 | `01-*`, `03-empty-choose-start-*`, `03-who-belongs-descendant-preview-*` | Hari does not know what a branch is. “Everyone below” also ignores places where another branch starts. | High. Explain the group within this family and its open start; say confirmed links decide membership. |
| 03 · fields | `03-admin-search-*`, `03-name-typed-*` | The search label is cut off; the floating name label crowds typed words. | Medium. Later mobile work; the earlier reviews already cover this field-label pattern. |
| 04 · BRANCH-74-07 | `04-last-look-in-form-*`, `04-made-*`; creation source | Undo is promised without its later-change condition. The app can pick an unrelated creation by matching its name. | High. State the condition; stop guessing a change ID and point to History. |
| 05 · BRANCH-74-03 | `05-missing-invite-direct-admin-confirmation-*` | His brother is made an admin immediately. The confirmation does not say that nobody asks him to accept, or distinguish this from family ownership. | High. Say the appointment is immediate, privacy can change, and the owner stays the same. |
| 05, 07, 09 · BRANCH-74-02 | `05-*`, `07-close-confirmation-*`, `07-open-again-confirmation-*`, `09-only-admin-step-down-*` | The question and words push confirmation actions below the visible dialog, especially in English dark. | High. Smaller question; scroll the explanation and keep wide worded actions visible. Saving waits use still words locally. |
| 06 · BRANCH-74-08 | `06-people-*`; history/deadline source | A real history date or undo deadline uses just one calendar. The supplied empty history has no date to inspect. | Medium. Pair recorded AD and BS dates through the existing table; say unavailable outside its range. |
| 07 · BRANCH-74-05 | `07-open-setting-*`, `12-privacy-choice-kept-*` | “Private branch” heads an open setting. After switching, the words claim it is already separate before Save; opening still shows private-only exclusions. | High. Name open/private in words, distinguish saved state from the choice, and name the save action. Show exclusions for the private choice. |
| 08 · outside | `08-closed-outside-*`, `08-hidden-people-posts-events-*` | The cousin can read why this view is limited and go back. Missing people in this fixture are not a finding. | No extra repair. Connected relatives remain an exception; no new access is offered. |
| 09 · handover/leave | `09-missing-handover-add-admin-instead-*`, `09-second-admin-added-*`, `09-only-admin-step-down-*` | Adding another branch admin is not handing over ownership or leaving the family. | High. Missing mobile route; family handover/leave already exist on the server. Do not invent a branch-owner role or block the server's permitted admin step-down. |
| 10 · separate/close | `10-missing-requests-admin-website-note-*` | A website note cannot show an application, decision or objection period. | High. No separation-request contract found in the families controllers; proposal below. Archive and joining branches already exist. |
| 11 · shared event | `11-missing-event-flow-privacy-explanation-*` | This is a privacy explanation, not evidence of arranging a shared event. | Unverified in pictures. Existing audience rules still apply; posts stay in the family. |
| 12 · BRANCH-74-06 | `12-offline-privacy-*` | “Setting not saved … stays as before” can be false if saving succeeded and the reply was lost. | High. Keep the choice; block another save until Check again reads the server. A failed check stays unknown. |
| 12 · BRANCH-74-04 | `12-offline-add-admin-missing-handover-*`, `12-admin-search-not-kept-*` | The failed admin appointment loses the chosen person. Hari must search again. | High. Keep that person for a worded retry; ask again before sending. |
| 13 · member | `13-member-*` | The member sees the owner-only explanation and no create action. | Correct; no authority changed. |

## Server truth and remaining mobile work

Read families `branches.controller.ts` and the membership, preview, creation, appointment, removal, privacy, history and undo paths in `branches.service.ts`; read the branch wall's verified-link and connected-household rules. Privacy is admin-only with a 24-hour limit; undo is owner-only for seven days and checks later changes. Appointing an eligible adult is immediate and sends that account a notice; it is not an invitation.

Read family handover/leave in `families.service.ts` and the connection objection paths in `connections.service.ts`. Family owners must hand over before leaving; the connection objection period is not a branch separation period. The branch website note is supported by the existing admin tools; it is not a mobile request flow.

Read family-notice classification and delivery targets in `notification-inbox.service.ts` and the branch notice catalogue. Branch notices open My family, so they do lead somewhere; they do not identify the exact branch to open. No false “nowhere” finding is counted.

Later mobile work: bring the existing family handover/leave routes into this journey; improve the already-known field labels; verify shared-event navigation. The offer text also promises notice once an admin is chosen, although only the chosen account is notified; shorten that promise in a later pass. The intended branch name is a human choice, not a fact the app knows; counts, membership preview and existing people are already loaded rather than retyped.

For a household discussed in WhatsApp, Hari wants to know which people are included. Like checking an eSewa payment, he wants the named action and a definite result; like following a Facebook notice, he wants to return to the relevant work. These are task comparisons, not family interviews or delivery claims.

## Repair hand-off

Eight repair groups in `test/branch_74_test.dart`, across English/Nepali, light/dark and 1.6/2.0 at 320×640: **72 authored cases**, including eight still-wait cases. Expected old-code failures: 01 absent grouping/scope words; 02 actions scroll away, title uncapped, moving save bar; 03 no immediate-appointment explanation; 04 no retry for the chosen person; 05 misleading state/action words; 06 reports failure and resends instead of checking; 07 guesses the earlier same-name change; 08 omits the second calendar. These are source expectations, **not executed failing-before proof**.

Changed seven files under `lib/screens/branches/`; added `test/branch_74_test.dart`. The supplied tour's step-11 text selector follows the shorter audience sentence; its scenarios stay intact. Updated the neighbouring creation assertion to expect no guessed undo ID. No shared public signature changed; `branchDateText` callers are branch history and the creation receipt, and confirmation-helper callers are branch detail, outside, privacy and receipt.

Dart formatter parsing and `git diff --check` passed. No Flutter analyze, tests, old-code execution or after pictures were run, as requested. Manager checks: new regressions, supplied tour, `family_branches_test.dart`, `family_branches_pictures_test.dart`, `small53_test.dart`, `look_gallery_test.dart`, language/theme guards; then compare each regression with old production files. Authored cases are not claimed passing.

No packages, server/schema, authentication, limits, approval rules, flags, calendar data or ritual rules changed. The lunar ritual stays off. Not looked at: a real phone, TalkBack playback, a real keyboard, live network/server delivery, after pictures, an actual family interview, or the rest of the API; no claim that every old control meets 48 px.

## Later server proposals and owner questions

- **Exact branch notice target:** Return a permission-checked branch target with the notice and resolve it again when opened. Mobile can then open that branch or explain that access ended, without exposing hidden members.
- **Safe immediate undo:** Return the committed creation change ID with the creation response and identify its branch in history. Mobile can then offer immediate undo for that exact change, while the server keeps every existing undo check.
- **Separation request:** Add a locked request and decision contract in which the branch admin decides whether to separate, with status, notices and any agreed objection period. Keep posts in the family and require handover before an owner leaves; archiving must remain a separate action.
- **Owner question:** Should a newly appointed branch admin have an accept/refuse step before taking the role? If yes, it needs a pending appointment contract; the current repair states the immediate behaviour.
- **Owner question:** Who may object to separation, for how long, and what should happen to requests already waiting? Branch-admin decision authority and family post retention remain settled.

## Manager's changes

- Put back the sentences that say what really changes: a private branch shows
  others only its name, first ancestor and connected relatives; posts and
  events sent to the branch are hidden; close relatives and married-in
  households keep seeing, chatting and inviting. "Some details" told nobody
  anything. Children added later join by themselves: said again.
- The made-branch page names the seven days and the condition for undoing.
- The switch stays "Private branch" with the state written under it; a switch
  called "Keep open" that is off has no clear meaning.
- The app's own waiting line and pull to refresh stay as on every other page.
