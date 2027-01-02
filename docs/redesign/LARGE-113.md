# LARGE-113: very large letters

Looked at: 360×740 and 412×915, letters at 1.6 and 2.0, Nepali (light) and
English (dark), with the tour tests and made-up people. Not looked at on a real
phone or with TalkBack.

## Repaired

| Page | What was wrong | How often an elder meets it | Repair |
|---|---|---|---|
| Family tree | names cut ("Adhik…"), words broken inside a letter group ("दिदीबहिन/ी") | daily | card as wide as its words need (104 to 176); a longer word takes smaller letters |
| Family tree | generation labels and "+2 people" stayed tiny | daily | they grow with the rest, with room made for the labels |
| Joining tree | names broken or cut | once, when joining | same rule |
| Every question box (AlertDialog) | words touched the edge at 2.0 | often | one shared `AppDialog` |
| Home and chat search, change a detail, add yourself | the grey hint was cut | often | two or three lines, no gap once typing |
| Choosing a relative by name | the label in the box was cut | sometimes | label above the box |
| Add or fix, invite, profile requests, my requests, memorial, annual reminders | page title ended in "…" | often (add or fix), else rarely | title shrinks to fit (`BarTitle`) |

At normal letter size these change nothing.

## Left

| Page | What is left | Why |
|---|---|---|
| Family tree, 360 wide | fewer people on the first screen, because the cards are wider; the tree can be dragged and pinched | the price of whole words |
| Family tree | "Tap twice to make it bigger" covers cards until the first touch | goes away by itself |
| "Add event", "Write" | lie over the text until scrolled | both already hide on scrolling down and the lists have room at the end |
| Events month view | the button covers some days until scrolled | same |
| Home "My family" row | the last label is cut at the screen edge | it scrolls sideways |
| Chat reply and sending previews | one line only | meant as a preview |
| Event sheet "Close", bottom bar words | smaller than the other words | bottom bar as decided in DESIGN-110 |
| Forms with the keyboard open | the field stays visible; the button may need a scroll | |
| Community "choose a post" list (`SimpleDialog`) | not changed | not seen cut |

Checks: `apps/mobile/test/large_113_test.dart`.
