# Contributing

**The most useful thing right now is to install it and say where you got stuck.** English and Traditional Chinese are both fine.

## Report a problem

[Open an issue](https://github.com/weichenyeh/quota-window/issues/new/choose). Paste what `./install.sh --report` prints: it has the versions and the reason a quota could not be read.
Leave out email addresses, credentials and conversation logs. For a security problem, follow [SECURITY.md](SECURITY.md) instead.

## Send a change

For anything larger than a fix, open an issue first, so you don't build something that can't be merged. Two things stay as they are:

- **One app.** One Mac or two is a setting, not a second version.
- **No credentials.** QuotaWindow asks the official tools, and never reads or stores a sign-in.

You need Apple's build tools (`xcode-select --install`) and no account: `--demo` shows sample data.

```bash
./app/scripts/build.sh --no-dmg
open -n app/build/QuotaWindow.app --args --demo
```

Run the checks before you open a pull request. GitHub runs the same ones.

```bash
/usr/bin/python3 -I -m unittest discover -s tests
for t in claude_usage cards time_field install; do ./tests/test_$t.sh; done
```

If the panel changed, run `./docs/screenshots.sh`; it uses sample data only. If the README changed, change `README.zh-TW.md` too, or say in the pull request that it still needs a translation.
