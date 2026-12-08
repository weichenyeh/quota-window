#!/usr/bin/env bash
# install.sh — install one role of QuotaWindow on this Mac.
#
#   ./install.sh server   the always-on machine (Mac mini): schedules and sends the
#                         prewarm requests, checks sign-in state, keeps the status
#   ./install.sh app      the machine you work on (MacBook): menu bar app + `prewarm`
#                         remote (same name and actions as on the server), over SSH
#
# The same repo checkout serves both roles. The server host the app talks to is
# $QW_SERVER (default: mac-mini, an ~/.ssh/config alias).
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROLE="${1:-}"
SERVER="${QW_SERVER:-mac-mini}"
STATE="$HOME/.quotawindow"
BIN="$HOME/.local/bin"

case "$ROLE" in
  server|app) ;;
  *) echo "用法：./install.sh server | app" >&2; exit 2 ;;
esac
[ "$(uname)" = "Darwin" ] || { echo "只支援 macOS" >&2; exit 1; }
mkdir -p "$STATE" "$BIN"

if [ "$ROLE" = "server" ]; then
  # 解析外部 CLI 輸出的測試沒過就不安裝：格式改變時在這裡停下，而不是讓排程靜默中斷。
  if ! (cd "$REPO" && /usr/bin/python3 -I -m unittest discover -s tests -q); then
    echo "測試未通過，未安裝；先看 tests/ 的失敗訊息" >&2
    exit 1
  fi
  echo "▸ prewarm（Claude 與 Antigravity 的開關與平日／週末排程）"
  install -m 755 "$REPO/server/prewarm.py" "$STATE/prewarm.py"
  ln -sf "$STATE/prewarm.py" "$BIN/prewarm"

  echo "▸ Claude 執行腳本 → ~/.claude-autowake/bin"
  mkdir -p "$HOME/.claude-autowake/bin"
  for f in autowake.sh config.sh status.sh; do
    install -m 755 "$REPO/server/claude/$f" "$HOME/.claude-autowake/bin/$f"
  done
  if [ ! -f "$HOME/Library/LaunchAgents/com.autowake.ping.plist" ]; then
    # First install only: sync.sh writes a single daily schedule from PING_TIMES,
    # which would overwrite prewarm's weekday/weekend split on later runs.
    (cd "$REPO/server/claude" && ./sync.sh)
  fi

  echo "▸ Antigravity 執行腳本（重新安裝保留平日／週末排程）"
  /usr/bin/python3 "$REPO/server/antigravity/agy_autowake.py" install

  if [ -x "$BIN/codex" ]; then
    echo "▸ Codex 執行腳本"
    /usr/bin/python3 "$REPO/server/codex/codex_autowake.py" install
  fi

  echo "▸ 登入狀態檢查（在登入階段每 6 小時跑一次）"
  "$BIN/prewarm" install-check-agent

  echo server > "$STATE/role"
  echo
  "$BIN/prewarm" doctor || true
  exit 0
fi

# ── app ──────────────────────────────────────────────────────────────────
echo "▸ build QuotaWindow"
(cd "$REPO/app" && ./scripts/build.sh >/dev/null)
APP_SRC="$REPO/app/build/QuotaWindow.app"

echo "▸ 安裝到 /Applications（舊版備份到 $STATE/backup）"
mkdir -p "$STATE/backup"
pkill -x QuotaWindow 2>/dev/null || true
pkill -x ClaudeUsageMonitor 2>/dev/null || true
sleep 1
for old in /Applications/QuotaWindow.app /Applications/ClaudeUsageMonitor.app; do
  if [ -d "$old" ]; then
    rm -rf "$STATE/backup/$(basename "$old")"
    mv "$old" "$STATE/backup/"
  fi
done
ditto "$APP_SRC" /Applications/QuotaWindow.app
defaults write io.github.weichenyeh.QuotaWindow serverHost "$SERVER"

echo "▸ 登入項目：QuotaWindow 取代 ClaudeUsageMonitor"
osascript <<'OSA' >/dev/null
tell application "System Events"
  repeat with n in {"ClaudeUsageMonitor", "QuotaWindow"}
    if exists login item n then delete login item n
  end repeat
  make login item at end with properties {path:"/Applications/QuotaWindow.app", hidden:true}
end tell
OSA

echo "▸ prewarm 遙控器 → $BIN/prewarm"
rm -f "$BIN/autowake"
ln -sf "$REPO/cli/prewarm.py" "$BIN/prewarm"

echo app > "$STATE/role"
open -g /Applications/QuotaWindow.app

echo
if ssh -o BatchMode=yes -o ConnectTimeout=8 "$SERVER" '~/.local/bin/prewarm status' ; then
  echo "OK  連得到 server（${SERVER}）"
else
  echo "缺  連不到 server（${SERVER}）的 prewarm：先在那台執行 ./install.sh server"
fi
