# QuotaWindow

English · [繁體中文](README.zh-TW.md)

**Your Claude Code, Codex and Antigravity quota in the Mac menu bar, and prewarm to make it reset while you work.**

![QuotaWindow: Claude Code, Codex and Antigravity quota in the Mac menu bar. Two quotas, one afternoon](docs/images/hero.en.png)

| | Feature | What it means |
|:-:|---|---|
| ![](docs/icons/gauge.svg) | **One view** | Five-hour and weekly quotas with reset times, for all three services |
| ![](docs/icons/send.svg) | **[Prewarm](#prewarm)** (optional) | One short message before work starts the five-hour window early, so it resets while you are working |
| ![](docs/icons/shield.svg) | **No credentials** | Each service's official tool does the query; there is nothing to sign in to |
| ![](docs/icons/chart.svg) | **No quota used** | A query sends no message and starts no five-hour window |

> **Preview release.** Settings and screens may still change before 1.0 ([what a number promises](RELEASING.md#what-a-number-promises)). Verified on Apple silicon with macOS 26. macOS 13 to 15 and Intel Macs are not verified yet.

## Install

**Requirements**: macOS 13 or later, and at least one tool installed and signed in:
[Claude Code](https://code.claude.com/docs/en/setup), [Codex CLI](https://developers.openai.com/codex/cli/) or Antigravity CLI. The copy inside the Codex, ChatGPT or Gemini desktop app counts too.

```bash
xcode-select --install        # Apple's build tools; skip if installed
git clone https://github.com/weichenyeh/quota-window.git
cd quota-window
./install.sh
```

The installer builds the app on your Mac, puts it in Applications and opens it. `./install.sh --check` previews the changes.

### Or let your AI tool install it

Paste this into Claude Code, Codex CLI or Antigravity CLI on your Mac. A chat website can't do it, because it can't run commands on your computer.

```text
Install QuotaWindow on this Mac from https://github.com/weichenyeh/quota-window
Clone it into a folder I can keep, and read README.md in that folder before anything else.
Run ./install.sh --check and show me the result. If it looks right, run ./install.sh.
Stop and tell me when something needs my password, my approval or a sign-in.
```

It will ask before it runs commands. If Apple's build tools are missing, macOS opens a window that you have to confirm yourself.

### One Mac or two

**One Mac does everything.** A second one only makes [prewarm](#prewarm) punctual while the Mac you use is asleep.

| You want | Run | Prewarm is sent |
|---|---|---|
| Your quota | `./install.sh` | Never |
| Your quota and prewarm, on one Mac | `./install.sh prewarm` | On time when the Mac is awake; on waking when it was asleep |
| The same, with a second Mac that stays on | `./install.sh server` there, then `QW_SERVER=<its SSH name> ./install.sh app` here | On time, even with your Mac closed |

With prewarm, each card has a clock button. Open the card and set the times; nothing is sent before you do. For two Macs, read [Prewarm with two Macs](docs/two-macs.md) first.

<details>
<summary>Try it with sample data (no account needed)</summary>

```bash
./app/scripts/build.sh --no-dmg
open -n app/build/QuotaWindow.app --args --demo
```

</details>

## Interface

Click the menu bar item to open the panel. Each quota has one card.

<img src="docs/images/panel.png" width="376" alt="The panel; numbers match the table below">

| No. | Item | Shows |
|:-:|---|---|
| 1 | Session | The five-hour quota, when it resets and how long that is from now; "Not started" means no window is running |
| 2 | Dot | When this window started |
| 3 | Week | The weekly quota, written the same way |
| 4 | Arrow | More detail, including usage over the last seven days |
| 5 | Refresh | Updates now; otherwise every two minutes |
| 6 | Cards | Order, visibility and the app version |

- **Colors**: green below 50%, orange from 50%, red from 80%.
- **Right-click menu**: refresh interval and Launch at Login.
- **Antigravity**: Gemini and Claude models have separate quotas there, hence two cards. "Antigravity › Claude" is unrelated to a Claude subscription.

## Prewarm

**A window starts with your first message and resets five hours later.** Prewarm sends one short message before work, so the reset falls within your working hours.

![Without prewarm, the first quota is used up at 15:30 and you wait until 18:00. With one message sent at 10:30, the second quota starts at 15:30](docs/images/prewarm.en.gif)

The example assumes one quota lasts 2.5 hours of work, so the best time to prewarm is 2.5 hours before you start. Prewarm adds no quota: the message uses a little, and everything still counts toward the weekly quota. To set it up, see [One Mac or two](#one-mac-or-two).

## How it works

![QuotaWindow asks the official tools on your Mac; each connects to its provider with your own sign-in](docs/images/how-it-works.en.svg)

**QuotaWindow receives only the share used and the reset time.** The official tools handle sign-in and connections.

| Program | Reads | Writes | Connects to |
|---|---|---|---|
| QuotaWindow | Answers from the official tools | App settings, `~/.cache/quotawindow/usage.json` | Nothing |
| Seven-day summary | Claude Code and Antigravity conversation logs on this Mac | `~/.cache/quotawindow/habits.json`: usage, project names, the opening words of some conversations | Nothing |
| Official tools | Their own sign-in and settings | Their own files | Their own provider |

No administrator password, Full Disk Access, Accessibility permission or background job is needed. Prewarm, if you install it, adds schedules to `~/Library/LaunchAgents`. macOS asks about notifications the first time Claude's session passes 75%.

### How installed tools are found

At launch and on Refresh, the app looks in this order. A tool found in none of these has no card.

1. A path you set
2. The version your Terminal would run
3. The usual install locations, such as `~/.local/bin` and Homebrew
4. The copy inside the Codex, ChatGPT or Gemini desktop app

To set a path: `defaults write io.github.weichenyeh.QuotaWindow claudePath /full/path/to/claude`, or `codexPath` and `agyPath`.

## Update and remove

```bash
git pull && ./install.sh      # update; the previous version stays in ~/.quotawindow/backup
./install.sh uninstall        # remove the app, its settings and its cache
```

## Troubleshooting

When a quota can't be read, the card shows what to do instead of numbers:

<img src="docs/images/signed-out.png" width="376" alt="Signed out, each card names the command to run">

| Card | Cause | What to do |
|---|---|---|
| Run “…” in Terminal | The tool is not signed in | Run that command, sign in, then refresh |
| No current limit data | No window is running, or the sign-in is an API key | Use the tool once, or sign in with a subscription |
| … did not answer | The query timed out | Check the network, then refresh |
| No card | The tool was not found, or the card is hidden | Look on the Cards page; for "Not installed", run `./install.sh --check` |

### Still stuck?

Run this in the `quota-window` folder, then paste the result into [an issue](https://github.com/weichenyeh/quota-window/issues/new/choose):

```bash
./install.sh --report
```

It prints versions, where each tool was found, and whether each quota could be read. When one couldn't, it adds what the tool answered.
Your home folder and email addresses are replaced, and nothing is sent anywhere. Read it through before you post it.

## About this project

- **Where it comes from.** It started from Dan Butuc's [Claude Usage Monitor](https://github.com/theDanButuc/Claude-Usage-Monitor), as of April 2026; that history is kept here. Codex, Antigravity and prewarm were added from December 2026. Since 0.1.0 the official tools do every query.
- **How a version is checked.** Each change runs the tests on GitHub. Before a release, a Mac that has never been used (a virtual machine) goes through install, update and removal. See [Releasing](RELEASING.md).
- **How it is maintained.** One person uses it every day and fixes it in spare time. [Commits](https://github.com/weichenyeh/quota-window/commits/main) show what is being worked on, and the [changelog](CHANGELOG.md) what changed.
- **What comes next.** Checks on macOS 13 to 15. The [conditions for 1.0](RELEASING.md#what-a-number-promises) are listed.

### Support

QuotaWindow is free, and every feature stays free. If it saved you a wait:

- **[Buy me a coffee on Ko-fi](https://ko-fi.com/weichenyeh)**
- **Star this repository**, so that other people can find it
- **[Say where you got stuck](https://github.com/weichenyeh/quota-window/issues/new/choose)**, which helps the most right now

## Documents

| | Document | Contents |
|:-:|---|---|
| ![](docs/icons/server.svg) | [Prewarm with two Macs](docs/two-macs.md) | Prewarm on time with a second Mac that stays on |
| ![](docs/icons/file.svg) | [Changelog](CHANGELOG.md) | What changed in each version |
| ![](docs/icons/shield.svg) | [Security](SECURITY.md) | Credentials, and how to report a problem |
| ![](docs/icons/reset.svg) | [Releasing](RELEASING.md) | How a version is tested and published |
| ![](docs/icons/send.svg) | [Contributing](CONTRIBUTING.md) | Reporting a problem, and sending a change |

## License

[MIT](LICENSE), as is Claude Usage Monitor.
Service logos from [CodexBar](https://github.com/steipete/CodexBar) (MIT, © 2026 Peter Steinberger), icons from [Lucide](https://lucide.dev) (ISC). Not affiliated with Anthropic, OpenAI or Google.
