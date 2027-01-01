# The first ten minutes (version 59)

Walked through in code and in 320 px pictures with text at twice the size, as a product owner, a 30-year-old holding a family code from WhatsApp, somebody with no code, and a grandmother of 70. Widget tests with made-up people and a made-up server; no phone and no live server.

Paths are under `apps/mobile/lib`. Effort: S is under half a day, M is about a day.

## Findings by importance

| # | What the person feels | Where | Smallest change | Effort | State |
|---|---|---|---|---|---|
| 1 | "Where is my name?" With large letters the sheet covered the tree, including the name to be tapped. A long name could also push the "This is me" sheet off a short screen. | `screens/family_code_join/find_yourself_screen.dart:261` | Put the sheet under the tree, not over it; drop its heading with large letters; let both sheets scroll. | S | Built |
| 2 | "Did my request get lost?" The next day, with weak or no internet, somebody waiting for approval was shown Home and asked again whether the family invited them. | `screens/personal_profile_onboarding.dart:190` | Keep the waiting request on the phone until the server says it is no longer waiting. | M | Built |
| 3 | "The family is empty." When the waiting pages could not load, they said nobody is in the tree and there are no posts or events. | `screens/family_code_join/half_approved_shell.dart:266` | Say it could not load, with "Try again". | S | Built |
| 4 | "I have a code, where does it go?" The shared code picture says to tap "I have a family code", but sign-in has no such button, and the invitation-link box answered a code with "not a link". | `screens/sign_in_screen.dart:178` | Name it as a family code in that box, and say on "Create an account" that it can be put in afterwards. | S | Built |
| 5 | A grandmother using the screen reader could not find the box for the family code. | `screens/family_code_join/enter_family_code_screen.dart:261` | Keep the unseen text box readable. | S | Built |
| 6 | "Try again" after a wrong code sent the same wrong code again. | `screens/family_code_join/enter_family_code_screen.dart:466` | No retry button for a wrong code; changing a letter already checks again. | S | Built |
| 7 | On a private branch, Nepali said it opens after an admin approves; English said only its members can see inside. | `screens/family_code_join/find_yourself_screen.dart:126` | Make the Nepali say what the English says. | S | Built |
| 8 | "I do not know my birth date." Sign-up cannot be finished without a full year, month and day, and many elders are not sure of theirs. | `screens/personal_profile_onboarding.dart:598` | Allow "I do not know" or a year only. Needs a server rule, and a decision on how under-18 protection works without a date. | M | **Owner decides** |
| 9 | "You said I could use my link." The first choice promises a link, a family code or a QR code. With family codes on, the next page has only the code button, with no box for a link and no QR button. | `widgets/newcomer_question.dart:133` | Either add the link box and QR scan there, or promise only the code. This changes the settled join pages. | S | **Owner decides** |
| 10 | With no internet as sign-in opens, "I have an invitation link" and "Scan a code" do not appear, even after the internet returns. | `screens/sign_in_screen.dart:208` | Ask again when the app comes back to the front. | S | Built; manager verification pending |
| 11 | On "Join your family" the eight boxes are pale in the light look and the keyboard stays shut, so it is not plain where to type. | `screens/family_code_join/enter_family_code_screen.dart:269` | Open the keyboard, or add "Tap the boxes to type". An open keyboard would hide "Scan" and "Paste". | S | Built; manager verification pending |
| 12 | While the server wakes, checking a family code shows only a small "Checking code…", and looks stuck. | `screens/family_code_join/enter_family_code_screen.dart:411` | After 6 seconds, say it can take up to a minute, as sign-in does. | S | Built; manager verification pending |

## Walked and found in order (no change proposed)

- Language choice on the first page, and the globe button with large text.
- Wrong password, wrong code, five wrong codes, an old code, and no internet during sign-in each say what to do.
- An e-mail that already has an account simply signs in with the code.
- A slow server at sign-in says it can take up to a minute.
- Name and birth date already typed are kept if the app is closed.

## Looked at less closely

Adding the first relative and inviting somebody from a linked account were not re-walked in pictures.

Tests: `apps/mobile/test/first_minutes_59_test.dart`.

## Review of a6d095cf (FIRST-59, no commit)

Implemented #10–#12 in both languages: retry unavailable invitation options on resume, a typing hint without opening the keyboard, and a six-second slow-server message. The startup invitation probes remain the same two requests; resume alone retries unavailable options. Ordinary linked members still bypass the waiting lookup.

Additional defects corrected:
- An unlinked profile could build Home before the asynchronous waiting lookup returned. Keep the existing loading page until that lookup finishes; a saved waiting request can still display immediately. Regression: `FIRST-59 waiting lookup never flashes Home`.
- Replacing a complete code during a pending check could display the previous family's preview, or replacing an already checked complete code could keep its preview. Discard mismatched responses and check the current complete code. Regression: `FIRST-59 changed code cannot show the previous family`.
- Code, tree and waiting screens guarded asynchronous responses but did not rebuild to hide existing family details on account replacement. Subscribe to session changes and show the existing neutral sign-in-changed message. Regressions: `FIRST-59 account change hides ... family` for each screen.

Code review: LastSeenCache binds copies to account/server and expires them after 14 days; family partitions also reject invalid sessions. Gate callbacks check the session before applying results. The existing offline-waiting test covers restoration and removal after a successful empty response. Waiting-page retries reload failed sections; invalid-code responses require editing the code. The private-branch message and new copy have matching meanings in English and Nepali. No API, dependencies, feature switches or ordinary-member actions changed.

Validation: `git diff --check` passed. Existing 320 px / 200% pictures were inspected for tree, confirmation, offline waiting and sign-in copy. New hint/slow tests cover both languages and themes and include picture capture. Flutter commands were queued, then cancelled before execution; the manager's script must run analysis, all caller suites, guards and language preference. No passing test result or executed old-code failure is claimed. The added assertions target missing hints/messages/resume behavior, stale previews, visible old-account details and premature Home on HEAD and are expected to fail there.

Caller suites were located with `rg` for SignInScreen, EnterFamilyCodeScreen, FindYourselfScreen, HalfApprovedShell and PersonalProfileGate under `apps/mobile/test`; these include first-minutes, family-code, onboarding, email/password, invitation, several-family, last-seen and picture suites. Also run every `*_guard_test.dart` and `language_preference_test.dart`. New runtime checks, old-code failure proof, refreshed pictures and final analysis remain for the manager.
