#!/bin/bash
# Follows the README on a Mac that has never been used: a fresh copy of a macOS virtual machine, thrown away afterwards.
# Needs Tart and the base image (RELEASING.md, "The clean Mac"). Takes about an hour, mostly Apple's Command Line Tools.
#   ./tests/clean-mac.sh [folder for the log and pictures]
# Signing in is left to a person: this covers everything up to that point.
{   # bash reads a script as it runs; the braces make it read all of it first, so editing this file is safe meanwhile
set -uo pipefail
cd "$(dirname "$0")/.."
OUT="${1:-$HOME/.cache/quotawindow-clean-mac}"; mkdir -p "$OUT"; VM=qw-try; D=$(mktemp -d)
tart list --quiet 2>/dev/null | grep -qx qw-clean || { echo "No base image: tart clone ghcr.io/cirruslabs/macos-tahoe-vanilla:latest qw-clean"; exit 1; }
finish() {
  tart stop $VM >/dev/null 2>&1; wait 2>/dev/null; rm -rf "$D"
  if [ "${OK:-}" = 1 ]; then tart delete $VM; else echo "The virtual machine $VM is kept for a look: tart run $VM"; fi
}
trap finish EXIT
tart delete $VM >/dev/null 2>&1; tart clone qw-clean $VM || exit 1
tart run $VM --no-graphics > "$OUT/vm.log" 2>&1 &
IP=$(tart ip $VM --wait 180) || { echo "FAIL the virtual machine did not start"; exit 1; }
# The image's published login is admin / admin.
printf '#!/bin/sh\necho admin\n' > "$D/pass"; chmod +x "$D/pass"
export SSH_ASKPASS="$D/pass" SSH_ASKPASS_REQUIRE=force
S=(-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o PubkeyAuthentication=no -o ServerAliveInterval=30)
for _ in $(seq 60); do ssh "${S[@]}" admin@"$IP" true 2>/dev/null && break; sleep 3; done
COPYFILE_DISABLE=1 tar -c --exclude .git --exclude app/build --exclude app/dist . | ssh "${S[@]}" admin@"$IP" 'mkdir -p quota-window && tar -x -C quota-window' || { echo "FAIL could not copy the source"; exit 1; }
ssh "${S[@]}" admin@"$IP" 'cat > steps.sh && bash steps.sh' <<'STEPS' 2>&1 | tee "$OUT/result.txt"
cd ~/quota-window; BAD=0; A=/Applications/QuotaWindow.app
check() { if eval "$2"; then echo "PASS $1"; else echo "FAIL $1"; BAD=1; [ ! -f ~/out ] || tail -15 ~/out | sed 's/^/  | /'; fi; }
root() { echo admin | sudo -S -p '' "$@"; }
gui()  { root launchctl asuser "$(id -u)" sudo -u "$USER" "$@"; }   # inside the desktop session, as a person would
traces() { ls -d $A ~/.quotawindow ~/.cache/quotawindow "$HOME/Library/Application Support/QuotaWindow" ~/.local/bin/prewarm 2>/dev/null; }
snap() { ( gui $A/Contents/MacOS/QuotaWindow --dark --snapshot "$HOME/$1.png" >/dev/null 2>&1 & p=$!; for _ in $(seq 60); do kill -0 $p 2>/dev/null || exit; sleep 1; done; kill $p ); }
echo "macOS $(sw_vers -productVersion), $(uname -m), $(date)"

! ./install.sh > ~/out 2>&1; check "no tool: stops and names them" 'grep -q "install Claude Code, Codex or Antigravity" ~/out'
check "no tool: changes nothing" '[ -z "$(traces)" ]'

mkdir -p ~/.local/bin
curl -fsSL https://github.com/openai/codex/releases/latest/download/codex-aarch64-apple-darwin.tar.gz | tar -xz -C ~/.local/bin && mv ~/.local/bin/codex-aarch64-apple-darwin ~/.local/bin/codex
check "Codex CLI installed from its own release" '~/.local/bin/codex --version'
if ! xcode-select -p >/dev/null 2>&1; then
  ./install.sh > ~/out 2>&1; check "no build tools: says what to run" 'grep -q "xcode-select --install" ~/out && [ -z "$(traces)" ]'
  touch /tmp/.com.apple.dt.CommandLineTools.installondemand.in-progress
  L=$(softwareupdate -l 2>/dev/null | sed -n 's/^.*Label: \(Command Line Tools.*\)$/\1/p' | sort -V | tail -1)
  root softwareupdate -i "$L" > ~/clt.log 2>&1
fi
check "Apple's Command Line Tools" 'xcode-select -p && xcrun --find swiftc'

./install.sh --check > ~/out 2>&1; check "--check changes nothing" '[ -z "$(traces)" ] && grep -q "would:" ~/out'
gui ./install.sh > ~/out 2>&1; check "installs" '[ -d $A ] && grep -q "^Done" ~/out'
sleep 20; check "the app is running" 'pgrep -x QuotaWindow'
cat > ~/w.swift <<'S'
import CoreGraphics
let all = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
print(all.filter { $0[kCGWindowOwnerName as String] as? String == "QuotaWindow" && $0[kCGWindowLayer as String] as? Int == 0 && $0[kCGWindowIsOnscreen as String] as? Bool == true }.count, all.count)
S
swiftc -o ~/w ~/w.swift 2>/dev/null; W=$(gui ~/w); echo "windows: $W"
check "no window opens by itself" '[ "${W%% *}" = 0 ] && [ "${W##* }" -gt 0 ]'
check "no background job" '! ls ~/Library/LaunchAgents 2>/dev/null | grep -E "autowake|prewarm"'
snap codex-signed-out; check "only Codex, signed out" 'grep -q "^Codex" ~/codex-signed-out.tooltip.txt && ! grep -qE "^(Claude|Antigravity)" ~/codex-signed-out.tooltip.txt'

./install.sh --report > ~/out 2>&1; cat ~/out; check "a report names what can't be read" 'grep -q "^Codex: quota NOT read" ~/out && grep -q "^Claude Code: not found" ~/out'

curl -fsSL https://claude.ai/install.sh | bash > ~/out 2>&1; check "Claude Code installed with its own installer" '~/.local/bin/claude --version'
snap two-tools-signed-out; check "picture with Claude Code added" '[ -s ~/two-tools-signed-out.png ]'

defaults write io.github.weichenyeh.QuotaWindow cardOrder -array codex claude ag-gemini ag-claude
gui ./install.sh > ~/out 2>&1; check "updates" '[ -d ~/.quotawindow/backup/QuotaWindow.app ] && pgrep -x QuotaWindow'
check "the update keeps the card order" 'defaults read io.github.weichenyeh.QuotaWindow cardOrder | grep -m1 -E "codex|claude" | grep -q codex'

gui ./install.sh prewarm > ~/out 2>&1; check "prewarm on this Mac installs" '[ "$(cat ~/.quotawindow/role)" = both ] && ls ~/Library/LaunchAgents | grep -q codex-autowake'
check "its schedules are loaded" 'for l in com.autowake.ping com.yeh.codex-autowake com.yeh.prewarm.check; do gui launchctl print gui/$(id -u)/$l >/dev/null || exit 1; done'
check "nothing is on before a time is set" 'grep -qx ENABLED=false ~/.claude-autowake/local.env && grep -q "\"enabled\": false" ~/.codex-autowake/config.json'
T=$(date -v+1M +%H:%M); gui ~/.local/bin/prewarm set codex "$T" "$T" > ~/out 2>&1; sleep 75
check "the schedule fires at the time set" 'grep -q "Codex" ~/.codex-autowake/run.log'; tail -3 ~/.codex-autowake/run.log

/usr/bin/python3 -I -m unittest discover -s tests -q > ~/out 2>&1; check "Python tests" 'tail -1 ~/out | grep -q OK'
for t in claude_usage cards; do ./tests/test_$t.sh > ~/out 2>&1; check "test_$t" 'tail -1 ~/out | grep -q OK'; done
gui ./tests/test_time_field.sh > ~/out 2>&1; check "test_time_field" 'tail -1 ~/out | grep -q OK'
./tests/test_install.sh > ~/out 2>&1; check "test_install" 'tail -1 ~/out | grep -q OK'

gui ./install.sh uninstall > ~/out 2>&1; sleep 2; check "removes everything it added" '[ -z "$(traces)" ] && ! ls ~/Library/LaunchAgents 2>/dev/null | grep -qE "autowake|prewarm" && ! ls -d ~/.claude-autowake ~/.codex-autowake >/dev/null 2>&1 && ! pgrep -x QuotaWindow && ! defaults read io.github.weichenyeh.QuotaWindow >/dev/null 2>&1'
check "leaves the official tools" '[ -x ~/.local/bin/codex ] && [ -x ~/.local/bin/claude ]'
[ $BAD = 0 ] && echo "ALL PASSED" || echo "SOME FAILED"
STEPS
scp "${S[@]}" admin@"$IP":'*.png' "$OUT/" 2>/dev/null
grep -q '^ALL PASSED' "$OUT/result.txt" && OK=1
[ "${OK:-}" = 1 ]; exit
}
