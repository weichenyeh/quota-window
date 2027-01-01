# Changelog

## 0.2.0 — not released yet

- **Prewarm works with one Mac.** `./install.sh prewarm` sends the messages from the Mac you use. It asks for no password, doesn't keep the Mac awake, and sends nothing until you set a time. A time missed while the Mac was asleep is sent on waking.
- **Uninstalling removes it all**, schedules, settings and logs included, when prewarm runs on the same Mac.
- **The README opens with a picture of the whole panel.**

## 0.1.1 — 2027-01-01

- **Every reset reads the same**: the time, then what is left, such as "Resets Fri 09:12 · 6d 11h". Claude and Antigravity used to count down while Codex showed the time, and a weekday alone could mean today or next week.
- **"Still available" includes Codex**, and says "% left" because every other number is the share used.
- **Codex shows when its window started**, as the other cards do, and its tooltip has the same details.
- **The prewarm button shows only the time**, so "Antigravity › Claude" is no longer cut off at weekends.
- **Your AI tool can install it**: the README has a text to paste into Claude Code, Codex or Antigravity.
- **The README says what one Mac and two Macs each need.**
- Installing on the always-on Mac no longer names the wrong time for Antigravity. The schedule itself was right.

## 0.1.0 — 2027-01-01

First release for other people to try.

- **One Mac is enough.** Claude Code, Codex and Antigravity are all read on the Mac you are using. A second Mac is now optional.
- **No sign-in inside the app.** Claude quota comes from Claude Code's own `/usage` command. The claude.ai window is gone, and a session key stored by an earlier version is deleted.
- **Only what you have.** Cards for tools that aren't installed stay hidden, and prewarm controls appear only where prewarm is set up.
- **A safer installer.** It checks everything before the first change, sets up only the tools it finds, and can remove itself.
- **A report to paste.** `./install.sh --report` prints versions and why a quota could not be read, without your home folder or email addresses.
- **Sample data.** `--demo` shows the whole panel without an account.
- **Launch at Login** in the right-click menu, and the version on the Cards page.

No longer shown: Claude Design, extra usage and daily routine runs. QuotaWindow reads the session, week and Sonnet lines of `/usage`.
