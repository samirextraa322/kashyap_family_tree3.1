# JOIN-72 — a cousin sent a code

1 January 2027. Bina, 45, wants to get in without starting again; then Bina with large text. Ramesh has one minute between customers. Branch `agent/JOIN-72`; no commit.

Read builder-rules and the nine requested reviews, including the manager's changes. Their findings are not counted again. Inspected all **117 supplied PNGs** with the image tool, whole on 20 labelled sheets; read `test/join_72_tour_test.dart`. Its stops are separate tests, not proof of a continuous sign-up.

Picture stems below include every supplied language/text variant. The pictures show Nepali light at 1.6/2.0 and English dark at 2.0; there are no supplied English light or Nepali dark pictures.

| Step | Picture | What goes wrong for this person | How serious |
|---|---|---|---|
| 03–04 · JOIN-72-01 | `03-account-weak-password-*`, `04-email-right-*` | New password is cut off in English. Save does not say what is saved. | High. Wrapping label above the field; Set password. |
| 04 · JOIN-72-02 | `04-email-code-*`, `04-email-wrong-*`, `04-email-resent-*` | A long help paragraph pushes the action down. It sends Bina to a relative for an email problem. | High. Short Spam/change-email guidance; keep the resend timer and change-email button. |
| 06 · JOIN-72-03 | `06-code-right-*`, `16-code-reconnected-*` | Her code worked, but scanning another code comes before the family and next step. Bina may think she must scan too. | High. Hide the unused QR alternatives after success; editing still checks again. |
| 09 · JOIN-72-04 | `09-not-listed-add-*`, `09-add-beside-relative-*` | Child is chosen without Bina answering. Only colour shows her choice. | High. Require a choice and show a check beside it; changing the relative clears it. |
| 09 · JOIN-72-05 | Same add pages; lower action in source | Add me to the tree sounds immediate. It actually asks an admin. | High. Send request to an admin; keep the already known name filled in. |
| 14 · JOIN-72-06 | `14-review-approve-*`, `14-review-decline-open-*` | Yes does not name approval. Refusal sounds like deleting the existing person, and the undo promise covers refusals too. | High. Name approval and access loss; say existing tree details stay. Point to My family for undoing approved joins. |
| 11, 14 · JOIN-72-07 | `11-refused-missing-reason-*`, `14-review-decline-open-*` | Ramesh cannot explain; Bina cannot read the reason the server already returns. She may try another code without fixing the problem. | High. Optional reason names its reader; show the recorded reason after refusal. |
| 14 · JOIN-72-08 | `14-review-other-place-open-*` | Existing free person is cut off. More choices can leave little room for people or confirmation at large text. | High. Wide worded choices and one scrolling sheet; check the selected choice and require an explicit relation. |

All eight have mobile edits and widget regressions. Existing buttons, theme colours and account/server checks remain. No package, server, schema, shared public signature, calendar data or feature switch changed. No chat navigation moved; the lunar ritual stays off.

## Other steps and server truth

Sign-in still proves email ownership; an existing email can sign into its account after proof. Treating that as a missing rejection would be wrong. Wrong and expired family codes deliberately share the invalid response; no expiry distinction or weaker code check was added.

The name is already loaded from the account when adding oneself. The relative and relationship are answers the app cannot know. Existing claim confirmation already says an admin checks first; it sends the selected person ID, not a new name.

Waiting has view-only pages, reminder, chat and withdrawal. Earlier waiting/offline/tree-sheet findings remain in FIRST-MINUTES-59. The supplied tour has no pictures for the offline claim, retained search or first-parent/child stops; their source alone is not visual evidence. Missing fixture dates, names and photos are not findings.

The request notification has a destination: the real inbox maps waiting to `/family`, and mobile opens My family and its review queue. The tour's older `/family-code-join` also falls back there. Do not report this notification as leading nowhere.

Read `modules/family-code-join` service/controller/access/policy and child-review paths in `services/api/src`, plus notification inbox mapping and `claims/alone-decisions.service.ts`. Submitting waits; approval links the account, and protected children keep the second-confirmation rule. Refusal ends code access and does not delete the existing person. Reasons are bounded at 300 and returned as `decisionReason`. Approved placements have a recorded decision and a permission-checked seven-day undo in My family; refusals have no corresponding undo route. The old blanket promise was too broad, not proof that approved joins lack undo.

Request dates on the admin page use AD only. Pairing them with BS through the existing conversion table is later mobile work, not a missing-server claim; no date was guessed here. No claim is made that every old control is at least 48 px.

## Comparison

As task comparisons, Bina wants to carry the code from WhatsApp without retyping it, see a named confirmation as she would expect when checking an eSewa payment, and follow a Facebook-style notification to the relevant work. These are expectations to test with families, not interviews or claims of delivery. Here Paste already exists, the successful code now gives the next step sooner, and admin actions say what they do.

## Verification and hand-off

Changed `sign_in_screen.dart`, `family_code_join/enter_family_code_screen.dart`, `add_yourself_screen.dart`, `admin_join_review_screen.dart`, and `half_approved_shell.dart`. Added `test/join_72_test.dart`: eight groups × English/Nepali × light/dark × 1.6/2.0, **64 authored widget cases** at 320×640. No Flutter analyze or test run was made, as requested.

Expected old-code failures: 01 label still in decoration/Save; 02 old long help; 03 scan remains after success; 04 submit enabled with Child/no check; 05 immediate-add wording; 06 generic approval/blanket undo/deletion wording; 07 no reason field or shown reason; 08 clipped placement choice and unreachable later controls without scrolling the whole sheet. These are source expectations, **not executed failing-before proof**. The manager must run against old production files and repaired files.

Dart formatter parsing and `git diff --check` passed. Manager checks: new regressions, supplied tour, family-code join/pictures, first-minutes, add/claim/child-review, password/email sign-in, notification destinations, review queue, language/theme guards. The tour already explicitly selects Sibling; neighbouring tests that relied on the guessed Child must choose it. No commit SHA exists because no commit was made.

Not looked at: a real phone, TalkBack playback, a real keyboard, live email/network/server, after pictures, a family interview, or the rest of the API. Authored tests are not claimed passing.

## Later server proposals

- **Undo a refusal:** Add a permission-checked reversal of a declined request, with locks and fresh code/account/placement checks. Return to waiting rather than granting membership, and preserve the reason and audit history.
- **Reminder receipt:** Return whether any eligible admin was selected when accepting a reminder; today the same success can be returned with none. Show accepted, recipient found and read as distinct states, without bypassing reminder limits or promising an approval time.

## Manager's check

- The placement sheet was rebuilt: questions and names scroll together and "Place here" stays in view, also with 22 people. GPT's version put the button under the whole family. The choices no longer mix buttons and check boxes.
- The tour found two pages that ran past the bottom of a small phone with large text: the grey loading picture (used on many pages) and "could not load the tree". Both repaired; the first looks cut off instead, the second scrolls.
- The Spam folder keeps its Nepali name. "Ask a relative" left the code page because no relative can open the applicant's email.
- Help told people to press "Save" on the password page; the button there says "Change password". Help now says the same.
- "Existing tree details stay" was checked against `endWaitingRequests`: declining ends the request and the code's use, and no person is removed.
- Measured on the laptop at 320×640: `join_72_test` 64, tour 48 (three looks). Nothing here was seen on a real phone or read aloud by TalkBack.
