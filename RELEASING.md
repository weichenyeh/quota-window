# How a release is made

**A release is a tag on `main` that passed the tests, published as a GitHub pre-release.** People install from the source, so there is no file to sign yet.

1. **Write it down.** Set the number in `VERSION`, and date its section in `CHANGELOG.md`. Run `./docs/screenshots.sh` if the panel changed.
2. **Use it first.** Install it on both of the maintainer's Macs and use it for a day.
3. **Try it as a stranger.** In a fresh macOS virtual machine, follow the README word for word from the browser: install, read a quota, update, remove. Nothing may be left behind.
4. **Tag it.** `git tag v0.9.0 && git push origin v0.9.0`. GitHub tests that commit again, checks that the tag matches `VERSION`, and publishes the changelog section.
5. **Check the page.** Open the release signed out of GitHub and install from it once.

If a release is bad, fix it and publish the next number. Never move a tag.

Before the first release on a computer, run `gh repo set-default weichenyeh/quota-window`. This repository also has the original project as a remote, and `gh` picks that one.

## Checks

| Check | Catches |
|---|---|
| `python3 -m unittest discover -s tests` | changed output from the tools, schedules, status rules |
| `tests/test_claude_usage.sh`, `test_cards.sh`, `test_time_field.sh` | reading Claude's usage text, card order, typing a time |
| `tests/test_install.sh` | installing, updating and removing in an empty home folder, with no tool or only one |

## Later: a download that just opens

A DMG without an Apple signature is blocked when it is downloaded. Signing needs the Apple Developer Program (US$99 a year).
Claude Usage Monitor's [release workflow](https://github.com/theDanButuc/Claude-Usage-Monitor/blob/main/.github/workflows/release.yml)
signs and notarizes the same kind of app and can be adapted.

Once a month, look through that project's changes for fixes worth taking.
