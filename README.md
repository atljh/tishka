<p align="center">
  <img src="docs/assets/tishka.png" width="148" alt="">
</p>

<h1 align="center">Tishka</h1>

<p align="center">
  <b>A quiet light in your Mac's notch that keeps an eye on your AI coding agents.</b>
</p>

<p align="center">
  <a href="https://github.com/atljh/tishka/actions/workflows/macos.yml"><img src="https://github.com/atljh/tishka/actions/workflows/macos.yml/badge.svg" alt="macOS build"></a>
  <a href="https://github.com/atljh/tishka/actions/workflows/linux.yml"><img src="https://github.com/atljh/tishka/actions/workflows/linux.yml/badge.svg" alt="Linux build of the core"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/dependencies-0-30d158" alt="no dependencies">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-0a84ff" alt="MIT license"></a>
</p>

<p align="center"><a href="README.ru.md">Русский</a></p>

<p align="center">
  <img src="docs/assets/hero.webp" width="860" alt="Tishka in the notch: at rest, when a session finishes, and when one needs you">
</p>

You start three agents, turn to something else, and come back to find that one of them has been waiting for your
"yes" since the first minute. Тишка (*TEESH-ka*, "the quiet one") watches them for you.

- **He sees every Claude Code session**, the ones in the background too, by the names they have. Nothing to set up.
- **While they work, he stays out of the way:** a small light and nothing else. He moves when
  something happens; the rest of the time he only breathes.
- **When one finishes, he says which.** One line for four seconds, then quiet again.
- **When one needs you, he grows into a card** you will not miss. One click brings its app forward; a session in the
  background opens in a tab of its own.
- **Point at him to see what each is doing**, for how long, whether its tests failed or its pull request is ready.

No notch? He lives in a small capsule in the menu bar.

## Pick his light

<p align="center">
  <img src="docs/assets/looks.webp" width="840" alt="The seven looks side by side, going through the same moods">
</p>

In the picture, from the left: the five balls of light above, the two pairs of eyes below.

| | |
|---|---|
| **Whirl** | A ball of energy with streams whirling inside it. The one he starts with. |
| **Aurora** | Soft lights flowing through one another. |
| **Pulse** | One ring of light. The quietest. |
| **Ember** | A living flame. |
| **Wave** | Ribbons of light that move like a voice. |
| **Gaze** | Two coals in the dark: at work each pupil draws into a blade, and the light runs out through the iris. Or the eyes wear [a pattern of your own](docs/DESIGN.md#a-pattern-of-your-own). |
| **Horizon** | Two eclipses: light that bends round a black sun. |

Any colour, and three ways to move: calm (at rest, a slow breath now and then), lively, or cross-fades only. What the
colours mean never changes: yellow needs you, green is done, red went wrong. Menu bar icon → **Appearance…**

## Light, in the other sense too

| | |
|---|---|
| **Processor** | under 1 % of one core while sessions work beside him, next to nothing when they rest |
| **Memory** | 30 MB in Activity Monitor |
| **Disk** | 5 MB |
| **Processes** | one, native, with no dependencies |

<sub>Measured on an Apple M5 Pro with macOS 27, over half an hour beside real Claude Code sessions. `scripts/measure.sh`
does it on yours. Not counted, for it runs outside of him: the `curl` in each of his hooks, some 5 ms, and Claude Code's own
command that lists its sessions, some 70 ms each time he asks.</sub>

## Install

He runs on macOS 14 and later. To build him you need Swift 6.2 or later, which comes with Apple's Command Line Tools
(`xcode-select --install`) on macOS 15.6 and later. Xcode is not needed.

```sh
git clone https://github.com/atljh/tishka && cd tishka
scripts/build-app.sh
open dist/Tishka.app
```

Your sessions are there at once, from Claude Code 2.1.169 on. To let him see what each is doing as it happens, choose
**Connect Claude Code** in his menu. That adds one entry per event to `~/.claude/settings.json`, leaves every other byte
of it alone and keeps a backup beside it; **Settings → Claude Code** takes exactly those entries out again.

The same from a terminal:

```sh
alias tishka="$PWD/dist/Tishka.app/Contents/MacOS/tishka"
tishka install     # connect Claude Code; `tishka uninstall` takes it back
tishka status      # what is connected, and whether he is running
tishka demo        # a short made-up story of two sessions
```

If your shell sets `CLAUDE_CONFIG_DIR`, connect from the terminal: only there does he learn where those settings are.

Codex, Cursor, OpenCode, Copilot, Gemini and Antigravity have no list of their own to read: he notices them by their
processes and shows whether they work or rest.

## What else he can do

Everything here is optional. He asks for a permission only when you first use what needs it, or tells you where to
allow it.

- **Chat.** Click him or press <kbd>⌥</kbd><kbd>⇧</kbd><kbd>Space</kbd>, and type or talk. He answers with Claude or
  Gemini if you give him a key, with a model on your own machine (Ollama, or [LM Studio and
  others](docs/DESIGN.md#a-model-on-your-own-machine)), or with Apple's on-device model (macOS 26 and later, with Apple
  Intelligence on), which needs neither a key nor the network. What he should know about you goes into
  `~/.tishka/me.md`, how he should talk into `soul.md`.
- **Voice.** Hold <kbd>fn</kbd> to dictate into any app; press <kbd>⇧</kbd><kbd>⌘</kbd><kbd>Space</kbd> to talk without
  touching anything.
- **Hands.** Ask him to do something on the Mac. He looks at the screen, clicks and types, shows every step, and asks
  before anything that matters. Correct him as he goes ("no, the next one"), by voice or in the chat. While your own
  hands are at the mouse or the keyboard his wait; <kbd>Esc</kbd> twice stops him. It takes a model that sees pictures:
  Claude, Gemini, or a local one with vision.
- **"Where is it?"** Ask where something is or how it is done, and he shows you on your own screen: a ring round the
  control, two words beside it, and once you have pressed it, the next one. Here he presses nothing himself.
- **Your day.** The next meeting with its link, the song that is playing, a focus timer, and a word when the battery,
  the memory or the disk runs low, or it is time for bed. What you do not want can be switched off.
- **Awake while they work.** The Mac does not fall asleep by itself in the middle of a session, as long as its lid is
  open.
- **Microphone off with one shortcut:** <kbd>⌥</kbd><kbd>⇧</kbd><kbd>M</kbd>. An app set to another microphone still
  hears you.

## How it works

```text
Claude Code's session list ─┐
Claude Code's hooks ────────┤
other agents' processes ────┼─▶ events ─▶ rules ─▶ one value ─▶ the island
calendar, music, battery ───┤
chat, voice ────────────────┘
```

Hooks arrive over a Unix socket in your home folder: no server, no port, no account. Every rule lives in a portable
core that knows nothing of the Mac, is tested without a screen, and also builds on Linux; the Mac part draws and
listens. The looks are code as well: vector light computed from the time and the mood, with no images and no engine.
[docs/DESIGN.md](docs/DESIGN.md) is the map.

## Privacy

- No analytics, no update checks, no account. All that ever leaves the Mac is what he sends to a model in the cloud, and
  only if you give him a key for one:
  - your message with the chat before it, the time, the state of your sessions and of the Mac, and what you wrote in
    `me.md` and `soul.md`;
  - dictated text to tidy up, with the name of the app it goes into; this can be switched off;
  - while he does something on the Mac for you, at every step what the windows of that app say, those behind included:
    titles, buttons, and how each text begins and ends, never a password field;
  - when he has to look at the screen, a picture of it, without the windows of password managers. He says so when he
    does.

  With a model on your own machine nothing leaves it.
- The island shows names of folders and sessions, the redacted beginning of a prompt, and short lines such as
  "editing Island.swift". Never what is in a file, what a command printed, or a transcript.
- The socket takes events and nothing else. It cannot be used to steer the app, and a web page cannot reach it.
- Speech is recognised on this Mac.

## Contributing

Issues and pull requests are welcome: [CONTRIBUTING.md](CONTRIBUTING.md) says how to build and test, and what a good
change looks like.

## Thanks

To [Sourav Dey](https://github.com/Souravdey777) for [Bob the Notchling](https://github.com/Souravdey777/notchling),
the companion for coding agents that had this idea first. Tishka is written from scratch and shares none of its code.

## License

[MIT](LICENSE)
