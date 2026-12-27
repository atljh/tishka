# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Tishka is a native macOS app that lives in the notch: he uses the Mac on request (computer use through Claude, or Gemini,
which is untried; a local model only talks and shows where a setting is), watches coding agents, chats and takes dictation.
One Swift package, no third-party dependencies, no Xcode project.

## Commands

```sh
swift build
swift run tishka                      # the app; with a command (`install`, `status`, `demo`…) it is a CLI
scripts/build-app.sh                  # dist/Tishka.app, release build; --universal, --dmg

swift test                            # everything
swift test --filter TishkaCoreTests   # one target (or TishkaKitTests)
swift test --filter VectorTests       # one suite
swift test --filter TishkaCoreTests.VectorTests/hexColours   # one test

swift run tishka snapshot <dir>       # every state of the island as PNG: look at these after any visual change
```

- `--skip-build` tests whatever was built last, not your edits. Use it only right after `swift build --build-tests`, for
  example to run the two test targets at the same time.
- There is no linter. CI (`.github/workflows`) runs build and tests on macOS, on Linux for `TishkaCore` and the CLI, and on
  Windows, where it also packages the app and uses it (`scripts/check-windows.ps1`; screenshots among the run's artifacts).
- Building needs macOS 15.6 or later with the Command Line Tools (Swift 6.2 or later); the app runs on macOS 14, so newer
  APIs need availability checks. Linux CI uses Swift 6.2, which may refuse what a newer local compiler takes, and makes a
  release build too, because that optimizer has crashed on code a debug build accepts.
- `swift test` can exit with 0 when a test process ends too early. All tests ran only if there is one
  `Test run with … passed` line for each of the two test targets.
- macOS CI sets `LIBDISPATCH_COOPERATIVE_POOL_STRICT=1` (a single Swift concurrency thread). Set it to reproduce a hang
  seen only there: something is blocking a cooperative thread. Blocking work goes through `offMain` (`Base/OffMain.swift`).
- A second copy refuses to start while one is running. Set `TISHKA_HOME=<short path>` to give a development copy its own
  settings, keys, log and socket. `TISHKA_DEBUG=1` prints the log to stderr as well.
- `tishka install` and `uninstall` edit the user's real `~/.claude/settings.json`.
- The microphone, speech, calendar and the like need the app bundle, not `swift run`. An ad hoc signature loses its
  permissions with every rebuild; `TISHKA_SIGN_IDENTITY=Tishka scripts/build-app.sh` keeps them (CONTRIBUTING.md).
- Some tests run only when asked, through an environment variable named in a comment beside them, such as
  `TISHKA_TEST_MODEL=<model> swift test --filter RealModel` against a local model server.

## Architecture

`docs/DESIGN.md` is the specification, not background reading: section 2 is the island's rules, 3 its look, 4 the Claude
Code integration, 5 brain, voice, hands and ambient, 6 privacy. Read the section you are about to change, and change it
together with the behaviour. Where it and the code disagree, one of them has a bug.

| Target | Role |
|---|---|
| `TishkaCore` | Every rule and decision. Foundation (and `Observation`) only; has to build on Linux and Windows. |
| `TishkaKit` | The Mac: windows, menu bar, microphone, Accessibility, processes. Decides nothing. |
| `TishkaWin` | Windows: the island's window, tray icon, hook program. Decides nothing. `TishkaApp` is its app binary. |
| `tishka` | The binary: CLI with a command, app without one. |

Most features are split across the two libraries under the same directory name (`Hands`, `Voice`, `Brain`, `Ambient`,
`Island`): the logic in Core, declaring the closures or small protocols it needs from the system, and their implementation
in Kit. Tests mirror the directories and pass fakes.

**The island is a one-way loop.** Features post `IslandEvent`s to `Island` (Core, main actor), the only place that decides
what is visible. It produces one value, `IslandSnapshot`; the views draw that and send `IslandAction`s back. What the island
wants done outside itself goes through the closures in `IslandEffects`. Features never talk to views.

**`Sources/TishkaKit/App/Tishka.swift` makes every part and connects them.** Start there to trace a flow.

**Time is injected.** `Island` has no timers: it hands its next deadline to `effects.schedule`, and the shell calls `tick()`.
In tests `IslandRig` (and `VoiceRig`, `AmbientRig` for theirs) moves the clock and records the effects.

**Claude Code sessions come from two sources**: `claude agents --json` (`ClaudeWatch`) and hooks (`curl` to
`~/.tishka/hook.sock` → `EventServer` → `HookMapper`). Which of them is believed when is subtle; see DESIGN.md section 4.

**Hands has one gate for every action** (`HandsEngine+Gate.swift`, `RiskRules.swift`). It judges an action by what it would
land on at that moment, never by what the model says it is doing; what is on no list asks the user or goes to a check by
the fast model. Do not add a path to the mouse or keyboard that goes around it.

**The mascot is code.** Each look is a pure function of `MascotFrame` to a `VectorCanvas` in Core, painted by
`VectorPainter` in Kit. `MascotContractTests` checks the rules every look has to keep.

## Rules of this codebase

- Apple frameworks and the standard library only.
- In `TishkaCore`: no AppKit, SwiftUI or `os`, no `OSAllocatedUnfairLock` (use `NSLock`), no `URLSession.bytes(for:)`, no
  `Process` outside `CLI/`. `FoundationNetworking`, `FoundationXML` and `CoreGraphics` go behind `#if canImport`.
- Every user-facing string is `tr("English", "Русский")`, written where it is used. Tishka is "he". README.md has a Russian
  twin, README.ru.md.
- Nothing polls where the system offers an event, a timer exists only while something is pending, and nothing draws while
  nothing moves. A new timer needs a reason in the pull request.
- Never log hook payloads, prompts, screen contents or keys. Text from outside is redacted and truncated (by `Character`)
  before it is shown, and drawn verbatim, never as Markdown.
- Tests use Swift Testing (`import Testing`); XCTest does not come with the Command Line Tools. Tests must not touch the
  user's `~/.tishka` or `~/.claude`.
- A deliberate shortcut with a known ceiling gets a `// ponytail:` comment that names the ceiling.
