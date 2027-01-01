#!/usr/bin/env bash
# install.sh — install QuotaWindow on this Mac.
#
#   ./install.sh              see quota on this Mac: builds the menu bar app, nothing else
#   ./install.sh --check      say what an install would need and change, then stop
#   ./install.sh --report     print what a problem report needs: versions, and whether each quota can be read
#   ./install.sh uninstall    remove the app, its settings and its cache
#
# Two Macs, with an always-on one sending prewarm requests (docs/two-macs.md):
#   ./install.sh server                    on the always-on Mac
#   QW_SERVER=<ssh host> ./install.sh app  on the Mac you work on
#
# Every check runs before the first change. A failed check leaves the Mac as it was.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROLE="${1:-mac}"
STATE="$HOME/.quotawindow"
BIN="$HOME/.local/bin"
DOMAIN="${QW_BUNDLE_ID:-io.github.weichenyeh.QuotaWindow}"
APPS="${QW_APPS_DIR:-/Applications}"
APP="$APPS/QuotaWindow.app"

say()  { printf '%s\n' "$*"; }
fail() { printf 'Stopped: %s\nNothing was changed.\n' "$*" >&2; exit 1; }

find_tool() {  # the same order as the app (app/QuotaWindow/Services/Tools.swift)
  local d p=""
  p="$(defaults read "$DOMAIN" "$1Path" 2>/dev/null || true)"
  if [ -n "$p" ]; then [ -x "$p" ] && printf '%s' "$p"; return; fi
  if [ -z "${QW_TOOL_DIRS+set}" ]; then   # tests name the folders and skip the shell
    p="$(/bin/zsh -lic "printf '\n__QW__%s\n' \"\$(command -v $1)\"" 2>/dev/null </dev/null | sed -n 's/^__QW__\(\/.*\)/\1/p' | tail -1)"
    if [ -n "$p" ] && [ -x "$p" ]; then printf '%s' "$p"; return 0; fi
  fi
  for d in "$BIN" ${QW_TOOL_DIRS-/opt/homebrew/bin /usr/local/bin /Applications/ChatGPT.app/Contents/Resources /Applications/Codex.app/Contents/Resources /Applications/Gemini.app/Contents/Helpers} "$HOME/.claude/local"; do
    if [ -x "$d/$1" ]; then printf '%s' "$d/$1"; return 0; fi
  done
  return 1
}

case "$ROLE" in
  mac|app|server|uninstall|--check|--report) ;;
  *) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac

if [ "$ROLE" = --report ]; then
  tidy() { sed "s|$HOME|~|g"; }
  say "QuotaWindow $(cat "$REPO/VERSION") source, $(git -C "$REPO" rev-parse --short HEAD 2>/dev/null || echo 'no git')"
  say "macOS $(sw_vers -productVersion) ($(sw_vers -buildVersion)), $(uname -m), $(defaults read -g AppleLocale 2>/dev/null || echo '?')"
  say "Build tools: $({ xcode-select -p && xcrun swiftc --version | head -1; } 2>/dev/null | paste -sd ' ' - | grep . || echo missing)"
  if [ "$(plutil -extract QWReport raw "$APP/Contents/Info.plist" 2>/dev/null)" = true ]; then
    "$APP/Contents/MacOS/QuotaWindow" --report
  else
    say "App: not installed, or older than this folder"
    for t in claude codex agy; do say "$t: $(find_tool $t | tidy | grep . || echo 'not found')"; done
  fi
  crash="$(ls -t "$HOME/Library/Logs/DiagnosticReports" 2>/dev/null | grep '^QuotaWindow-' | head -1 || true)"
  say "Latest crash: ${crash:-none}"
  exit 0
fi

# ── Checks ────────────────────────────────────────────────────────────────
[ "$(uname)" = "Darwin" ] || fail "QuotaWindow runs on macOS only."
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 13 ] || fail "macOS 13 or later is needed."
CONFIGURED="$(defaults read "$DOMAIN" serverHost 2>/dev/null || true)"
SERVER="${QW_SERVER:-$CONFIGURED}"

if [ "$ROLE" = uninstall ]; then
  if [ -f "$HOME/Library/LaunchAgents/com.autowake.ping.plist" ] || [ -f "$HOME/Library/LaunchAgents/com.yeh.codex-autowake.plist" ] \
     || [ -f "$HOME/Library/LaunchAgents/com.yeh.agy-autowake.plist" ]; then
    fail "this Mac sends prewarm requests. Remove the schedules first: docs/two-macs.md#remove-the-server"
  fi
  pkill -x QuotaWindow 2>/dev/null || true
  for target in "$APP" "$HOME/.cache/quotawindow" "$HOME/Library/Application Support/QuotaWindow" "$STATE"; do
    [ ! -e "$target" ] || { rm -rf "$target"; say "Removed $target"; }
  done
  if [ "$(readlink "$BIN/prewarm" 2>/dev/null)" = "$REPO/cli/prewarm.py" ]; then rm "$BIN/prewarm"; say "Removed $BIN/prewarm"; fi
  defaults delete "$DOMAIN" >/dev/null 2>&1 || true
  say "QuotaWindow is removed. Claude Code, Codex and Antigravity, and their sign-ins, are untouched."
  exit 0
fi

CLAUDE="$(find_tool claude || true)"; CODEX="$(find_tool codex || true)"; AGY="$(find_tool agy || true)"
say "Found on this Mac:"
say "  Claude Code   ${CLAUDE:-not installed}"
say "  Codex         ${CODEX:-not installed}"
say "  Antigravity   ${AGY:-not installed}"
[ -n "$CLAUDE$CODEX$AGY" ] || [ "$ROLE" = app ] || fail "install Claude Code, Codex or Antigravity CLI and sign in first."

if [ "$ROLE" != server ]; then
  # xcode-select first: on a Mac without the tools, xcrun opens a dialog.
  { xcode-select -p && xcrun --find swiftc; } >/dev/null 2>&1 || fail "Apple's Command Line Tools are missing. Run: xcode-select --install"
fi
if [ "$ROLE" = app ] && { [ -z "$SERVER" ] || [ "$SERVER" = local ]; }; then
  fail "name the always-on Mac: QW_SERVER=<ssh host> ./install.sh app"
fi
if { [ "$ROLE" = mac ] || [ "$ROLE" = --check ]; } && [ -n "$CONFIGURED" ] && [ "$CONFIGURED" != local ]; then
  fail "this Mac uses prewarm on $CONFIGURED. Update it with: ./install.sh app
To use this Mac alone instead, first run: defaults delete $DOMAIN serverHost"
fi
if [ "$ROLE" = --check ]; then
  say; say "./install.sh would:"
  say "  build the app from this folder"
  say "  put it in $APP$([ ! -d "$APP" ] || printf ' (the current one moves to %s/backup)' "$STATE")"
  say "  open it"
  say "It adds no login item, no background job and no terminal command, and sends no request to a model."
  exit 0
fi

# ── Always-on Mac ─────────────────────────────────────────────────────────
if [ "$ROLE" = server ]; then
  # Parsers of other tools' output are tested first: a changed format stops here, not silently on a schedule.
  (cd "$REPO" && /usr/bin/python3 -I -m unittest discover -s tests -q) || fail "the tests did not pass."
  mkdir -p "$STATE" "$BIN"
  say "▸ prewarm command"
  install -m 755 "$REPO/server/prewarm.py" "$STATE/prewarm.py"
  ln -sf "$STATE/prewarm.py" "$BIN/prewarm"
  if [ -n "$CLAUDE" ]; then
    say "▸ Claude → ~/.claude-autowake/bin"
    mkdir -p "$HOME/.claude-autowake/bin"
    for f in autowake.sh config.sh status.sh; do
      install -m 755 "$REPO/server/claude/$f" "$HOME/.claude-autowake/bin/$f"
    done
    # First install only: sync.sh writes one daily time and would overwrite the weekday/weekend split.
    [ -f "$HOME/Library/LaunchAgents/com.autowake.ping.plist" ] || (cd "$REPO/server/claude" && ./sync.sh)
  fi
  if [ -n "$AGY" ]; then
    say "▸ Antigravity (keeps its weekday and weekend times)"
    /usr/bin/python3 "$REPO/server/antigravity/agy_autowake.py" install
  fi
  if [ -n "$CODEX" ]; then
    say "▸ Codex"
    /usr/bin/python3 "$REPO/server/codex/codex_autowake.py" install
  fi
  say "▸ Sign-in check, every 6 hours inside the login session"
  "$BIN/prewarm" install-check-agent
  echo server > "$STATE/role"
  say; "$BIN/prewarm" doctor || true
  exit 0
fi

# ── Menu bar app ──────────────────────────────────────────────────────────
say; say "▸ Building QuotaWindow $(cat "$REPO/VERSION")"
LOG="$(mktemp)"
if ! (cd "$REPO/app" && ./scripts/build.sh --no-dmg) >"$LOG" 2>&1; then
  tail -20 "$LOG" | sed "s|$HOME|~|g" >&2; fail "the build failed (full log: $LOG)."
fi
rm -f "$LOG"

pkill -x QuotaWindow 2>/dev/null || true
if [ -d "$APP" ]; then
  mkdir -p "$STATE/backup"
  rm -rf "$STATE/backup/QuotaWindow.app"
  mv "$APP" "$STATE/backup/"
  say "▸ The previous app is in $STATE/backup"
fi
mkdir -p "$APPS"
ditto "$REPO/app/build/QuotaWindow.app" "$APP"
say "▸ Installed $APP"

if [ "$ROLE" = app ]; then
  defaults write "$DOMAIN" serverHost "$SERVER"
  mkdir -p "$STATE" "$BIN"
  ln -sf "$REPO/cli/prewarm.py" "$BIN/prewarm"
  echo app > "$STATE/role"
  say "▸ prewarm command → $BIN/prewarm (keep this folder: the command runs from it)"
fi
open -g "$APP"

if [ "$ROLE" = app ]; then
  if ssh -o BatchMode=yes -o ConnectTimeout=8 "$SERVER" '~/.local/bin/prewarm status'; then
    say "OK  $SERVER answers."
  else
    say "$SERVER does not answer. Run ./install.sh server there, then check: ssh $SERVER"
  fi
else
  say; say "Done. QuotaWindow is in the menu bar; click it to see your quota."
  say "Right-click it for Launch at Login. Remove it with: ./install.sh uninstall"
fi
