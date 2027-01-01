#!/usr/bin/env python3
"""Autowake 統一命令列入口（管理常開 Mac 上的 Claude、Codex、Antigravity 定時喚醒）。

用法：prewarm [服務] [動作] [參數]（工作用 Mac 上的遠端，常開 Mac 上同名指令是 server 本身）
  無參數 / status            一次讀取三個服務的 status --json 並顯示總覽與指令速查
  <claude|codex|agy>         查看單一服務完整詳情（同 <服務> status）
  <claude|codex|agy> time [HH:MM]
  claude on | off
  <codex|agy> once HH:MM
  codex quota
  agy ping [gemini | claude]
  agy daily|weekly <gemini | claude> on | off
  agy history [--days N]
"""

import datetime as dt
import functools
import json
import os
import re
import subprocess
import sys
import unicodedata


@functools.lru_cache(maxsize=None)
def server_host():
    """送出請求的那台 Mac：與選單列 App 讀同一個設定，由 `QW_SERVER=… ./install.sh app` 寫入。"""
    if os.environ.get("QW_SERVER"):
        return os.environ["QW_SERVER"]
    try:
        proc = subprocess.run(["defaults", "read", "io.github.weichenyeh.QuotaWindow", "serverHost"],
                              text=True, capture_output=True, timeout=5)
        return proc.stdout.strip() or "local"
    except (OSError, subprocess.TimeoutExpired):
        return "local"


SERVICES = ("claude", "codex", "agy")
TIME_RE = re.compile(r"^([01][0-9]|2[0-3]):[0-5][0-9]$")
CLAUDE_TIMES_RE = re.compile(r"^([01][0-9]|2[0-3]):[0-5][0-9](,([01][0-9]|2[0-3]):[0-5][0-9])*$")

JSON_COMMANDS = (
    ("claude", "~/.claude-autowake/bin/status.sh --json"),
    ("codex", "/usr/bin/python3 ~/.codex-autowake/bin/codex_autowake.py status --json"),
    ("agy", "/usr/bin/python3 ~/.agy-autowake/bin/agy_autowake.py status --json"),
)

OUTCOME_LABELS = {
    "ok": "成功",
    "failed": "失敗",
    "disabled": "已關閉",
    "used_up": "額度用完",
    "running": "執行中",
    "unknown": "未知",
}


def on_server():
    return server_host() == "local"


def run_remote(shell_cmd, capture=False):
    if on_server():
        argv = ["/bin/zsh", "-c", shell_cmd]
    else:
        argv = ["ssh", "-o", "ConnectTimeout=5", server_host(), shell_cmd]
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
        delivery = "up" if last_run.get("outcome") in ("ok", "disabled", "used_up") else "down"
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
        return None, "連線逾時（" + server_host() + "）"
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
    print("常用指令（prewarm <服務> <動作>；服務 = claude | agy | codex）")
    print("  看狀態   prewarm                         三家總覽（本頁）")
    print("           prewarm <服務>                  單一服務詳情與 log 位置")
    print("  排程     prewarm <claude|agy> time [平日HH:MM [週末HH:MM]]  查看時間；修改後即開啟")
    print("           prewarm <claude|agy|codex> on | off  開或關（關閉時排程照跑、不送、照樣回報 Kuma）")
    print("           prewarm <claude|agy> now        立刻預熱一次（關閉時也會送）")
    print("           prewarm codex time [HH:MM]      Codex 的每日時間，可再加週末時間")
    print("  單次驗證 prewarm <codex|agy> once HH:MM  今天預約多跑一次（不改排程、不送 Kuma）")
    print("           prewarm codex quota             查 Codex 五小時額度與重置時間")
    print("  分組管理 prewarm agy daily|weekly <gemini|claude> on|off  切換單組每日預熱／週視窗接續")
    print("           prewarm agy now [gemini|claude] 立刻預熱指定群組（預設兩組）")
    print("           prewarm agy history [--days N]  看最近幾天的重置時間變化紀錄")


def print_help():
    print("用法：prewarm [服務] [動作] [參數]")
    print("")
    print_cheatsheet()
    print("")
    print("服務支援對照：")
    print("  claude   status | time [平日HH:MM [週末HH:MM]] | on | off | now")
    print("  codex    status | time [平日HH:MM [週末HH:MM]] | on | off | now | once HH:MM | quota")
    print("  agy      status | time [平日HH:MM [週末HH:MM]] | on | off | now [gemini|claude] | daily|weekly <gemini|claude> on|off | once HH:MM | ping | history [--days N]")
    print("")
    print("進階操作（更改 Kuma Push URL、看完整 log）：ssh " + server_host())


def show_overview(as_json=False):
    results, err = fetch_all_json()
    if err:
        print("prewarm: " + err, file=sys.stderr)
        return 1
    if as_json:
        print(json.dumps(results, ensure_ascii=False, indent=2))
        return 0

    host_label = "本機" if on_server() else server_host()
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
                if key == "codex" and data.get("weekday") != data.get("weekend"):
                    sched = "平日 %s 週末 %s" % (data["weekday"], data["weekend"])
                if data.get("daily_time") and "enabled" in data:
                    sched += "（開啟）" if data.get("enabled") else "（已關閉）"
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

    agy_data = results.get("agy") or {}
    agy_groups = agy_data.get("groups")
    agy_watch = agy_data.get("watch") or {}
    if agy_groups:
        g_info = agy_groups.get("Gemini") or {}
        c_info = agy_groups.get("Claude") or {}
        g_txt = f"Gemini: Daily {'開' if g_info.get('daily') else '關'} Weekly {'開' if g_info.get('weekly') else '關'}"
        c_txt = f"Claude: Daily {'開' if c_info.get('daily') else '關'}"
        if c_info.get("weekly"):
            c_txt += " Weekly 開"
        poll_lbl = short_time(agy_watch.get("last_poll"))
        pends = []
        for gname in ("Gemini", "Claude"):
            pend = (agy_groups.get(gname) or {}).get("pending")
            if pend:
                pends.append(f"{gname}({short_time(pend.get('next_allowed_at'))})")
        pend_lbl = "、".join(pends) if pends else "無"
        err_lbl = f"｜錯誤：{agy_watch['last_error']}" if agy_watch.get("last_error") else ""
        print(f"\nAntigravity  {g_txt} · {c_txt}｜上次輪詢 {poll_lbl}｜待接續 {pend_lbl}{err_lbl}")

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


def normalize_agy_group(name):
    key = (name or "").strip().lower()
    if key == "gemini":
        return "Gemini"
    if key == "claude":
        return "Claude"
    return None


def dispatch_prewarm(svc, action, extra):
    """Claude 與 Antigravity 的開關與排程交給常開 Mac 上的 prewarm（平日／週末分開）。
    舊的 schedule.sh、toggle.sh on、sync.sh 會把排程改回每天同一時間，所以不再從這裡呼叫。"""
    target = "antigravity" if svc == "agy" else svc
    if action in ("on", "off"):
        if extra:
            print(f"prewarm {svc}: {action} 不接受額外參數", file=sys.stderr)
            return 2
        return run_remote(f"{PREWARM} {action} {target}").returncode
    if action == "now":
        if not extra:
            return run_remote(f"{PREWARM} now {target}").returncode
        if svc == "agy" and len(extra) == 1:
            grp = normalize_agy_group(extra[0])
            if grp:
                return run_remote(f"{PREWARM} now {target} {grp}").returncode
        print(f"prewarm {svc}: now " + ("用法 now [gemini | claude]" if svc == "agy" else "不接受額外參數"),
              file=sys.stderr)
        return 2
    if action in ("daily", "weekly"):
        if len(extra) != 2 or not normalize_agy_group(extra[0]) or extra[1].lower() not in ("on", "off"):
            print(f"prewarm agy: 用法 {action} <gemini | claude> <on | off>", file=sys.stderr)
            return 2
        grp = normalize_agy_group(extra[0])
        return run_remote(f"{PREWARM} group {target} {grp} {action} {extra[1].lower()}").returncode
    # time
    if not extra:
        return run_remote(f"{PREWARM} status {target}").returncode
    if len(extra) > 2 or not all(HHMM_RE.match(t) for t in extra):
        print(f"prewarm {svc}: 用法 time HH:MM（平日與週末相同）或 time 平日HH:MM 週末HH:MM", file=sys.stderr)
        return 2
    weekday, weekend = extra[0], extra[-1]
    return run_remote(f"{PREWARM} set {target} {weekday} {weekend}").returncode


def dispatch_service(svc, rest):
    action = rest[0] if rest else "status"
    extra = rest[1:]

    if (svc in ("claude", "codex", "agy") and action in ("on", "off", "now", "time")) or (
            svc == "agy" and action in ("daily", "weekly")):
        return dispatch_prewarm(svc, action, extra)

    if svc == "claude":
        if action in ("-h", "--help", "help"):
            print("用法：prewarm claude <status | time [平日HH:MM [週末HH:MM]] | on | off | now>")
            return 0
        if action == "status":
            if extra == ["--json"]:
                return run_remote("~/.claude-autowake/bin/status.sh --json").returncode
            if extra:
                print("prewarm claude: status 不接受額外參數", file=sys.stderr)
                return 2
            return run_remote("~/.claude-autowake/bin/status.sh").returncode
        if action == "once":
            print("prewarm claude: 不支援 once；單次測試請在常開 Mac 執行 launchctl kickstart -p gui/$(id -u)/com.autowake.ping", file=sys.stderr)
            return 2
        print(f"prewarm claude: 不認得的動作 '{action}'（支援：status | time | on | off | now）", file=sys.stderr)
        return 2

    # codex / agy
    script = (".codex-autowake/bin/codex_autowake.py" if svc == "codex"
              else ".agy-autowake/bin/agy_autowake.py")
    allowed = ("status", "time", "on", "off", "once", "quota") if svc == "codex" else (
        "status", "time", "once", "ping", "history")

    if action in ("-h", "--help", "help"):
        print(f"用法：prewarm {svc} <{' | '.join(allowed)}>")
        return 0
    if action not in allowed:
        print(f"prewarm {svc}: 不認得的動作 '{action}'（支援：{' | '.join(allowed)}）", file=sys.stderr)
        return 2

    if action == "status":
        if extra == ["--json"]:
            return run_remote(f"/usr/bin/python3 ~/{script} status --json").returncode
        if extra:
            print(f"prewarm {svc}: status 不接受額外參數", file=sys.stderr)
            return 2
        rc = run_remote(f"/usr/bin/python3 ~/{script} status").returncode
        if rc == 0:
            print("")
            print(f"常用：prewarm {svc} time HH:MM｜prewarm {svc} once HH:MM" +
                  ("｜prewarm codex quota" if svc == "codex"
                   else "｜prewarm agy daily|weekly <gemini|claude> on|off｜prewarm agy history"))
        return rc

    if action == "time":
        if len(extra) > 1:
            print(f"prewarm {svc}: 參數太多", file=sys.stderr)
            return 2
        if extra and not TIME_RE.match(extra[0]):
            print(f"prewarm {svc}: 時間須為 24 小時制 HH:MM，例如 06:00", file=sys.stderr)
            return 2
        arg = f" {extra[0]}" if extra else ""
        return run_remote(f"/usr/bin/python3 ~/{script} time{arg}").returncode

    if action == "once":
        if len(extra) != 1 or not TIME_RE.match(extra[0]):
            print(f"prewarm {svc}: once 需要一個 24 小時制時間 HH:MM，例如 prewarm {svc} once 14:10", file=sys.stderr)
            return 2
        return run_remote(f"/usr/bin/python3 ~/{script} once {extra[0]}").returncode

    if action == "quota":
        if extra and extra != ["--json"]:
            print("prewarm codex: quota 不接受額外參數", file=sys.stderr)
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

    if action in ("on", "off"):
        if extra:
            print(f"prewarm {svc}: {action} 不接受額外參數", file=sys.stderr)
            return 2
        return run_remote(f"/usr/bin/python3 ~/{script} {action}").returncode

    if action == "ping":
        if not extra:
            return run_remote(f"/usr/bin/python3 ~/{script} ping").returncode
        if len(extra) == 1 and normalize_agy_group(extra[0]):
            return run_remote(f"/usr/bin/python3 ~/{script} ping {normalize_agy_group(extra[0])}").returncode
        print("prewarm agy: 用法 ping [gemini | claude]", file=sys.stderr)
        return 2

    if action == "history":
        if not extra:
            return run_remote(f"/usr/bin/python3 ~/{script} history").returncode
        if len(extra) == 2 and extra[0] == "--days" and extra[1].isdigit():
            return run_remote(f"/usr/bin/python3 ~/{script} history --days {extra[1]}").returncode
        print("prewarm agy: 用法 history [--days N]", file=sys.stderr)
        return 2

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
        print("prewarm: 查看單一服務請用 prewarm <claude|codex|agy> status", file=sys.stderr)
        return 2
    if first in SERVICES:
        return dispatch_service(first, argv[1:])
    if first in ("time", "on", "off", "once", "quota", "ping", "daily", "weekly", "history"):
        example = f"prewarm claude {first}" if first in ("time", "on", "off") else f"prewarm agy {first}"
        print(f"prewarm: 請先指定服務（claude | codex | agy），例如：{example}", file=sys.stderr)
        print("執行 `prewarm --help` 看完整指令。", file=sys.stderr)
        return 2
    print(f"prewarm: 不認得的指令 '{first}'（執行 `prewarm --help` 看用法）", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
