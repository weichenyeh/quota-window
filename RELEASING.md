# How a release is made

**A release is a tag on `main` that passed the tests, published as a GitHub pre-release.** People install from the source, so there is no file to sign yet.

1. **Write it down.** Set the number in `VERSION`, and date its section in `CHANGELOG.md`. Run `./docs/screenshots.sh` if the panel changed.
2. **Use it first.** Install it on the maintainer's own Mac and use it. Problems found later go into the next number.
3. **Try it as a stranger**, in a clean virtual machine: see below.
4. **Push, wait for the tests on GitHub to pass, then tag.** `git tag v0.1.0 && git push origin v0.1.0`; never `--tags`, because the original project's tags are in this repository too. GitHub tests that commit again, checks that the tag matches `VERSION`, and publishes the changelog section.
5. **Check the page.** Open the release signed out of GitHub and install from it once.

## What a number promises

| Stage | Number | Who it is for | What it promises | Moves on when |
|---|---|---|---|---|
| Trial | none | The maintainer | Nothing | The clean Mac test passes, and the maintainer uses it |
| Preview | 0.1.0, 0.2.0, … | Anyone | It installs and can be removed completely. Settings and screens may still change | The three conditions below are met |
| Stable | 1.0.0 and up | Anyone | An update keeps your settings. A breaking change gets a new major number | |

**1.0.0 needs all three:**

- [ ] Prewarm works with a single Mac.
- [ ] Each supported macOS version passed the clean Mac test. A version that didn't is no longer listed as supported.
- [ ] Someone who doesn't know the maintainer installed it from the README, and later updated it.

Numbers follow [Semantic Versioning](https://semver.org): in 0.x, a change that people will notice raises the middle number, and a fix raises the last one.

If a release is bad, fix it and publish the next number. Never move a tag.

Before the first release on a computer, run `gh repo set-default weichenyeh/quota-window`. This repository also has the original project as a remote, and `gh` picks that one.

## Checks

| Check | Catches |
|---|---|
| `python3 -m unittest discover -s tests` | changed output from the tools, schedules, status rules |
| `tests/test_claude_usage.sh`, `test_cards.sh`, `test_time_field.sh` | reading Claude's usage text, card order, typing a time |
| `tests/test_install.sh` | installing, updating and removing in an empty home folder, with no tool or only one |

## The clean Mac

A Mac in daily use hides problems: a tool, a setting or a permission is already there. A virtual machine starts from nothing and can be thrown away.
[Tart](https://tart.run) runs macOS on Apple silicon; Apple allows two macOS virtual machines at a time on one Mac.

```bash
brew install openai/tools/tart
tart clone ghcr.io/cirruslabs/macos-tahoe-vanilla:latest clean    # about 24 GB, once
tart clone clean try && tart run try                              # a fresh copy for every test
tart delete try                                                   # afterwards
```

Use the *vanilla* image: the others come with Homebrew and developer tools. In `try`, follow the README from a browser and check:

| Situation | Expected |
|---|---|
| No command line tools | The installer stops, names the missing tool and changes nothing |
| One tool, signed out | One card, with the command to run |
| One tool, signed in | One card with numbers, and no window opening by itself |
| Update, then remove | The card order is kept; after removal only the official tool is left |

Sign in inside the virtual machine with your own account, and sign out before you delete it. Each row starts from a new copy.

Three layers, each catching what the one before can't:

| Where | When | What it proves |
|---|---|---|
| An empty home folder (`tests/test_install.sh`) | Every change | The installer changes only what it says |
| GitHub's macOS machine | Every push | It builds and passes away from the maintainer's Mac. Not clean: Homebrew, Node.js and Xcode are installed |
| A virtual machine | Every release | A person can follow the README from the start |

## Later: a download that just opens

A DMG without an Apple signature is blocked when it is downloaded. Signing needs the Apple Developer Program (US$99 a year).
Claude Usage Monitor's [release workflow](https://github.com/theDanButuc/Claude-Usage-Monitor/blob/main/.github/workflows/release.yml)
signs and notarizes the same kind of app and can be adapted.

Once a month, look through that project's changes for fixes worth taking.
