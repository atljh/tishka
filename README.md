<p align="center">
  <img src="docs/assets/tishka.png" width="148" alt="">
</p>

<h1 align="center">Tishka</h1>

<p align="center">
  <b>Say what you want done on your Mac, and he does it.</b><br>
  Or ask where something is, and he shows you. He lives in the notch, and keeps an eye on your coding agents too.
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
  <img src="docs/assets/order.webp" width="860" alt="Asked to order what is on a list, Tishka reads it in TextEdit, fills in a form in Chrome, asks before he sends it, and says what he has done">
  <br><sub>A real Mac, real apps and Claude Sonnet 5.6; the order form is a page of our own. The waits for the model's replies are cut
  out, and the typing at the start runs at double speed.</sub>
</p>

Тишка (*TEESH-ka*, "the quiet one") is a small native app: an open alternative to OpenAI's Skydive. You tell him in your
own words, typed or spoken, and he works in your apps with the mouse and the keyboard, as you would.

- **He does it.** He looks at the screen, clicks and types, and says in the notch what he is at. Correct him as he goes:
  "no, the next one".
- **Or he shows you where.** Ask "where is…" or "how do I…", and he draws a ring round the control, with two words beside
  it. Once you have pressed it, the next one. Here he presses nothing himself.
- **He asks before what matters:** sending, paying, deleting, installing, running. The answer is a click or
  <kbd>⌘</kbd><kbd>↩</kbd>. Your voice can stop him, but it can never let him go on: anyone's would do.
- **Your hands come first.** While they are at the mouse or the keyboard, his wait. <kbd>Esc</kbd> twice, or "stop", and
  it is over.
- **You choose who does his thinking:** Claude, Gemini, or, for talking and showing the way, a model on your own Mac.
- **The rest of the time he is a small light** that [watches your coding agents](#he-watches-your-agents) and tells you
  when one of them needs you.

## Try it

You need macOS 14 or later, and to build him macOS 15.6 or later with Apple's Command Line Tools
(`xcode-select --install`), which bring Swift 6.2. Xcode is not needed.

```sh
git clone https://github.com/atljh/tishka && cd tishka
scripts/build-app.sh
open dist/Tishka.app
```

1. **Give him something to think with.** Menu bar icon → **Brain** → **Add an API key…**, for
   [Claude](https://platform.claude.com/settings/keys) or [Gemini](https://aistudio.google.com/apikey). Which one, and
   what a model on your own Mac will do: [below](#who-does-the-thinking).
2. **Press <kbd>⌥</kbd><kbd>⇧</kbd><kbd>Space</kbd> and say or type what you want:** "work out 17 % of 2,340 in the
   Calculator", "switch to dark mode", "where do I make the text on the screen larger?" With
   <kbd>⇧</kbd><kbd>⌘</kbd><kbd>Space</kbd> you talk without touching anything.
3. **Allow him two things,** the first time he needs them: to use the Mac, and to see the screen. He opens the page and
   says what to press.

> [!IMPORTANT]
> Since macOS 27.3 the first of the two is called *System & App Protection Override*, and the system warns of it in red:
> press **+**, choose Tishka, then **Override System Protections**, and confirm its five lines. The button it offers
> first, *Choose Apps*, is not enough: his clicks would not arrive. The warnings are meant. An app with this permission can
> do on your Mac whatever you can. What he does with it is written [below](#privacy), and all of it is in the source.

macOS ties permissions to an app's signature, and a build of your own gets a new one each time. [A certificate of your
own](CONTRIBUTING.md#permissions-that-outlive-a-rebuild) keeps them.

## Who does the thinking

| | Works on your Mac | Shows you where | Talks | Costs |
|---|---|---|---|---|
| **Claude** | yes | yes | yes | a few US cents for a task of five steps, by our estimate |
| **Gemini** | untried | untried | untried | what Google charges |
| **A model on your own Mac** | no | the way to a setting | yes, more simply | nothing, and nothing leaves the Mac |

Claude is the one he has been tried with: Sonnet 5.6 does the work, and the small Haiku 5.5 talks and checks. Both have
done real tasks through him on GitHub's Macs, only their replies reached him by a bridge of our own and not by a key. With
Gemini nobody has tried him yet. So whichever key you give him, [tell us](https://github.com/atljh/tishka/issues) how it
went.

A key is paid for by use, but Claude's Max, Ultra and Team plans
[include credits](https://platform.claude.com/docs/en/about-claude/api-credits-for-subscribers) for it every month, 100
dollars on Max: you claim them on claude.ai, under **Settings → Billing**.

For a model of your own install [Ollama](https://ollama.com), run `ollama pull qwen3-vl:8b-instruct` (6.2 GB), and he finds
it. Do not give him work with it: of the five models we tried that fit on an ordinary Mac, none got through a task of a few
steps. There he also asks you about more, for he does not trust such a model to tell what is harmless.
[Other models and servers](docs/DESIGN.md#a-model-on-your-own-machine).

## And Skydive?

| <sub>25 December 2026</sub> | Tishka | [Skydive](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac) |
|---|---|---|
| **Who can have him** | anyone with macOS 14 or later | ChatGPT Pro, but not in the EEA, the UK and Switzerland, and Premium seats of ChatGPT Business; macOS 26 or later, or Windows |
| **What he costs** | what your model charges | 50 credits a minute at the default speed |
| **Who thinks** | the model you choose | OpenAI's |
| **Where your screen goes** | to that model; with one on your Mac nowhere | to OpenAI, which says it keeps no video or audio |
| **Source** | open, MIT | closed |

What Skydive has and he does not: Windows, drawings and notes on the screen, a choice of speeds, and a company that tests
it. <sub>Tishka has nothing to do with OpenAI. The right column is from its help pages.</sub>

## He watches your agents

<p align="center">
  <img src="docs/assets/hero.webp" width="860" alt="Tishka in the notch: at rest, when a session finishes, and when one needs you">
</p>

You start three agents, turn to something else, and come back to find that one of them has been waiting for your "yes"
since the first minute. He watches them for you.

- **He sees every Claude Code session**, the ones in the background too, by the names they have. Nothing to set up.
- **While they work, he stays out of the way:** a small light and nothing else.
- **When one finishes, he says which.** One line for four seconds, then quiet again.
- **When one needs you, he grows into a card** you will not miss. One click brings its app forward; a session in the
  background opens in a tab of its own.
- **Point at him to see what each is doing**, for how long, whether its tests failed or its pull request is ready.

Sessions are there at once, from Claude Code 2.1.169 on. To let him see what each is doing as it happens, choose
**Connect Claude Code** in his menu. That adds one entry per event to `~/.claude/settings.json`, leaves every other byte
of it alone and keeps a backup beside it; **Settings → Claude Code** takes exactly those entries out again.

<details>
<summary>From a terminal, and other agents</summary>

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

## What else he can do

Everything here is optional. He asks for a permission only when you first use what needs it, or tells you where to
allow it.

- **Chat.** He answers questions as well, about your Mac and your sessions too. Without a key he does it with Apple's
  on-device model (macOS 26 and later, with Apple Intelligence on), which can only talk. What he should know about you
  goes into `~/.tishka/me.md`, how he should talk into `soul.md`.
- **Some things at once, with no model and no key:** "open Notes", "dark mode", "next song", "lock the screen", "copy the
  text on screen", "what's on port 3000?"
- **Dictation.** Hold <kbd>fn</kbd> and speak: the text goes into any app, tidied up on the way if you like.
- **Your day.** The next meeting with its link, the song that is playing, a focus timer, and a word when the battery,
  the memory or the disk runs low, or it is time for bed. What you do not want can be switched off.
- **Awake while they work.** The Mac does not fall asleep by itself in the middle of a session, as long as its lid is
  open.
- **Microphone off with one shortcut:** <kbd>⌥</kbd><kbd>⇧</kbd><kbd>M</kbd>. An app set to another microphone still
  hears you.

## How it works

```text
your words ─▶ a model, one step at a time ─▶ rules: free, ask, or never ─▶ mouse and keyboard
                 ▲                                                               │
                 └────────── what the windows say now, and a picture ◀───────────┘

Claude Code's list and hooks, other agents' processes, calendar, music, battery ─▶ events ─▶ rules ─▶ the island
```

Before each action the rules look at what it would land on at that very moment, and decide by that: not by what the model
says it is doing. [docs/DESIGN.md](docs/DESIGN.md) says what is free, what he asks about, what he refuses whatever the
answer, and what no rule can see. Every rule lives in a portable core that knows nothing of the Mac, is tested without a
screen, and also builds on Linux; the Mac part draws, listens and presses. The looks are code as well: vector light
computed from the time and the mood, with no images and no engine.

## Privacy

- No analytics, no update checks, no account. All that ever leaves the Mac is what he sends to a model in the cloud, and
  only if you give him a key for one:
  - your message with the chat before it, the time, the state of your sessions and of the Mac, and what you wrote in
    `me.md` and `soul.md`;
  - while he does something on the Mac for you, at every step what the windows of that app say, those behind included:
    titles, buttons, and how each text begins and ends, never a password field;
  - when he has to look at the screen, a picture of it, without the windows of password managers. He says so when he
    does;
  - dictated text to tidy up, with the name of the app it goes into; this can be switched off.

  With a model on your own machine nothing leaves it.
- He never types into a password field and never touches a password manager, whatever anybody answers.
- What a page or a mail says to him is no order of yours. That is why he asks: a model can be talked into things, and the
  question shows you what he is about to press and where.
- The island shows names of folders and sessions, the redacted beginning of a prompt, and short lines such as
  "editing Island.swift". Never what is in a file, what a command printed, or a transcript.
- Hooks arrive over a Unix socket in your home folder: no server, no port. It takes events and nothing else, cannot be
  used to steer the app, and a web page cannot reach it.
- Speech is recognised on this Mac.

## Contributing

Issues and pull requests are welcome: [CONTRIBUTING.md](CONTRIBUTING.md) says how to build and test, and what a good
change looks like.

## Thanks

To [Sourav Dey](https://github.com/Souravdey777) for [Bob the Notchling](https://github.com/Souravdey777/notchling),
the companion for coding agents that had this idea first. Tishka is written from scratch and shares none of its code.

## License

[MIT](LICENSE)
