# MINE-75 — my privacy, safety and account

1 January 2027. Sita, 34; then her mother with large text; then Sita leaving. Branch `agent/MINE-75`. No commit.

Read builder-rules and the twelve requested reviews, including the manager's changes. Earlier password, notification, sign-out warning, Help-contact and quiet-hours findings are not counted again. Looked at all **204 supplied PNGs** with the image tool on seventeen labelled sheets, without cropping. Read `test/mine_75_tour_test.dart`; its separate tests do not prove one continuous journey.

Picture stems include Nepali light at 1.6/2.0 and English dark at 2.0. English light and Nepali dark have no supplied pictures.

| Step | Picture | What goes wrong for this person | How serious |
|---|---|---|---|
| 03 · MINE-75-01 | `03-*-en-dark` | The privacy heading ends at “Who can see my det…”. Mother cannot read the full page name. | Medium. Short heading with capped title scaling; keep the full questions beside each choice. |
| 03, 16 · MINE-75-02 | `16-offline-03-change-failed-rolled-back-*`, `16-offline-03-original-choice-kept-*` | A lost reply says the earlier choice is shown, but the server may have saved the new one. Sita cannot know who sees her birthday now. | High. Say unconfirmed; disable further privacy writes until Check again reads the server. A failed read stays unknown. |
| 04 · MINE-75-03 | `04-settings-top-*`, `04-settings-app-*` | At large text, language and appearance push Help below the first screen. Mother only wants Help. | High. Move the existing Help row first; add no row. |
| 08 · MINE-75-04 | `08-lost-phone-sign-out-everywhere-*` | “Confirm all devices” does not name the action or explain that this phone also signs out and loses unsent words. | High. Name sign-out and those consequences before confirming; Cancel keeps the session. |
| 08 · MINE-75-05 | `08-signed-in-phones-*`; pagination checked in source | Next devices replaces the first page. Sita loses the current phone and cannot return to that page without Refresh. | Medium. Append older devices. The supplied pictures do not exercise a second page. |
| 09 · MINE-75-06 | `09-report-reason-*` | The reason label overlaps the typed words; English shows a layout overflow. Sita cannot check what she is reporting. | High. Wrapping label above a multiline field and a scrolling dialog; retain the moderator explanation and 1,000-character limit. |
| 09 · MINE-75-07 | `09-unblock-confirmation-*` | Unblock promises they can write again. The server removes only Sita's block; the other person's block can still stop them. | High. State that condition before removing her block. |
| 12 · MINE-75-08 | `12-change-mind-before-deletion-*`; Settings deadline in source | The cancellation deadline has only AD. A separate no-email completion path calculates a deadline on the phone if the server read fails. | High. Pair BS and AD from the recorded instant; show unavailable instead of guessing the deadline. |

Eight small mobile repair groups use existing controls and theme colours. Words remain on buttons. BusyLine, pull to refresh, sign-in, password/code checks, limits, admin approval, owner handover and all feature switches remain. The lunar ritual stays off.

## Other steps and server truth

Profile and correction already load the known name and details. The correction says who reviews it and waits for approval; no extra name typing is required to identify Sita. A chosen photo and its visibility are separate from the fixture's unavailable image. Fabricated names, missing fixture dates and the fixture's media response are not findings.

Privacy's field questions and audience explanations remain concrete. PRIVATE birthday hides the day and reminders; the birth year can still appear under the existing policy. A failed save check changes only privacy state, preserving typed personal details; it never resends the write. Undo uses the same server save, so its failure also needs a check.

Language, appearance, phone text size, notification preferences and password behaviour were already reviewed. Their earlier findings are not repeated. Current choice controls include selection marks; no new colour-only state was established. No claim is made that every old control meets 48 px.

Blocking is separate from reporting. A message report goes to moderation and does not itself promise a block or removal. Unblocking removes only the caller's block. The report dialog keeps its original reason requirement and reader explanation.

My family already has handover and leaving. An owner must hand over first; the confirmation says the owner chooses admins, Sita remains an admin, and only the new owner can give ownership back. Leaving and deleting an account are separate. Posts stay in the family; no new restriction was added.

Account deletion keeps the 30 days, sign-in cancellation, retained tree and the stated retention periods. The receipt already includes `deletionEffectiveAt`; the existing mobile service returns a boolean and the screen rereads `deletionAt`. The no-email path now waits for that recorded date rather than calculating one. The existing Keep my account action remains available when that date cannot be read.

Searched `lib` and `services/api` before calling anything missing: account export exists at GET `/profile/export`, including family-scoped sections and a ten-minute limit, but mobile has no account-copy screen. This remains mobile work, not a server proposal. Help-contact access and quiet-hour editing are already recorded in NOTICE-68; they are not new findings here.

Read profile reads/updates and export controller/service; genealogy privacy filtering and birthday policy; session list/revoke and logout-all; chat report/block/unblock paths; family handover/leave; deletion request, cancellation and worker cleanup. The worker marks community content removed when deletion completes, while mobile says “at once”; that timing discrepancy needs the server/owner clarification below. No live server was used, and no notification in this tour was established to lead nowhere.

For a WhatsApp family conversation, Sita wants a named person and a clear way to stop messages. As when checking an eSewa payment, an unanswered save needs a checked result; as with Facebook privacy, choosing an audience should make the current audience clear. These are task comparisons, not interviews or claims about current third-party interfaces.

## Hand-off

Changed six screens: `profile_privacy_screen.dart`, `settings_screen.dart`, `device_sessions_screen.dart`, `chat_screen.dart`, `blocked_people_screen.dart`, `account_deletion_screen.dart`. Added `services/account_deadline.dart` for the two deadline displays. Updated only the supplied tour's renamed global-sign-out confirmation selector. No shared existing public signature, package, server, schema, calendar dataset or shared configuration file changed.

`test/mine_75_test.dart`: eight groups × English/Nepali × light/dark × 1.6/2.0 = **64 authored widget cases**, at 320×640. Expected old-code failures: 01 old truncated heading; 02 no checked recovery; 03 Help below appearance; 04 missing consequences; 05 current device discarded; 06 non-scrolling report and single-line reason; 07 unconditional unblock promise; 08 no BS deadline. These are source expectations, **not executed failing-before proof**.

Direct Dart SDK formatter parsing and `git diff --check` passed. The initial formatter wrapper could not write its read-only engine stamp; using the existing SDK directly parsed the files without an engine update. No Flutter analyze, widget tests, old-code run or after pictures were run. No passing test claim or commit SHA exists.

Manager checks: new regressions and supplied tour; device sessions, profile privacy/session, account deletion, settings/notifications, chat/report/block, Help, family handover/leave, language/theme guards and deadline callers. Compare all eight groups with old production files before recording failing-before proof. Group 08 also authors the no-email deletion case with a failed account read; the manager should capture that state.

Not looked at: a real phone, TalkBack playback, a real keyboard, live network/server delivery, after pictures, an actual family interview, or the rest of the API.

## Server proposal and owner question

- **Deletion content timing:** The receipt already returns the effective date; add an explicit content-removal timing contract after the owner settles the worker discrepancy. Align mobile retention words with that contract, while keeping posts in the family and preserving the 30-day cancellation period.
- **Owner question:** How should the worker's current removed-post state honour the settled rule that posts stay in the family after someone leaves or deletes an account? Keep that rule and the owner handover rule; do not introduce a new restriction while settling deletion visibility and timing.

## Manager's changes

- The page keeps the name Settings and Help use, "Who can see my details"; it
  shrinks to fit instead of being renamed.
- "Check again" also works when an older server leaves one privacy answer out;
  before, it would have stayed unconfirmed for ever.
- A failed "Next devices" keeps the devices already shown.
- Unblocking says what becomes possible and the one exception.
- A privacy choice the server clearly refused still shows the earlier choice
  at once; only a missing answer asks for "Check again".
- DESIGN-61-05 failed after midnight in Nepal (a fixed page date beside a
  made-up event on the real day); the page now uses the same day.
- DESIGN-61-08 looked for one "Yesterday"; just after midnight newer chats
  rightly say it too. The test now measures the row it names.
