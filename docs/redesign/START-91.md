# START-91: the proposals from START-89

Same three made-up people and the same 320×640 walk as `START-89.md`.
Tests: `apps/mobile/test/start_91_test.dart`.

## What changed

| Where | Before | Now |
|---|---|---|
| First page, large text (1.5 and up) on a short phone | "New account" was cut off; with the keyboard up the buttons were hidden | The slogan is left out. "Sign in" and "new account" are both on screen, also while typing |
| Create account, large text | "Send code" was half off the page | It is on screen, also while typing. The words about a family code come after the button |
| While typing, large text | The language globe and app name took room | Left out while the keyboard is up; the language row at the foot of the page stays |
| First page, usual text | – | Unchanged: 24 pictures (English and Nepali, light and dark, with and without keyboard) are byte for byte the same |
| Waiting for an admin, Tree tab | "You are in the tree, X" | "You asked to be this person" or "You asked to be added", then "A family admin answers. Meanwhile you can look around." |
| Home while an invitation is awaited | A waiting card, a second "What I asked" row, and in some states the ways to join or start a family | One card with "Check my request". A quiet "No answer? Other ways to join" opens code, my name, add me, QR scan and start my family |
| Tree tab while an invitation is awaited | No way to use a code | A quiet "Use a family code instead" |
| Find yourself | The tree opened at the top | One free place with the account's name is centred and shaded. Nothing is chosen. With none or several, as before |
| Birth date calendar, large text | The feet of "ईस्वी संवत्" were cut | The box is as tall as its words |

Names are compared with spaces tidied and capitals ignored. A name written in Nepali
does not match the same name written in English; then nothing is marked.

The other half-approved pages (Home, Profile, banner) were read, and the app's and
server's code was searched for the same words: nothing else says the person is already
in the tree before an admin's yes.

**Manager's decision:** "start my family" stays hidden while an invitation is awaited. The server would allow it,
but an account holds one family for now, so the relative's later yes could no longer connect it. "Stop waiting" first, then start.

Before that decision: "Start my family" is now reachable (one step deeper) while an invitation is awaited.
It was hidden before on purpose, so the owner may want to confirm this.

## What was run

Through `~/.cache/kft-heavy.sh`, Flutter tests with `--concurrency=1 --timeout=60s`.

- `flutter analyze`: **No issues found.**
- `start_91_test.dart`: 24 passed. With the changed `lib` files put back to the old
  ones: **19 failed, 5 passed** (the usual-text check, the "mark nothing" checks and
  the Nepali calendar check, which could not fail as first written). The calendar
  check was then rewritten and fails on the old file in both languages.
- START-89 tour: 3 passed, after one change: Sita no longer drags the tree to find
  herself.
- 100 test files (every one that names a changed screen or opens the whole app, both
  START tests, help and the guard tests): **1974 passed, 2 skipped, 0 failed.**
- The full suite was not run.

## Not checked

- No real phone, real keyboard, TalkBack or server. The keyboard is a 270 px inset.
- Text sizes between 1.0 and 1.5 keep the old first page.
- The sign-in fit was measured without an invitation banner or a "signed out" note;
  either of those pushes the buttons down.
- The code-entry page (six digits) with large text and keyboard was not changed.
- Push texts were not touched.
