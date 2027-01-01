#!/bin/bash
# Installs, updates and removes QuotaWindow in an empty home folder. System commands are stand-ins, so nothing
# on this Mac is scheduled, closed or opened. Also covers a server with only one tool, which used to stop half-way.
# Two halves that run side by side, each from its own copy of the source: `test_install.sh view` and `test_install.sh prewarm`.
set -euo pipefail
if [ -z "${1:-}" ]; then
  "$0" view & a=$!; "$0" prewarm & b=$!; r=0
  wait $a || r=1; wait $b || r=1; [ $r = 0 ] && echo OK; exit $r
fi
cd "$(dirname "$0")/.."; D=$(cd "$(mktemp -d)" && pwd -P); trap 'rm -rf "$D"' EXIT
rsync -a --exclude .git --exclude build --exclude dist --exclude __pycache__ ./ "$D/src/"; cd "$D/src"
fail() { echo "FAIL $*"; sed 's/^/  | /' "$D/out" 2>/dev/null | tail -20; exit 1; }
mkdir -p "$D/fake" "$D/home" "$D/Apps"
for c in launchctl pmset sudo osascript open ssh pkill killall defaults curl; do
  printf '#!/bin/sh\necho "%s $*" >> "%s/calls"\n[ "%s $1" != "defaults read" ] || exit 1\n' "$c" "$D" "$c" > "$D/fake/$c"
done
chmod +x "$D/fake/"*
run() { env -i HOME="$D/home" PATH="$D/fake:/usr/bin:/bin:/usr/sbin:/sbin" TMPDIR="$D/" QW_APPS_DIR="$D/Apps" \
  QW_BUNDLE_ID=local.qw.test QW_TOOL_DIRS= AUTOWAKE_SKIP_PMSET=1 "${EXTRA:-QW=1}" ./install.sh "$@" > "$D/out" 2>&1; }
tool() { mkdir -p "$D/home/.local/bin"; printf '#!/bin/sh\nexit 0\n' > "$D/home/.local/bin/$1"; chmod +x "$D/home/.local/bin/$1"; }
files() { find "$D/home" "$D/Apps" -type f -o -type l 2>/dev/null | grep -v /Library/Caches/com.apple.python/ | sed "s|$D/||" | sort; }   # Python's own cache

if [ "$1" = view ]; then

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

else

tool codex
# One Mac that also prewarms: all three tools, nothing on until a time is set, no password, and it can all be removed.
tool claude; tool agy; before=$(files); : > "$D/calls"
run prewarm || fail "prewarm on one Mac"
A="$D/home/Library/LaunchAgents"
for n in com.autowake.ping com.yeh.codex-autowake com.yeh.agy-autowake com.yeh.prewarm.check; do [ -f "$A/$n.plist" ] || fail "no $n"; done
[ ! -e "$A/com.autowake.caffeinate.plist" ] || fail "a work Mac must not be kept awake"
if grep -qE '^(pmset repeat|sudo|ssh)' "$D/calls"; then fail "prewarm called $(grep -E '^(pmset repeat|sudo|ssh)' "$D/calls")"; fi
grep -qx 'ENABLED=false' "$D/home/.claude-autowake/local.env" || fail "Claude prewarm is on before a time is set"
grep -q '"enabled": false' "$D/home/.codex-autowake/config.json" || fail "Codex prewarm is on before a time is set"
if grep -q 'true' "$D/home/.agy-autowake/config.json"; then fail "Antigravity prewarm is on before a time is set"; fi
P() { env -i HOME="$D/home" PATH="$D/fake:/usr/bin:/bin" "$D/home/.local/bin/prewarm" "$@" > "$D/out" 2>&1; }
P set claude 07:10 09:20 || fail "set Claude"; P set codex 07:30 09:40 || fail "set Codex"
grep -qx 'ENABLED=true' "$D/home/.claude-autowake/local.env" || fail "setting a time must turn Claude on"
run mac || fail "update with prewarm"; [ "$(cat "$D/home/.quotawindow/role")" = both ] || fail "an update dropped prewarm"
P status --json || fail "status"; grep -q '"weekday": "07:10", "weekend": "09:20"' "$D/out" || fail "an update lost Claude's times"
grep -q '"weekday": "07:30", "weekend": "09:40"' "$D/out" || fail "an update lost Codex's times"
grep -q '"enabled": true' "$D/home/.codex-autowake/config.json" || fail "an update turned Codex off"
run uninstall || fail "uninstall with prewarm"; [ "$(files)" = "$before" ] || fail "prewarm left behind: $(files)"
rm "$D/home/.local/bin/claude" "$D/home/.local/bin/agy"

run server || fail "server with Codex only"
if run prewarm; then fail "prewarm must stop on an always-on Mac"; fi
ls "$D/home/Library/LaunchAgents" | grep -q codex || fail "no Codex schedule"
[ ! -e "$D/home/Library/LaunchAgents/com.autowake.ping.plist" ] || fail "scheduled Claude without Claude Code"
if run uninstall; then fail "uninstall must stop on a server"; fi
[ -L "$D/home/.local/bin/prewarm" ] || fail "uninstall changed a server"
EXTRA=QW_SERVER=other-mac run app || fail "app with a server"
grep -q '^defaults write local.qw.test serverHost other-mac' "$D/calls" || fail "server not saved"

fi
echo "OK $1"
