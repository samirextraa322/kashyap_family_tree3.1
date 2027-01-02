# DESIGN-110: one hand for the last mixed places

Follows the three proposals of DESIGN-96. No words, server or packages changed.
Pictures: `~/.cache/kft-jest-cache/design110/` (`before`, `after`, `*-large`,
`after-new`; old beside new in `sheets/`). Everyone in them is made up.

## Icons

403 uses of Material `Icons.*` in `screens/` and `widgets/` (407 in `lib`, four in
the developer preview) are now 0. 50 glyphs were added (105 in all) to
`widgets/look/app_icon.dart` (the same 24 box, 1.7 stroke). One meaning has one
drawing: waiting is the hourglass, a time of day the clock; "done" and "chosen"
the ringed tick; every calendar is the app's own. Spoken names, tooltips and
touch areas are as before.

Still drawn by Material, because the widget draws it: the arrow of a drop-down
and of "English too" (`ExpansionTile`), ticks of check boxes, radio lists,
switches and chips, the cross on a chosen-person chip, date and time pickers,
and the phone's text selection menu.

## Quiet words by default

`textButtonTheme` is now the text colour. Red is asked for with
`context.redWords` (about 195 places, which were red before). Cancel, Close,
Back, Not now, Later, Keep, Remove and other ways out ask for nothing, so they
turned from red to the text colour. The page-by-page `colors.text` overrides are
gone. Date and time pickers keep a red "OK".

## One look for "no"

`context.refusal`: an outline, the text colour, no fill. Used on: throw away /
keep writing; leave editing; Keep it (invitation, family code, roots, outgoing
post, cancel event); join invitation "This is not me"; join reply Yes/No; review
card "No"; second yes "No, this is someone else"; two records "Different people";
"No, somebody else" (find yourself, close family); "Not me, search again";
relative link "Not right" and "Decline" (and their questions); admin join
"Decline"; calendar leap-day "Reject"; community "Reject", "Hide post", "Remove
comment"; reported thing remove; QR "does not match" / "wrong, undo"; voice
message "Delete"; call "Decline"; waiting pages "No" / "Keep waiting".

"No, not our family" is in the text colour, no longer red.
Taking something away asks its last question with the filled red button (leave a
family, sign out, withdraw a claim, remove a post or photo, take back a request).
The order of buttons is unchanged everywhere.

Left as equal pairs on purpose: connecting two families (`ConnectEqualButtons`,
Approve early / Object), where tests ask for equal weight and neither answer
should be pushed.

## Not checked

No real phone or TalkBack. Calls, most dialogs and the chat message menu have no
before/after picture.
