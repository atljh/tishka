# How fast he is, and why

A notebook: what was measured, how, what was changed for it, and what turned out to be wrong. A number stands here only
with the place it comes from. The newest entry comes first; what is still open is at the end.

**How it is measured.** `live/run.py speed`, on the branches called `live-…`, runs the built app on GitHub's Macs against a
small AppKit app with twelve buttons, which writes down when each was pressed. A figure is the time between the first and the
last press of a run of twelve, so it leaves out how long the first one takes. A script plays the model and answers in some
15 ms: a real model's thinking is in none of these numbers.

**One run says little about another.** GitHub's Macs differ by a third from run to run: what nobody had touched in between made
623 to 850 a minute in one and 525 to 573 in the next (52290222932 and 52293904956, both `xcode-27`). So two versions are
compared on one and the same Mac, in turns: before, after, before, after (`before and after` in `live.yml` on `live-clicks`).
The two tables of 28 December below are from before that rule, each column from another run.

## 28 December 2026: before and after on one Mac

Run 52297116993, `xcode-27`, in turns: before, after, before, after. A minute:

| | before | after | in the middle |
|---|---|---|---|
| twelve commands in one sentence | 443 to 456 (six) | 679 to 791 (five) | 449 → 713 |
| a model's twelve presses in one reply | 413 to 456 (four) | 598 to 739 (four) | 421 → 693 |
| a model's twelve clicks at a place in one reply | 322 to 411 (four) | 483 to 609 (four) | 379 → 563 |
| a press a reply, the model answering at once | 137, 137 | 132, 157 | the same |

**And one failure.** In the last turn a sentence of twelve stopped before "White", with the question "Click something without a
name in Counter?": he had read the button without its name. That run is left out above. He asked and
pressed nothing wrong, but it is a fault. Whether it came with the shorter wait is being tried: twelve hundred presses with
each version (`endurance`). Until that is known the change is not ready.

On an M5 Pro with macOS 27.3 it does not happen: his own reader found, read and pressed 1819 buttons in 40 s, all arrived and
none was without its name; the small programs pressed 15,900 more with limits from 5 ms to 1 s, 3,366 of them on a busy
Mac. Nor does the system ever fail to say whose process it is (680,000 questions), which would hide a name as well.

**The limit of a press**, the small programs on that Mac: 1 s → 110 ms, 50 → 102, 15 → 38, 5 → 27, 1 → 5 (medians). It comes
back late there, and in the app later still (53). No press was lost with any of them, and none was read too early. A limit of
5 ms or 1 would be faster yet, by 10 ms a press on an M5 Pro. He keeps 15: a refusal has to get back in that time.

## 28 December 2026: where the time of a click goes

Run 52292013265, `xcode-27`, before the change below, with a line in the log at each stage (median of 24 clicks). The lines
and the reading of them (`live/laps.py`) are on the branch `live-clicks` only.

| stage | ms | |
|---|---|---|
| what lies there, before the pointer comes | 12 | |
| whether it is part of a page | 13 | now asked while the pointer rests |
| the pointer rests | 43 | 40 are meant |
| whether it is still the same control | 16 | |
| what lies there | 14 | the same question again: the answer before it is taken now |
| the rules, and the check by the fast model | 12 | a script answers here; a real model takes its time |
| the first two stages again, behind the check | 25 | for nothing, the pointer was there already: gone |
| what lies there, once more behind the check | 14 | stays: what was judged must still be what is there |

The three changes should save some 50 ms of 155. What is judged, and when, is as before. The next run (52293904956) made 361
and 475 clicks a minute, 374 and 309 before that, but its Mac was a slow one: this proves nothing yet.

One question to Accessibility takes 12 to 16 ms there, so how often he looks counts as much as how long he waits.

## 28 December 2026: he no longer waits for a button to stop flashing

Presses and clicks a minute, on `xcode-27` (macOS 27.0.1). Before: run 51959993058 of 26 December. After: run 52290222932.

| | before | after |
|---|---|---|
| twelve commands in one sentence | 439, 462, 476 | 623, 730, 850 |
| a model's twelve presses in one reply | 410, 421 | 525, 616 |
| a model's twelve clicks at a place in one reply | 364, 382 | 388, 389 |
| a press a reply, the model answering at once | 136 | 150 |

On `macos-latest`, the same two runs:

| | before | after |
|---|---|---|
| twelve commands in one sentence | 483, 485, 489 | 758, 828, 869 |
| a model's twelve presses in one reply | 467, 468 | 682, 779 |
| a model's twelve clicks at a place in one reply | 446, 449 | 414, 553 |
| a press a reply, the model answering at once | 138 | 151 |

Every press arrived once and in its order, on both.

**The press.** `AXUIElementPerformAction` on an `NSButton` of another app returns after 101 ms, although the button's action
has run at the start of that. Measured on an M5 Pro with macOS 27.3, two small programs, the time limit of the call varied:

| limit of the call | it returns after (median) | the next question is answered after | presses that arrived |
|---|---|---|---|
| 1 s | 101 ms | 0.5 ms | 12 of 12 |
| 50 ms | 52 ms | 0.1 ms | 60 of 60 |
| 15 ms | 16 ms | 0.1 ms | 60 of 60 |
| 5 ms | 6 ms | 0.3 ms | 60 of 60 |

The next question always saw what the press had done, and where the action itself took 300 ms, it was answered only after
that. So the answer to the next question says as much as the answer to the press, and comes 85 ms sooner. He uses 15 ms.
The price: a refusal that takes an app longer than that passes for a press.

**The click.** The pointer rested for 100 ms before every click, so that he judges what comes up under it. Over a control of
the app's own he now rests for 40 ms and looks whether it is still the same one. Rows, tabs, menus and pages keep the 100 ms:
that is what the pause is for.

## What turned out to be wrong

- *"The app is busy while its button flashes, so 490 a minute is the most there can be."* It is free: only the answer is late.
- *"60 ms less rest make a click 60 ms shorter."* On `xcode-27` it was some 5 to 10 ms, and on `macos-latest` one run of two was slower than before. The entry above says why.
- *A test that presses a button of its own process.* The test process ends without a word and with exit code 0, with the old
  way of pressing as well. A press can only be tried on another app.

## Open

- **A button read without its name**, and after that the limit of a press: see the first entry.
- **The step of a model**: 400 ms from press to press with a model that needs 15. 250 of them are the fixed wait before the
  next look (`HandsPauses.settle`). To look sooner may show the model a screen that is not finished, and one wrong step
  costs more than many of these waits save.
