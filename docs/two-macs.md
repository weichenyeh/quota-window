# Two Macs: start windows on a schedule

English · [繁體中文](two-macs.zh-TW.md)

**An always-on Mac sends one short message before you start work, so the five-hour window resets while you are working.**
Start at 16:00 with a window that began at 12:00, and it resets at 17:00 instead of 21:00. Your laptop can stay closed until then.

This is called *prewarm*. It sends a real request and uses a little quota; it does not add any.

## What you need

- A second Mac that stays awake and logged in to its desktop, reachable over SSH with a key.
- Claude Code, Codex CLI or Antigravity CLI installed **and signed in on that Mac**, in a Terminal window on its own screen.
  Signing in over SSH does not work: the sign-in is kept in the login Keychain, which SSH can't open.

QuotaWindow never holds those sign-ins. Each scheduled message is sent by the tool itself.

```mermaid
flowchart LR
  subgraph work["The Mac you work on"]
    app["QuotaWindow"]
    cli["Claude Code, Antigravity CLI"]
  end
  subgraph always["The always-on Mac"]
    prewarm["prewarm schedule"]
    tools["Claude Code, Codex CLI, Antigravity CLI"]
  end
  app -->|read quota| cli
  app -->|"SSH: change times, read status and Codex quota"| prewarm
  prewarm -->|one short message at the set time| tools
```

## Install

On the always-on Mac:

```bash
git clone https://github.com/weichenyeh/quota-window.git && cd quota-window
./install.sh server
```

It sets up only the tools it finds and ends with `prewarm doctor`, a list of what is still missing. Claude's schedule starts
**on**, at 08:00. If Claude Code is installed, it may ask for your password to turn the Mac on after a power cut.

On the Mac you work on, with the name you use for `ssh`:

```bash
QW_SERVER=my-mac-mini ./install.sh app
```

## Use

<img src="images/schedule.png" width="376" alt="Cards with prewarm controls. Numbers mark the parts explained below.">

1. **The clock** turns the daily message on or off and shows when the next one goes out.
2. **Weekdays and Weekends**: type a time and press Return. Saving a time also turns the daily message on.
3. **Prewarm now** sends one message at once.
4. **On reset** (Antigravity) sends one message after the weekly reset, so the new week starts right away.

▲ beside a start time means prewarm started that window; ● means something else did.

Hiding a card does not stop its schedule. When the weekly quota is used up, nothing is sent until it resets.
The `prewarm` command does the same from a terminal; its messages are in Chinese for now.

## Keep it running

- **Log in after a restart.** Schedules run only while someone is logged in to the desktop. Automatic login does this for you after
  a power cut, but needs FileVault off, so anyone with the Mac can read its disk. With FileVault on, log in by hand after each restart.
- **Sign in to Claude again about every 30 days.** The card shows a key and the days left from three days before.
- **Use `prewarm` or the app to change times.** `server/claude/sync.sh` and `toggle.sh on` put back a single daily time.

## Remove the server

```bash
for name in com.autowake.ping com.autowake.caffeinate com.yeh.codex-autowake com.yeh.agy-autowake com.yeh.agy-autowake.watch com.yeh.agy-autowake.watch-at com.yeh.prewarm.check; do
  launchctl bootout "gui/$(id -u)/$name" 2>/dev/null
  rm -f ~/Library/LaunchAgents/$name.plist
done
./install.sh uninstall
```

Logs and settings stay in `~/.claude-autowake`, `~/.codex-autowake` and `~/.agy-autowake` until you delete them.
`pmset -g sched` shows the power-on time; `sudo pmset repeat cancel` removes it.
