# ELDER-62 — Nepali Elder Walkthrough (360×640, 1.6× & 2.0× Text, TalkBack)

Persona: 68-year-old relative in Nepal on a small phone (360×640), Android text scale at 1.6× and 2.0×, weak eyes, TalkBack spoken reader, slow hands, slow network, Nepali only.

Pictures generated with `apps/mobile/test/elder_62_walk_test.dart` into `~/.cache/kft-jest-cache/elder62/before/` (before) and `~/.cache/kft-jest-cache/elder62/after/` (after), plus TalkBack semantics tree dumps (`semantics.txt`). Checked `DESIGN-61.md`, `NIGHT-REVIEW-61.md`, `SECOND-WEEK-60.md`, and `FIRST-MINUTES-59.md` first so known items are not repeated.

## Findings table

| # | Step | Picture(s) | What goes wrong for this person | Severity | Fixed? |
|---|---|---|---|---|---|
| 1 | Opening & Sign in | `01a-sign-in_ne_20`, `01a-sign-in_ne_16`, `01b-sign-in-password_ne_20` | Hero image and huge heading push the phone/email box and main action button (`कोड पठाउनुहोस्` / `साइन इन`) completely below the 640 px screen at 2.0× (half cut off at 1.6×). | High | **Yes** (`ELDER-62-01`) |
| 2 | Sign in (password & phone/email) | `01b-sign-in-password_ne_16`, `01a-sign-in_ne_16` (`semantics.txt`) | Password text field has **no TalkBack label** (`label=""`). Phone hint reads `+97798XXXXXXXX` and email hint reads `you@example.com` in English to a Nepali-only user. | High | **Yes** (`ELDER-62-02`) |
| 3 | Enter family code | `02-family-code_ne_16`, `02-family-code_ne_20` | `PageHeader` puts the **Back button on the top-right** at large text instead of top-left, nearly touching `परिवारमा जोडिनुहोस्`. | High | **Yes** (`ELDER-62-03`) |
| 4 | Enter family code | `02-family-code_ne_16`, `02-family-code_ne_20` (`semantics.txt`) | The 8 white code boxes on the warm cream background have only a faint 10% shadow (hard to see with weak eyes) and their height/tap area is **46 px** (< 48 px). | High | **Yes** (`ELDER-62-04`) |
| 5 | Tree | `05a-tree_ne_16`, `05a-tree_ne_20` | `"दाजुभाइ वा दिदीबहिनी थप्नुहोस्"` is cut off to `"दाजुभाइ वा दिदीबहिनी ..."` at 1.6× and loses the entire second line (`"दाजुभाइ वा"`) at 2.0× — hiding what tapping does. | High | **Yes** (`ELDER-62-05`) |
| 6 | Tree | `05a-tree_ne_16`, `05a-tree_ne_20` (`semantics.txt`) | Every tree person card speaks **English names** in Nepali mode and repeats the Nepali name **3 times** (`"हरि अधिकारी, Hari Adhikari, पुस्ता ३, जीवित / हरि अधिकारी / हरि अधिकारी / बुबा"`). | High | **Yes** (`ELDER-62-06`) |
| 7 | Community post | `06a-community_ne_16`, `06a-community_ne_20` (`semantics.txt`) | Like and Comment buttons emit **nested duplicate buttons** in TalkBack (`"मन पर्‍यो, २४"` wrapping bare `"२४"`, `"टिप्पणी, ६"` wrapping bare `"६"`). | High | **Yes** (`ELDER-62-07`) |
| 8 | Settings (language & appearance) | `09-settings_ne_16`, `09-settings_ne_20` (`semantics.txt`) | `RowsCard` merges `"एप"` as header over all controls, and `"भाषा"` + `"रूप"` merge into one `"भाषा / रूप"` node before any choice buttons — TalkBack reads choices with no heading telling which is Language and which is Appearance. | High | **Yes** (`ELDER-62-08`) |
| 9 | Home | `03-home_ne_16`, `03-home_ne_20`, `03b-home-invite_ne_20` | At 2.0× text, the `"Needs your reply"` card puts the avatar on its own row above the name, wasting ~60 px and pushing `"आउने कार्यक्रम"` down behind the floating bottom bar. | Medium–High | **Yes** (`ELDER-62-09`) |
| 10 | Invitation RSVP & Person page | `04-invitation-rsvp_ne_16`, `04-invitation-rsvp_ne_20`, `05b-person-call_ne_16/20` (`semantics.txt`) | On event invitations at 1.6×/2.0× on 360×640, the `जानेछु / सायद / जान सक्दिन` buttons sit completely below the fold under a 192 px photo. On Person detail, the tappable `गोत्र / कश्यप` row emits an unlabeled `[tap]` node in TalkBack. | Medium–High | **Yes** (`ELDER-62-10`) |
| 11 | Tree (`+२ जना` pills) | `05a-tree_ne_16`, `05a-tree_ne_20` (`semantics.txt`) | Zoomed semantics bounds report `+२ जना` pills as ~89×38 / 87×37 px (`< 48 px` scaled on canvas), though unscaled `_groupPill` already sets `minHeight: 48`. | Medium | Noted (canvas zoom scale) |
| 12 | Home reading order | `03-home_ne_16`, `03-home_ne_20` (`semantics.txt`) | TalkBack traverses the scrollable body cards **before** the header logo, date, search, bell, and chat buttons (`Stack` + `CustomScrollView` order). | Medium | Noted (not changed — touches main tab shell layout) |
| 13 | Home floating bottom bar | `03-home_ne_16`, `03-home_ne_20` | Nepali tab labels (`कार्यक्रम`, `वंशवृक्ष`, `समुदाय`, `प्रोफाइल`) sit very close horizontally at 1.6×–2.0× on 360 px width. | Medium | Noted (floating bar contract tested by `floating_bar_test.dart`) |
| 14 | AppBar Nepali matra clearance | `06b-comments_ne_16/20`, `07a-chat-list_ne_16`, `08-notifications_ne_20`, `09-settings_ne_16/20` | With `padding.top == 0` in the headless test harness, Devanagari top matras (`ि`, `ी`, `े`) sit close to `y=0`. On real Android phones a status bar sits above the AppBar. | Low | Noted (needs real-phone visual check) |
| 15 | Notifications | `08-notifications_ne_16`, `08-notifications_ne_20` | Unread state is shown visually by a small red dot + bold title (colour/dot only; TalkBack properly reads `"नयाँ"`). | Low–Medium | Noted |
| 16 | Settings (text size) | `09-settings_ne_16`, `09-settings_ne_20` | No in-app text-size control in Settings (Help directs users to Android phone settings). | Low | Noted (existing product decision) |
| 17 | Tree & Chat FABs | `05a-tree_ne_16`, `07a-chat-list_ne_16` (`semantics.txt`) | Round `+` / compose FABs emit 2–3 nested `[btn]` nodes in TalkBack. | Low–Medium | Noted |
| 18 | Pull-to-refresh semantic button | `04-invitation-rsvp`, `06a-community`, `06b-comments`, `07a-chat-list`, `08-notifications` (`semantics.txt`) | Invisible `48×48` `"पुनः लोड गर्नुहोस्"` button at top-left overlaps the start of the first heading in TalkBack (and duplicates `"टिप्पणी फेरि लोड गर्नुहोस्"` on Comments). | Low–Medium | Noted |
| 19 | Sign-in / Settings language label | `01a-sign-in`, `09-settings` (`semantics.txt`) | `"English"` appears in Latin script in the Nepali app. Intentional so an English-only reader can recognize their language. | None | Expected (no change) |
| 20 | Calling a relative | `05b-person-call_ne_20` | `फोन गर्नुहोस्` button renders clearly (`320×63` px, crisp icon & label) when `contactPhone` is permitted. Default `SnackBar` duration (4 s) on dialer failure is short for slow readers. | Low | Noted |
| 21 | Voice message recording | `07c-chat-voice-rec_ne_16`, `07c-chat-voice-rec_ne_20` | `रेकर्ड हुँदैछ ०:०१`, `हटाउनुहोस्` (`163×79`), and `पठाउनुहोस्` (`163×79`) are large, high-contrast, and cleanly labeled in TalkBack. | None | Good as-is |
| 22 | Home / Person repeated names in TalkBack | `03-home`, `05b-person-call` (`semantics.txt`) | Relative avatar initials/names merge with the row title, reading names twice (`निशा अधिकारी / निशा अधिकारी`, `विष्णु अधिकारी / विष्णु अधिकारी`). | Low | Noted |
| 23 | AD month names in Nepali comments | `06b-comments_ne_16/20` | Shows `२३ डिसेम्बर २०२६` (Gregorian month transliterated in Nepali). Not changed (no invented calendar conversions). | Low | Noted |

## Not looked at
- Real Android device / TalkBack voice playback / slow real network latency / keyboard-open layouts / dark theme in this 360×640 pass (only light theme was pictured for the 10-step walk).
- Live dialer opening (`kashyap/dialer` platform channel) and live microphone recording hardware.
- Multi-family switcher, admin approval screens, and memorial pages (outside this 10-step elder walk).
