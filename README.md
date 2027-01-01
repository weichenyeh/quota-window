# QuotaWindow

English · [繁體中文](README.zh-TW.md)

**See how much of your Claude Code, Codex and Antigravity quota is left, from the Mac menu bar.**
Every subscription has a five-hour window and a weekly limit. QuotaWindow puts them side by side, so you can
tell which tool still has room and when the others come back.

![The menu bar item: a share used for each tool](docs/images/menu-bar.png)

- **No account to add.** It asks the command line tools you are already signed in to. It never sees a password or token.
- **Looking is free.** Reading quota sends nothing to a model and doesn't start a five-hour window.
- **One Mac is enough.** With a second, always-on Mac it can also [start windows on a schedule](docs/two-macs.md).

> Preview release. Tested on Apple silicon with macOS 26. It is built for macOS 13 and later, but older versions and Intel Macs are untested.

## Install

You need macOS 13 or later and at least one of [Claude Code](https://code.claude.com/docs/en/setup),
[Codex CLI](https://developers.openai.com/codex/cli/) or Antigravity CLI, signed in.

```bash
xcode-select --install        # Apple's free build tools; skip if you have them
git clone https://github.com/weichenyeh/quota-window.git
cd quota-window
./install.sh
```

The script builds the app on your Mac, puts it in Applications and opens it. Run `./install.sh --check` first to see
what it would do without changing anything.

**Just want a look?** This shows sample numbers and needs no account:

```bash
./app/scripts/build.sh --no-dmg
open -n app/build/QuotaWindow.app --args --demo
```

## What you see

Click the menu bar item to open the panel. There is one card for each quota; tools you don't have are left out.

<img src="docs/images/panel.png" width="376" alt="The panel with four cards. Numbers mark the parts explained below.">

1. **Session** is the five-hour window, with the time left until it resets. "Not started" means the next message starts it.
2. **The dot** is when this window started.
3. **Week** is the weekly limit, with the day and time it resets.
4. **The arrow** opens a card. Claude and Antigravity add a seven-day summary of how much each message sends.
5. **Refresh** reads everything again. It also happens every two minutes.
6. **Cards** lets you reorder and hide them.

Bars are green below 50%, orange from 50% and red from 80%.

<img src="docs/images/cards.png" width="376" alt="The Cards page: drag to reorder, switch to hide">

Right-click the menu bar item for the refresh interval and **Launch at Login**.

**Antigravity has two cards** because Gemini models and Claude models use separate quotas there.
"Antigravity › Claude" is not your Claude subscription.

## How it works

```mermaid
flowchart LR
  subgraph mac["Your Mac"]
    app["QuotaWindow"]
    claude["Claude Code"]
    codex["Codex CLI"]
    agy["Antigravity CLI"]
  end
  subgraph cloud["Providers"]
    anthropic["Anthropic"]
    openai["OpenAI"]
    google["Google"]
  end
  app -->|"claude -p /usage"| claude
  app -->|"account/rateLimits/read"| codex
  app -->|"agy -p /usage"| agy
  claude -->|own sign-in| anthropic
  codex -->|own sign-in| openai
  agy -->|own sign-in| google
```

QuotaWindow makes no network connection of its own. Each tool uses its own sign-in and answers with percentages and reset times.

| What | Reads | Writes | Connects to |
|---|---|---|---|
| QuotaWindow | the tools' answers | its settings; `~/.cache/quotawindow/usage.json` with percentages and reset times | nothing |
| Seven-day summary | Claude Code and Antigravity conversation logs on this Mac | `~/.cache/quotawindow/habits.json` with token counts, project names and the first few words of some conversations | nothing |
| Claude Code, Codex CLI, Antigravity CLI | their own sign-in and settings | their own files | their own provider |

It needs no administrator password, Full Disk Access or Accessibility permission, and adds no background job. macOS asks about notifications
the first time Claude's session passes 75%.

## Update and remove

```bash
git pull && ./install.sh      # update; the previous app is kept in ~/.quotawindow/backup
./install.sh uninstall        # remove the app, its settings and its cache
```

## If a card has no numbers

| The card says | Do this |
|---|---|
| Run `claude` / `codex login` / `agy` in Terminal | Sign in there, then press Refresh |
| No current limit data | The tool gave no active window. Use it once, then refresh. Signing in with an API key has no subscription quota |
| … did not answer | Check the network, then refresh |
| The card is missing | Run `./install.sh --check` to see which tools it finds |

Still stuck? [Open an issue](https://github.com/weichenyeh/quota-window/issues) with the version shown on the Cards page.
Leave out email addresses, tokens and conversation logs.

## More

- [Two Macs: start windows on a schedule](docs/two-macs.md)
- [Changes](CHANGELOG.md) · [Security](SECURITY.md) · [How a release is made](RELEASING.md)

QuotaWindow began as a fork of Dan Butuc's [Claude Usage Monitor](https://github.com/theDanButuc/Claude-Usage-Monitor) (MIT).
Provider logos come from [CodexBar](https://github.com/steipete/CodexBar) (MIT, © 2026 Peter Steinberger).
It is not affiliated with Anthropic, OpenAI or Google. [MIT License](LICENSE).
