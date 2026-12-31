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

## 31 December 2026: the first step of his hands takes less thought

`heKeepsALongTaskInMind` on Sonnet 5.6, for $0.97: a sum in Calculator, its result into a note, and a page in Safari filled in from both. Two
tasks, five times each, the two variants at the same time on the user's Mac. Times are medians.

| first step at | medium, as it was | low |
|---|---|---|
| done as it should be | 10 of 10 | 10 of 10 |
| with a plan | 10 of 10 | 10 of 10 |
| the first step | 4.3 s | 3.8 s |
| the whole task | 17.5 s | 17.9 s |

**It is low now**, for tasks. A long one is planned all the same, so the doubt below has gone; it is not over any sooner either: half a
second does not show where such a task takes 16 to 21 s. What gets shorter are the short tasks: 0.7 s of the first step, see the next entry. The one of 24
that failed there had not cleared Calculator first and got a question for it, which happens at medium as well: twice in these ten.

**Not measured:** showing the way, which stays at medium, and Gemini.

## 29 December 2026: does he need to think that much?

`RealModelTests` with and without `TISHKA_TEST_LESS_THOUGHT=1`, on the user's Mac, for $0.95 in all. Times are medians.

| | as it is | less thought |
|---|---|---|
| the chat, Haiku 5.5: first word, with thinking off | 0.97 s | 0.85 s |
| the chat: whole reply | 1.31 s | 1.21 s |
| the chat: right tool, 22 sentences five times | 106 of 110 | 97 of 110 |
| the hands, Sonnet 5.6: first step, effort low in place of medium | 2.76 s | 2.07 s |
| the hands: tasks done as they should be | 24 of 24 | 23 of 24 |
| the hands: first steps with a plan | 10 of 24 | 1 of 24 |

**The chat goes on thinking.** A tenth of a second is no price for three times the mistakes: "add a short thank-you note at the end of this
text" was answered five times of five with "I can't see the text".

**The first step of the hands stayed at medium that day** (the entry above says how it went on). 0.7 s is worth having, but the plan nearly goes, and the four tasks of the test are
short: two sums and two pages to fill in. Whether a long one still ends well without a plan was not known. The one that failed asked a question
that nobody needed, and got a no. The two tasks that show the way are left out: they failed in both, because the test looked for the gear 32 pt beside where its
picture has it. That is put right.

The two variants of the chat ran in turns and not side by side, those of the hands (but for the first round) at the same time.

**What it showed besides.** His hands spoke of themselves as "she" in 7 of 12 Russian answers, and once answered in Bulgarian. Now that their
last word is the answer, their rules say who he is. After that: seven of seven in Russian and none as "she".

## 29 December 2026: fewer requests to the model

From the user's own log, 24 to 29 December (macOS 27.3, Claude; many builds, much of it chess, so read it as a rough picture):

| | median | n |
|---|---|---|
| the model, one step of his hands | 3.3 s | 42 |
| reading the screen | 41 ms | 17 |
| the picture | 33 ms | 17 |
| the chat, first round | 2.2 s | 15 |
| the chat, second round | 1.5 s | 11 |

**Another language would not help.** What the app itself does is some 75 ms of a step of 3 s, and most of that is macOS answering.
A new connection to the API costs about 30 ms, so opening one ahead is not worth it either. What is left is to ask less often.

**The second round of the chat.** All eight tasks that went through the chat and ended well were told once more by its model, for
1.2 to 2.6 s each, 1.5 in the middle. The rule against that wanted the task word for word as the user had said it, and it never applied. Why is not
in the log; most likely the model puts the task into its own words. Now what his hands say last is the answer in that case as well, unless the user asked a question or spoke of what only the chat
knows. How many of the eight were such, the log does not tell, so up to 1.5 s is saved, and not each time. From now on it says why.

**A picture after a wait.** All six steps that did nothing but ask for a picture came right after a wait. The three whose time is in the
log took the model 1.0, 1.3 and 2.4 s. Now the picture comes along. The price is its tokens where the list would have done.

**The pause at the end of a step** (0.25 s) is left out where he has only looked or planned, or has waited since. After the pointer has moved it stays: a menu may come up.

**None of this is measured afterwards**, and the quality of the answers was not checked with a real model. The log now has a line for
each request to Claude: when it began to answer, when its first word came after the thinking, when it ended, and the tokens.

## 28 December 2026: a wait ends when the screen has settled

From the user's own log, two tasks by voice in Russian (macOS 27.3, Claude), in seconds:

| | 16:13 | 16:14 |
|---|---|---|
| from the text to the start of his hands | about 3 | about 1 |
| the model, all steps | 2.3 + 1.0 + 4.5 + the last | 4.3 + 1.5 + the last |
| waits that the model asked for | about 3 | about 3 and 4 |
| one action that took 2 to 3 s by itself | the first press | Return after 66 characters |
| the whole task | 24.1 | 18.3 |

**The wait.** The tool said "wait for the screen to settle" and slept for as long as the model had guessed. Now that is the most
(up to 5 s): he goes on once the screen has changed since his last action and kept still for 0.8 s. After a Return, a link or an `open`
only another title counts, or the closing suggestions of an address would pass for the page. Not measured on a real page yet.

**The first question, asked early, was dropped 12 times of 12**, in six sentences. Nine sentences in Russian by a synthetic voice, read by the
same recogniser in real time: the last word comes up to 0.6 s after it was said, so after 0.3 s of quiet he sometimes asked with a sentence
that had no end. Now no other word may have come for 0.2 s. In a simulation over those nine that takes 11 questions
in place of 12, about 0.1 s later each, and all nine are of use, but so they were before: why the *second* question was dropped as well is **not explained**. The log now
says why, in numbers and never in words.

**The way through the chat.** "Open YouTube in Chrome and find …", "pause the video" and the like go straight to his hands, and so does whatever names the
game of chess and asks for a move ("Реши задачу в шахматах").

**What the log says now:** how long each wait took and whether the screen had settled, when it was known that a sentence is no command, how long each round of the chat took, when his hands got it, how
long the fast model took to check an action, and when the first action was really done. The line before, "first action within", counted
the whole first reply with its waits: do not compare with it.

## 28 December 2026: he asks before you have finished

His own share of what Skydive does: not a live model, but the first question goes out while the sentence is still being ended.
Until now four waits stood in a row: a second of quiet, the text, a look, the model. Now after 0.3 s of quiet he looks and asks,
and when the sentence is over the answer is on its way. If it goes on, or the screen has changed, the answer is dropped.

**What it can save: worked out, not measured.** The rest of the pause is 0.7 s, the text took 0.06 s (one line of the owner's log), and
the picture is not taken a second time. So **about 0.8 s, once a task**: of the 2.8 s that the model took in the middle, some 2 s are
left to wait for. Every later step is as slow as before. Less is saved if the recogniser shows the last word late, nothing if
its final text has other words than the last one before it, or if something on the screen changes by itself. How often that is, only
use will tell: the log says `early question asked`, then `used` or `dropped` and why.

**A fault found in review, before anybody had it.** The numbers of the elements are those of the last look, and an early look that was
dropped could end after the task's own: he would have pressed another button than the model meant. Now every look waits for the
one before it, dropped or not (`aDroppedLookIsOverBeforeTheNextBegins`).

**What it costs.** Each dropped question is paid for, two at most in a sentence.

**What the log says now**, for the two questions that were left open below: the tools of each step by name, for the steps that did
"1 actions 0 ms"; and once a task `first action done … ms into the task`.

**Not changed, because nothing here can tell whether it would do harm:** the wording that has him write a plan first, the effort of the
first step, and the model. Claude's Haiku 5.5 costs a twentieth of Sonnet 5.6 and may well be quicker; whether it hits what it means
to click is for `RealModelTests` to say, which now takes Claude's models too. It costs money and has not been run for that.

## 28 December 2026: why Skydive answers at once

Read, not measured. **Said by OpenAI** ([Meet Skydive](https://openai.com/index/meet-skydive/)): the model is GPT-6.1 Terra. Its
answer to something new on the screen comes 17 times sooner than *the same model* gives it in ChatGPT's older computer use,
26 times on Fastest. So it is not a cleverer model; what differs is the way it is fed and served:

1. **No request per step.** The screen goes to it as live video, also while it acts. The older way takes a screenshot, sends it,
   waits, acts and takes another.
2. **No end of the sentence to wait for.** The voice goes in as audio tokens, with no text in between, and it often starts on
   the first step while the rest is still being said.
3. **Serving made for it.** "We optimized our inference stack to stream real-time audio and images." On what, they do not say.
4. **Safety inside the loop.** A quick probe looks at everything, and a slower model only at what the probe has flagged.

| a click at a square that has just appeared | average | in 60 s |
|---|---|---|
| ChatGPT's older computer use, Fast | 4,656 ms | 12 |
| Skydive, Default | 276 ms | 210 |
| Skydive, Fastest | 178 ms | 322 |

The table is OpenAI's launch video as [AI Wiki](https://aiwiki.ai/wiki/skydive/raw) copied it; the quotients are the 17 and the 26. Nobody
else has measured it.

**Seen by others.** [Ayautomate](https://www.ayautomate.com/blog/openai-skydive) looked into the app: ScreenCaptureKit, LiveKit's WebRTC, H.264 and
Opus, commands coming back over a data channel, clicks made with Quartz, HID and Accessibility. These are words found in the
program, not traffic. So its hands are the ones he has too. [MacStories](https://www.macstories.net/stories/openais-skydive-redefines-computer-use-again/) saw it press Compose
before the sentence was over, at OpenAI's own demonstration.

**Not said anywhere**: pictures a second, their size, what Fastest changes, the hardware, whether it reads the Accessibility list.

**It is another number than his clicks a minute.** Skydive's 300 are *see, decide, click*. His 350 to 490 are clicks known
beforehand, or a script's that answers in 15 ms. The README now says so. His hands are fast enough; seeing and deciding is where he is behind.

**What a step of his takes with a real model**: one task on the owner's M5 Pro, seven steps, so no more than a hint.

| | middle | from, to |
|---|---|---|
| before the request ("looked") | 3.1 s | 0.09, 10.2 |
| the model | 2.8 s | 1.5, 4.0 |

"Looked" was a surprise: on GitHub's Macs it is 7 to 30 ms after the first step. But it added up different things: waiting until
the user's hands have been still for a second, waiting for an app that wakes or is busy, reading the list, and the picture.
Which of them it was cannot be told any more. The log now has them apart: `waited`, `read`, `picture`.

**What follows for him**, the likeliest gain first:

- See where those three seconds go. It is all on the Mac and costs nothing. Needs a few real tasks with the new log.
- Measure from the last word to the first action. Nothing did then. In a row stand there: half a second to a second of quiet, the
  chat's model, a look, the strong model. A plain command needs neither model.
- Look while the user is still talking. Costs no tokens.
- Ask the model in the pause already, and drop the answer if the sentence goes on. Costs tokens: the owner's decision. (Done, above.)

**What does not help now.** Doing each action as it arrives from the model: a real step had one action, rarely two, and a call counts only
once the reply has ended well. Claude's [fast mode](https://platform.claude.com/docs/en/build-with-claude/fast-mode): it writes faster but does not start sooner, and it
is not there for Sonnet, his default. GPT-Live 1.2 takes [live video](https://developers.openai.com/api/docs/guides/voice-webrtc?api=live), but only talks by itself: a second model
[does the work](https://developers.openai.com/api/docs/guides/live-delegation), small text may be misread, and it is WebRTC, which nothing in Apple's frameworks for apps offers. Skydive's own model
is not in the API as far as its changelog says.

## 28 December 2026: before and after on one Mac

Run 52297116993, `xcode-27`, in turns: before, after, before, after. A minute:

| | before | after | in the middle |
|---|---|---|---|
| twelve commands in one sentence | 443 to 456 (six) | 679 to 791 (five) | 449 → 713 |
| a model's twelve presses in one reply | 413 to 456 (four) | 598 to 739 (four) | 421 → 693 |
| a model's twelve clicks at a place in one reply | 322 to 411 (four) | 483 to 609 (four) | 379 → 563 |
| a press a reply, the model answering at once | 137, 137 | 132, 157 | the same |

**And one failure.** In the last turn a sentence of twelve stopped before "White", with the question "Click something without a
name in Counter?": he had read the button without its name. That run is left out above. He asked and pressed nothing wrong.
It was tried on the same kind of Mac (run 52300633925): 1200 presses with the shorter wait and 1200 without, none missing,
none without its name, in 202 s and 286 s; the small programs made 2701 more. So nothing says that the shorter wait brought it,
and nothing rules it out. What can be done is done: a name that the list had and a press does not find is asked for again, for
a tenth of a second at most, before the user is.

On an M5 Pro with macOS 27.3 it does not happen: his own reader found, read and pressed 1819 buttons in 40 s, all arrived and
none was without its name; the small programs pressed 15,900 more with limits from 5 ms to 1 s, 3,366 of them on a busy
Mac. Nor does the system ever fail to say whose process it is (680,000 questions), which would hide a name as well.

**The limit of a press**, the small programs on that Mac: 1 s → 110 ms, 50 → 102, 15 → 38, 5 → 27, 1 → 5 (medians). It comes
back late there, and in the app later still (53). No press was lost with any of them, and none was read too early. A limit of
5 ms or 1 would be faster yet, by 10 ms a press on an M5 Pro. He keeps 15: a refusal has to get back in that time.

## 28 December 2026: the final code

Run 52309912758, `xcode-27`. Pressing by name, on pages in Safari and Chrome and in apps that hang: all as it should be. A minute:
a sentence of twelve 818, 841 and 431; a model's presses in one reply 721 and 644; its clicks at a place 614 and 485; a press a
reply 161. The 431 has two gaps of 0.3 s in it (before "Gold" and "Brown") and was slower all along; the Mac reported a processor at its limit
moments later, which may be why and is not shown to be. The README says 430 to 840, that one included.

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

- **A button read without its name**: seen once, never again, cause unknown.
- **The step of a model**: 400 ms from press to press with a model that needs 15. 250 of them are the fixed wait before the
  next look (`HandsPauses.settle`). To look sooner may show the model a screen that is not finished, and one wrong step
  costs more than many of these waits save.
