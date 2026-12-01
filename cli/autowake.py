#!/usr/bin/env python3
"""Autowake 統一命令列入口（管理 Mac mini 上的 Claude、Codex、Antigravity 定時喚醒）。

統一語法：autowake [服務] [動作] [參數]
  無參數 / status            一次讀取三個服務的 status --json 並顯示總覽與指令速查
  <claude|codex|agy>         查看單一服務完整詳情（同 <服務> status）
  <claude|codex|agy> time [HH:MM]
  claude on | off
  <codex|agy> once HH:MM
  codex quota
  agy ping
"""

import datetime as dt
import json
import os
import re
import socket
import subprocess
import sys
import unicodedata


REMOTE_HOST = os.environ.get("REMOTE_MAC", "my-mac-mini")
SERVICES = ("claude", "codex", "agy")
TIME_RE = re.compile(r"^([01][0-9]|2[0-3]):[0-5][0-9]$")
CLAUDE_TIMES_RE = re.compile(r"^([01][0-9]|2[0-3]):[0-5][0-9](,([01][0-9]|2[0-3]):[0-5][0-9])*$")

JSON_COMMANDS = (
    ("claude", "cd ~/Developer/claude-autowake && ./status.sh --json"),
    ("codex", "/usr/bin/python3 ~/.codex-autowake/bin/codex_autowake.py status --json"),
    ("agy", "/usr/bin/python3 ~/.agy-autowake/bin/agy_autowake.py status --json"),
)

OUTCOME_LABELS = {
    "ok": "成功",
    "failed": "失敗",
    "disabled": "已關閉",
    "running": "執行中",
    "unknown": "未知",
}


def on_mac_mini():
    host = socket.gethostname().split(".")[0].lower()
    return "mac-mini" in host


def run_remote(shell_cmd, capture=False):
    if on_mac_mini():
        argv = ["/bin/zsh", "-c", shell_cmd]
    else:
        argv = ["ssh", "-o", "ConnectTimeout=5", REMOTE_HOST, shell_cmd]
    if capture:
        return subprocess.run(argv, text=True, capture_output=True, timeout=20,
                              stdin=subprocess.DEVNULL)
    return subprocess.run(argv)


def disp_width(text):
    return sum(2 if unicodedata.east_asian_width(ch) in ("W", "F") else 1 for ch in text)


def pad(text, width):
    return text + " " * max(0, width - disp_width(text))


def short_time(stamp):
    if not stamp:
        return "—"
    try:
        parsed = dt.datetime.fromisoformat(stamp)
        return parsed.strftime("%m-%d %H:%M")
    except ValueError:
        return str(stamp)[:16]


def format_kuma(configured, last_run):
    if not configured:
        return "未設定"
    if not last_run:
        return "已設定（尚未回報）"
    delivery = last_run.get("kuma_delivery")
    if delivery == "已送達":
        delivery = "up" if last_run.get("outcome") == "ok" else "down"
    if delivery in ("up", "down"):
        return "已送達（" + delivery + "）"
    return delivery or "沒有回報"


def format_once(svc_key, data):
    if svc_key == "claude":
        return "—"
    pending = data.get("once_scheduled")
    if pending:
        return "待執行 " + pending
    last_once = data.get("last_once")
    if last_once:
        outcome = OUTCOME_LABELS.get(last_once.get("outcome"), str(last_once.get("outcome") or ""))
        return "上次 " + short_time(last_once.get("time")) + " " + outcome
    return "—"


def fetch_all_json():
    # 每個服務以標記包住，單一服務壞掉或未裝時仍能正常顯示其餘服務。
    parts = []
    for key, cmd in JSON_COMMANDS:
        parts.append(
            f'printf "__SVC__:{key}\\n"; ({cmd}) 2>/dev/null || printf "__ERR__\\n"'
        )
    combined = "; ".join(parts)
    try:
        proc = run_remote(combined, capture=True)
    except subprocess.TimeoutExpired:
        return None, "連線逾時（" + REMOTE_HOST + "）"
    except OSError as exc:
        return None, "無法執行：" + str(exc)

    if proc.returncode != 0 and "__SVC__:" not in proc.stdout:
        err = (proc.stderr or "").strip().splitlines()
        msg = err[-1] if err else f"ssh 失敗（exit={proc.returncode}）"
        return None, msg

    results = {}
    current = None
    buffers = {}
    for line in proc.stdout.splitlines():
        if line.startswith("__SVC__:"):
            current = line.split(":", 1)[1].strip()
            buffers[current] = []
        elif current is not None:
            buffers[current].append(line)

    for key, _ in JSON_COMMANDS:
        lines = buffers.get(key, [])
        parsed = None
        for line in lines:
            if line.startswith("{"):
                try:
                    parsed = json.loads(line)
                    break
                except json.JSONDecodeError:
                    pass
        results[key] = parsed
    return results, None


def print_cheatsheet():
    print("常用指令（統一語法：autowake <服務> <動作>；服務 = claude | codex | agy）")
    print("  看狀態   autowake                        三服務總覽（本頁）")
    print("           autowake <服務>                 看單一服務詳情與 log 位置")
    print("  調每日   autowake <服務> time [HH:MM]    查看或修改每日排程時間")
    print("           autowake claude on | off        暫停／恢復 Claude 請求（off 仍送 Kuma）")
    print("  單次驗證 autowake <codex|agy> once HH:MM 今天預約多跑一次（不改每日、不送 Kuma）")
    print("           autowake codex quota            查 Codex 五小時額度與重置時間")


def print_help():
    print("用法：autowake [服務] [動作] [參數]")
    print("")
    print_cheatsheet()
    print("")
    print("服務支援對照：")
    print("  claude   status | time [HH:MM[,HH:MM]] | on | off")
    print("  codex    status | time [HH:MM] | once HH:MM | quota")
    print("  agy      status | time [HH:MM] | once HH:MM | ping（立即前景測一次）")
    print("")
    print("進階操作（更改 Kuma Push URL、看完整 log）：ssh mac-mini")


def show_overview(as_json=False):
    results, err = fetch_all_json()
    if err:
        print("autowake: " + err, file=sys.stderr)
        return 1
    if as_json:
        print(json.dumps(results, ensure_ascii=False, indent=2))
        return 0

    host_label = "本機" if on_mac_mini() else "mac-mini"
    print(f"=== Autowake 總覽（{host_label}）===\n")

    headers = ["服務", "每日排程", "排程狀態", "上次每日", "結果", "Kuma", "單次測試"]
    rows = []
    failures = []

    for key in SERVICES:
        data = results.get(key)
        if not data:
            rows.append([key, "讀取失敗", "—", "—", "—", "—", "—"])
            continue

        if key == "claude":
            times = ",".join(data.get("daily_times") or []) or "無排程"
            sched = times + ("（開啟）" if data.get("enabled") else "（已關閉）")
            loaded = "已載入" if data.get("loaded") else "未載入"
            last = data.get("last_run")
        else:
            if not data.get("installed"):
                sched = "未安裝"
                loaded = "未安裝"
            else:
                sched = data.get("daily_time") or "無排程"
                loaded = "已載入" if data.get("loaded") else "未載入"
            last = data.get("last_daily")

        last_time = short_time(last.get("time")) if last else "尚無紀錄"
        outcome_raw = last.get("outcome") if last else None
        outcome = OUTCOME_LABELS.get(outcome_raw, outcome_raw) if outcome_raw else "—"
        kuma = format_kuma(data.get("kuma_configured"), last)
        once_col = format_once(key, data)
        rows.append([key, sched, loaded, last_time, outcome, kuma, once_col])

        if outcome_raw == "failed" and last.get("detail"):
            failures.append((key, last["detail"]))

    widths = [disp_width(h) for h in headers]
    for row in rows:
        for idx, cell in enumerate(row):
            widths[idx] = max(widths[idx], disp_width(cell))

    def render(cols):
        return "  ".join(pad(c, widths[i]) for i, c in enumerate(cols)).rstrip()

    print(render(headers))
    print("  ".join("-" * w for w in widths))
    for row in rows:
        print(render(row))

    if failures:
        print("\n異常細節：")
        for key, detail in failures:
            print(f"  {key}: {detail}")

    print("")
    print_cheatsheet()
    return 0


def format_codex_quota(raw_stdout):
    try:
        data = json.loads(raw_stdout)
    except json.JSONDecodeError:
        print(raw_stdout, end="")
        return
    if data.get("error"):
        print("Codex 額度查詢失敗：" + str(data["error"]))
        return
    used = data.get("used_percent")
    window = data.get("window_minutes")
    resets = data.get("resets_at")
    reset_str = str(resets)
    if isinstance(resets, (int, float)):
        reset_str = dt.datetime.fromtimestamp(resets).astimezone().strftime("%Y-%m-%d %H:%M:%S %Z")
    elif isinstance(resets, str):
        reset_str = short_time(resets)
    print(f"Codex 額度（讀取於 {short_time(data.get('read_at'))}）")
    print(f"  視窗長度：{window} 分鐘")
    print(f"  已用比例：{used}%")
    print(f"  重置時間：{reset_str}")


PREWARM = "~/.local/bin/prewarm"
HHMM_RE = re.compile(r"^([01]?\d|2[0-3]):[0-5]\d$")


def dispatch_prewarm(svc, action, extra):
    """Claude 與 Antigravity 的開關與排程交給 Mac mini 上的 prewarm（平日／週末分開）。
    舊的 schedule.sh、toggle.sh on、sync.sh 會把排程改回每天同一時間，所以不再從這裡呼叫。"""
    target = "claude" if svc == "claude" else "antigravity"
    if action in ("on", "off", "now"):
        if extra:
            print(f"autowake {svc}: {action} 不接受額外參數", file=sys.stderr)
            return 2
        return run_remote(f"{PREWARM} {action} {target}").returncode
    # time
    if not extra:
        return run_remote(f"{PREWARM} status {target}").returncode
    if len(extra) > 2 or not all(HHMM_RE.match(t) for t in extra):
        print(f"autowake {svc}: 用法 time HH:MM（平日與週末相同）或 time 平日HH:MM 週末HH:MM", file=sys.stderr)
        return 2
    weekday, weekend = extra[0], extra[-1]
    return run_remote(f"{PREWARM} set {target} {weekday} {weekend}").returncode


def dispatch_service(svc, rest):
    action = rest[0] if rest else "status"
    extra = rest[1:]

    if svc in ("claude", "agy") and action in ("on", "off", "now", "time"):
        return dispatch_prewarm(svc, action, extra)

    if svc == "claude":
        if action in ("-h", "--help", "help"):
            print("用法：autowake claude <status | time [HH:MM[,HH:MM]] | on | off>")
            return 0
        if action == "status":
            if extra == ["--json"]:
                return run_remote("cd ~/Developer/claude-autowake && ./status.sh --json").returncode
            if extra:
                print("autowake claude: status 不接受額外參數", file=sys.stderr)
                return 2
            return run_remote("cd ~/Developer/claude-autowake && ./status.sh").returncode
        if action == "time":
            if len(extra) > 1:
                print("autowake claude: 參數太多", file=sys.stderr)
                return 2
            if extra:
                if not CLAUDE_TIMES_RE.match(extra[0]):
                    print("autowake claude: 時間須為 HH:MM（可用逗號分隔多個，例如 06:00,13:30）", file=sys.stderr)
                    return 2
                cmd = f'cd ~/Developer/claude-autowake && ./schedule.sh "{extra[0]}"'
            else:
                cmd = "cd ~/Developer/claude-autowake && ./schedule.sh"
            return run_remote(cmd).returncode
        if action in ("on", "off"):
            if extra:
                print(f"autowake claude: {action} 不接受額外參數", file=sys.stderr)
                return 2
            return run_remote(f"cd ~/Developer/claude-autowake && ./toggle.sh {action}").returncode
        if action == "once":
            print("autowake claude: 不支援 once；單次測試請在 Mac mini 執行 launchctl kickstart -p gui/$(id -u)/com.autowake.ping", file=sys.stderr)
            return 2
        print(f"autowake claude: 不認得的動作 '{action}'（支援：status | time | on | off）", file=sys.stderr)
        return 2

    # codex / agy
    script = (".codex-autowake/bin/codex_autowake.py" if svc == "codex"
              else ".agy-autowake/bin/agy_autowake.py")
    allowed = ("status", "time", "once", "quota") if svc == "codex" else ("status", "time", "once", "ping")

    if action in ("-h", "--help", "help"):
        print(f"用法：autowake {svc} <{' | '.join(allowed)}>")
        return 0
    if action in ("on", "off"):
        print(f"autowake {svc}: 目前不支援 on/off（只有 claude 有開關；若要停用請於 Mac mini 卸載排程）", file=sys.stderr)
        return 2
    if action not in allowed:
        print(f"autowake {svc}: 不認得的動作 '{action}'（支援：{' | '.join(allowed)}）", file=sys.stderr)
        return 2

    if action == "status":
        if extra == ["--json"]:
            return run_remote(f"/usr/bin/python3 ~/{script} status --json").returncode
        if extra:
            print(f"autowake {svc}: status 不接受額外參數", file=sys.stderr)
            return 2
        rc = run_remote(f"/usr/bin/python3 ~/{script} status").returncode
        if rc == 0:
            print("")
            print(f"常用：autowake {svc} time HH:MM｜autowake {svc} once HH:MM" +
                  ("｜autowake codex quota" if svc == "codex" else ""))
        return rc

    if action == "time":
        if len(extra) > 1:
            print(f"autowake {svc}: 參數太多", file=sys.stderr)
            return 2
        if extra and not TIME_RE.match(extra[0]):
            print(f"autowake {svc}: 時間須為 24 小時制 HH:MM，例如 06:00", file=sys.stderr)
            return 2
        arg = f" {extra[0]}" if extra else ""
        return run_remote(f"/usr/bin/python3 ~/{script} time{arg}").returncode

    if action == "once":
        if len(extra) != 1 or not TIME_RE.match(extra[0]):
            print(f"autowake {svc}: once 需要一個 24 小時制時間 HH:MM，例如 autowake {svc} once 14:10", file=sys.stderr)
            return 2
        return run_remote(f"/usr/bin/python3 ~/{script} once {extra[0]}").returncode

    if action == "quota":
        if extra and extra != ["--json"]:
            print("autowake codex: quota 不接受額外參數", file=sys.stderr)
            return 2
        proc = run_remote(f"/usr/bin/python3 ~/{script} quota", capture=True)
        if proc.returncode != 0:
            if proc.stderr:
                print(proc.stderr, end="", file=sys.stderr)
            return proc.returncode
        if extra == ["--json"]:
            print(proc.stdout, end="")
        else:
            format_codex_quota(proc.stdout)
        return 0

    if action == "ping":
        if extra:
            print("autowake agy: ping 不接受額外參數", file=sys.stderr)
            return 2
        return run_remote(f"/usr/bin/python3 ~/{script} ping").returncode

    return 2


def main(argv):
    if not argv:
        return show_overview(as_json=False)
    first = argv[0]
    if first in ("-h", "--help", "help"):
        print_help()
        return 0
    if first == "--json" and len(argv) == 1:
        return show_overview(as_json=True)
    if first == "status":
        if argv[1:] == ["--json"]:
            return show_overview(as_json=True)
        if len(argv) == 1:
            return show_overview(as_json=False)
        print("autowake: 查看單一服務請用 autowake <claude|codex|agy> status", file=sys.stderr)
        return 2
    if first in SERVICES:
        return dispatch_service(first, argv[1:])
    if first in ("time", "on", "off", "once", "quota", "ping"):
        example = f"autowake claude {first}" if first in ("time", "on", "off") else f"autowake agy {first}"
        print(f"autowake: 請先指定服務（claude | codex | agy），例如：{example}", file=sys.stderr)
        print("執行 `autowake --help` 看完整指令。", file=sys.stderr)
        return 2
    print(f"autowake: 不認得的指令 '{first}'（執行 `autowake --help` 看用法）", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
