# LIFE-77 — recording a change in the family

2 January 2027. Hari after his son's wedding; his father recording a brother's death; Sita correcting a date. Branch `agent/LIFE-77`. No commit.

Read builder-rules and all thirteen requested reviews, including the manager's changes. Earlier findings are not counted again. Looked at all **168 before PNGs** with the image tool, whole on 28 labelled sheets, from `~/.cache/kft-jest-cache/life77/before/`. Read `test/life_77_tour_test.dart`; its stops are independent tests.

Picture stems below include every supplied variant: Nepali light at 1.6/2.0 and English dark at 2.0. English light and Nepali dark have no supplied pictures.

| Step | Picture | What goes wrong for this person | How serious |
|---|---|---|---|
| 01 · wedding | `01-*` | Hari can find an existing spouse instead of typing another record. He cannot preview what the two families will see. | High. Server proposal below; no new visibility promise. |
| 02 · LIFE-77-04 | `02-recorded-bs-wedding-date-*`, `02-spouse-form-*` | The recorded wedding date has only BS. The addition form cannot record a wedding date or a year alone. | Medium. Pair the recorded day with AD; date entry needs the contract below. |
| 03 · baby | `03-*` | A baby must have a name. Adding through one parent does not ask for both parents. | High. Later workflow; no placeholder name or guessed parent added. |
| 04 · separation | `04-*` | Adding another spouse does not record separation from the earlier spouse. Existing child links in these pictures do not prove what a separation would do. | High. No mobile separation step found; server has governed spouse status and unlink operations. |
| 05 · LIFE-77-01, -02 | `05-living-page-*`, `05-passing-*` | Father must discover death recording inside the general form. Send gives him no last check of the person, known date or withdrawal condition. | High. Worded action in the existing More menu; calm confirmation before review. Unknown stays unknown. |
| 06 · wrong parent | `06-*` | Add parent is not replacement. Father cannot review removing the wrong link and adding the right one together. | High. Server already has governed unlink and add paths; a replacement needs the contract below. |
| 07 · duplicate | `07-*` | Comparison and reporting are available. This is not a merge or an undo screen. | No repeated finding. Governed admin merge exists; the earlier PEOPLE-65 proposal is not counted again. |
| 08 · LIFE-77-03 | `08-details-form-*`, `08-current-address-*` | Hari can read an address but cannot propose its correction from this form. | High. Add the existing current-address proposal field and 255-character limit. Admin review stays. |
| 09 · protection | `09-*` | The two server-provided protection states do not show an eighteenth birthday operation. | No finding from made-up ages. Protection is decided on the server; no manual age switch added. |
| 10 · adoption | `10-*` | The page offers the existing Adoptive connection for the account holder. It does not assign another couple's child. | No new kinship word or authority invented. |
| 11 · LIFE-77-05 | `11-accept-consequences-*` | The approval dialog says only Yes and drops the person's name. Hari may approve the wrong correction. | High. Name the person and the approval action. Existing claim checks stay. |
| 12 · mistaken person | `12-*` | The person menu has no remove-and-restore journey. Removing an account is a different operation. | High. No matching person removal/restoration contract found; proposal below. |
| 13 · history | `13-*` | A request outcome is not the person's complete change history. | Medium. Audit records exist; a permitted person-history read is missing from this journey. |
| 14 · LIFE-77-06, -07 | `14-server-reports-conflict-*`, `14-correct-own-*`; returned name in source | Editable requests hide the target's name. Field labels crowd the words; long corrections scroll sideways. A returned name proposal offers no name editor and resends the old name. | High. Keep the person visible; wrap labels and text; edit the original proposed name. |
| 15 · LIFE-77-08 | `15-*`; failed resubmission in source | Ordinary failed submissions retain words. A failed resubmission instead removes the form, so Sita loses access to her edits and cannot check what happened. | High. Keep her words; check status before another write. No supplied picture shows this failure branch. |

Eight mobile repair groups use existing controls and theme colours. The death action uses the existing menu, with no new body row. Buttons keep words. BusyLine and pull to refresh stay. No package, server, schema, authentication, limits, admin approval, calendar dataset or switch changed. The lunar ritual stays off.

## Server truth and remaining mobile work

Read change-request submission, validation, resubmission, withdrawal and approval; `apply-edit.ts`, `apply-addition.ts`, the review DTO, genealogy spouse/parent routes, spouse linking, duplicate merge, request notices and notification inbox/dispatch routing. Searched `lib` and `services/api` for the absent workflows before calling them missing.

`RECORD_DEATH` waits for review. Approval sets DECEASED and stores supplied BS date/year; an absent value is not a guessed date. Withdrawal is restricted to the requester's active requests and checks status under a lock. There is no death-specific reversal operation in the searched routes; a general governed person edit can change living status, but is not a reviewed reversal journey.

`EDIT_PERSON` accepts currentAddress up to 255 characters. Approval writes it; the existing sole-admin exception remains unchanged. Resubmission preserves unrelated proposed facts and sends through the existing status/version checks. A lost reply is checked with GET, never retried by the check button. If it is still correctable, Sita's local words remain; if it is already pending or decided, the returned status replaces the editor.

The spouse-link admin endpoint accepts a full BS marriage date and status. The reviewed spouse-addition application does not store a marriage date, so adding that field only in mobile would be a false repair. Year-only marriage has no corresponding field found. Parent/spouse unlink routes and governed duplicate merge already exist; neither is a safe replacement or undo promise.

Change-request notices have `/change-requests` as a destination, and mobile opens My requests. They do lead somewhere; an exact request target would need more data. The dispatcher selects requester/actor for ordinary request notices, with separate governed cases; this is not a whole-family death announcement. No new notification was added.

Later mobile work: expose the existing governed relationship operations with an explicit before/after check; let a returned birth-date proposal edit its date; pair the remaining person/request dates through the existing calendar table. Origin-family visibility, unnamed babies and two-parent placement need the contracts or owner decisions below. Fixture names, absent fixture dates and mocked protection states are not findings. No new colour-only state was established, and no claim is made that every old control meets 48 px.

In a WhatsApp conversation, Hari would first establish whose details are being discussed. As when checking an eSewa payment, he needs a named action and a checked result after a lost reply. A Facebook-style notice creates an expectation of returning to the relevant work. These are task comparisons, not interviews or claims about current third-party interfaces.

## Regression hand-off

Changed four production files: `screens/change_request_screen.dart`, `screens/my_change_requests_screen.dart`, `screens/person_detail_screen.dart`, `widgets/review_queue.dart`. Added `test/life_77_test.dart`: eight groups × English/Nepali × light/dark × 1.6/2.0 = **64 authored widget cases**, at 320×640. The supplied tour now opens the death menu and confirms before sending; it also captures the new confirmation.

Expected old-code failures: 01 absent menu action; 02 POST before confirmation; 03 absent address field; 04 absent AD wedding date; 05 unnamed Yes dialog; 06 hidden person/single-line conflict field; 07 absent name editor; 08 vanished form after lost reply. These are source expectations, **not executed failing-before proof**. Cases include cancellation, unknown/year-only dates, preserved other facts, failed checks, checked retry, and an accepted request whose reply was lost.

No existing public signature changed. The private `_field` helper gained optional maxLength; its callers are all in the same correction screen: new-relative names, birth/death fields, corrected names, address, birthplace, occupation, search and note. The new recovery helper serves Check again and the existing pull to refresh. No shared package/configuration file changed.

Dart formatter parsing and `git diff --check` passed. No Flutter analyze, tests, old-code execution or after pictures were run, as requested. Manager checks: `life_77_test.dart`, supplied tour, correction/resubmission/withdrawal, person detail, review queue/claim guards, BIRTH-66, PEOPLE-65, language/theme guards and affected caller suites; then run each repair against old production for failing-before proof. No passing test result or commit SHA is claimed.

Not looked at: a real phone, TalkBack playback, a real keyboard, live network/server delivery, after pictures, an actual family interview, or the rest of the API.

## Later server proposals and owner questions

- **Wedding facts and visibility:** Carry a reviewed marriage date and optional year-only value through spouse proposals and application, and return a permission-checked preview of affected family visibility. Keep existing admin checks and leave unknown dates unknown.
- **Correct a parent:** Add an atomic reviewed replacement containing the old link, new link and expected versions, with a checked reversal tied to that change. Preserve the child's other verified links and reject stale replacements.
- **Remove and restore a mistaken person:** Add a governed reversible removal with an impact preview, audit entry and fresh permission/version checks. Keep accounts separate from people and retain family posts.
- **Person history:** Expose permitted person audit entries with who changed which fact and when, including request references. Recheck access on every read and expose reversal only where the server actually supports it.
- **Owner question — unnamed baby and parents:** May a baby be recorded before a name is chosen, and who confirms both parent links together? Agree the pending identity contract before adding placeholders or automatic parent links.
- **Owner question — death correction:** Who may request reversal of an incorrect death record, and who must approve it? Should a death ever notify the wider family; no such announcement is added here.
- **Owner question — separation:** What should the existing separated/divorced status mean for family visibility and later corrections? Keep children, family posts and the settled handover rule; no new restriction is proposed here.

## The manager's check

- Found by the new tests: pulling down to refresh an open correction wiped the words written there. They now stay, online and offline (LIFE-77-09).
- What went wrong with sending is said right above "Send again", no longer at the top of the page, out of sight.
- A clear refusal from the server (400, 422, 429) is told apart from a lost reply, so the words can be put right and sent.
- "Record a passing" is not offered on a person's own page. Its question opens with the name and the date.
- A wedding day outside the calendar table shows its BS day alone.
- Run on the laptop: `life_77_test.dart` 72 of 72; the tour; `change_proposal_contract_test.dart` after it learned the new question; the other tests of the changed pages. Not tried on a real phone.
