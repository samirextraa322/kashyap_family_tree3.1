# DESIGN-96: slim icons, plain taking-away actions, folded search, plain Share

Follows the proposals of DESIGN-95 (1–4). Proposal 6 (the write button on an
empty Community feed) was left as it is, as asked. Pictures are 412×915 at 1.0
text unless said; everyone in them is made up.

Sheets: `~/.cache/kft-jest-cache/design96/sheets/`
(`icons.png` old beside new at 24 and ×4; `1-`, `1b-` icons on pages;
`2-`, `2b-` red; `3-search.png`; `5-share.png`).

## Findings and repairs

| # | Picture | What was measured | How often | Result |
|---|---|---|---|---|
| 1 | Profile, Settings, My requests, waiting, invite, My family, tree menu, book, chat, event, person, comments, privacy | Material icons of another weight beside the app's 1.7-stroke icons | daily | Repaired: 18 glyphs in `widgets/look/app_icon.dart`, same 24 box, stroke, round joins, tint |
| 2 | My family, person page, branch page, privacy | Up to four red words beside one red button | sometimes | Repaired: taking away, leaving and the lesser actions are written in the text colour; each still asks first |
| 3 | Home search | Header kept; five results in view | sometimes | Repaired: header folds while searching, seven and a half in view; follows the search, not the keyboard; Back or × brings it again |
| 5 | Home, Family news | "Share" a pink pill, other section actions plain words | daily | Repaired in both Homes |
| 6 | Notification settings | Filled-looking battery icon | rare | Repaired: slim battery glyph |
| 7 | Branch page | "Step down" red under a red button | rare | Repaired: text colour |
| 8 | Who can see my details | "Ask to change it" ×3 and "Delete my account" red beside a red Save | sometimes | Repaired: text colour |
| 9 | Family book | "Change", "Next page", "Enlarge page" red beside a red Save | sometimes | Repaired: text colour |
| 10 | Join request | Red button and a red "No, not our family" | rare | Left: a refusal that ends access; proposed |
| 11 | Home search on a family with several families | Found names had no side margin and could not scroll | while searching | Repaired with 3 (`home_dashboard.dart`); not pictured |

Also: back on Home now closes the search first instead of leaving the app.

## Proposals

1. Draw the rest of the Material icons the same way (chat's message menu, voice
   and call controls, article and photo placeholders, tree list button).
2. Decide how a refusal ("No, not our family", "Reject") should look everywhere.
3. Make the quiet action colour a theme setting, so that red is asked for where
   wanted instead of turned off page by page.

## What was run

- `flutter analyze`: no issues.
- `test/design_96_test.dart`: 9 checks, all pass. With `lib` taken back to
  c86492fa 8 fail; the ninth (large words fit the folded search) is a guard and
  passes on both.
- 151 test files that name a changed page or widget, with `theme_guard` and
  `help_screen`: 3053 passed, 3 skipped, none failed.
- The second-level tour (`test/design_96_tour_test.dart`) and the Nepali main
  tour at 412×915 and at 320×640 with 2.0 text: no layout error.
- Older checks that looked for the replaced Material icons now look for the new
  glyphs (`chat_photo_67`, `chat_screen`, `first_week_38_pictures`,
  `phone_fixes_40`).
- The whole suite was not run.

## Not checked

- No real phone, TalkBack or device keyboard (the keyboard was a made-up inset).
- The event's guest editor (the made-up viewer is not the organizer).
- The several-families Home's search has no picture and no check of its own.
- Sign-in, the opening animation, the review card and queue, reels, tablet.
