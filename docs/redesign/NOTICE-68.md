# NOTICE-68 — notifications, profile and settings

1 January 2027. Hari, 52, is busy; his mother, 74, reads with large text. Branch `agent/NOTICE-68`; no commit.

Read builder-rules, SECOND-WEEK-60, ELDER-62, DESIGN-61, EVENT-64, PEOPLE-65 and SOCIAL-66, including the manager's changes. Their findings are not counted again.

Looked at all **759 supplied PNGs** with the image tool, on 64 labelled sheets with each whole picture visible. Source: `~/.cache/kft-jest-cache/notice68/before/`; `*` below includes all supplied variants: Nepali light at 1.6 and 2.0, English dark at 2.0. Read `test/notice_68_tour_test.dart`; its stops are separate tests, not one continuous journey.

| Step | Picture | What goes wrong for this person | How serious |
|---|---|---|---|
| 04 · NOTICE-68-01 | `04-birthday_today-nowhere-*` | Hari taps a birthday and gets general events. The real server supplies a permitted person ID; the tour omitted it. | High. Open that person; older responses without the ID use the existing family dates page. |
| 04 · NOTICE-68-02 | `04-claim_approved_and_linked-nowhere-*`; `03-claim_correction_requested-*` | His own identity-request notice opens Home instead of his requests. Mother must search again to find what needs correcting. | High. Known own-request outcomes open My requests through `/claims/mine`. Reviewer and dispute notices keep their existing route. |
| 18 · NOTICE-68-03 | `18-offline-list-*` | Mother must know the pull-down gesture to retry. The error has no visible button. | High. Add a worded Try again button inside the existing error state. |
| 06–07 · NOTICE-68-04 | `06-back-from-phone-settings-*`, `07-device-on-*`; failure branch in source | A failed registration check becomes Off, although Hari's phone may still be registered. While checking, the screen spins. | High. Keep the state unknown and offer a worded retry in the same place; waiting uses still words. The failure branch has no supplied picture. |
| 14 · NOTICE-68-05 | `14-wrong-old-password-*`, `14-password-changed-*` | English password labels are cut off. Mother cannot read the full question before typing. | High. Put wrapping labels above both fields and keep their spoken labels. |
| 14 · NOTICE-68-06 | Same password pictures | Save does not name the action. Only after saving does Hari learn that other devices were signed out. | High. Say Change password and explain the other-device sign-out before the button. |
| 15 · NOTICE-68-07 | `15-signout-unsent-warning-missing-*` | Log out deletes waiting messages and drafts, but the confirmation says only that he must sign in again. | High. Add one short warning to that confirmation; Cancel keeps the words. |
| 06 · NOTICE-68-08 | `06-phone-blocks-notices-*`, `06-permission-refused-*` | “No news will reach you” overstates a phone permission. Other channels can still be used by the server. | Medium. Say only that app notifications are blocked on this phone. |

All eight have mobile edits and authored regression tests. Words stay on the buttons; no navigation row, card outline, package, server, schema, date, Tithi or kinship rule was added. Existing text and colour tokens serve both themes; each screen uses its chosen language.

## Other stops and comparison

Checked profile, own photo, governed name correction, language, appearance, deletion's first page and Help. Name fields are already filled; the correction waits for an admin, while the photo uses the own-account upload. Profile birth dates use the existing date words; no date conversion was invented.

The tour's generic request words are not new findings: the server already supplies clearer outcomes and permitted names. Settled notices deliberately stay in the inbox. A comment alert can use an authorized delivery target; the fallback picture alone does not establish a missing server feature.

For a WhatsApp family group, Hari can return to the named conversation; a Facebook notification similarly sets an expectation of a relevant destination. Here a birthday should open its person and a correction should open his requests. This is a comparison of the task, not an interview or a measured claim about these families.

Quiet-hour editing needs server work below. Missing Help contact access, the birthday preference control, and reviewer/dispute destinations remain later mobile work; the server already has contact configuration, a birthday switch and governed review routes. Existing text-size policy remains as reviewed in ELDER-62.

## Source and hand-off

Read notification inbox classification, DTO mapping, preferences and delivery targets; request-notices; notification-policy; and dispatcher channel selection. Read the claims controller's ownership-checked `/claims/mine`, password-auth's other-session revocation, and mobile logout/cache clearing. No live server was called.

Changed four screens: `notification_inbox_screen.dart`, `notification_settings_screen.dart`, `change_password_screen.dart`, `settings_screen.dart`. Added `test/notice_68_test.dart`: eight repairs × two languages × two themes × two text scales = **64 authored cases**, at 320×640. Updated the supplied tour's birthday DTO, own-claim destinations and sign-out picture name; updated the neighbouring settings test's registration fixture to return a real Off response instead of treating an HTTP failure as Off.

Expected failures on old production code: 01 opens general events; 02 opens Home; 03 lacks retry; 04 spins and treats failure as Off; 05 retains clipped decoration labels; 06 says Save and has no advance warning; 07 lacks the unsent warning; 08 makes the broad news claim. These are source expectations, **not executed failing-before proof**.

Dart formatter parsing and `git diff --check` passed. No Flutter analyze, widget tests, old-code run or after pictures were run, as requested. Manager verification: new tests and tour, notification navigation, settings notifications, password sign-in, profile/settings, My claims, language and theme neighbours; then old-production comparison for each repair. No shared public signature changed.

Not looked at: a real phone, TalkBack playback, native permission/settings screens, real keyboard, live network, after pictures, later deletion steps, a family interview, or the rest of the API. No claim that the authored tests pass.

## Later server proposals

- **Quiet hours:** The server exposes timezone preferences, but no member-selected start/end hours. Add validated quiet-hour windows with defined urgent exceptions and timezone handling, then expose them in mobile without promising that every channel waits.
- **Exact reviewer and dispute targets:** Current claim/dispute inbox responses do not identify an authorized review detail. Return a permission-checked target and the reader's role, then open that existing workflow or explain that access has ended.

## Manager's check

- The comment alert does lead somewhere: the server sends the post with it (`notification-inbox.service.ts`, `kind: 'post'`) and the app opens its comments.
- Changing the password really signs out the other devices, and signing out really clears waiting messages (checked in the code).
- The error line on the notification list no longer explains pulling down; the button says it.
