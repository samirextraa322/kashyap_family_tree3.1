# START-89: a newcomer's first ten minutes

Three made-up people walked through the real screens with a made-up server, 320×640:

- **Sita**, 68, text 2.0, Nepali, got a family code on a phone call.
- **Hari**, 45, text 1.6, Nepali, starts a new family.
- **Nisha**, 16, English, dark, got a link from her mother.

Tour: `apps/mobile/test/start_89_tour_test.dart` (takes a picture at each step).
Tests of the repairs: `apps/mobile/test/start_89_test.dart`.

## Each step

Severity: **High** = stuck or misled, **Medium** = has to hunt, **Low** = untidy.

| Picture | What goes wrong | How serious | Done |
|---|---|---|---|
| `*-01-first-page` | At 2.0 "नयाँ खाता बनाउनुहोस्" is half below the fold | Medium | Proposed (login look) |
| `*-02-create-account`, `*-03-email-code` | The page kept the scroll of the step before, so the heading was gone | High | Repaired: each step starts at its top |
| `*-02-email-kb` | With the keyboard up the send button is hidden | Medium | Proposed (login look) |
| `*-05-name` | Keyboard "next" passes over the man/woman question; the Next button needs a scroll | Low | Proposed |
| `*-06-birth` | The example in the box was cut off ("साल महिना दि…") | Medium | Repaired: shown whole |
| `sita-06-birth` | At 2.0 the lowest stroke of "ईस्वी संवत्" in the calendar box is clipped | Low | Not repaired |
| `sita-08`, `hari-08` (start choice) | A welcome paragraph pushed the two choices down | Medium | Repaired: left out with large text |
| `sita-09-invited` | Three clear choices | – | Fine |
| `sita-10-code-empty` | "Tap the boxes" and the boxes are clear; scan and paste are below | – | Fine |
| `sita-11-code-found` | After the 8th letter the found family and its button were under the keyboard and off the page; the "tap the boxes" hint stayed | High | Repaired: keyboard goes, button comes into view, hint goes |
| `sita-12/13-find-myself` | At 2.0 she must drag the tree to find her own name; the free place reads "खाली" | Medium | Proposed |
| `sita-14-this-is-me` | Clear | – | Fine |
| `sita-15-waiting` | "You are in the tree" while her own place stayed hidden under the sheet | High | Repaired: the tree centres on the place she asked for |
| `sita-15-waiting` | At 2.0 the words beside the face circle were squeezed (Home tab of the waiting pages) | Low | Repaired: no circle with large text |
| `sita-15-waiting` | "You are in the tree" is said before anyone has approved | Medium | Proposed |
| `sita-16-approved` | One extra "open the app" tap | Low | Left as is |
| `sita-17`, `sita-20` (Home) | The event's reply buttons are well below the fold | Low | Not changed |
| `hari-09/10` (family name, home place) | Buttons need a scroll at 1.6 | Low | Not changed |
| `hari-11`–`16` (parents) | Add, check, send, done: clear | – | Fine |
| `hari-17-tree` | His family is on screen with places to add | – | Fine |
| `hari-19-community` | Two "write" buttons, one lying over the other | Medium | Repaired: with large text only the floating one |
| `nisha-08/09` (invitation) | Clear: who invited, for whom, what happens next | – | Fine |
| `nisha-10-first-home` | Says "We asked Maya Test", then still offers other ways to find or start a family below | Medium | Proposed |
| `nisha-11-tree-while-waiting` | The Tree tab asked "Did a relative send you a link or a code?" again | High | Repaired: says who was asked; code box, admin code and search are put away while the answer is awaited |
| Help (seen by a test, not on the walk) | Two Nepali steps named buttons that no longer exist under those words (since NEPALI-87) | Medium | Repaired: "स्वीकार गर्नुहोस्", "जाँच्न पठाउनुहोस्" |

## Taps and typed words

Counted by the tour. "Typed words" includes email, code, password, name and birth date.

| Person | Until their own family's tree | Whole walk | Typed |
|---|---|---|---|
| Sita | sees the names tree and her place after 10 taps; the full tree needs an admin's yes, then about 2 more | 13 taps | 7 words, 65 characters |
| Hari | 14 taps | 16 taps | 11 words, 88 characters |
| Nisha | not until her mother says yes | 7 taps (5 to "We asked Maya Test") | 6 words, 56 characters |

Could go (all proposals): the separate "open the app" tap after approval; for someone
who came with an invitation or a code, the birth date could wait until later; Hari's
home place could be asked after the tree.

## Proposals (not done)

1. First page at large text and with the keyboard up: keep "new account" and "send code" in view.
2. Before approval, say "you asked to be this person", not "you are in the tree".
3. While an invitation is awaited, Home should not also offer to find or start another family.
4. On "find yourself", open the tree centred on the free place whose name matches the account's name.
5. Let the birth date wait for people who arrive with a code or a link.

## What was run

All through `~/.cache/kft-heavy.sh`, Flutter tests with `--concurrency=1 --timeout=60s`.

- `flutter pub get --offline`: got dependencies.
- `flutter analyze`: **No issues found.**
- Tour: 3 passed.
- `start_89_test.dart` with the seven changed screens put back to the old files:
  **0 passed, 16 failed** (8 repairs × English and Nepali). With the repairs: 16 passed.
  (One mock answer and one condition in the Tree tab were added after that proof.)
- The 105 test files that name a changed screen or open the whole app, plus the guard
  tests: 2342 passed, 4 skipped, **1 failed**: `help_screen_test.dart` "every quoted
  button or label name exists verbatim in lib/", from the stale Help words above.
- After that repair and the last Tree tab change: `start_89`, help, theme guard and
  every test of the Tree/Home screen (48 files): **985 passed, 1 skipped, 0 failed.**
  The other files of the 105 were not run again.
- The full suite was not run.

## Not checked

- No real phone, no real keyboard, no TalkBack, no real server.
- The tour's Home and tree after Sita's approval use the sample family of the picture
  tests, so the names there are not hers. A grey square in place of the logo in some
  pictures is the test renderer.
- Phone OTP sign-up, QR scanning, camera and photos.
- Only 320×640. No tablet or wide layout.
