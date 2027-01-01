# Changelog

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
