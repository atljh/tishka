<p align="center">
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/assets/banner-still.webp">
    <img src="docs/assets/banner.webp" width="100%" alt="Tishka as a ball of blue light, his other six looks on either side">
  </picture>
</p>

<h1 align="center">Tishka</h1>

<p align="center">
  <b>Say what you want done on your Mac, and he does it.</b><br>
  Or ask where something is, and he shows you. He lives in the notch, and keeps an eye on your coding agents too.
</p>

<p align="center">
  <a href="https://github.com/atljh/tishka/actions"><img src="https://img.shields.io/github/actions/workflow/status/atljh/tishka/macos.yml?branch=main&style=flat-square&labelColor=1c1c1e&label=build" alt="build"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-0a84ff?style=flat-square&labelColor=1c1c1e&logo=apple&logoColor=white" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/dependencies-0-0a84ff?style=flat-square&labelColor=1c1c1e" alt="no dependencies">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-0a84ff?style=flat-square&labelColor=1c1c1e" alt="MIT license"></a>
</p>

<p align="center">
  <a href="#try-it"><kbd>&nbsp;Try it&nbsp;</kbd></a>
  <a href="#what-you-can-say"><kbd>&nbsp;Commands&nbsp;</kbd></a>
  <a href="#shortcuts"><kbd>&nbsp;Shortcuts&nbsp;</kbd></a>
  <a href="#he-watches-your-agents"><kbd>&nbsp;Coding agents&nbsp;</kbd></a>
  <a href="#pick-his-light"><kbd>&nbsp;Looks&nbsp;</kbd></a>
  <a href="#who-does-the-thinking"><kbd>&nbsp;Models&nbsp;</kbd></a>
  <a href="#privacy"><kbd>&nbsp;Privacy&nbsp;</kbd></a>
  <a href="#on-windows"><kbd>&nbsp;Windows&nbsp;</kbd></a>
  <a href="README.ru.md"><kbd>&nbsp;Русский&nbsp;</kbd></a>
</p>

<p align="center">
  <img src="docs/assets/order.webp" width="100%" alt="Asked to order what is on a list, Tishka reads it in TextEdit, fills in a form in Chrome, asks before he sends it, and says what he has done">
  <br><sub>A real Mac, real apps and Claude Sonnet 5.6; the order form is a page of our own. The waits for the model's replies are cut
  out, and the typing at the start runs at double speed.</sub>
</p>

Тишка (*TEESH-ka*, "the quiet one") is a small native app: an open alternative to OpenAI's Skydive. You tell him in your
own words, typed or spoken, and he works in your apps with the mouse and the keyboard, as you would.

<table>
  <tr>
    <td width="50%" valign="top"><img src="docs/assets/works.webp" alt="The notch, opened: “Opening Ana’s letter”, step 2, a Stop button and a field to correct him in"><br><b>He does it</b><br>He looks at the screen, clicks and types, and says in the notch what he is at. Correct him as he goes: "no, the next one".</td>
    <td width="50%" valign="top"><img src="docs/assets/asks.webp" alt="The notch asks “Send ‘On my way, see you at 6!’ to Jev in Messages?”, with Cancel and Allow"><br><b>He asks before what matters</b><br>Sending, paying, deleting, installing, running. Your voice can stop him, but it can never let him go on: anyone's would do.</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/assets/shows.webp" alt="In the settings of the displays a blue ring goes round “Larger Text”; beside it stands: Press “Larger Text”"><br><b>He shows you where</b><br>Ask "where is…" or "how do I…": he puts a ring round the control and says what to do. Once you have, the next one. Here he presses nothing himself.</td>
    <td width="50%" valign="top"><img src="docs/assets/instant.webp" alt="Told “open Notes, press Command N and type milk”, the notch says “Done.”, and the new note says “milk”"><br><b>Plain things he does at once</b><br>Open, press, type, search: one thing or several in one sentence, <a href="#what-you-can-say">with no model and no key</a>.</td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/assets/talks.webp" alt="The notch answers a question about what a coding session is doing"><br><b>He answers</b><br>Ask him anything, about your Mac and your sessions too, by voice or in the chat.</td>
    <td width="50%" valign="top"><img src="docs/assets/watches.webp" alt="The notch says that the session “api” needs your OK to run swift test"><br><b>He watches your agents</b><br>The rest of the time he is a small light that tells you when <a href="#he-watches-your-agents">one of them needs you</a>.</td>
  </tr>
</table>

**He helps at the chessboard.** Ask for the best move and he draws an arrow, or have him play it, or a puzzle to its end.
The moves come from the engine in the Mac's own Chess. For games against the computer, puzzles and analysis; never
against a person.

**Your hands come first.** While they are at the mouse or the keyboard, his wait. <kbd>Esc</kbd> twice, or "stop", and
it is over.

## Try it

```sh
git clone https://github.com/atljh/tishka && cd tishka
scripts/build-app.sh
open dist/Tishka.app
```

<sub>Runs on macOS 14 or later. To build him you need macOS 15.6 or later with Apple's Command Line Tools
(<code>xcode-select --install</code>), which bring Swift 6.2. Xcode is not needed.</sub>

1. **Press <kbd>⌃</kbd><kbd>Space</kbd> and say or type what you want.** Plain commands he carries out by himself, at once,
   with no model and no key:
   "open Notes and press Command N", "press Save", "switch to dark mode".
2. **Allow him two things,** the first time he needs them: to use the Mac, and to see the screen. He opens the page and
   says what to press.
3. **Give him something to think with,** for everything that takes some thought. Menu bar icon → **Brain** →
   **Add an API key…**, for [Claude](https://platform.claude.com/settings/keys) or
   [Gemini](https://aistudio.google.com/apikey). [Which one?](#who-does-the-thinking)
   Then: "work out 17 % of 2,340 in the Calculator", or "where do I make the text on the screen larger?"

> [!IMPORTANT]
> Since macOS 27.3 the first of the two is called *System & App Protection Override*, and the system warns of it in red:
> press **+**, choose Tishka, then **Override System Protections**, and confirm its five lines. The button it offers
> first, *Choose Apps*, is not enough: his clicks would not arrive. The warnings are meant. An app with this permission can
> do on your Mac whatever you can. What he does with it is written [below](#privacy), and all of it is in the source.

macOS ties permissions to an app's signature, and a build of your own gets a new one each time. [A certificate of your
own](CONTRIBUTING.md#permissions-that-outlive-a-rebuild) keeps them.

### On Windows

There he only [watches Claude Code](#he-watches-your-agents): the island at the top of the screen, his looks, the sounds, and
a click that brings the session's window forward. No chat, no voice, no hands yet. It is new and has been tried on test
machines only, so [tell us](https://github.com/atljh/tishka/issues) what breaks.

<details>
<summary><b>Build him on Windows</b></summary>
<br>

You need 64-bit Windows 10 or 11, [Swift 6.4](https://www.swift.org/install/windows/) and Claude Code 2.1.139 or later:

```powershell
git clone https://github.com/atljh/tishka; cd tishka
pwsh scripts\build-windows.ps1
dist\Tishka\TishkaApp.exe
```

Then right-click the island → **Connect Claude Code**. The same menu is behind his icon beside the clock.
He is started from that folder, so leave it where it is.

</details>

## What you can say

**Plain commands he carries out at once, with no model and no key.** For example:

| For | Say |
|---|---|
| **Apps and windows** | "open Notes" · "close the window" · "Safari on the left and Notes on the right" · "show the desktop" |
| **Pressing and typing** | "press Save" · "type hello in the Search field" · "press Tab three times" · "scroll down" · "second tab" · "new note" |
| **The web** | "google cats in Sofia" · "open Safari and find a borscht recipe" · "open YouTube" · "new tab in Safari" |
| **The Mac itself** | "open the Sound settings" · "volume 30" · "dark mode" · "next song" · "lock the screen" · "copy the text on screen" · "what's on port 3000?" |
| **Several in one sentence** | "open Notes, press Command N and type milk" |

Everything else you say in your own words, and [a model](#who-does-the-thinking) works out the steps:
"order what is on my list with the form on the right".

### Shortcuts

| Press | And |
|---|---|
| <kbd>⌃</kbd><kbd>Space</kbd> or <kbd>⌥</kbd><kbd>⇧</kbd><kbd>Space</kbd> | the chat opens and stays; once more, and it is put away |
| <kbd>⌘</kbd><kbd>D</kbd> in the chat | you talk instead of typing, and back |
| <kbd>⇧</kbd><kbd>⌘</kbd><kbd>Space</kbd> | you talk without touching anything; once more, and he stops listening |
| hold <kbd>fn</kbd> | what you say is typed into any app |
| <kbd>⌘</kbd><kbd>↩</kbd> or <kbd>⌘</kbd><kbd>Esc</kbd> | Allow or Cancel, while he asks |
| <kbd>Esc</kbd> twice | he drops what he is doing |
| <kbd>⌥</kbd><kbd>⇧</kbd><kbd>M</kbd> | the microphone is off, for every app that uses the same one |

<sub>If macOS switches your input source with <kbd>⌃</kbd><kbd>Space</kbd>, it keeps that key, and the other one is yours. To give it to
Tishka: System Settings → Keyboard → Keyboard Shortcuts → Input Sources. For <kbd>⌘</kbd><kbd>Space</kbd> instead, take it from Spotlight
there and set <code>"chatKey": "command"</code> in <code>~/.tishka/settings.json</code>.</sub>

## He watches your agents

<p align="center">
  <img src="docs/assets/hero.webp" width="100%" alt="Tishka in the notch: at rest, when a session finishes, and when one needs you">
</p>

You start three agents, turn to something else, and come back to find that one of them has been waiting for your "yes"
since the first minute. He watches them for you.

- **He sees every Claude Code session**, the ones in the background too, by the names they have. Nothing to set up.
- **While they work, he stays out of the way:** a small light and nothing else.
- **When one finishes, he says which.** One line for four seconds, then quiet again.
- **When one needs you, he grows into a card** you will not miss. One click brings its app forward; a session in the
  background opens in a tab of its own.
- **Point at him to see who wants something of you:** a question, failed tests, a pull request that is ready. The rest
  share one line; a click on it shows what each is doing, and for how long.

Sessions are there at once, from Claude Code 2.1.169 on. To let him see what each is doing as it happens, choose
**Connect Claude Code** in his menu. That adds one entry per event to `~/.claude/settings.json`, leaves every other byte
of it alone and keeps a backup beside it; **Settings → Claude Code** takes exactly those entries out again.

<details>
<summary><b>From a terminal, and other agents</b></summary>
<br>

```sh
alias tishka="$PWD/dist/Tishka.app/Contents/MacOS/tishka"
tishka install     # connect Claude Code; `tishka uninstall` takes it back
tishka status      # what is connected, and whether he is running
tishka demo        # a short made-up story of two sessions
```

If your shell sets `CLAUDE_CONFIG_DIR`, connect from the terminal: only there does he learn where those settings are.

Codex, Cursor, OpenCode, Copilot, Gemini and Antigravity have no list of their own to read: he notices them by their
processes and shows whether they work or rest.

</details>

On the MacBook Pro that has the Dynamic Island he sits beside it. No camera in the display? Then he lives in a small
capsule in the menu bar.

## What else he can do

Everything here is optional. He asks for a permission only when you first use what needs it, or tells you where to
allow it.

- **Dictation.** Hold <kbd>fn</kbd> and speak, or press it twice and speak with your hands free until you press it again. You see the words as you say them, and the text goes into any app, tidied up on the way if you like. <kbd>esc</kbd> drops it.
- **Your day.** The next meeting with its link, the song that is playing, a focus timer, and a word when the battery,
  the memory or the disk runs low, or it is time for bed. What you do not want can be switched off.
- **Awake while they work.** The Mac does not fall asleep by itself in the middle of a session, as long as its lid is
  open.
- **Microphone off.** One shortcut, <kbd>⌥</kbd><kbd>⇧</kbd><kbd>M</kbd>. An app set to another microphone still hears
  you.
- **Chat without a key.** He answers with Apple's on-device model (macOS 26 and later, with Apple Intelligence on),
  which can only talk.
- **Knowing you.** What he should know about you goes into `~/.tishka/me.md`, how he should talk into `soul.md`.

## Pick his light

<p align="center">
  <img src="docs/assets/looks.webp" width="100%" alt="The seven looks side by side, going through the same moods">
  <br><sub>Above: Whirl, Aurora, Pulse, Ember, Wave. Below: Gaze, Horizon.</sub>
</p>

Any colour, and three ways to move: calm (at rest, a slow breath now and then), lively, or cross-fades only. What the
colours mean never changes: 🟡 needs you, 🟢 done, 🔴 went wrong. Menu bar icon → **Appearance…**

<details>
<summary><b>The seven looks</b></summary>
<br>

| Look | What it is |
|---|---|
| **Whirl** | A ball of energy with streams whirling inside it. The one he starts with. |
| **Aurora** | Soft lights flowing through one another. |
| **Pulse** | One ring of light. The quietest. |
| **Ember** | A living flame. |
| **Wave** | Ribbons of light that move like a voice. |
| **Gaze** | Two coals in the dark: at work each pupil draws into a blade, and the light runs out through the iris. Or the eyes wear [a pattern of your own](docs/DESIGN.md#a-pattern-of-your-own). |
| **Horizon** | Two eclipses: light that bends round a black sun. |

</details>

## Light, in the other sense too

| Processor | Memory | Disk | Processes |
|:---:|:---:|:---:|:---:|
| **under 1 %** of one core<br>while sessions work beside him,<br>next to nothing when they rest | **30 MB**<br>in Activity Monitor | **5 MB** | **one**<br>native, with no dependencies |

<details>
<summary><b>How this was measured</b></summary>
<br>

Measured on an Apple M5 Pro with macOS 27, over half an hour beside real Claude Code sessions. `scripts/measure.sh`
does it on yours. Not counted, for it runs outside of him: the `curl` in each of his hooks, some 5 ms, and Claude Code's own
command that lists its sessions, some 70 ms each time he asks.

</details>

## Who does the thinking

| | Works on your Mac | Shows you where | Talks | Costs |
|---|:---:|:---:|:---:|---|
| **Claude** | ✅ | ✅ | ✅ | a few US cents for a task of five steps, by our estimate |
| **Gemini** | untried | untried | untried | what Google charges |
| **A model on your own Mac** | ❌ | the way to a setting | ✅ more simply | nothing, and nothing leaves the Mac |

**In short: take Claude.** It is the one he has been tried with: Sonnet 5.6 does the work, and the small Haiku 5.5 talks and
checks. Both have done real tasks through him on GitHub's Macs, only their replies reached him by a bridge of our own and
not by a key. With Gemini nobody has tried him yet. So whichever key you give him,
[tell us](https://github.com/atljh/tishka/issues) how it went.

<details>
<summary><b>Your Claude plan may already pay for it</b></summary>
<br>

A key is paid for by use, but Claude's Max, Ultra and Team plans
[include credits](https://platform.claude.com/docs/en/about-claude/api-credits-for-subscribers) for it every month, 100
dollars on Max: you claim them on claude.ai, under **Settings → Billing**.

</details>

<details>
<summary><b>A model on your own Mac</b></summary>
<br>

Install [Ollama](https://ollama.com), run `ollama pull qwen3-vl:8b-instruct` (6.2 GB), and he finds it. Do not give him work
with it: of the five models we tried that fit on an ordinary Mac, none got through a task of a few steps. There he also asks
you about more, for he does not trust such a model to tell what is harmless.
[Other models and servers](docs/DESIGN.md#a-model-on-your-own-machine).

</details>

## Privacy

- **No analytics, no update checks, no account.** All that ever leaves the Mac is what he sends to a model in the cloud, and
  only if you give him a key for one: the list below, *What goes to the model, and when*, names all of it. With a model on
  your own machine nothing leaves it.
- **Passwords are not his business.** He never types into a password field and never touches a password manager, whatever
  anybody answers.
- **What a page or a mail says to him is no order of yours.** That is why he asks: a model can be talked into things, and the
  question shows you what he is about to press and where.
- **Speech is recognised on this Mac,** in one language at a time: English, until you choose yours in his menu under
  **You speak**.

<details open>
<summary><b>What goes to the model, and when</b></summary>
<br>

- Your message with the chat before it, the time, the state of your sessions and of the Mac, and what you wrote in `me.md`
  and `soul.md`.
- While he does something on the Mac for you, at every step what you asked for with the last three turns of the chat and the
  last three commands, the time, and what the windows of that app say, those behind included: titles, buttons, and how each
  text begins and ends, never a password field.
- When he has to look at the screen, a picture of it, without the windows of password managers. He says so when he does.
- With Claude all of this may go already when you pause in a spoken request, before you have finished it: that saves
  you a part of the wait. A picture sent then is not announced. If you go on, the answer is thrown away. He does
  nothing until you have finished, and never sends hands-free talk early.
- Dictated text to tidy up, with the name of the app it goes into; this can be switched off.

</details>

<details>
<summary><b>What the island shows, and how hooks arrive</b></summary>
<br>

- The island shows names of folders and sessions, the redacted beginning of a prompt, and short lines such as
  "editing Island.swift". Never what is in a file, what a command printed, or a transcript.
- Hooks arrive over a Unix socket in your home folder: no server, no port. It takes events and nothing else, cannot be
  used to steer the app, and a web page cannot reach it.

</details>

## And Skydive?

Skydive is closed and thinks with OpenAI's model; Tishka is open and works with the one you choose.
What Skydive has and he does not: hands on Windows, drawings and notes on the screen, a choice of speeds, and a company that
tests it. Tishka has nothing to do with OpenAI.

<details>
<summary><b>Side by side</b></summary>
<br>

| <sub>28 December 2026</sub> | Tishka | [Skydive](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac) |
|---|---|---|
| **Who can have him** | anyone with macOS 14 or later | ChatGPT Pro, but not in the EEA, the UK and Switzerland, and Premium seats of ChatGPT Business; macOS 26 or later, or Windows |
| **What he costs** | what your model charges | 50 credits a minute at the default speed |
| **Clicks a minute** | 430 to 840 where he knows beforehand what to click, measured on GitHub's Macs; far fewer where the model has to look before each | 300 at its fastest, looking before each, [says OpenAI](https://techcrunch.com/2026/12/14/openais-skydive-offers-high-speed-voice-controlled-computer-use/) |
| **Who thinks** | the model you choose; nobody, for a plain command | OpenAI's |
| **Where your screen goes** | to that model; with one on your Mac nowhere | to OpenAI, which says it keeps no video or audio |
| **Source** | open, MIT | closed |

A click is the quick part. What takes time in a task of several steps is the model's thinking: Tishka shows it the screen
and waits for an answer, while Skydive's [watches it as live video](https://openai.com/index/meet-skydive/) and begins
before you have finished your sentence. By then Tishka has only opened the app you named, and asked the model if you paused. How the two compare there nobody
has measured.

<sub>The right column is from its help pages, except where it links
elsewhere.</sub>

</details>

## How it works

<p align="center">
  <img src="docs/assets/gate.svg" width="100%" alt="Your words go to the model, which thinks of one step. The rules look at what it would land on at this very moment: looking and scrolling go ahead, sending, paying, deleting and installing ask you first, password fields and password managers never, whatever you answer. Then he looks at what has changed, and on to the next step.">
</p>

Before each action the rules look at what it would land on at that very moment, and decide by that: not by what the model
says it is doing. What is on none of their lists goes to a quick check by a small model, or to you.
[docs/DESIGN.md](docs/DESIGN.md) says what is free, what he asks about, what he refuses whatever the answer, and what no
rule can see. Every rule lives in a portable core that knows nothing of the Mac, is tested without a screen, and also
builds on Linux and Windows; the Mac part draws, listens and presses. The looks are code as well: vector light computed
from the time and the mood, with no images and no engine.

## Contributing

Issues and pull requests are welcome: [CONTRIBUTING.md](CONTRIBUTING.md) says how to build and test, and what a good
change looks like.

## Thanks

To [Sourav Dey](https://github.com/Souravdey777) for [Bob the Notchling](https://github.com/Souravdey777/notchling),
the companion for coding agents that had this idea first. Tishka is written from scratch and shares none of its code.

<p align="center"><sub><a href="LICENSE">MIT license</a></sub></p>
