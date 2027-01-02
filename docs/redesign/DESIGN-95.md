# DESIGN-95: the look, at the size most people use

412×915, text 1.0, Nepali light and English dark, a made-up family of 40 with 6
events, 8 posts and 5 chats; and the empty pages of a new family of three.
Pictures: `~/.cache/kft-jest-cache/design95/{before,after}`, side by side in
`…/design95/sheets`, and 320×640 at 2.0 in `…/design95/after-large`. Made by
`apps/mobile/test/design_95_tour_test.dart`.

Not repeated from DESIGN-61: the floating button lying over cards, the Family
book icon's weight, the bell-only header on Profile.

## Findings, most often seen first

| # | Picture | What is wrong, measured | How often | Done |
|---|---|---|---|---|
| 1 | ne-01-home, ne-10-community | Card side margin was 18 on Home, 16 on Community, 20 on Events and under every header | every visit | Repaired: 20 |
| 2 | ne-17-settings beside ne-16-profile | Card corner 24 on tabs, 20 on pages over them | daily | Repaired: theme, 24 |
| 3 | ne-16-profile | "Our roots" has a 44 picture; its words began 20 px right of the other rows' | often | Repaired: `RowsCard` gives icons the same slot |
| 4 | ne-09-person, ne-20-my-family | Row arrows 24 px on some pages, 22 or 20 on others | often | Repaired: one `RowArrow`, 20 |
| 5 | ne-03-home-lower | "Add" was a black (dark: white) pill, unlike "Invite" in the same card | members with a next step | Repaired: same soft button |
| 6 | new-ne-10-community | Two red buttons that both write, on one empty page | new families | Proposed 6 (tried: the four send-and-retry checks of Community need the floating button on an empty feed) |
| 7 | new-ne-04-events | "No family dates coming up" and nothing about what to do | new families | Repaired: a second line invites |
| 8 | ne-07-event-new | "Close" and a heavy cross in red, beside the red choice and red Save | each new event | Repaired: muted, slim cross |
| 9 | ne-20-my-family | Four bare rows; the same kind of rows are in cards on Profile, Settings, My requests | sometimes | Repaired: `RowsCard` and `LinkRow` |
| 10 | ne-22-articles | Magnifier on the right; chats and people search have it on the left | sometimes | Repaired: left |
| 11 | ne-16-profile, ne-17-settings, ne-21-my-requests | Family book, devices, blocked, password, download use heavier Material icons beside the app's slim ones | often | Proposed 1 |
| 12 | ne-24-family, ne-09b-person-lower | Up to four red things on one page (filled button and red text actions; `textButtonTheme` is red) | sometimes | Proposed 2 |
| 13 | ne-19-search | Searching keeps the big date header; only five results show | sometimes | Proposed 3 |
| 14 | ne-02-home-scrolled | "Share" is a pink pill; other section titles have plain word actions | daily | Proposed 4 |
| 15 | ne-07-event-new | In Nepali the sixth kind of event, "अन्य", sits alone on a second line | each new event | Proposed 5 |
| 16 | ne-18-notices, ne-04-events | Day headings 15 px on Notices, 17 px on Events | daily | Repaired: 17 |
| 17 | ne-15-chat | Conversation title starts at 60 px, other pushed pages' at 76 (`titleSpacing: 4`, room for the face) | daily | Left |

## Proposals

1. Draw the five missing icons in `AppIcon`, so Profile, Settings and My requests have one line weight.
2. Make the leaving and removing text actions on My family and Person neutral, keeping red for the one main action.
3. While searching from Home, fold the header to one line so more names show.
4. Give Home's "Share" the same plain style as "See all" and "View tree", or move it into the news list.
5. Let the event kinds scroll on one line, like Community's filters.
6. On an empty Community feed show one write button (the floating one, or the one under the words), because two red buttons compete.

## What was run

- `flutter analyze`: no issues.
- `test/design_95_test.dart`: 10 checks, all pass; with `lib` taken back to b552daaa all 10 fail.
- The tour at 412×915 and at 320×640 with 2.0 text: 4 walks each, no layout error.
- Whole suite once: 5012 passed, 25 skipped, 14 failed. 13 were Community send
  and audience checks broken by the tried repair 6, since taken out; 1 was the
  Notices heading check, caught while the files were being changed. Then run
  again and all passed: `design_95`, `community_screen`, `family_feed`,
  `phone_fixes_26`, `ux1_family_app`, `theme_guard`, `help_screen` (112), and
  `design_95`, `notification_inbox_navigation`, `notification_chat`,
  `theme_guard` (34). The whole suite was not run a second time.

## Not checked

- No real phone, no TalkBack, no device keyboard.
- The tour's made-up server does not answer the elder question, newly joined
  relatives, event photos or the post audience, so those parts are not pictured.
- The tree zoomed out: the picture equals the first one (no zoom button was found).
- Sign-in, the opening animation, the review queue, reels, sideways and tablet.
