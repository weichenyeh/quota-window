#!/bin/bash
# Installs, updates and removes QuotaWindow in an empty home folder. System commands are stand-ins, so nothing
# on this Mac is scheduled, closed or opened. Also covers a server with only one tool, which used to stop half-way.
set -euo pipefail
cd "$(dirname "$0")/.."; REPO=$PWD; D=$(cd "$(mktemp -d)" && pwd -P); trap 'rm -rf "$D"' EXIT
fail() { echo "FAIL $*"; sed 's/^/  | /' "$D/out" 2>/dev/null | tail -20; exit 1; }
mkdir -p "$D/fake" "$D/home" "$D/Apps"
for c in launchctl pmset sudo osascript open ssh pkill killall defaults curl; do
  printf '#!/bin/sh\necho "%s $*" >> "%s/calls"\n[ "%s $1" != "defaults read" ] || exit 1\n' "$c" "$D" "$c" > "$D/fake/$c"
done
chmod +x "$D/fake/"*
run() { env -i HOME="$D/home" PATH="$D/fake:/usr/bin:/bin:/usr/sbin:/sbin" TMPDIR="$D/" QW_APPS_DIR="$D/Apps" \
  QW_BUNDLE_ID=local.qw.test QW_TOOL_DIRS= AUTOWAKE_SKIP_PMSET=1 "${EXTRA:-QW=1}" ./install.sh "$@" > "$D/out" 2>&1; }
tool() { mkdir -p "$D/home/.local/bin"; printf '#!/bin/sh\nexit 0\n' > "$D/home/.local/bin/$1"; chmod +x "$D/home/.local/bin/$1"; }
files() { find "$D/home" "$D/Apps" -type f -o -type l 2>/dev/null | sed "s|$D/||" | sort; }

for role in mac server; do
  if run $role; then fail "$role installs with no tool"; fi
  [ -z "$(files)" ] || fail "$role changed files before its checks: $(files)"
done
if run app; then fail "app without a server"; fi
[ -z "$(files)" ] || fail "app changed files before its checks"

run --report || fail "--report without the app"; grep -q "^App: not installed" "$D/out" || fail "--report says the app is missing"
[ -z "$(files)" ] || fail "--report changed files"

tool codex
before=$(files)
run --check || fail "--check"; [ "$(files)" = "$before" ] || fail "--check changed files"
run mac || fail "one Mac"
[ -x "$D/Apps/QuotaWindow.app/Contents/MacOS/QuotaWindow" ] || fail "no app"
[ -f "$D/Apps/QuotaWindow.app/Contents/Resources/codex_autowake.py" ] || fail "no Codex reader"
[ ! -e "$D/home/Library/LaunchAgents" ] || fail "one Mac must not schedule anything"
[ ! -e "$D/home/.local/bin/prewarm" ] || fail "one Mac must not add a command"
if grep -qE '^(launchctl|ssh|osascript|sudo|pmset|curl)' "$D/calls"; then fail "one Mac called $(grep -E '^(launchctl|ssh|osascript|sudo|pmset|curl)' "$D/calls")"; fi
[ "$(plutil -extract QWReport raw "$D/Apps/QuotaWindow.app/Contents/Info.plist")" = true ] || fail "install.sh --report would not find the app"
# A report shows why a quota can't be read, without the home folder or an email address. The paths keep it off this Mac's own tools.
printf '#!/bin/sh\n[ "$1" = --version ] && echo 9.9 && exit\necho "No plan for someone@example.com in $HOME/work" >&2; exit 3\n' > "$D/home/broken"; chmod +x "$D/home/broken"
env -i HOME="$D/home" CFFIXED_USER_HOME="$D/home" PATH=/usr/bin:/bin TMPDIR="$D/" "$D/Apps/QuotaWindow.app/Contents/MacOS/QuotaWindow" --report \
  -claudePath "$D/home/broken" -codexPath "$D/none" -agyPath "$D/none" > "$D/out" 2>&1 || fail "app --report"
grep -q "^Claude Code: quota NOT read, exit 3 · 9.9 · .*~/broken" "$D/out" || fail "report: result"
grep -q "| No plan for <email> in .*~/work" "$D/out" || fail "report: the reason, cleaned"
rm -rf "$D/home/broken" "$D/home/Library"
run mac || fail "update"; [ -d "$D/home/.quotawindow/backup/QuotaWindow.app" ] || fail "no backup on update"
run uninstall || fail "uninstall"; [ "$(files)" = "$before" ] || fail "left behind: $(files)"

run server || fail "server with Codex only"
ls "$D/home/Library/LaunchAgents" | grep -q codex || fail "no Codex schedule"
[ ! -e "$D/home/Library/LaunchAgents/com.autowake.ping.plist" ] || fail "scheduled Claude without Claude Code"
if run uninstall; then fail "uninstall must stop on a server"; fi
[ -L "$D/home/.local/bin/prewarm" ] || fail "uninstall changed a server"
EXTRA=QW_SERVER=other-mac run app || fail "app with a server"
grep -q '^defaults write local.qw.test serverHost other-mac' "$D/calls" || fail "server not saved"
echo OK
