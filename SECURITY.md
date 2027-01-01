# Security

**QuotaWindow holds no credentials and makes no network connection of its own.** It runs Claude Code, Codex CLI and
Antigravity CLI, which use their own sign-ins. The README lists [what it reads and writes](README.md#how-it-works).
With two Macs it also connects over SSH, and can send an optional heartbeat to a monitoring address you set.

Builds made before the first release had their own claude.ai sign-in window and kept the session key unencrypted in the app's preferences.
0.1.0 removes that window, and deletes the stored key and cookies the first time it opens. To end that session as well, sign out of it in your Claude account settings.

Only the latest release gets fixes.

## Report a problem

Please don't open a public issue. Use [Report a vulnerability](https://github.com/weichenyeh/quota-window/security/advisories/new),
and leave out tokens, cookies and conversation logs.
