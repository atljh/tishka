# Contributing to Tishka

Thanks for looking. Tishka is small on purpose, and the best contributions keep it that way.

## Build and test

You need macOS 15.6 or later and its Command Line Tools (`xcode-select --install`), which bring Swift 6.2 or later. Xcode
is not required. What you build runs on macOS 14 and later.

```sh
swift build            # debug build
swift test             # all tests
swift run tishka       # run the app from the terminal
scripts/build-app.sh   # dist/Tishka.app, release build
```

The portable core also builds and is tested on Linux (`swift build && swift test`); CI runs both on every pull
request.

## How the code is laid out

[docs/DESIGN.md](docs/DESIGN.md) is the map: what lives where, the rules the island follows, and why things are the
way they are. Read it before a larger change. The short version:

- `TishkaCore` holds every rule and decision and depends on Foundation alone. It has to keep building on Linux.
- `TishkaKit` is the Mac: windows, the menu bar, the microphone, Accessibility. It decides nothing.
- The island is drawn from one value (`IslandSnapshot`) that the logic (`Island`) produces. Views never decide what
  is shown; features never talk to views.

## What a good change looks like

- **No dependencies.** Apple frameworks and the standard library only.
- **Quiet by default.** Nothing polls where the system offers an event, no timer runs unless something is pending,
  nothing draws while nothing moves. If your change adds a timer, say why in the pull request.
- **Tested where it thinks.** Logic is a pure function or takes its clock as a parameter, and comes with a test that
  fails when the rule breaks. Tests use Swift Testing (`import Testing`).
- **Both languages.** Every user-facing string is `tr("English", "Русский")`, written where it is used.
- **Private by default.** Nothing from a hook payload, a prompt or the screen is logged. Text from outside is
  redacted and truncated before it is shown.
- **Small.** The simplest thing that fully does the job. A deliberate shortcut with a known ceiling gets a
  `// ponytail:` comment that names the ceiling.

## Pull requests

Keep them focused, describe what a user would notice, and include a screenshot for anything visible
(`tishka snapshot <dir>` renders every state of the island to PNG files). Bug reports with the steps to reproduce
are as welcome as code.
