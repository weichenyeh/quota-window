# Prewarm with two Macs

English · [繁體中文](two-macs.zh-TW.md) · [Back to the README](../README.md)

**An always-on Mac sends a message at a set time, so your quota resets while you are working.** The Mac you work on can stay closed.
With one Mac you don't need this page: run `./install.sh prewarm` and set the times in the app.

## Architecture

![The work Mac sets times over SSH; the always-on Mac sends the messages](images/two-macs.en.svg)

| | Mac | Role | Install command |
|:-:|---|---|---|
| ![](icons/laptop.svg) | **Work Mac** | Shows quota, sets the schedule | `QW_SERVER=<host name> ./install.sh app` |
| ![](icons/server.svg) | **Always-on Mac** | Runs the schedule, sends messages, reports results | `./install.sh server` |

The work Mac reads Claude and Antigravity quota itself. Codex quota is read on the always-on Mac and returned over SSH.

## Before you start

| | Requirement | Why |
|:-:|---|---|
| ![](icons/moon.svg) | Always on, logged in to its desktop | Schedules run only in a desktop login session |
| ![](icons/lock.svg) | SSH with a key | The work Mac connects without a password |
| ![](icons/key.svg) | Tools signed in on the always-on Mac | Do it on that Mac's own screen: sign-ins are kept in the Keychain, which SSH can't open |

The official tools send the messages. QuotaWindow holds no credentials.

## Install

**Step 1: the always-on Mac**

```bash
git clone https://github.com/weichenyeh/quota-window.git && cd quota-window
./install.sh server
```

It sets up only the tools it finds, then lists what is still missing. Note that:

- Claude's daily prewarm is on after installation, at 08:00.
- With Claude Code installed, it may ask for an administrator password to turn the Mac on after a power cut.

**Step 2: the work Mac**

```bash
git clone https://github.com/weichenyeh/quota-window.git && cd quota-window
QW_SERVER=my-mac-mini ./install.sh app
```

Replace `my-mac-mini` with the host name you use for SSH.

## Use

<img src="images/schedule.png" width="376" alt="Cards with prewarm controls; numbers match the table below">

| No. | Item | What it does |
|:-:|---|---|
| 1 | Daily prewarm | Turns it on or off and shows the next time |
| 2 | Weekdays, Weekends | Press Return to save a time; saving also turns prewarm on |
| 3 | Prewarm now | Sends one message at once |
| 4 | On reset | Sends one message after the weekly reset to start the new week (Antigravity only) |

- **Start marks**: ▲ started by prewarm, ● started by other use.
- **Hidden cards** keep their schedule.
- **Weekly quota used up**: sending pauses and resumes after the reset.
- **Terminal**: `prewarm` does the same. Its messages are in Chinese for now.

## Maintenance

| | When | What to do |
|:-:|---|---|
| ![](icons/battery.svg) | After a restart or power cut | Log in to the desktop to resume. Automatic login does it for you, but needs FileVault off, which leaves the disk unencrypted |
| ![](icons/signin.svg) | Claude's sign-in ends after about 30 days | The card shows a key from three days before; sign in again on the always-on Mac |
| ![](icons/clock.svg) | Changing times | Use the app or `prewarm`. `sync.sh` and `toggle.sh on` restore a single daily time |

## Remove

On the always-on Mac:

```bash
for name in com.autowake.ping com.autowake.caffeinate com.yeh.codex-autowake com.yeh.agy-autowake com.yeh.agy-autowake.watch com.yeh.agy-autowake.watch-at com.yeh.prewarm.check; do
  launchctl bootout "gui/$(id -u)/$name" 2>/dev/null
  rm -f ~/Library/LaunchAgents/$name.plist
done
./install.sh uninstall
```

Logs and settings stay in `~/.claude-autowake`, `~/.codex-autowake` and `~/.agy-autowake` until you delete them. `pmset -g sched` shows the power-on time and `sudo pmset repeat cancel` removes it.
