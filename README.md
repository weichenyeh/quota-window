# QuotaWindow

See and steer the rolling **quota windows** of AI coding subscriptions — Claude Code,
Antigravity and Codex. A five-hour window starts at the first request,
so QuotaWindow shows how much of each window is used, who opened it, and prewarms it
on a schedule so the reset lands where your working hours need it.

Type a weekday or weekend time on an expanded card and press Return to save it.
The sliders button in the footer orders, hides and shows every card; hiding never
changes a schedule, and a hidden Codex card stops local quota polling. The clock on a
card turns its daily request on or off. Prewarm now sends one request at once.
Expand Codex to compare five-hour resets before and after the daily request.
A matching start time is timing evidence only. Another client can start a window
at the same time. The server needs the updated codex_autowake.py with the
read-only card command.

## Two roles, one repo

| Role | Machine | What it does | Install |
|---|---|---|---|
| **server** | the always-on Mac (here a headless Mac mini) | schedules and sends the prewarm requests (weekday and weekend times), checks sign-in inside the login session, keeps the status | `./install.sh server` |
| **app** | the Mac you work on | menu bar app with per-service quota, sessions and prompt cache, prewarm controls, 7-day patterns; `prewarm` remote with the same actions as the server | `./install.sh app` |

The app never sends a model request. It reads quota with read-only calls
(claude.ai usage API, `agy -p /usage`) and asks the server over SSH
(`prewarm status|on|off|set|now|group`). Antigravity keeps per-group `Daily` and
`Weekly` switches (`Gemini` and `Claude`) plus 15-minute `history` logging. The
server is the only place that schedules or sends anything.

Setting a time also turns the daily prewarm on, so there is no second switch to
remember; the card shows when the next request goes out, or that none will. When the
weekly quota is used up, runs are recorded as `used_up` rather than failed and pick up
again after the reset, so there is no need to switch anything off for that.

```
app/      menu bar app (Swift, builds with Xcode Command Line Tools: app/scripts/build.sh)
server/   prewarm.py · claude/ (bash runner) · antigravity/ · codex/
cli/      prewarm — the remote you type in a terminal on the app machine
```

## What the server needs, and why

`prewarm doctor` on the server lists what is missing. The one that fails silently:

- **Automatic login.** The prewarm agents are LaunchAgents and the Claude and
  Antigravity credentials live in the login Keychain; both need a logged-in session.
  After a power cut the Mac restarts (`pmset autorestart 1`) but waits at the login
  window, and prewarm stops without an error. Turn on System Settings → Users &
  Groups → Automatic login (needs FileVault off).

Sign-in is checked only inside the login session (`prewarm check`, every 6 h): over
SSH the Keychain is out of reach and both CLIs report "signed out" even when they
are not. The app shows **Sign-in needed** (credentials expired: screen-share in and
sign in) separately from **Mac mini not logged in** (the check hasn't run).

## Things that break quietly

- Claude's `server/claude/sync.sh` and `toggle.sh on` rewrite a single daily
  schedule from `PING_TIMES`, dropping the weekday/weekend split. Use `prewarm`.
- Model names change. Antigravity prewarm asks `agy models` each time and picks the
  lightest model per quota group; Claude uses the `haiku` alias.

## Credits

Started as a fork of Dan Butuc's Claude Usage Monitor (MIT; original README in
`app/README-upstream.md`). Provider logos from [CodexBar](https://github.com/steipete/CodexBar) (MIT).
