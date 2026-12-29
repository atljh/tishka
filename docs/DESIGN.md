# Tishka: design

Tishka (Тишка, "the quiet one") is a light in the Mac's notch that watches your AI coding agents. He stays out of the
way while they work, tells you when one finishes, and grows into a card only when one of them needs you. He can also
chat and take dictation.

This document says what the parts are, the rules they follow, and why. Where it and the code disagree, one of them has
a bug: say so.

It is a from-scratch native take on [Bob the Notchling](https://github.com/Souravdey777/notchling) (MIT), "the
reference" below: the same idea, none of its code, and three goals of its own.

| Goal | Budget | Reference (measured on the same Mac) |
|---|---|---|
| Quiet | well under 1 % of a core for himself, whatever the sessions do: nothing polls where an event exists, nothing is drawn while nothing changes, and at rest he only breathes, a few seconds in every twelve | about 15 % of a core, six processes |
| Light | under 60 MB of memory, under 10 MB on disk, one process, zero dependencies | about 265 MB, 258 MB runtime |
| Beautiful | one black shape that grows out of the notch; system fonts and colours; motion with a reason | a web page in a transparent window |

Cross-platform comes second: macOS and its notch first, but everything that is not a system call is written so it
builds on Linux and Windows.

## 1. Shape of the code

One Swift package, no third-party code, three targets on the Mac and four on Windows.

| Target | What | Builds on |
|---|---|---|
| `TishkaCore` | Every rule and every decision: events, the island's logic, hooks, the hook server, the mascot as vector data, model clients, the pure halves of voice, hands and ambient. Foundation only. | macOS, Linux, Windows |
| `TishkaKit` | The Mac: the island's window and views, menu bar, permissions, microphone, speech, Accessibility, calendar, processes. | macOS |
| `TishkaWin` | Windows: the island's window, the icon beside the clock, the way back to a session's window. See "Windows" below. | Windows |
| `tishka` | The binary. With a command it is a CLI (`tishka install`, `tishka status`…); without one it is the app. | everywhere (CLI), macOS (app) |
| `TishkaApp` | The app on Windows, where a program with commands and one without a console have to be two. | Windows |

Rules for `TishkaCore` (the Linux and Windows CI jobs enforce them):

- `import Foundation` only, plus `Observation`, and `FoundationNetworking` / `FoundationXML` behind `#if canImport`.
  What CoreGraphics adds to `CGPoint` and `CGRect` (`==`, `.zero`, `contains`…) needs
  `#if canImport(CoreGraphics) import CoreGraphics #endif` in that file on Apple platforms; a point and its `x` do not.
- No `URLSession.bytes(for:)` (not on Linux): stream with a `URLSessionDataDelegate`.
- No `os` module, no `OSAllocatedUnfairLock` (use `NSLock`), no AppKit, no SwiftUI. `Process` belongs in Kit; the one
  exception is `Sources/TishkaCore/CLI`, which asks `claude --version` on every platform.
- A feature that needs the system gets it through a closure or a small protocol declared in Core and implemented
  in Kit. Tests pass fakes.

Rules for everything:

- Functional core, imperative shell. Logic is a pure function or a clock-injected class; it is tested without a
  screen, a microphone or a network.
- The main actor owns all state the UI reads. Never block it: Accessibility calls, file scans, process scans and
  network run elsewhere and hop back with a value.
- Nothing polls when an event exists. Nothing draws when nothing moves. A timer exists only while something is
  actually pending, and wall-clock deadlines (`Date`) are re-checked on wake from sleep.
- Every user-facing string is `tr("English", "Русский")`, written where it is used. Tishka is "he".
- `Log` writes nowhere until the app calls `Log.open()`: tests and one-off commands leave nothing in the user's home.
- Text that came from outside (prompts, titles, commands, song names) is drawn verbatim, never as Markdown, and is
  redacted and truncated before it reaches the island. Truncate by `Character`.
- Tests use Swift Testing (`import Testing`); XCTest is not available with the Command Line Tools.
- TCC: an unbundled binary that touches the microphone, speech, camera, calendar or Apple events without the usage
  string in an `Info.plist` is killed by the system. Check `Bundle.main.object(forInfoDictionaryKey:)` for the key
  first, and report "needs the app bundle" instead of crashing.

### Where things live

| Directory | Contents |
|---|---|
| `Sources/TishkaCore/Base` | App names, paths, log, localisation, order-preserving JSON, the vector canvas (paths, gradients, blur, additive blending). |
| `Sources/TishkaCore/Island` | The island's inputs (`IslandEvent`), its output (`IslandSnapshot`), and the rules between them (`Island`, `Logic/`). |
| `Sources/TishkaCore/Draw` | The island laid out and painted without a Mac: for the shells that have no SwiftUI. |
| `Sources/TishkaCore/Settings` | `Settings` and the store that keeps them in one file. |
| `Sources/TishkaCore/Mascot` | His looks. `Mascot.swift`, `Look.swift` and `Motion.swift` say what a look has to give; each form lives in a directory of its own (`Whirl/`, `Aurora/`…). |
| `Sources/TishkaCore/Hooks`, `Server`, `CLI` | A hook's payload to events, the socket they arrive on, the installer, the command line. |
| `Sources/TishkaCore/Menu`, `Sources/TishkaKit/Shell` | The menu as data; the status item, permissions, hot keys, bringing apps forward, the login item. |
| `Sources/{TishkaCore,TishkaKit}/Ambient` | Claude Code's session list, other agents' processes, nudges, meetings, music, the focus timer, keeping awake, the microphone switch. |
| `Sources/{TishkaCore,TishkaKit}/Brain` | Keys, model providers, the choice between them, the chat. |
| `Sources/{TishkaCore,TishkaKit}/Voice` | When a phrase has ended, the hands-free loop, dictation; capture, speech, pasting. |
| `Sources/{TishkaCore,TishkaKit}/Hands` | Using the Mac: instant commands, the task loop, what must be asked first; the screen, Accessibility, input. |
| `Sources/TishkaKit/Island`, `Mascot` | The window, the views, the painter that draws the vector canvas. |
| `Sources/TishkaKit/App`, `Sources/tishka` | Everything put together. |
| `Tests/TishkaCoreTests`, `Tests/TishkaKitTests` | Tests, in the same directories. |

### How it flows

```
Claude Code hook ──curl──▶ ~/.tishka/hook.sock ──▶ EventServer ──▶ HookMapper ─┐
Claude Code's own list ──▶ ClaudeWatch ────────────────────────────────────────┤
other agents' processes ──▶ AgentScanner ──────────────────────────────────────┤  IslandEvent
battery, calendar, music ──▶ Ambient ──────────────── cards, nudges ───────────┤
Hands (computer use) ──────────────────────────────── work, confirm ───────────┤
Brain (chat), Voice ───────────────────────────────── chat, level ─────────────▼
                                                                    Island (logic, main actor)
                                                                           │ IslandSnapshot (a value)
                                                                           ▼
                                                     IslandView draws it, sends IslandAction back
```

`Island` is the only place that decides what is visible. Features never talk to views; views never decide.

A feature gets the island (or a closure to post events to) and the settings, and offers a handful of methods.
`Sources/TishkaKit/App/Tishka.swift` makes them all and connects them; reading it is the quickest way in.

### Windows **[ours]**

The first other shell has the island and Claude Code's hooks, and nothing else: no chat, voice, hands, meetings or music, no
list of the sessions (`claude agents`) and no scan for other agents. What is not there is not in his menu
(`buildWindowsMenu`). The rules of the island, the hooks and the looks are the Mac's own code.

- **The picture.** `IslandPicture` lays a snapshot out, `IslandPainter` paints it into pixels, `Raster` fills the paths:
  all in Core, so a test on the Mac can look at it (`TISHKA_PORTABLE=<dir> swift test --filter PortableIsland`). The shell
  brings the letters (`IslandLetters`; GDI, in Segoe UI) and puts the pixels into a layered window, which is as big as
  the shape, never takes the keyboard, and lets a click beside the shape through.
- **Where.** The middle of the top edge of the primary display, below the taskbar if that is up there. It hangs from the
  edge at rest as well: there is no notch and no menu bar.
- **Time.** One timer for the island's next deadline and one for the picture: 60 a second while something moves, one shot
  when he only waits to breathe, none while he is hidden. The main thread waits for Windows' messages, so other threads
  hand it work through `Mailbox`, never through `DispatchQueue.main`.
- **Two programs.** `tishka.exe` has the commands and is what a hook starts; `TishkaApp.exe` is the app. They lie side by
  side, with the parts of Swift they need (`scripts/build-windows.ps1`).

## 2. The island's rules

This section is the specification of `Island`. **[ours]** marks a deliberate difference from the reference.

### Sessions

A session record: agent, project, its own name (what Claude Code calls it; the last one wins), title (until it has a
name; the first one wins), activity (last line), state (`working`, `waiting`,
`done`, `failed`, `idle`), `turnSince`, `last`, badge, question text, unseen, app. At most 16; the oldest that is
not waiting is dropped first. `SessionID.hands` is Tishka's own; `SessionID.ambient` (and a nil session) never
gets a record.

`post(event)`:

1. No session, or ambient: `text` becomes a message in the status line, `mood` (a dance) goes to the mood. Done.
2. A coding session while `showSessions` is off: ignored entirely.
3. Otherwise update the record, then the mood, the question list and the chimes:
   - `newTurn`: state working, `turnSince = now` **[ours: "Working · 3m" counts from the prompt, not from the session's first event]**, seen.
   - mood `working` or `listening`: state working. If the session was waiting and the event does not say
     `keepsWaiting`, its question is answered: remove it from the questions.
   - mood `needsYou`: state waiting; the question is `text` (with `confirm` / `setup` for hands). Without a text it
     says "Waiting for you", and never replaces what a session already asks; any other text is a new question.
   - mood `done`: state done, unseen (hands: seen).
   - mood `failed` with `turnEnded`: state failed, unseen. Without it **[ours]**: only the activity changes; no
     failed mood, no chime, the session is still working.
   - `interrupted`: state idle, seen, question removed, no chime.
   - `sessionEnded`: remove the record, unless it is unseen or has a badge (then it stays until seen, dismissed or expired).
   - badge and `merged`: as the reference (a failure badge clears when tests or a build pass; a PR badge clears
     when that PR merges). A new badge marks the session unseen.
   - a bare event (session only) still counts as "it moved on" for a waiting session.
4. Every accepted event sets `stirredAt = now`.

Expiry, from `last`: unseen 24 h; done, failed or idle 10 min; otherwise 30 min. A working session that has been
silent for 30 min no longer counts as working (mood, tiles, summary, keeping awake); if it speaks again, the
same turn goes on with its clock. A session without a project gets no tile (except hands) but can still ask a question.

### Questions

**[ours]** Questions queue: every waiting session keeps its own, none is forgotten, and each has a card and three
reminders to itself. `snapshot.question` is hands' confirm or checklist; else the one whose card is up; else the one
that has waited longest among those whose card has yet to come up. One that has had its reminders makes way for the
next, and one the user has opened goes last. `waitingCount` counts them all.

- A new question opens the card for 12 s (longer while the pointer is on the island), plays the `needsYou` chime
  and sets the mood. Then **[ours]** the card folds: the bar keeps a yellow line "Needs you · api" and the mascot
  keeps asking. The reference holds the big card open for as long as it takes.
- Reminders: every 30 s, three times: the chime again and the card open for 6 s.
- Allow is only for text that is shown whole. A confirm longer than 500 code points is shown as a notice, without
  buttons or keys, and no answer is a no. A long one is written smaller, and its buttons stay in sight.
- A hands confirm stays open until answered or its `deadline` passes; the snapshot carries when it was asked too, so
  the countdown bar is right however late the card shows. `answer(true/false)` calls `effects.answerConfirm(id,
  approved)` once and marks it answered; hands owns the timeout. When hands end (`done`, `failed`, or stopped) a
  confirm or checklist still pending goes with them. Two confirms in a row re-arm: `holdConfirmKeys(false)` between.
  `effects.holdConfirmKeys(true)` while a confirm is unanswered, `false` after. **[ours]** The global keys are
  ⌘↩ and ⌘⎋ and are armed 0.6 s after the card appears, so a key already on its way down cannot approve anything. They
  are held only while the island is on screen: nobody says yes to what they are not shown.
- `openQuestion`: `effects.focusSession(session, app)` (or `openPermissions` for setup); the session counts as
  seen and its card folds.
- The tile of a waiting session has no ×; a question goes away when it is answered, when its session ends, or
  **[ours]** when its tile is dismissed after the session has been silent for 30 min.

### Mood

One-shots and the queue are the reference's: minimum show 1.2 s, at most 2 queued; priority idle and
sleep 0, listening and working 1, done and dance 2, failed 3, needsYou 4; done lasts 2.6 s, failed 2.8 s, dance 8 s.

**[ours]** The mood underneath comes from state, not from the last event:

- `needsYou` while anything waits;
- `listening` while a voice question or dictation is being recorded;
- `working` while any shown session is working, hands work, or the chat is replying;
- `sleep` after 300 s without any event while otherwise idle (the line says "zzz" after 3.5 s);
- else `idle`.

The mood says what he is doing; how much he moves is the mascot's business (`stirredAt`): he works visibly for a
while after each event and holds a still pose in between, so a session that works for an hour costs nothing.

### Status line

One line beside the notch. Highest first:

1. `dictating`: "Dictating 0:07" (ticks once a second, the only periodic update the island has). **[ours]** What has been
   read of it so far hangs under the bar (`dictation`) until it ends.
2. `message`: 4 s each. **[ours]** Messages queue (at most 3, the oldest dropped) instead of overwriting each
   other, are not lost while he sleeps or while a session waits, and never show under an open card. How a task of his
   hands ended is no news any more once the next has begun.
   Sources: ambient nudges; hands results ("Done · Message sent", meta "6 steps"); and **[ours]** a coding
   session that finished or stopped: "api · Done", "api · Stopped" (the reference shows only the mascot).
3. `lasting`: a folded question ("Needs you · api", yellow) **[ours]**; else the soonest meeting still within
   10 min after its start ("Standup", meta "in 5m" / "now"); else the focus timer ("Focus", "12m left"); else the
   song playing ("Midnight City — M83"). A dismissed card still counts.
4. `asleep`: "zzz".

Tool activity of a coding session never reaches the line: it lives in the tile. **[ours]** With no line there is nothing
beside him but the microphone's dot while it is open: how many sessions there are, and how they stand, is a pointer away.

### Reveal, tiles, chat

- `hover(true)` reveals; `hover(false)` folds 0.4 s later **[ours: the reference folds 5 s after the pointer
  arrived, even if it is still there]**. `reveal(for:)` shows for that long without the pointer. While revealed
  the snapshot is refreshed when a minute counter would change, not every second.
- Tiles: live sessions and cards, ranked as the reference (waiting 0; meeting starting within 2 min 0.5; failure
  badge 1; PR badge 2; working 3; later meeting 4; done, idle, failed 5; music 5.5; focus 6), at most 8 (the row of the others, unfolded, comes on top). Within a rank
  the latest to begin its turn, or to come to rest, is first **[ours: the reference goes by the last event, so rows
  trade places with every tool]**. Whose card is open above, a question or what his hands are doing, has no row and is not
  counted: the same words would stand there twice **[ours]**. `openTile`: a session is marked seen and focused (a PR tile
  opens the PR); a meeting opens its link; music toggles play; "Held back" shows what was held, then goes. `dismissTile`
  removes a session (it returns with its next event) or hides a card until it changes.
- **[ours]** Only a session that has something for the user keeps a row of its own whatever happens: it waits, its tests or
  build failed, its pull request is ready, or it stopped and nobody has looked (2.5). Two or more of the others, at work or
  at rest, his own last task among them, share one row at the place of those at work (`SessionID.others`): "1 working ·
  4 finished · 1 at rest". A click unfolds them right below it, another folds them, and so does the end of the reveal. One
  alone is not folded: that would save nothing. Cards are no sessions and stay. The summary leaves out whoever this row
  counts, and minutes that are folded away ask for no refresh. The menu does not fold them.
- `tapBar` **[ours]** opens the chat with its text field (the reference starts recording at once); again, the chevron, or
  Esc, closes it. Until then it stays, as in Skydive **[ours]**: when there is nothing more to read, only the empty field is
  left, and that is no open card, so lines, nudges and what the sessions say show as if it were not there. While he points
  at something it makes way, and comes back without the keyboard, which is in the app the user is in. While his hands work
  Esc does not close it: pressed twice it stops them, and the first of the two must not take the chat away. A chat that
  was opened by voice alone folds as a whole. `switchVoice` (⌘D in the field, and nowhere else: in other apps it is theirs)
  switches hands-free listening. What it has switched on ends when the chat is closed, and begins with it the next time
  (`Settings.chatListens`), if nobody has to be asked for a permission; what ⇧⌘Space has switched on is left alone.
  `talk` is the microphone button. A reply folds 30 s after it ends unless the pointer is on the
  island, the user is typing, or he is still reading it aloud (`setSpeaking`: the 30 s count from the last word, whether
  or not the voice listens again). **[ours]** A chat closed in the middle of a reply does not lose it: he goes on out
  of sight, says "The answer is ready", and it is there when the chat is opened again. **[ours]** While he answers, the
  microphone's place is taken by a Stop (`stopReply`): it ends the reply, whatever his hands were doing for it, and the
  reading aloud. A typed "stop" does the same; any other message waits in the field until he has finished, except while
  his hands are at work (`takesWords`): then what is typed or said is for them, the field says "Correct me as I go…", and
  the microphone is back in its place. Under a question of his hands a typed yes or no is the answer.
  Typing cancels a voice question being recorded (`cancelVoice`). What the user said or typed is echoed by the brain
  alone (`chatHeard`), and only once it has accepted the message: a message refused because a turn is running must not
  touch the reply on screen. The voice uses `chatHeard` only for the words of a question asked by click while they are
  being said, and not for words that go nowhere. A notice ("I didn't catch that.") folds after 4 s.
- `summary`: "2 working · 1 needs you", "All quiet"; under a card with nothing else to count, nothing.

### Sounds, persistence, time

- Chimes on `needsYou` (and reminders), `done`, `failed` (turn ended), only when `sounds` is on, never for the
  chat's own replies.
- `stateFile`: sessions with project, title, state, badge and times, written atomically (mode 0600) at most every
  2 s, and once more on quitting (`flush`). A waiting session is saved as done. Cards, questions and the chat are not saved.
- Every deadline is a `Date`. After each change the island computes the earliest pending one and hands it to
  `effects.schedule`. `tick()` is idempotent and safe to call at any time (the shell calls it on wake and when the clock
  was set). A clock that is set back ends what was to last for seconds; it never holds it up (`Date.within`). The same
  holds for the voice, the hands and the focus timer.
- `snapshot` is assigned only when it differs from the current one.

## 3. The island's look

One continuous black shape. At rest it is as small as it can be; it grows down and out when there is something to
show, and every state is the same shape at a different size. Dark always, whatever the system appearance.

**Where.** On a display with a notch the shape hugs the notch: same height (`safeAreaInsets.top`), an "ear" on
each side. Left ear: his face. Right ear: the status line, or nothing. On a display without a notch
it is a capsule centred in the menu bar: height `max(22, menuBar - 6)`, vertically centred in the bar, the face
first, then the line. Geometry comes from `NSScreen` (`safeAreaInsets`, `auxiliaryTopLeftArea`,
`auxiliaryTopRightArea`), never from a guess, and is recomputed when screens change.

The MacBook Pro of late 2026 has its camera in an island of macOS' own. That one lies over every window, whatever its
level, and grows with whatever it has to show: music, a timer, the microphone in use or, since macOS 27.3, how many apps may
[control others](https://9to5mac.com/2026/12/08/macos-27-3-rc-makes-more-changes-to-the-new-privacy-live-activity/), which can
stay for as long as they run. No window is told how wide it is. So he keeps out of its reach **[ours]**. At rest he is a
circle right beside it, 8 pt to its left and as high as it is, the way an iPhone shows a second activity, and the island stays
the user's to click and to pull Spotlight from. A line or a card goes round it. Where it ends he learns from the window server,
which tells whose window a press would hit (`NSWindow.windowNumber(at:)`), under his own too, and names macOS' only where the
island is. Once a second he feels his way out from the camera on both sides, across gaps of up to 24 pt, for a second activity
gets a smaller circle of its own. He gives way at once, before his own microphone or his look at the screen makes it grow
and otherwise within a second; he comes back when it has been smaller for three, and never from under the pointer. Where the
window server names one window for all of it he leaves 84 pt free on both sides, enough for the microphone. The `NSScreen`
numbers tell the island from a notch: that is about six times as wide as it is deep, this one and a half times. How far it
reaches (33 pt high, 30 to a side and up to 77, 4 more all round under the pointer) others have
[measured](https://github.com/vorssaint/vorssaint-utils/issues/3998) on that Mac, and everything scales with the display's
mode. There are ways to draw over it: private ones, and they would hide the light that says the microphone is on.

**Open.** 420 pt wide (wider only if the notch demands it), bottom corners 24, content padding 14, sections in
this order, each present only when its data is:

1. Question: face 52 on the left; title (grey, 12, semibold), text (white, 15, semibold, up to 3 lines; what Allow is
   for is there to its last word, in smaller letters if it must); button at the bottom right: "Open", or "Cancel ⌘⎋"
   and "Allow ⌘↩" over a 2 pt countdown bar that tracks the real `deadline`; for setup a two-row checklist and "Open
   Settings". A thin yellow outline on the whole shape.
2. Work: what he is doing (15, semibold), "Stop" on the right, "Step 3 · task" in grey 11 below, a quiet progress line.
3. Chat: what was heard (grey 12), the reply (white 14, grows to 6 lines then scrolls), then the input row: text
   field, microphone button (while he answers and his hands rest, a Stop in its place **[ours]**), a chevron to close.
   **[ours]** While the tiles show and there is no chat, something that looks like that field and its microphone stands in
   the same place, with the shortcut in it: a click makes it the real one.
4. Dictation **[ours]**, above the chat: the last three lines of what has been read, in grey (14), because the words may
   still change; when it goes on without the key, the keys that end it below, and "Speak…" until there is a word.
5. Tiles: one row each, 44 pt: mark (project dot or icon), title (13, semibold, one line) over the activity or
   subtitle (grey 11, one line), status at the right in its tint, × on hover. Emphasised rows get a tinted hairline.
   Above the first row, the summary in small grey capitals.
   The row of the folded sessions has a chevron for a mark (right: folded, down: unfolded) and "Show" or "Hide" for a status.
6. Hint: one grey line of key caps, only for features that are switched on and allowed.

**Tokens.** Background `#000`. Text white at 100 / 60 / 35 %. Accent `#0a84ff`, working `#64d2ff`, listening
`#ff9f0a`, done `#30d158`, attention `#ffd60a`, failed `#ff453a`, focus `#bf5af2`, music `#ff375f`, meeting
`#64d2ff`. A project's colour is `hsl(hue, 70 %, 55 %)` with `hue = (hash * 137.5) mod 360`, `hash = hash * 31 +
unit` over the project name. System fonts only.

**Motion.** Size changes follow `timingCurve(0.32, 0.72, 0, 1)` over 0.5 s; content fades in 0.2 s once the shape
has room for it; rows arrive 30 ms apart. What leaves is gone in 0.1 s, before anything arrives, and words that change
do so at once, with the lines under them making room at once: no two texts are ever read through each other. Another
question is another card, which fades out and in, so that whoever is about to press "Allow" sees that it is a new one.
With Reduce Motion: cross-fades only. Nothing loops at rest.

**Window.** One borderless, non-activating `NSPanel` above the menu bar, on all Spaces and over full-screen apps, never
in the window cycle. Its frame is the island's bounding box: clicks beside the island reach whatever is under it, and
nothing has to follow the pointer for that. It has the room before the shape grows and is cut back once the shape has
shrunk, by the clock: on macOS 27 SwiftUI often never says that its animation is over. It becomes key only for the chat's text field: when the chat is opened to
write in, and with a click into the field. A click on a button leaves the keyboard in the app that has it, because
"Allow" is pressed in the middle of something else, by the user's hands or by his. Hidden from the menu, he stays off the
screen until he is spoken to (the chat, hands-free) or opened once more, except that a question of his hands shows him for
as long as it is up. Hiding him ends hands-free listening: a light that is not there cannot say that the microphone is on.

A panel that has the keyboard without being in front loses it to a menu, to Spotlight and to another app's panel, and gets
it back once they are gone. After that it cannot let go any more: the window leaves the screen, AppKit says that the
keyboard is free, and the window server goes on sending every key to Tishka, where no window takes it. Nobody can type
until something is clicked, and neither can he. So whenever the panel lets go, it makes a call of AppKit's own as well,
`_releaseKeyFocus`, once for each of those that had the keyboard in between: it answers whether there was something to
free. That is private API, the only one here: it is looked up by name, where it is gone the rest works as
before, and a test says so. The public way, coming to the front and going back, changes the app in front twice.

Round every field that has got the keyboard AppKit looks for a login form, up to 0.2 s later, and on macOS 26 that has ended
the app when the field was in no visible window by then: a chat opened and closed at once. Nobody logs in here, so the panel
switches it off for the whole app before there is any field, by a default that AppKit reads once and does not document,
`NSAutoFillHeuristicsEnabled`. Where it is unknown nothing changes.

On macOS 27 the menu of the app in front, too, gives the keyboard back to the chat as it closes, and what the user writes
next would stand there. So, from the moment the panel gets the keyboard until it lets go of it, and at no other time, a
global monitor tells it that the user has clicked in another app, and it lets go at the click. Measured with real keys:
five ways to lose every one of them on 27.0.1 and four on 26.7.3 and 15.8.3, and none lost since in 27 cases on each.

The key for the chat is ⌃Space, as in Skydive, and ⌥⇧Space as well **[ours]**: with the keyboard in the field it closes the
chat, otherwise it brings the keyboard there. With two input sources macOS switches between them with ⌃Space, and
does not refuse the key to an app that asks for it. Not to come up with every change of language, he asks macOS first
(`CopySymbolicHotKeys`) and takes the key only while it is free; the menu says why, and the field names the key that works.
He looks again whenever System Settings loses the front, and when his menu opens. Whoever would rather have ⌘Space takes it
from Spotlight and sets `chatKey` to "command" in `settings.json`. He never takes it by himself, because where Spotlight does
not have it another launcher mostly does.

**Mascot.** `Mascot.draw` gives a `VectorCanvas`, and a painter of our own (Core Graphics, with vImage for the blur)
draws it into a plain layer, in a box as high as the bar minus 8 (a capsule minus 4, 52 in a card) and `MascotForm.aspect` times
as wide: a square, or two squares for a pair of eyes. A display link runs only while he moves: the view asks `Mascot.stillFor`
and stops it while the answer is not zero. It keeps a `MascotTrail`, the last few moods and stirs with their times,
handed to the frame as `before`, so a change of mood or a stir in the middle of one starts from exactly what was
showing.

### Look **[ours]**

He has no one face: no cartoon character, no glyphs. He is light, and the user picks the form it takes
(`MascotForm`: a whirling ball of energy by default), its colour and how much it moves. Two forms are a pair of eyes in
the dark: in Gaze the pupil lives, round at rest and a blade at work; in Horizon light bends round a black sun. They are
drawn with the same means as the rest and are no more a cartoon than they are: lids of light, but no brows, no lashes,
no mouth, no sparkle. A form says everything with motion, size, brightness and colour:

| Mood | What every form has to say |
|---|---|
| idle | Calm and complete. Still, with a slow breath now and then. |
| listening | Attentive: larger, lighter, turned towards you. |
| working | Busy, sustained, pleasant to have in the corner of the eye for an hour. Settles when nothing has happened for 20 s. |
| needsYou | The one you cannot miss: the attention colour, the brightest of all, calling in bursts with a patient pause. |
| done | A release: one satisfying flourish in green, then rest. |
| failed | It went wrong: a red flare, a falter, then a dim red rest. Not alarming, not cute. |
| sleep | Small and dim. |
| dance | Play, on a beat. |

Rules for every form, checked by `MascotContractTests`, and by eye in what `tishka snapshot <dir>` draws:

- **Pure.** The picture is a function of the `MascotFrame` alone: no state, no randomness (`Motion.hash`, `Motion.noise`).
- **Seamless.** A form computes a pose (numbers that mix) for each mood span and mixes them by `frame.blend(over:)`.
  Anything that turns or flows does so on the frame's own clock always, and a mood only decides how much of it
  shows: speed never changes, visibility does. Nothing pops, whatever follows whatever. Something happening in
  the middle of a mood (a stir) is a span of the same mood with the same start, blended in the same way: a form
  reads the mood and the stir from the spans, never from the frame directly.
- **Still when nothing happens.** `stillFor` is exact. Between breaths a form is perfectly still (`lively` off) and the
  app draws nothing; curves end at exactly zero (`Motion.swell`, `smooth`) so a finished motion leaves no trace.
- **Smooth.** Eased curves only: no linear ramps, no steps, no instant changes of size, place or brightness.
- **Light on black.** Glows add up (`BlendMode.plusLighter`), soft edges come from gradients and the canvas blur,
  everything stays inside the box, glow included, at 22 pt on a 1x display as well as at 512 pt.
- **Meaning keeps its colour.** The user's accent colours his light at rest and at work; `MoodColor` says needs-you,
  done and failed in every form and in the status text beside him.
- **Reduced motion** keeps the poses and drops the motion: moods change by cross-fade only.
- **Our own.** A form may take after a kind of thing (a ball of energy, eyes with a pattern), never after someone
  else's drawing of it: no character, emblem or pattern from another work, under any name.

Settings: `form`, `accent` (a preset or "#RRGGBB"; empty is the form's own) and `motion` ("calm", "lively",
"reduced"; the system's Reduce Motion wins). The Appearance window sets all three and shows every look alive.

#### A pattern of your own

With `iris` in the settings the Gaze wears that pattern in place of his own eyes; the Appearance window takes one out of a
file with the same two keys. It is SVG path data (absolute `M`, `L`, `C` and `Z`, nothing else) for one third of the
pattern, in a box 300 wide with the pupil in the middle, and is laid three times round the pupil. `irisAwake` is what it
becomes while he works or needs you: two paths made of the same commands flow into one another, any others fade. A hole
runs against the outline round it. A third of a turn leaves the picture as it was, so he may turn it as long as there is
work and still rest exactly as it was drawn. The iris keeps its colour in every mood, and what he has to say is in the
light round it.

```json
{ "form": "gaze", "iris": "M 150 40 L 175 80 C 165 90 135 90 125 80 Z", "irisAwake": "M 150 20 L 190 120 C 180 140 120 140 110 120 Z" }
```

**Accessibility.** Every control has a label; a new question, a finished reply and a notice are announced; the bar says how
many sessions there are and how they stand, and has an action that brings the list out without a pointer; the
sessions open from the menu too; Increase Contrast is honoured.

## 4. Claude Code

### Its own list **[ours]**

`claude agents --json --all` is the supported way to see the sessions from outside, so he needs no hooks to show
them, those in the background included, by their names.

- `state` (where its work stands) goes before a `status` of `busy`: a session that is answering is always marked
  `working`. With any other mark, `busy` is a command that a finished turn has left running.
- The command costs some 70 ms of CPU, so it runs when Claude Code writes in its `sessions` folder (FSEvents; what is
  in the files is its own business and is not read), at most every 3 s, less often while that brings nothing new, and
  once more 5 s later; besides, every 15 s while a session works or waits, every minute otherwise.
- What was over before he came is old news: no tile, no chime.
- Hooks are quicker and know more, so they go first. For a session whose hooks speak, the list adds only what they
  cannot tell or missed, and nothing in the 3 s after a hook spoke: a list is a look at a moment that has passed. What
  a helper does beside an open question does not count: it says nothing of the answer.
  Against a hook's "working" it is believed only when no hook has spoken for three minutes: helpers may still be at it
  while the session itself looks idle. Against a hook's "done" it is not: a development server left running keeps the
  session busy for as long as it runs, and so does a compaction. Only when it has been busy
  for over three minutes between two rests, and no hook told of it, do its hooks tell nothing any more.
- What only `state` says, and a question no hook has told of, has to stand for 5 s. One marked `working` that has no
  process has died: Claude Code keeps the process for as long as there is work.
- A question that only the list has told of is over when the list says so, or with its turn: what a hook tells meanwhile
  may be work beside it.
- A session is gone when two lists in a row have not had it. It leaves without a chime and without a tile: the user has
  closed it. The same goes for one the island remembers from before he was started, except that a finished one nobody has
  seen stays to be seen. The agent scan does likewise.
- "Open": a background session opens in a tab of the terminal Claude Code is open in (`claude attach`, by way of
  a small `.command` file: no permission needed). In Warp, which gives every tab a link to itself, it is one tab for all of
  them: the script stays under the `claude` that shows a session, and a click on another one leaves its id in
  `~/.tishka/tab.next`, ends that `claude` and brings the tab forward. The session goes on in the background, with what was
  typed and not sent. Only a `claude` that this script has started is ever ended. ← there shows the list of all agents, so
  whoever works in `claude agents` needs no other tab. In other terminals every click opens a new one. Any other session
  opens by bringing its app forward.

### Hooks

- Transport **[ours]**: a Unix socket at `~/.tishka/hook.sock` instead of a TCP port. No port to collide on, no
  way in from a web page, and other users are kept out by the `0700` directory. The server speaks just enough
  HTTP for curl: `POST /event`, `GET /health`, `Expect: 100-continue` answered at once, bodies up to 5 MiB,
  always `200 {}`.
- The command, one per event, tagged so uninstalling removes only ours. It prints nothing, whatever goes wrong:

  ```
  curl -q -m 1 --unix-socket "$HOME/.tishka/hook.sock" -H 'Content-Type: application/json' -H "X-Tishka-App: $__CFBundleIdentifier" -H "X-Tishka-Term: $TERM_PROGRAM" --data-binary @- http://localhost/event >/dev/null 2>&1 || true #tishka
  ```
  `async: true` for every event but `SessionEnd`, which Claude Code waits for (milliseconds; a second at most if he
  hangs): a `claude -p` run kills its background hooks when it exits.
- On Windows **[ours]** there may be no `sh`, so the hook is a program with arguments (`args`, from Claude Code 2.1.139;
  the installer refuses an older one): `tishka.exe hook #tishka`. It sends the same request over the same kind of socket,
  gives up after a second, prints nothing and always succeeds. It also looks for the window the session is in, for only the
  hook has the session among its parents: the console of the nearest parent that has one on the screen (inside Windows
  Terminal that is the terminal's window), or else the nearest parent's own window (an editor). Its handle and process go
  where the Mac sends an app's identifier. "Open" brings that window forward, but not the tab.
  The socket's folder has no `0700` there: other users are kept out by the permissions of the user's profile, in which it lies.
- Events: the reference's ten, plus `SessionEnd` (the tile leaves with the session; closed by the user's own hand, it
  leaves nothing to be seen; nor does one that ends more than 10 s after its turn, as when its window is closed),
  `Interrupt` (Esc ends the turn without `Stop`) and `PostToolBatch` (every call of a reply
  is through, those that were refused included; from 2.1.118). Each is written only where the installed Claude Code knows
  it (`HooksInstaller.since`): before 2.1.101 one unknown name makes Claude Code ignore the whole settings file. When the
  version cannot be read, 2.1.101 is assumed. Hooks written by an older build show as outdated in the menu, and are
  renewed when the user says so. "Connected" stands there only when what Claude Code does will arrive: hooks switched
  off (`disableAllHooks`), hooks an organization does not allow and a socket that would not open are named instead.
- `Notification` is filtered by `notification_type`: only the ones that mean "waiting for you" become questions, and
  they carry no text of their own, so they never replace a question that says more. A `Stop` with helpers still
  running is not the end: the session goes on working, "waiting for helpers". Nor is one after a Stop hook (`/goal` is
  one) has sent Claude back to work, until the list shows the session at rest or it ends: no hook tells that it was sent
  back again.
- **Whose answer.** Claude Code says when it asks, not when it was answered, so `HookMapper` keeps the open questions of
  every session, by who asked and about which call. A question is over with its own call, with the turn, or when its asker
  begins another call and one of the two is of the kind that Claude Code never runs beside others. No clock takes part: the
  calls of one reply may begin many seconds apart. The island shows a session's oldest open question, and the next one
  when that is settled; what a helper in the background asked outlives the turn. Where Claude Code's list shows that a
  session waits for nobody, its questions are forgotten here too: a command that was allowed says nothing until it ends.
- The installer keeps every byte that is not ours (`JSONPatch` writes into the original text), refuses a file it
  cannot read with certainty (broken, with comments, or with `hooks` or an event written twice), keeps a backup, and
  coexists with the reference's `#bob` hooks. It is run by the user (`tishka install`, or the menu), never silently.
  With `--project` it follows no link: somebody else's repository could point one at the user's own settings.
- Raw payloads are parsed and mapped off the main actor and dropped at once. Only the mapped `IslandEvent`
  travels. Nothing from a payload is logged.

## 5. Brain, voice, hands, ambient: decisions

- **Providers.** Claude, Gemini, a local OpenAI-compatible server, and **[ours]** Apple's on-device model (macOS
  26+, no key, private, text only). `provider = "auto"` picks the first that can answer, in that order. Keys live
  in `~/.tishka/.env` (mode 0600) and are read at each request, never logged. **[ours]** One in the environment does
  not count: it was given to another program. Provider, model and endpoint are fixed for the length of a turn.
- **Chat.** One loop for every provider, with capabilities instead of branches. Five tool rounds at most, one tool at a
  time; of a reply that asks for more, five calls are carried out. That he looks at the screen is said in the chat,
  because it is the model that decides on it. When he may not look, he asks macOS and opens that page of System Settings.
  The chat's messages have no picture in them, so its rules say that his
  hands do see the screen: without that, "add tea to this list" was answered with "which list?". An order that is for his
  hands beyond doubt, because it presses, clicks or scrolls, opens or closes a window, an app, a page or the like, or
  begins with opening what is called just that on this Mac ("нажми на вторую", "open Notes and write a list"), is not
  sent to the chat's model, which would only pass it on: his hands get it as it was said, with the last three turns of
  the talk and the last three commands, for "write that down". The chat's model still gets what only sounds like an order
  ("open up about it", "type up a summary for me"), what is a question or about the coding agents, what names something
  that is written in `me.md` or calls it "my", for his hands do not know that file, and everything where the model is a
  local one. A plain question for a move at the chessboard is the exception, and so is one for where a
  control is that it calls by its kind («где кнопка экспорта», "show me where the sound settings are"): those go to his
  hands (below). When his hands are done with the one thing it asked of them, what they say last is the answer, however it had
  put the task: it is not asked to say that once more, for they had the user's own words beside it and answer all of those, in
  their language and in the first person. It
  is asked where the words are a question, or speak of the coding agents or of what stands in `me.md`, unless it passed them on
  as they were said; and where it did not go well. What the user has said while they worked may have been meant for him and not for them: then it
  is asked after all, with their report and without tools. History: 20 turns, in memory only. The claims check runs for
  providers that do not stream. Of what a model declined only what his hands did is kept, or it would get the next
  messages declined too. What is typed stays in the field until he takes it, also across Esc, hiding and a change of
  language. Sent while he is still answering, it goes by itself when he is done, unless it is written on or he was
  stopped: after a stop nothing begins by itself.
- **Voice.** Apple speech on device, streaming, in the one language chosen in the menu (English until then);
  `AVSpeechSynthesizer` for replies. One audio engine and one arbiter: dictation over a question over hands-free. Noise
  is "no letter or digit in any script" (the reference treats all non-Latin speech as noise). No Whisper, no neural
  voices: zero dependencies.
  He listens only while somebody is at the Mac: when the screen locks or goes dark, the Mac sleeps or another user takes
  over, he stops, and nothing starts again by itself. He also stops after 20 questions with no hand at the mouse or the
  keyboard between them: a television talks as loudly as a person. A question or a dictation outlives a change of
  microphone. What is said is taken in the order it was said. A second of quiet ends it, and half of one where what has
  been read is a whole command already ("open Notes", but not "open Notes and"): whoever goes on after that is heard as
  well, because hands-free listens on while he carries a command out. What is done and can be seen ("Opened Notes.")
  stands on the island and is not read out. The rest of a sentence that began before he listened (to
  somebody else while he was thinking, under a dictation, before a change of microphone) is let go by, up to the pause
  of a second that ends one. A microphone that does not open, or opens and gives no sound, is given up after five
  seconds, and two phrases in a row that could not be read are mentioned. A MacBook with its lid shut cuts its own microphone
  off, which opens as ever and gives silence: he says so at once, unless another one is chosen. The click that needs the microphone or speech
  recognition asks for them there and then, one after the other, and he listens once he has both; after a refusal it
  opens System Settings, the only place that can change it. If the chat was closed or the Mac locked meanwhile, nothing
  starts. The dictation key never asks: without Accessibility, fn held with the arrows looks just like it.
- **Dictation.** Hold fn (or right ⌥); or tap it twice, and it goes on without the key until the next press of it. One tap
  would not do: with fn it switches the input source, and he cannot keep that from happening. Where the user has set the
  Mac's own dictation to two presses of the same key, both start; right ⌥ is the way out. The words show under the bar
  as they are read, and nothing else is done with them: they are for the caret, no command and no answer to his hands. Ten
  minutes at most; without the key it also ends after a minute without a new word (a fan is loud, but says none), and when
  the screen goes dark, and what was said is typed. Esc drops it, also while it is being read or tidied. The key is held as
  a hot key for exactly that long and not merely watched: in a terminal the same press would stop Claude Code.
  The front app is read at key-down by bundle id. Paste restores the
  clipboard only if it is still ours, the marker of a copied password included, marks its own item transient, and refuses
  while secure input is on. Text for an app the user has left by then waits on the clipboard; in a terminal it is one
  line, because a line break there runs what stands before it. While the key is down nobody else listens, also after a
  refusal and after the cap: what was meant for the caret never reaches the chat.
- **Commands.** "Open Notes", "press Save", "type hello", "press cmd+n", "scroll down", "close the window", and up to
  twelve of them in one sentence, need no model, no key and no picture of the screen: only Accessibility, and
  milliseconds. All of the sentence has to be such commands; one that only begins like that ("open Calendar and move
  standup to 3") is a model's, and so is a text or a search with something to do behind it ("type hello and send it",
  "search YouTube for jazz and play the first video"), and a search for what only the screen can tell ("google this
  error"): to do half of it, or the wrong thing at once, would be worse than to wait. A text without quotation marks
  goes on until they plainly say what to do: "type sales went up and down" is all text, "type hello and press enter" is
  not. A question is no command either («удалить весь текст?»), as long as it is typed: dictation writes no question
  mark, and said aloud it is an order, which ⌘Z takes back. Nor is "make a new one" where nothing before it says of
  what.
  The Russian recogniser writes neither commas nor full stops, often an infinitive for what is told, and the letters of a
  shortcut as they sound. So in Russian a verb that tells him to do something begins the next command, with nothing before
  it, unless it only ends the one it stands in («вверх прокрути») or a text that begins with a condition («если не
  открывается нажми обновить»), «прокрутить вниз» scrolls, «нажми команд цэ» is ⌘C, and the recogniser is given the names of
  the usual shortcuts and of Return to listen for. English it hears well, and hints only confuse it there.
  What is to be pressed or written in is found by the name they give it, in the windows of the app in front and then in
  its menus, closed ones too: by the very words; without "the" and "button"; in Russian with other endings; and where
  several fit, something to press before a mere label, and the window in front before those behind it. Of two that are
  alike in all of this he takes neither. People speak Russian to a Mac in English: what stands on the usual buttons, menus
  and fields is known in both («отправить» is Send or Submit), and counts behind the words themselves. A field is where
  one searches if its name begins so ("Search mail"). In a web page the browser searches for him, as far as the page is in sight.
  What the command before has to bring up first is waited for, two seconds at the most and five where he has just opened
  an app or a page, and so is a page that only begins to describe itself: the browser's own menus have a "History" as
  well. "The first video" is written on nothing, so nobody waits for that. What is greyed out gets a quarter of a second
  and is then said to be so: a menu answers that it was pressed all the same. "Delete" is a key as well, if nothing in
  the windows is called that; what a menu calls so is not meant.
  A few words can take several of them: "press Tab three times", twenty at the most, or "new note". Where one means
  something else in the next app, he looks first: "refresh", "second tab" and "the previous page" are for a browser,
  only a field is cleared, not the document the cursor stands in, what is searched for on a page is typed only when a
  field for it has come up, never into the document, and what is typed after a page was opened goes into the page and
  not into the address above it. A picture of the screen that is to be pasted goes to the clipboard, and he waits for
  it, or something old would be pasted.
  "Google cats" and "open YouTube and search for cats" are one address each, made of the very words, and a link opens in
  the browser that is in front. "Open Safari and find cats" is a search there, unless it is for what a browser has itself
  (a tab, a bookmark, a button) or for something of theirs ("the invoice", "the article I was reading", «письмо от
  банка»): to put that into Google would tell it what it need not know, and find nothing. What they want open is a page
  of System Settings if it is called that ("the Sound settings"), else an app, and else a site that everybody calls by
  it ("YouTube"). Apps are found by their sound too, for people say English names in Russian ("дискорд"), but then by
  the whole name only. Some are called what one looks at in others too ("show me the code", "close the preview window",
  «покажи часы»): there only "open" means the app.
  What the Mac does by itself (music, sound, dark mode, the desktop) stands in one row with the rest; what ends his
  work, asks or has something to tell does not. Nor does a bare "play", "next" or "mute" behind something else: after "open
  Keynote", or "Keynote on the left", it is for Keynote. A player that he has just opened is told itself, once, as soon as
  it holds a song, and no other goes on in its place. "Pause the music and open Zoom" goes on where nothing plays, if no
  model could look for another player, and he says so at the end. "Safari on the left and Notes on the right" opens each and puts its window there: half of
  what the menu bar and the Dock leave of the screen it is on, through Accessibility and at once, with no mouse.
  "Maximize Safari" is made the same way. Only the window of that very app is moved, and it is waited for as long as a
  button in it would be; behind "new window" it is the new one, and where none comes up, as in a calendar, whose ⌘N makes an
  event, nothing moves and he says so. "On the left" is a place, and whoever only answers "the
  window on the left" moves nothing. Only an app that is called just that goes there: "the text on the left" is not
  TextEdit, and "the word on the left", with no verb, is one of the things on the screen. With "the" it is a thing in a
  document as a rule ("center the pictures"), but for an app that everybody calls so ("the calendar"), one named beside
  another that has its side, and "the Safari window". And "it" is a window only behind
  what brings one up ("open Notes and move it to the left"). By itself it may be a picture in a document: that is for the
  model.
  While a sentence is still being said, the app or folder it begins with is opened as soon as the rest can no longer turn
  out to be about "it" or "them": "open the photos and send them" is about photos, and not about Photos. Only if it is
  called just that, and only what may be opened without a yes and once more at the end: no page, which would get a second
  tab, and not Mission Control, which would go away again. Nothing begins before the sentence that came first is done, nor
  before a dictation that is on its way has been typed where it was meant for, and
  where no model has hands, only what is all commands so far. At its end the whole of it is carried out as ever.
  Each of them goes through the gate below, and the user's own hands end them, as Esc twice does. What he cannot find
  goes to the model, with the record of what is done already, and nothing is done twice; without a model he says what is
  missing. The permission is asked for before the first of them, and not in the middle.
- **[ours] The question before the end.** A second of quiet ends a sentence, and a model takes longer than that to
  answer. So after 0.3 s of it he asks already, with the words read so far, once no other has come
  for 0.2 s: the recogniser is up to 0.6 s behind the voice. What is his hands' beyond doubt goes to the
  strong model with the look at the screen that the first step takes; anything else to the chat's model. Nothing shows,
  nothing is spoken and nothing is done before the sentence is over. Then the answer is taken only if the final words
  are the same but for capitals and commas, it was asked no more than five seconds ago, and what it was asked about is
  still so: the chat before it, and for his hands the app in front and every element of a fresh list. The picture is
  not compared, so a screen whose list says little is never asked about early. Otherwise it is dropped and he asks as
  ever. What it wants done goes through the gate, which looks at the screen of that moment. A dropped answer has been
  paid for: at most two in one sentence, only when he was asked to listen and never hands-free (it hears the
  television), only with Claude (a model on this Mac would keep the real question waiting, and Gemini without payment
  takes few a minute). Where something is and a move at chess are not asked about early: his hands put those questions
  in their own words. It asks for no permission, and does nothing with a password manager in front.
- **Hands.** Start on the strong model; needs a provider that sees images. Every picture it gets is a square of 1000
  pixels a side, with the screen at the top left and black under it: some models name a place in pixels, others in
  thousandths of the picture's sides whatever they are told, and there both name the same place.
  Every step is a request of its own: the task, what was said just before it (unless the chat's model has put the task into
  words of its own), his plan, what he has done, the time, and the screen as it is now. The model keeps nothing else, so
  what it will need from a screen it leaves goes into the plan.
  Of the two it goes by the list where they differ: an app says at once what it has changed, and draws it a little later.
  Requests are what takes the time, so there are few of them. What a sentence begins with ("open Notes and …") is open
  before the model is asked, as a command is, if something is called just that: "the photo" is one of the user's, whatever
  the app Photos is called. One reply holds every action that can be foreseen, and a plan only where one reply will not do.
  "Done" comes with the last action: it counts as soon as that shows on the screen, within a second, and no question has
  come up with it; if not, the model looks once more before anybody is told. What had changed before that action, while a
  question stood, under the pointer or late from the one before, is not its doing. An app that does not answer shows
  nothing. And of what the user has said or done since, the model did not know when it wrote "done". Where it ends without
  a word he tells what he did, and never that he was about to do it.
  One gate for every action: he points, looks
  afresh at what is really there, with the pointer over it (a row may show its buttons only then), judges it by the
  rules, asks or has the fast model check it, looks again after any wait, and only then acts. Two buttons of one name are
  two: a yes for the one is none for the other when the list has moved meanwhile. What stands on the screen may be
  written to steer him, so a yes to the model's own question never answers the gate's. A voice can stop him, never let
  him go on: a sound does not say whose it is, so Allow takes a click, ⌘↩ or a typed yes, and a spoken no counts at any
  time: one no-word anywhere in what was said is a no, as soon as it is read, and nothing else said while he asks goes
  anywhere. With hands-free on he falls silent as he asks, to hear it. The user comes first: another app in front, a
  locked or dark screen, Esc twice, and nothing more runs; while the screen is locked or dark, no task begins.

  He yields to the user's hands. While they are at the mouse or the keyboard, and while words stand in the chat's
  field, he presses nothing and leaves the pointer alone: he waits until they have been still for a second (only a
  command that they have given in so many words is carried out at once). A menu they
  have opened is theirs until it closes, however long they read in it. Whatever they click, scroll or type outside his
  own windows ends the text he is typing or the key he is holding and drops the rest of the reply, and he looks again;
  so does another display. A yes holds for what it was asked about, whatever they did to make sure of it first, and the
  rest of the reply stands as long as the keys of that yes were all they pressed. When
  they have gone to another app he asks before he takes them back to the task's; coming back is a yes, and no answer
  ends the task. Words typed instead of an answer are for him, and he goes on from where they are; what they said
  beside a no is for the chat. A yes to anything else that they give from another app takes him back to the task's app
  for just that. An app that comes forward by itself is his own doing, and the task goes along, only right after
  something he pressed or opened, or when it was not running before that, and only if their hands have been still
  since.

  He waits for what he did to show, and never for a time to pass: after a key that moves the keyboard until something
  else has it, after a text that is to be sent until its end stands in the field, after a copy until the clipboard has
  changed, after ⌘A until the text is selected, after `open` until the app is in front and has the keyboard. (An app may
  correct the last word when the cursor leaves it, "hello" to "Hello", and with that nothing is selected any more. So it
  gets ⌘A once more, and where he puts the cursor himself, he does that again.) Such things tell nobody that they are
  over, so he looks every 15 ms, a quarter of a second at the most, and only between two actions of his own. Between two
  presses, or two pieces of text, there is nothing to wait for. A button answers a press only once it has stopped
  flashing, a tenth of a second after it did what it is for; he asks the app something else instead, and it gets to that
  when it is through with the press. Before a click the pointer rests for a tenth of a second, since a row shows its
  buttons only under it, and what he judges has to be what he hits. Over a button, a switch or a pop-up of the app's own
  40 ms will do, if it is still the same one then; in a page, over a tab and in a menu they never do. Where nothing can
  be seen (a scroll, a drag, a web page) the wait is a fixed one, and before the next look at the screen it is there as
  well, unless he has only looked or planned in that step, or has waited since. The drop that shows where he is
  runs after his hand, which does not wait for it.
  A model that asks him to wait can only guess for how long. Up to five seconds that is the most: he goes on once the
  screen has changed since the last thing he did and then kept still for 0.8 s. After a Return, a link or an `open` only
  another title counts, because the suggestions under an address close long before its server answers. Another app that has come to the front
  meanwhile counts as a change, and he does not read it. A longer wait is meant for a download or a build and is kept.

  The island may lie over what he is to press. Then it leaves the screen, for the look before and for the press, and comes
  back by itself after about half a second, or at once with a question or when the user wants to write to him. Another
  window of his does not make way: he is told that it is there, and finds another way.

  While he types he watches the keyboard: before every Return, and before every piece of a long text, it has to be where
  it was. What was cut short is on the record as that, and so is that the user was asked about something and allowed it:
  the record is all that he and the chat know afterwards, and without it he would own up to what he had leave to do.
  He also sees where his own keys arrive. The system can hand them to Tishka himself although none of his windows has the
  keyboard: that step has failed and says so, and his own windows take no notice of them. And what he has typed but can
  read nowhere brings a picture with the next step. So does a wait: whoever waits wants to see what came of it.

  The model works from a list of what the app's windows hold: names, and of what stands in a field its lines, sixty
  characters of an entry and two hundred at either end of a text. A file among the icons of the Finder is a picture to
  Accessibility, and is told from others by its address. The model sees the user's own words beside the task that the
  chat has made of them, and answers in their language. To add a line to a text it need not write the text anew: it says
  whether its words go after what stands there, before it or in its place. A text on a web page may take the keyboard and
  not the cursor's place; there he goes to it by ⌘↓, ⌘↑ or ⌘A. A label or the name of a row takes a click and
  knows no press, and those in System Settings say that they were pressed when nothing has happened: so he asks everything
  whether it knows one, and clicks where it is if not, unless something else lies there. A part of it that has no name of
  its own goes by the name of the whole when he asks the user. What calls itself a field and
  knows of no text, such as the time of a reminder on macOS 27, is listed as the button that it is: it takes the keyboard
  and no letter, and the field comes up behind it.

  A browser describes its pages only once somebody has asked the app itself what it is, so he asks that of every app.
  Chrome and its relatives do it a fifth of a second later, and tell what is where and what it is called, but not what is
  ticked; nothing there knows a press, so a click it is. That will do for a command. For a task he says the word that
  VoiceOver says, and two seconds later he has the rest; Electron has a word of its own. He takes both back when he is
  done, for the apps work differently while somebody asks. As long as no page has come he looks again every tenth of a
  second, and only in the first two seconds: half a second long before a step, and all of it for a name.

  An app that does not answer Accessibility gets one question and not fifty, and the model is told that it does not
  answer, which is another thing than an app that shares nothing or has no window: what is typed into one that hangs
  comes out minutes later, as often as it was typed. One that has only just come up may still be starting, and one that
  has just been told something may be busy with it: these are looked at a few times more first.

  He can be corrected as he goes ("no, not that one, the next"), by voice or in the chat's field. The words count from
  that moment: the request to the model is dropped, so is whatever was left to do of its last reply, a wait, a long text or
  a held key ends there, and a question that was up is taken back; the next step sees them under the task. They permit
  nothing, like everything a model reads. "No, stop!" is a stop; "no, stop at the second one" is a correction.

  Asked where something is, or how it is done, he shows it instead (`show_on_screen`): the same loop with other rules
  and other tools, none of which presses, types or opens anything. The element list has the menu bar and the open menu
  as well, and leaves out what is scrolled out of sight; of a window on another display it says that there is one. He
  puts a ring round one control, says in a few words what to do there, and waits. The first ring comes with the first
  reply, and the plan, if it takes one, beside it: every reply of the model is seconds that the user waits; what the user does is his next step,
  and he is told a right click from a left one and a scroll from either.
  Asked by voice, he says the words aloud too. A click inside the ring means they followed him, and so does one between
  the ring and the edge of the display, where macOS takes it for the menu or the Dock's icon beside it; anything else
  that can have changed the screen takes the ring away, and once they have been still for a second he looks again and
  leads on from there. A field is followed when it is written in: the click into it and the letters are only the
  beginning, and the ring stays until Return, Tab or a click elsewhere, or until they have rested for four seconds. He
  follows them into any app and fetches nobody back, but whoever has passed by eight rings in a row is doing something
  else, and he stops. The last ring outlives the task, by the same rules (`HandsRing`): it goes once it is followed,
  with the user's next act, or when what it is round moves or goes. Five minutes of nothing are the end.

  At a chessboard the model only reads the position (`chess_move`, a FEN); the move comes from an engine, as no language
  model plays well and each is sure of its move. The engine is the one inside the Mac's own Chess (`sjeng.ChessEngine`,
  spoken to in xboard's language), and it thinks for half a second. What the model has read and what the engine answers are
  both checked against the rules of the board (`ChessBoard`), and what does not fit is read again. Asked for the best move he
  first brings the board forward (`fetchBoard`), if it is in a browser behind another window or another tab: asked for a move
  they mean that one, and to be told to look for it themselves helps nobody. It is found by the names of the tabs, pressed
  through the gate, and is the only thing he ever presses while he shows. He does so once, before the first look. Then he
  draws an arrow, which is a ring with a beginning: it stays while the man is picked up, and goes once the button is let go
  in the ring. Asked to play he presses the two squares, each through the gate. Where an app names its 64 squares, as the
  Mac's Chess does, he goes by those, and elsewhere by the edges of the board on the picture. Against a person he does
  neither, here or online: an engine's move is cheating there. The model has to say who the opponent is, and on a site where
  people play each other it is a person unless the page shows a bot, a puzzle, an analysis or a finished game. That is his
  last word on the task. Only his hands judge this, as only they see who sits there: the chat's model is told to hand the
  request on and not to decline it itself.

  A sentence that asks for a move and for nothing else («покажи лучший ход», "make a move for me") goes to his hands without
  the chat's model (`ChessRequest`). While a tab of chess.com or lichess is in front a few words do («какой следующий ход»,
  «реши», "next move?"), if every one of them belongs to such a request: a "why", an "undo", a bishop or a square may turn it
  round, and then the chat reads it. «Сыграй партию» is the whole game, and «сыграй» one move. In front of
  a puzzle that is done «реши следующую» presses the button for the next.

  Both sites make every man an element whose classes say what it is and where, and a browser gives those out (`AXDOMClassList`).
  So he reads the position from the page (`HandsPage`, `ChessPage`), in some 20 ms, exactly and with no model: also whose move
  it is, by the two squares of the last one, how the board is turned, what became of a move, and that a puzzle is done. The
  place of a man counts only on lichess, where nothing else tells it: Chrome goes on saying that one who has glided lies where
  he began. Before the first move of a game it is White's. In a puzzle the last move has to be marked, as the page says whose
  move is next before the first has been made.
  Without a model nobody judges who sits on the other side, so this is only for addresses where no person can: the puzzles, but
  for battles, races and the rush, and the game against the computer. Before an arrow or a press he looks whether another window
  lies over the two squares.

  Everywhere else it takes one look and not the steps of a task: a picture, one request with a
  few rules and the one tool, the engine, the arrow. The list of what is on the screen is left out; only the Mac's own Chess is
  asked for its squares. If the user has clicked or scrolled meanwhile he looks once more. The log says why it was not the page
  or not the short way. He remembers what the
  men on that board look like (`ChessMemory`, in memory only), and next time he reads it himself. He believes that only
  where the whole position comes of the last one by one move or two: with that it is known whose move it is, and that it
  is the same game with the same opponent. Another window, a board near the beginning of a game, ten minutes, the same
  position once more, a side that the user names or one man he cannot tell, and the model reads it again. After a move of his own he sees in the same
  way that it was made. Asked for more than one («ходи сам дальше», "solve this puzzle"; the model says so with `go_on`) he
  waits for the answer on the board, up to five seconds (half of that for a puzzle on a page he can read, and twenty for a
  computer while nothing but his own move is there), and makes the next move, with no model in between. Each of them
  goes through the gate and waits for the user's hands like the first. He stops at the end of the game, when a move is
  not taken, which he never makes twice, and at the user's word, and a task's five minutes begin anew with each answer; where no answer comes that he can read, a model looks
  whether it is finished. He does not begin the next puzzle by himself. What does not work out like that goes on as a task, and so does a move he has made and cannot see.

  The island keeps out of the way of a ring, since what he shows may be right under it. The chat folds, unless the user
  has opened it since they last said something: they are about to write. What he has said beside the last ring is
  announced once that has gone. A question of another session waits in its line, because its card would unfold under a
  pointer that is about to press; one of his own hands does not wait.

  He begins only once he may use the whole Mac. Since macOS 27.3 an app can also be allowed to use some apps only:
  `AXIsProcessTrusted()` says yes from the first of them, and a click anywhere else goes nowhere without an error, so he
  asks for every application. There is no prompt and no switch for that any more, but a list with a "+" and a button that
  the system calls by another name in every language; the card and the menu quote it from System Settings itself. What the
  user does there takes a while: he waits four minutes, and they are not taken off the task's five.

  The gate's rule: an action is judged by what it lands on at that moment, never by what he remembers of the steps
  before, and where a key can run something nothing is free. The lists say what is free, and what is on none of them asks
  or goes to the fast model: a list of what is dangerous is never long enough.

  - *Where a key can run something*, every key, text, paste, click and drag asks: terminals (also one inside a page),
    launchers, script apps, code editors, the apps of other agents, which carry out what is written to them, the
    screens of other computers, the system's own dialogs, System Settings, Control Center, Finder and the file panels.
    Two things are free in the last four, since neither opens a file or touches what is selected: a plain click on a
    row, a cell, a file, a text or a field, which selects it or turns a page (in the sidebar of System Settings on
    macOS 27 that is a button, known by the list it is in), and the keys for a new folder, window or tab, for back,
    forward and up, and for the ways to list the files. A question about a prompt sends the user to the line
    itself, and in a question the system's dialogs are "macOS": nobody knows the helpers behind them by name. An app
    missing from this list loses the lock and is treated like any other: what follows still holds there.
  - *In the Calculator nothing asks* but its menus and its shortcuts: a sum sends, runs and loses nothing. Nor does a square
    of the board in the Mac's own Chess.
  - *Everywhere else he asks before* pressing anything whose name says that it sends, pays, deletes, installs, signs in,
    runs or quits something, or that is a program; a shortcut that quits, logs out or deletes; a Return, also one inside
    typed text, that presses such a button or, outside a text field, one he cannot find out; a Return in an address bar
    that he cannot read or that holds neither words nor a web address; Delete and letters while something other than a
    text has the keyboard; text into a field of one line whose name can mean a secret code and a harmless one as well;
    more than one press at once, or a key held down, except to move around or to delete in a text field; cmd, ctrl
    or alt held during a click or a drag; a drag, unless it begins and ends on one and the same thing with a name; a
    paste, unless it is the text he copied himself last in this task and goes into a text field (what is on the clipboard
    he then quotes, but not where macOS itself would first ask whether he may read it); a press or a text,
    without the pointer, in a window behind the front one, unless it goes into what has the keyboard; quitting an app; and
    `open`, but for what is checked or free below.
  - *The fast model checks, and a check that fails asks*: a Return in any other field, a search field too, since a list
    of commands runs the first one it finds, but not a line break in what he types into a document in TextEdit, Notes,
    Stickies, Pages, Keynote or Word, where it is a new line (a Return by itself may be meant for a sheet that is still
    coming up); ↑ and ↓ in a field of one line, where a browser fills in what it has saved
    about the user; a shortcut or a button he does not know; letters in an app that does not say what has the keyboard; a
    web address that he opens, or that a Return or a click may open; a link that another app opens (`shortcuts:` runs
    what it names); a row or a label named like a file that is no plain document. It hears the kind of action, the name
    of what it lands on, the app, the window's title (which tells a form from a chat), the task and what kind the last steps
    were; never what stands in a field, only how long that is, whether it has several lines (there a Return begins a new
    one, but in a chat it sends), and of an address only the site and the length. That a document is saved is no reason to ask where the user's own words want it saved. It
    answers yes or no and nothing more: others wrote what it reads, so no sentence of its own gets into a question. A model
    on the user's own machine is not asked, they are: the ones that fit there let a "Send" or a "Publish" pass now and then.
  - *Free everywhere*: looking, scrolling, pointing and waiting; opening a folder or a plain document (a list of
    endings) in the usual folders with its usual app, an installed app, unless it came from the web and the user has
    never agreed to open it, and a `mailto:` link, which only makes a draft.
  - *Free outside those places*: a right click, except in a menu, where it chooses; moving around by key, and in a text
    editing it so that it can be undone; copying and undoing; opening and closing windows and tabs; the three buttons at
    the corner of a window; text into a text field; words looked up in an address bar; buttons like Back, Close and
    Cancel; opening a menu; labels and links, unless their names say one of the things above.
  - *Refused, whatever the answer*: anything in a password manager; text, a paste or a drop into a password or code
    field or into the system's dialogs; a click on a window of Tishka's own, except that the island makes way; Tishka's own shortcuts, one of which
    turns the microphone on; and whatever takes a question too long to be shown to its last word. A question about a
    Return shows all that stands in the field, or says how much there is to read or that he cannot read it, and never a
    part as if it were the whole.
  - *The user's own command in so many words* ("press cmd+s", "quit Mail") needs no second yes, unless the key pastes or
    runs something in the places above, or quits, logs out or deletes, or the file or app he wants opened is none of the
    free ones. A Return in an address bar opens a plain web address without one, as "open example.com" does. Nor does a button he has named, whatever it does: that is his to know. It asks all the same where its name
    says that it sends, pays, deletes, replies or signs in, because the voice may be anybody's; where it is a program or a
    link that leads to another app; in the system's own dialogs; and in the places where a key can run something also if it
    says "OK", "Run" or "Allow". Where the fast model would be asked, he is: about a Return in a field of several lines,
    say, because in a chat it sends, but not where the field is called a search, as Google's own is.
  - *What no rule can see*, and is accepted: a thing that Accessibility has no name for; an app missing from the lists of
    places and of password managers; a link or a label that does not say in English or Russian what it does; the name a
    page gives a button or a field, which the fast model reads; a page that shows another row in the element of the last
    one, or changes in the instant between the last look and the press; the grey line a browser offers under a field; words
    typed into a page, which may read them before they are sent; and a swipe to another full-screen app right after he
    pressed something, which passes for his own doing.
- **Ambient.** Native probes, event-driven where the system offers events (battery, calendar changes, player
  notifications, the microphone's switch); no process spawned but the command that lists the sessions. Meeting reminders
  only for events that have not started; the camera check is opt-in and only for meetings with a call link. Focus is an
  explicit state machine. The agent scan reads processes with libproc and keeps working folders out of ids and off disk.
  A mute goes with the user from one microphone to the next and through a restart. One that he only finds muted says
  nothing of the next, and what another hand does with the switch he says only where it undoes the user's mute.
- **Not in v0.1.** Update check and news (nothing phones home), neural voices, Whisper, tab-precise terminal
  focus (but for background sessions in Warp), approving a Claude Code permission from the notch, a Linux shell, and on
  Windows whatever is not named in section 1.

### A model on your own machine

Ollama needs no settings: `ollama pull qwen3-vl:8b-instruct`, and he finds it. He asks it in its own form, where a request
can say how long the context has to be (16,384 tokens): by itself Ollama gives 4096 on most Macs, and one step of his hands
in a full window is longer. For another model, or another server that speaks OpenAI's chat completions, quit him, write its
address and the model's name into `~/.tishka/settings.json`, and open him again. For LM Studio, where the context (16,000
tokens or more) is set as the model is loaded:

```json
{ "localURL": "http://localhost:1234/v1/", "localFast": "the model's name there" }
```

`localStrong` can name a larger one for his hands. Whichever does that work has to see pictures and call tools.

What to expect of one: he talks, and `qwen3-vl:8b-instruct` led to a setting when it was asked where that is, in English and
in Russian. Work is another matter. In December 2026 five models that fit on an ordinary Mac were given sums to work out in
the Calculator and a form to fill in (`qwen3-vl` with 4 and 8 billion parameters, `gemma4:12b`, `mimo-v2.6:9b`,
`ornith-1.5:9b`), and none got to the end; only `qwen3-vl` hits what it means to click. For that he needs Claude or Gemini.
`Tests/TishkaCoreTests/Brain/RealModelTests.swift` puts the same questions to any model you name, Claude's among them.

## 6. Privacy and security

- Nothing leaves the Mac except what goes to the model the user chose: their message with the chat before it, a note of
  the moment (the time, the sessions, the Mac's state) and what they wrote in `me.md` and `soul.md`; dictated text to tidy
  up, with the name of the app it goes into; and what a look at the screen takes. For his hands that is what
  Accessibility reads in the windows of the app they work in, those behind included (never a password field), with a
  picture where that is not enough, and after a wait. A picture leaves out the windows of password managers. With Claude this may go out in a
  pause in the middle of a spoken sentence, before it is known to be over, and for one that then goes on differently.
- The island shows a folder name, a redacted first line of the prompt and short tool lines, and while his hands work the
  names of what they press, redacted too. No file contents, no command output, no transcripts.
- On disk: settings, keys (0600), the log (no payloads, prompts or keys), session tiles with their titles, the
  microphones he has muted with the level of each, the day of the last disk warning, the process and the link of
  his tab in the terminal, and the two files the user may write, `me.md` and `soul.md`. Of the settings he writes only what was changed, over what the file holds, and keeps what
  he does not know; a file that is not JSON is put aside as `settings.json.broken`. What is edited there by hand counts
  from the next start.
- The hook socket accepts JSON events only; it cannot be used to drive the app.
- Windows has no `0600`. What Tishka keeps there is as private as the user's profile is.
- A link that came from outside (a pull request, a calendar event) is opened only if it is http(s). What his hands open
  goes through their gate.
