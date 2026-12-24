# Tishka: design

Tishka (Тишка, "the quiet one") is a small house spirit who lives in the Mac's notch and watches your AI coding
agents. He stays out of the way while they work, tells you when one finishes, and grows into a card only when one
of them needs you. He can also chat, take dictation, and use the Mac for you.

It is a from-scratch native take on [Bob the Notchling](https://github.com/Souravdey777/notchling) (MIT): the same
idea, none of its code, and three goals the reference does not have.

| Goal | Budget | Reference (measured on the same Mac) |
|---|---|---|
| Quiet | 0 % CPU at rest: no timers, no polling loops, no redraws while nothing changes | about 15 % of a core, six processes |
| Light | under 60 MB of memory, under 10 MB on disk, one process, zero dependencies | about 265 MB, 258 MB runtime |
| Beautiful | one black shape that grows out of the notch; system fonts and colours; motion with a reason | a web page in a transparent window |

Cross-platform comes second: macOS and its notch first, but everything that is not a system call is written so it
builds on Linux and Windows.

## 1. Shape of the code

One Swift package, no third-party code, three targets.

| Target | What | Builds on |
|---|---|---|
| `TishkaCore` | Every rule and every decision: events, the island's logic, hooks, the hook server, the mascot as vector data, model clients, the pure halves of voice, hands and ambient. Foundation only. | macOS, Linux, Windows |
| `TishkaKit` | The Mac: the island's window and views, menu bar, permissions, microphone, speech, Accessibility, calendar, processes. | macOS |
| `tishka` | The binary. With a command it is a CLI (`tishka install`, `tishka status`…); without one it is the app. | everywhere (CLI), macOS (app) |

Rules for `TishkaCore` (the Linux CI job enforces them):

- `import Foundation` only, plus `Observation`, and `FoundationNetworking` / `FoundationXML` behind `#if canImport`.
  `CGPoint`, `CGRect` need `#if canImport(CoreGraphics) import CoreGraphics #endif` on Apple platforms.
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

Each directory has one owner; nothing outside it changes without the lead.

| Directory | Contents |
|---|---|
| `Sources/TishkaCore/Base` | App names, paths, log, localisation, order-preserving JSON, vector canvas (paths, gradients, blur, additive blending). **Frozen.** |
| `Sources/TishkaCore/Island/IslandEvent.swift`, `IslandSnapshot.swift` | The island's inputs and output. **Frozen.** |
| `Sources/TishkaCore/Island/Island.swift` + `Island/Logic/` | The island's logic (public API frozen, body owned by *island-logic*). |
| `Sources/TishkaCore/Settings` | `Settings`, `SettingsStore`. **Frozen.** |
| `Sources/TishkaCore/Brain/LLM.swift` | `LLMClient` and its types, `HandsPort`, `ChatPort`, `AmbientMood`. **Frozen.** |
| `Sources/TishkaCore/Mascot` | Tishka's looks. `Mascot.swift`, `Look.swift` and `Motion.swift` are the contract (**frozen**); each form lives in its own directory (`Whirl/`, `Aurora/`, ...) behind the same four members. |
| `Sources/TishkaCore/Hooks`, `Server`, `CLI` | Hook payload to events, the socket server, the installer, the CLI (*hooks*). |
| `Sources/TishkaCore/Brain` (other files), `Sources/TishkaKit/Brain` | Keys, providers, router, chat, on-device model (*brain*). |
| `Sources/TishkaCore/Menu`, `Sources/TishkaKit/Shell` | Menu model; status item, permissions, hot keys, app focus, login item (*shell*). |
| `Sources/TishkaCore/Ambient`, `Sources/TishkaKit/Ambient` | Nudges, meetings, music, focus timer, keep-awake, mic mute, agent scan (*ambient*). |
| `Sources/TishkaCore/Voice`, `Sources/TishkaKit/Voice` | Endpointing, hands-free loop, dictation; capture, speech, paste (*voice*). |
| `Sources/TishkaCore/Hands`, `Sources/TishkaKit/Hands` | Instant commands, the task loop, risk; screen, Accessibility, input (*hands*). |
| `Sources/TishkaKit/Island` | Window, views, mascot view, chimes, offscreen renderer (*island-ui*). |
| `Sources/TishkaKit/App`, `Sources/tishka` | Wiring (the lead). |
| `Tests/TishkaCoreTests/<Feature>`, `Tests/TishkaKitTests/<Feature>` | Tests, by feature. |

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

### What each feature exposes (for the wiring)

Names and shapes the wiring relies on. Bodies and anything not listed are the owner's business.

```swift
// hooks (Core)
public final class HookMapper { public init(); public func events(for payload: JSONValue, app: String?, term: String?) -> [IslandEvent] }
public final class EventServer {            // Unix socket, POSIX, portable
    public init(socket: URL = Paths.socket, onEvents: @escaping @Sendable ([IslandEvent]) -> Void)
    public func start() throws; public func stop()
    public static func ping(socket: URL = Paths.socket) -> Bool      // is an instance answering?
}
public enum HooksInstaller { /* status(file:), install(file:), uninstall(file:) on a Claude Code settings file */ }
public enum CLI {   // nil: no command, start the app. `extra`: commands only the Mac build has (icon, snapshot)
    public static func run(_ arguments: [String], extra: [String: ([String]) -> Int32] = [:]) -> Int32?
}

// island-ui (Kit)
@MainActor public final class IslandWindowController {
    public init(island: Island, settings: SettingsStore)
    public func show(); public func hide(); public var isVisible: Bool { get }
}
public enum IslandRenderer { @MainActor public static func png(_ snapshot: IslandSnapshot, notch: Bool, scale: Double) -> Data? }
@MainActor public final class Chimes { public init(); public func play(_ chime: Chime) }

// shell (Core menu model + Kit)
public struct MenuState; public enum MenuAction; public func buildMenu(_ state: MenuState) -> [MenuItem]   // pure, tested
@MainActor public final class StatusItem { public init(state: @escaping @MainActor () -> MenuState, perform: @escaping @MainActor (MenuAction) -> Void); public func popUp() }
public enum Permissions { /* status, request, openSettings for microphone, speech, accessibility, screen, camera, calendar */ }
@MainActor public final class HotKeys { /* Carbon RegisterEventHotKey: register(_:handler:) -> Bool, unregister(_:) */ }
public enum AppFocus { @MainActor public static func activate(bundleID: String?, term: String?) -> Bool; @MainActor public static func activate(appNamed: String) -> Bool }

// ambient
@MainActor public final class Ambient {
    public init(island: Island, settings: SettingsStore); public func start()
    public var mood: AmbientMood { get }; public var track: Track? { get }; public var focusEndsAt: Date? { get }
    public func focus(_ on: Bool); public func music(_ command: MusicCommand) async -> Track?
}
@MainActor public final class ClaudeWatch { public init(settings: SettingsStore, onEvent: @escaping @MainActor (IslandEvent) -> Void); public func start()
    public func heard(_ event: IslandEvent) -> IslandEvent /* every hook event passes by */; public func open(_ session: String) async -> Bool }
@MainActor public final class AgentScanner { public init(settings: SettingsStore, onEvent: @escaping @MainActor (IslandEvent) -> Void); public func start() }
@MainActor public final class KeepAwake { public init(settings: SettingsStore); public func update(working: Bool) }
@MainActor public final class MicMute { public init(); public var state: MicState { get }; public func toggle() -> MicState }

// brain
public final class KeyStore: Sendable { public init(file: URL = Paths.keys); public func value(_ name: String) -> String? }
public final class LLMRouter: LLMClient { public init(settings: SettingsStore, keys: KeyStore, onDevice: (any LLMClient)? = nil) }
@MainActor public final class Brain: ChatPort {
    public init(llm: any LLMClient, island: Island)
    public var hands: (any HandsPort)?; public var ambientMood: @MainActor () -> AmbientMood
}

// voice (Kit)
@MainActor @Observable public final class Voice {
    public init(island: Island, settings: SettingsStore, chat: any ChatPort, llm: any LLMClient); public func start()
    public var speaking: Bool { get }                // also told to the island: `setSpeaking`
    public func talk(); public func cancel(); public var handsFree: Bool { get }; public func toggleHandsFree()
}

// hands (Kit)
@MainActor public final class Hands: HandsPort { public init(island: Island, llm: any LLMClient); public func answer(confirm id: String, approved: Bool) }
```

## 2. The island's rules

This section is the specification of `Island`. Constants are the reference's unless noted; **[ours]** marks a
deliberate difference.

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
   - mood `needsYou`: state waiting; the question is `text` (with `confirm` / `setup` for hands). A session
     already waiting keeps its question unless the new one is more specific (a second, generic "waiting for you"
     never replaces "needs your OK: …").
   - mood `done`: state done, unseen (hands: seen).
   - mood `failed` with `turnEnded`: state failed, unseen. Without it **[ours]**: only the activity changes; no
     failed mood, no chime, the session is still working.
   - `interrupted`: state idle, seen, question removed, no chime.
   - `sessionEnded`: remove the record, unless it is unseen or has a badge (then it stays until seen, dismissed or expired).
   - badge and `merged`: as the reference (a failure badge clears when tests or a build pass; a PR badge clears
     when that PR merges). A new badge marks the session unseen.
   - a bare event (session only) still counts as "it moved on" for a waiting session.
4. Every accepted event sets `stirredAt = now`.

Expiry, from `last`: unseen 24 h; done, failed or idle 10 min; otherwise 30 min. A session without a project gets
no tile (except hands) but can still ask a question.

### Questions

**[ours]** Questions queue: every waiting session keeps its own, none is forgotten. `snapshot.question` is hands'
confirm or setup if there is one, else the oldest waiting session's; `waitingCount` counts them all.

- A new question opens the card for 12 s (longer while the pointer is on the island), plays the `needsYou` chime
  and sets the mood. Then **[ours]** the card folds: the bar keeps a yellow line "Needs you · api" and the mascot
  keeps asking. The reference holds the big card open for as long as it takes.
- Reminders: every 30 s, three times: the chime again and the card open for 6 s.
- A hands confirm stays open until answered or its `deadline` passes; the snapshot carries when it was asked too, so
  the countdown bar is right however late the card shows. `answer(true/false)` calls `effects.answerConfirm(id,
  approved)` once and marks it answered; hands owns the timeout. When hands end (`done`, `failed`, or stopped) a
  confirm or checklist still pending goes with them. Two confirms in a row re-arm: `holdConfirmKeys(false)` between.
  `effects.holdConfirmKeys(true)` while a confirm is unanswered, `false` after. **[ours]** The global keys are
  ⌘↩ and ⌘⎋ and are armed 0.6 s after the card appears, so a key already on its way down cannot approve anything.
- `openQuestion`: `effects.focusSession(session, app)` (or `openPermissions` for setup); the session counts as
  seen and its card folds.
- The tile of a waiting session has no ×; a question goes away when it is answered, when its session ends, or
  **[ours]** when its tile is dismissed after the session has been silent for 30 min.

### Mood

One-shots and the queue are the reference's: fade 0.25 s, minimum show 1.2 s, at most 2 queued; priority idle and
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

1. `dictating`: "Dictating 0:07" (ticks once a second, the only periodic update the island has).
2. `message`: 4 s each. **[ours]** Messages queue (at most 3, the oldest dropped) instead of overwriting each
   other, are not lost while he sleeps or while a session waits, and never show under an open card.
   Sources: ambient nudges; hands results ("Done · Message sent", meta "6 steps"); and **[ours]** a coding
   session that finished or stopped: "api · Done", "api · Stopped" (the reference shows only the mascot).
3. `lasting`: a folded question ("Needs you · api", yellow) **[ours]**; else the soonest meeting still within
   10 min after its start ("Standup", meta "in 5m" / "now"); else the focus timer ("Focus", "12m left"); else the
   song playing ("Midnight City — M83"). A dismissed card still counts.
4. `asleep`: "zzz".

Tool activity of a coding session never reaches the line: it lives in the tile.

### Dots **[ours]**

`snapshot.dots`: one per live coding session that is working, waiting, or done / failed and unseen; most pressing
first (waiting, failed, done, working), at most 5. They show at rest, so a glance answers "is anything running,
does anything need me" without the pointer.

### Reveal, tiles, chat

- `hover(true)` reveals; `hover(false)` folds 0.4 s later **[ours: the reference folds 5 s after the pointer
  arrived, even if it is still there]**. `reveal(for:)` shows for that long without the pointer. While revealed
  the snapshot is refreshed when a minute counter would change, not every second.
- Tiles: live sessions and cards, ranked as the reference (waiting 0; meeting starting within 2 min 0.5; failure
  badge 1; PR badge 2; working 3; later meeting 4; done, idle, failed 5; music 5.5; focus 6), newest first within
  a rank, at most 8. `openTile`: a session is marked seen and focused (a PR tile opens the PR); a meeting opens
  its link; music toggles play; "Held back" shows what was held, then goes. `dismissTile` removes a session (it
  returns with its next event) or hides a card until it changes.
- `tapBar` **[ours]** opens the chat with its text field (the reference starts recording at once); again, or Esc,
  closes it. `talk` is the microphone button. A reply folds 30 s after it ends unless the pointer is on the
  island, the user is typing, or he is still reading it aloud (`setSpeaking`: the 30 s count from the last word).
  Typing cancels a voice question being recorded (`cancelVoice`). What the user said or typed is echoed by the brain
  alone (`chatHeard`), and only once it has accepted the message: a message refused because a turn is running must not
  touch the reply on screen. The voice uses `chatHeard` for partial transcripts while it listens. A notice ("I didn't catch that.") folds after 4 s.
- `summary`: "2 working · 1 needs you", "All quiet".

### Sounds, persistence, time

- Chimes on `needsYou` (and reminders), `done`, `failed` (turn ended), only when `sounds` is on, never for the
  chat's own replies.
- `stateFile`: sessions with project, title, state, badge and times, written atomically (mode 0600) at most every
  2 s. A waiting session is saved as done. Cards, questions and the chat are not saved.
- Every deadline is a `Date`. After each change the island computes the earliest pending one and hands it to
  `effects.schedule`. `tick()` is idempotent and safe to call at any time (the shell calls it on wake).
- `snapshot` is assigned only when it differs from the current one.

## 3. The island's look

One continuous black shape. At rest it is as small as it can be; it grows down and out when there is something to
show, and every state is the same shape at a different size. Dark always, whatever the system appearance.

**Where.** On a display with a notch the shape hugs the notch: same height (`safeAreaInsets.top`), an "ear" on
each side. Left ear: his face. Right ear: the status line, or the dots, or nothing. On a display without a notch
it is a capsule centred in the menu bar: height `max(22, menuBar - 6)`, vertically centred in the bar, the face
first, then dots or the line. Geometry comes from `NSScreen` (`safeAreaInsets`, `auxiliaryTopLeftArea`,
`auxiliaryTopRightArea`), never from a guess, and is recomputed when screens change.

**Open.** 420 pt wide (wider only if the notch demands it), bottom corners 24, content padding 14, sections in
this order, each present only when its data is:

1. Question: face 52 on the left; title (grey, 12, semibold), text (white, 15, semibold, up to 3 lines); button
   at the bottom right: "Open", or "Cancel ⌘⎋" and "Allow ⌘↩" over a 2 pt countdown bar that tracks the real
   `deadline`; for setup a two-row checklist and "Open Settings". A thin yellow outline on the whole shape.
2. Work: what he is doing (15, semibold), "Stop" on the right, "Step 3 · task" in grey 11 below, a quiet progress line.
3. Chat: what was heard (grey 12), the reply (white 14, grows to 6 lines then scrolls), then the input row: text
   field, microphone button, a chevron to close.
4. Tiles: one row each, 44 pt: mark (project dot or icon), title (13, semibold, one line) over the activity or
   subtitle (grey 11, one line), status at the right in its tint, × on hover. Emphasised rows get a tinted hairline.
   Above the first row, the summary in small grey capitals.
5. Hint: one grey line of key caps, only for features that are switched on and allowed.

**Tokens.** Background `#000`. Text white at 100 / 60 / 35 %. Accent `#0a84ff`, working `#64d2ff`, listening
`#ff9f0a`, done `#30d158`, attention `#ffd60a`, failed `#ff453a`, focus `#bf5af2`, music `#ff375f`, meeting
`#64d2ff`. A project's colour is `hsl(hue, 70 %, 55 %)` with `hue = (hash * 137.5) mod 360`, `hash = hash * 31 +
unit` over the project name. System fonts only.

**Motion.** Size changes follow `timingCurve(0.32, 0.72, 0, 1)` over 0.5 s; content fades in 0.2 s once the shape
has room for it; rows arrive 30 ms apart. With Reduce Motion: cross-fades only. Nothing loops at rest.

**Window.** One borderless, non-activating `NSPanel` above the menu bar, on all Spaces and over full-screen apps,
never in the window cycle, excluded from screenshots of other windows only if the user asks. Its frame is the
island's bounding box: clicks beside the island reach whatever is under it, with no global mouse monitor. It
becomes key only while the chat's text field is in use.

**Mascot.** Drawn from `Mascot.draw` through the vector renderer in a box as high as the bar minus 8 (52 in a
card) and `MascotForm.aspect` times as wide: a square, or two squares for a pair of eyes. The view asks `Mascot.stillFor` and stops its timeline while the answer is not zero. It keeps a `MascotTrail`: the
last few moods and stirs with their times, handed to the frame as `before`, so a change of mood or a stir in the
middle of one starts from exactly what was showing.

### Look **[ours]**

Tishka is a spirit, and has no one face: no cartoon character, no glyphs. He is light, and the user picks the
form it takes (`MascotForm`: a whirling ball of energy by default), its colour and how much it moves. Two forms are
a pair of eyes in the dark: in Gaze a ring of ink round each pupil opens into a turning storm, in Horizon light bends
round a black sun. They are drawn with the same means as the rest and are no more a cartoon than they are: lids of
light, but no brows, no lashes, no mouth, no sparkle. A form says everything with motion, size, brightness and
colour:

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

Rules for every form, checked by `MascotContractTests` and the render harness:

- **Pure.** The picture is a function of the `MascotFrame` alone: no state, no randomness (`Motion.hash`, `Motion.noise`).
- **Seamless.** A form computes a pose (numbers that mix) for each mood span and mixes them by `frame.blend(over:)`.
  Anything that turns or flows does so on the frame's own clock always, and a mood only decides how much of it
  shows: speed never changes, visibility does. Nothing pops, whatever follows whatever. Something happening in
  the middle of a mood (a stir) is a span of the same mood with the same start, blended in the same way: a form
  reads the mood and the stir from the spans, never from the frame directly.
- **Still when nothing happens.** `stillFor` is exact. Once settled, a form is perfectly still (`lively` off) and the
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
"reduced"; the system's Reduce Motion wins). The menu's Appearance submenu sets all three, with a live preview.

**Accessibility.** Every control has a label; a new question is announced; tiles are reachable by keyboard while
the panel is key; Increase Contrast is honoured.

## 4. Claude Code

### Its own list **[ours]**

`claude agents --json --all` is the supported way to see the sessions from outside, so he needs no hooks to show
them, those in the background included, by their names.

- `status` (what it does now) goes before `state` (where its work stands): a session that is answering may still be
  marked `blocked` from before.
- The command costs some 70 ms of CPU, so it runs when Claude Code writes in its `sessions` folder (FSEvents; what is
  in the files is its own business and is not read), at most every 3 s; besides, every 15 s while a session works or
  waits, every minute otherwise.
- What was over before he came is old news: no tile, no chime.
- Hooks are quicker and know more, so they go first. For a session whose hooks speak, the list adds only what they
  cannot tell or missed, and nothing in the 3 s after a hook spoke: a list is a look at a moment that has passed.
- "Open": a background session opens in a new tab of the terminal Claude Code is open in (`claude attach`, by way of
  a small `.command` file: no permission needed), any other by bringing its window forward.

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
- Events: the reference's ten, plus `SessionEnd` (the tile leaves with the session) and `Interrupt` (Esc ends the
  turn without `Stop`). Each is written only where the installed Claude Code knows it (`HooksInstaller.since`): before
  2.1.101 one unknown name makes Claude Code ignore the whole settings file. When the version cannot be read, 2.1.101
  is assumed.
- `Notification` is filtered by `notification_type`: only the ones that mean "waiting for you" become questions, and
  they carry no text of their own, so they never replace a question that says more. A `Stop` with helpers still
  running is not the end: the session goes on working, "waiting for helpers".
- The installer keeps every byte that is not ours (`JSONPatch` writes into the original text), refuses a file it
  cannot read with certainty (broken, with comments, or with `hooks` or an event written twice), keeps a backup, and
  coexists with the reference's `#bob` hooks. It is run by the user (`tishka install`, or the menu), never silently.
- Raw payloads are parsed and mapped off the main actor and dropped at once. Only the mapped `IslandEvent`
  travels. Nothing from a payload is logged.

## 5. Brain, voice, hands, ambient: decisions

Each feature's behaviour is the reference's unless listed; the complete behaviour specs live with the people who
build them.

- **Providers.** Claude, Gemini, a local OpenAI-compatible server, and **[ours]** Apple's on-device model (macOS
  26+, no key, private, text only). `provider = "auto"` picks the first that can answer, in that order. Keys live
  in `~/.tishka/.env` (mode 0600); the process environment wins; a key is read at each request, never logged.
  Provider, model and endpoint are fixed for the length of a turn.
- **Chat.** One loop for every provider, with capabilities instead of branches. Five tool rounds at most, one
  tool at a time. History: 20 turns, in memory only. The claims check runs for providers that do not stream.
- **Voice.** Apple speech on device, streaming, in the user's language; `AVSpeechSynthesizer` for replies. One
  audio engine and one arbiter: dictation over a question over hands-free. Noise is "no letter or digit in any
  script" (the reference treats all non-Latin speech as noise). No Whisper, no neural voices: zero dependencies.
- **Dictation.** Hold fn (or right ⌥). The front app is read at key-down by bundle id. Paste restores the
  clipboard only if it is still ours, marks the item transient, and refuses while secure input is on.
- **Hands.** Start on the strong model. Everything consequential asks first; "yes" by voice must be a clear yes.
  Needs a provider that sees images.
- **Ambient.** Native probes, event-driven where the system offers events (battery, thermal state, calendar
  changes, player notifications); no processes spawned. Meeting reminders only for events that have not started;
  the camera check is opt-in and only for meetings with a call link. Focus is an explicit state machine.
  The agent scan reads processes with libproc and keeps working folders out of ids and off disk.
- **Not in v0.1.** Update check and news (nothing phones home), neural voices, Whisper, tab-precise terminal
  focus, approving a Claude Code permission from the notch, Windows and Linux shells.

## 6. Privacy and security

- Nothing leaves the Mac except what the user sends to the model they chose.
- The island shows a folder name, a redacted first line of the prompt and short tool lines. No file contents, no
  command output, no transcripts.
- On disk: settings, keys (0600), the log (no payloads, prompts or keys), and session tiles with their titles.
- The hook socket accepts JSON events only; it cannot be used to drive the app.
- Links are opened only if they are http(s); apps are activated by bundle id.
