#!/usr/bin/env python3
"""在 Mac mini 定時呼叫 Codex，提早啟動訂閱用量期間。

``install`` 安裝每日 LaunchAgent；``time HH:MM`` 改每日時間；
``once HH:MM`` 今天額外執行一次；``status`` 讀排程及上次結果，
``status --json`` 是同一份現況給程式讀的版本。
"""

import argparse
import datetime as dt
import fcntl
import getpass
import hashlib
import json
import os
import plistlib
import select
import shutil
import subprocess
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path


LABEL = "com.yeh.codex-autowake"
ONCE_LABEL = LABEL + ".once"
ROOT = Path.home() / ".codex-autowake"
INSTALLED = ROOT / "bin" / "codex_autowake.py"
PLIST = Path.home() / "Library" / "LaunchAgents" / (LABEL + ".plist")
ONCE_PLIST = PLIST.with_name(ONCE_LABEL + ".plist")
CONFIG = ROOT / "config.json"
RESULT = ROOT / "last-run.json"
DAILY_RESULT = ROOT / "last-daily.json"
ONCE_RESULT = ROOT / "last-once.json"
RUNS = ROOT / "runs"
LOCAL_ENV = ROOT / "local.env"
LOG = ROOT / "run.log"
ONCE_LOG = ROOT / "once.log"
EVENTS = ROOT / "logs"
def installed_at(name):
    """Where install.sh prewarm found a tool: a Mac in daily use may have it from npm, Homebrew or a desktop app."""
    try:
        return Path(json.loads((Path.home() / ".quotawindow" / "tools.json").read_text())[name])
    except (OSError, ValueError, KeyError):
        return Path("/nonexistent")


# QW_CODEX：選單列 App 找到的位置；排程執行時依序找常見的安裝位置。
CODEX = next((p for p in (Path(os.environ.get("QW_CODEX") or "/nonexistent"), installed_at("codex"), Path.home() / ".local/bin/codex",
                          Path("/opt/homebrew/bin/codex"), Path("/usr/local/bin/codex")) if p.exists()),
             Path.home() / ".local/bin/codex")
MODEL = "gpt-6-luna"
PROMPT = "Reply with exactly OK. Do not use tools."


def stamp():
    return dt.datetime.now().astimezone().isoformat(timespec="seconds")


def secure_json(path, data):
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    tmp = path.with_name(path.name + "." + str(os.getpid()) + ".tmp")
    with tmp.open("w") as fh:
        os.fchmod(fh.fileno(), 0o600)
        json.dump(data, fh, ensure_ascii=False)
        fh.write("\n")
    tmp.replace(path)


def parse_time(value):
    try:
        parsed = dt.datetime.strptime(value, "%H:%M")
    except ValueError as exc:
        raise ValueError("時間必須是 24 小時制 HH:MM，例如 07:00") from exc
    if parsed.strftime("%H:%M") != value:
        raise ValueError("時間必須是 24 小時制 HH:MM，例如 07:00")
    return parsed.hour, parsed.minute


def schedule():
    intervals = plistlib.loads(PLIST.read_bytes())["StartCalendarInterval"]
    rows = intervals if isinstance(intervals, list) else [intervals]
    def at(day):
        for row in rows:
            if row.get("Weekday") in (None, day):
                return "%02d:%02d" % (row["Hour"], row["Minute"])
    return at(1), at(6)


def daily_time():
    if not CONFIG.exists():
        return "07:00"
    value = json.loads(CONFIG.read_text()).get("daily_time", "07:00")
    parse_time(value)
    return value


def enabled():
    """預熱開關，由 on/off 寫入 config.json；關掉時排程照跑、不送請求、照樣回報 Kuma。"""
    if not CONFIG.exists():
        return True
    return json.loads(CONFIG.read_text()).get("enabled", True)


def set_enabled(on):
    cfg = json.loads(CONFIG.read_text()) if CONFIG.exists() else {}
    cfg["enabled"] = bool(on)
    secure_json(CONFIG, cfg)
    print("codex 已" + ("開啟" if on else "關閉") + "預熱")


def codex_env():
    env = os.environ.copy()
    for key in ("OPENAI_API_KEY", "CODEX_API_KEY", "CODEX_ACCESS_TOKEN"):
        env.pop(key, None)
    env["PATH"] = str(CODEX.parent) + ":/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    return env


def push_url():
    if not LOCAL_ENV.exists():
        return None
    try:
        lines = LOCAL_ENV.read_text().splitlines()
    except OSError:
        return None
    for line in lines:
        if line.startswith("KUMA_PUSH_URL="):
            return line.partition("=")[2].strip() or None
    return None


def set_push_url():
    if not sys.stdin.isatty():
        raise SystemExit("請在有終端機的 SSH 連線執行；設定未更動")
    value = getpass.getpass("Codex Kuma Push URL（輸入不顯示）：").strip()
    parsed = urllib.parse.urlsplit(value)
    if (parsed.scheme != "https" or not parsed.netloc or
            not parsed.path.startswith("/api/push/") or
            not parsed.path.removeprefix("/api/push/") or parsed.fragment):
        raise SystemExit("需要 HTTPS 的 Kuma Push URL；設定未更動")
    # Kuma UI 複製的 URL 可能附範例參數，執行時自行產生實際狀態。
    base = urllib.parse.urlunsplit((parsed.scheme, parsed.netloc, parsed.path, "", ""))
    ROOT.mkdir(mode=0o700, exist_ok=True)
    tmp = LOCAL_ENV.with_name("local.env.tmp")
    with tmp.open("w") as fh:
        os.fchmod(fh.fileno(), 0o600)
        fh.write("KUMA_PUSH_URL=" + base + "\n")
    tmp.replace(LOCAL_ENV)
    print("Codex Kuma Push URL 已儲存；不顯示內容。每日執行才會送出心跳。")


def kuma_push(ok, phase):
    url = push_url()
    if not url:
        return "未設定"
    query = urllib.parse.urlencode({"status": "up" if ok else "down",
                                    "msg": "Codex daily " + ("ok" if ok else "failed: " + phase)})
    try:
        with urllib.request.urlopen(url + "?" + query, timeout=10) as response:
            if response.status != 200 or not json.load(response).get("ok"):
                return "未送達"
    except (OSError, ValueError):
        return "未送達"
    return "已送達"


def save_events(started, stdout, stderr):
    EVENTS.mkdir(mode=0o700, parents=True, exist_ok=True)
    name = started.replace(":", "-").replace("+", "_")
    paths = (EVENTS / (name + ".jsonl"), EVENTS / (name + ".stderr.log"))
    for path, content in zip(paths, (stdout, stderr)):
        with path.open("w") as fh:
            os.fchmod(fh.fileno(), 0o600)
            fh.write(content or "")
    for pattern in ("*.jsonl", "*.stderr.log"):
        for stale in sorted(EVENTS.glob(pattern), reverse=True)[14:]:
            stale.unlink()
    return str(paths[0]), str(paths[1])


def error_message(event):
    value = event.get("error") or event.get("message") or ""
    if isinstance(value, dict):
        value = value.get("message") or value.get("codexErrorInfo") or value
    return str(value)[-800:]


def run(kind="daily"):
    ROOT.mkdir(mode=0o700, exist_ok=True)
    started = stamp()
    run_dir = RUNS / kind
    run_path = run_dir / (started.replace(":", "-").replace("+", "_") +
                          "-" + str(os.getpid()) + ".json")
    latest = DAILY_RESULT if kind == "daily" else ONCE_RESULT
    state = {"started_at": started, "time": started, "kind": kind,
             "status": "running", "phase": "start", "model": MODEL,
             "script_sha256": hashlib.sha256(Path(__file__).read_bytes()).hexdigest()[:12],
             "record": str(run_path)}

    def record(phase, detail=None, **extra):
        state.update({"time": stamp(), "phase": phase, **extra})
        if detail is not None:
            state["detail"] = detail
        secure_json(run_path, state)
        secure_json(latest, state)
        secure_json(RESULT, state)

    def finish(ok, detail, phase, **extra):
        record(phase, detail, status="completed", ok=ok, **extra)
        print(state["time"], detail, flush=True)
        return 0 if ok else 1

    record("start")
    try:
        with (ROOT / "run.lock").open("w") as lock:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                return finish(False, "已有一次 Codex 請求正在執行", "lock")

            if kind == "daily" and not enabled():
                return finish(True, "預熱已關閉，沒有送出請求", "disabled", disabled=True)

            record("preflight")
            if not CODEX.is_file():
                return finish(False, "Codex CLI 不存在", "preflight")
            env = codex_env()

            record("auth")
            try:
                login = subprocess.run([str(CODEX), "login", "status"], env=env,
                                       text=True, capture_output=True, timeout=15)
            except (OSError, subprocess.TimeoutExpired) as exc:
                return finish(False, "無法確認 Codex 登入：" + type(exc).__name__, "auth")
            if login.returncode != 0 or "using ChatGPT" not in (login.stdout + login.stderr):
                return finish(False, "Codex CLI 未以 ChatGPT 帳號登入", "auth",
                              exit_code=login.returncode)

            work = ROOT / "work"
            work.mkdir(mode=0o700, exist_ok=True)
            command = [str(CODEX), "exec", "--ephemeral", "--ignore-user-config",
                       "--skip-git-repo-check", "--sandbox", "read-only",
                       "--json", "-m", MODEL, "-C", str(work), PROMPT]
            if kind == "daily":
                state["before"] = quota_snapshot()
                state["sent_at"] = int(time.time())
            record("request")
            begun = time.monotonic()
            try:
                proc = subprocess.run(command, env=env, text=True, capture_output=True,
                                      timeout=180, stdin=subprocess.DEVNULL)
            except subprocess.TimeoutExpired as exc:
                out = exc.stdout.decode(errors="replace") if isinstance(exc.stdout, bytes) else exc.stdout
                err = exc.stderr.decode(errors="replace") if isinstance(exc.stderr, bytes) else exc.stderr
                events, stderr_log = save_events(started, out, err)
                return finish(False, "Codex 執行逾時（180 秒）", "request",
                              duration_seconds=round(time.monotonic() - begun, 2),
                              events=events, stderr_log=stderr_log)
            except OSError as exc:
                return finish(False, "無法啟動 Codex：" + type(exc).__name__, "request")

            if kind == "daily":
                state["answered_at"] = int(time.time())
                state["request_seconds"] = round(time.monotonic() - begun, 2)
            record("response")
            events, stderr_log = save_events(started, proc.stdout, proc.stderr)
            completed = False
            answer = ""
            errors = []
            event_types = []
            for line in proc.stdout.splitlines():
                try:
                    event = json.loads(line)
                except json.JSONDecodeError:
                    continue
                event_types.append(event.get("type"))
                if event.get("type") == "turn.completed":
                    completed = True
                if event.get("type") in ("error", "turn.failed"):
                    errors.append(error_message(event))
                item = event.get("item") or {}
                if event.get("type") == "item.completed" and item.get("type") == "agent_message":
                    answer = item.get("text", "").strip()
            ok = proc.returncode == 0 and completed and answer == "OK"
            if ok:
                detail = "Codex 回覆 OK"
            elif errors:
                detail = "Codex 錯誤事件：" + errors[-1]
            elif proc.returncode != 0:
                detail = "Codex 未完成；exit=" + str(proc.returncode)
            elif not completed:
                detail = "Codex 沒有 turn.completed 事件"
            else:
                detail = "Codex 回覆不符：" + answer[:100]
            if kind == "daily":
                state["after"] = quota_snapshot()
                if ok and compare_window(state) == "candidate":
                    # An idle account can report a moving reset at now + 5h.
                    time.sleep(5)
                    state["confirm"] = quota_snapshot()
                state["comparison"] = compare_window(state) if ok else "failed"
            return finish(ok, detail, "request", exit_code=proc.returncode,
                          turn_completed=completed, event_types=event_types,
                          duration_seconds=state.get("request_seconds", round(time.monotonic() - begun, 2)),
                          events=events, stderr_log=stderr_log)
    except Exception as exc:
        return finish(False, "未預期錯誤：" + type(exc).__name__, state["phase"])
    finally:
        if kind == "daily":
            delivery = kuma_push(state.get("ok", False), state["phase"])
            record(state["phase"], kuma_delivery=delivery)


def install(new_time=None):
    if not CODEX.is_file():
        raise SystemExit("先安裝 Codex CLI：~/.local/bin/codex")
    chosen = new_time or daily_time()
    existing = plistlib.loads(PLIST.read_bytes()) if PLIST.exists() else {}
    hour, minute = parse_time(chosen)
    ROOT.mkdir(mode=0o700, exist_ok=True)
    INSTALLED.parent.mkdir(mode=0o700, exist_ok=True)
    if Path(__file__).resolve() != INSTALLED.resolve():
        shutil.copy2(Path(__file__).resolve(), INSTALLED)
    PLIST.parent.mkdir(parents=True, exist_ok=True)
    config = {
        "Label": LABEL,
        "ProgramArguments": ["/usr/bin/python3", str(INSTALLED), "run"],
        "StartCalendarInterval": {"Hour": hour, "Minute": minute},
        "RunAtLoad": False,
        "EnvironmentVariables": {"HOME": str(Path.home()),
                                 "PATH": "/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"},
        "StandardOutPath": str(LOG),
        "StandardErrorPath": str(LOG),
    }
    if new_time is None and "StartCalendarInterval" in existing:
        config["StartCalendarInterval"] = existing["StartCalendarInterval"]
    previous = PLIST.read_bytes() if PLIST.exists() else None
    with PLIST.open("wb") as fh:
        plistlib.dump(config, fh)
    target = "gui/" + str(os.getuid())
    subprocess.run(["launchctl", "bootout", target + "/" + LABEL],
                   capture_output=True)
    try:
        subprocess.run(["launchctl", "bootstrap", target, str(PLIST)], check=True)
    except subprocess.CalledProcessError:
        if previous is not None:
            PLIST.write_bytes(previous)
            subprocess.run(["launchctl", "bootstrap", target, str(PLIST)], check=True)
        raise
    if new_time is not None:
        settings = json.loads(CONFIG.read_text()) if CONFIG.exists() else {}
        settings.update(daily_time=chosen, enabled=True)
        secure_json(CONFIG, settings)
    print("已安裝排程：平日 %s、週末 %s" % schedule())


def change_time(value):
    if value is None:
        print("Codex 平日 %s、週末 %s" % schedule() if PLIST.exists() else daily_time())
        return
    parse_time(value)
    install(value)


def compare_window(run):
    """A stable reset anchored within the request is evidence of timing, not causation."""
    before, after = run["before"], run["after"]
    def reset(sample):
        value = sample.get("resets_at")
        if sample.get("window_minutes") == 300 and type(value) is int and value > 0:
            return value
    old, new = reset(before), reset(after)
    if not old or not new:
        return "unknown"
    if abs(old - new) <= 1:
        return "unchanged"
    if new < old or not run["sent_at"] <= new - 18000 <= run["answered_at"]:
        return "unknown"
    if "confirm" not in run:
        return "candidate"
    confirmed = reset(run["confirm"])
    return "aligned" if confirmed and abs(confirmed - new) <= 1 else "unknown"


def quota_snapshot():
    """唯讀 Codex 五小時額度；不保存帳號與憑證。"""
    snapshot = {"read_at": stamp()}
    proc = None
    try:
        proc = subprocess.Popen([str(CODEX), "app-server", "--listen", "stdio://"],
                                stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                stderr=subprocess.DEVNULL, text=True, bufsize=1,
                                env=codex_env())

        def send(message):
            proc.stdin.write(json.dumps(message) + "\n")
            proc.stdin.flush()

        def receive(request_id):
            deadline = time.monotonic() + 20
            while time.monotonic() < deadline:
                ready, _, _ = select.select([proc.stdout], [], [],
                                            max(0, deadline - time.monotonic()))
                if not ready:
                    break
                line = proc.stdout.readline()
                if not line:
                    break
                response = json.loads(line)
                if response.get("id") == request_id:
                    return response
            raise TimeoutError("Codex 用量查詢沒有回覆")

        send({"method": "initialize", "id": 1,
              "params": {"clientInfo": {"name": "autowake_diagnostic",
                                        "title": "Autowake Diagnostic", "version": "0.1.0"}}})
        init = receive(1)
        if "error" in init:
            raise RuntimeError(str(init["error"]))
        send({"method": "initialized"})
        send({"method": "account/rateLimits/read", "id": 2})
        response = receive(2)
        if "error" in response:
            raise RuntimeError(str(response["error"]))
        result = response.get("result") or {}
        bucket = (result.get("rateLimitsByLimitId") or {}).get("codex")
        bucket = bucket or result.get("rateLimits") or {}
        for key in ("primary", "secondary"):
            window = bucket.get(key)
            if not isinstance(window, dict):
                continue
            minutes = window.get("windowDurationMins")
            if minutes not in (300, 10080):
                continue
            prefix = "" if minutes == 300 else "weekly_"
            used, reset = window.get("usedPercent"), window.get("resetsAt")
            if type(used) in (int, float) and 0 <= used <= 100 and type(reset) is int and reset > 0:
                snapshot.update({prefix + "used_percent": used, prefix + "window_minutes": minutes,
                                 prefix + "resets_at": reset})
        if "used_percent" not in snapshot and "weekly_used_percent" not in snapshot:
            snapshot["error"] = "沒有讀到 Codex 額度"
    except Exception:
        # Diagnostics must never cancel the scheduled request or persist API error bodies.
        snapshot["error"] = "無法讀取 Codex 額度"
    finally:
        if proc is not None:
            proc.terminate()
            try:
                proc.wait(timeout=2)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()
    return snapshot


def schedule_once(value):
    hour, minute = parse_time(value)
    now = dt.datetime.now().astimezone()
    target = now.replace(hour=hour, minute=minute, second=0, microsecond=0)
    if target <= now + dt.timedelta(minutes=1):
        raise SystemExit("單次時間須比現在晚至少一分鐘；不會自動排到明天")
    if ONCE_PLIST.exists():
        raise SystemExit("已有待執行的單次排程；先查看 status")
    if not PLIST.exists():
        raise SystemExit("先執行 install 安裝每日排程")
    key = target.strftime("%Y%m%d-%H%M")
    config = {"Label": ONCE_LABEL,
              "ProgramArguments": ["/usr/bin/python3", str(INSTALLED), "run-once", key],
              "StartCalendarInterval": {"Month": target.month, "Day": target.day,
                                        "Hour": hour, "Minute": minute},
              "RunAtLoad": False,
              "EnvironmentVariables": {"HOME": str(Path.home()),
                                       "PATH": "/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"},
              "StandardOutPath": str(ONCE_LOG), "StandardErrorPath": str(ONCE_LOG)}
    with ONCE_PLIST.open("wb") as fh:
        plistlib.dump(config, fh)
    try:
        subprocess.run(["launchctl", "bootstrap", "gui/" + str(os.getuid()),
                        str(ONCE_PLIST)], check=True)
    except subprocess.CalledProcessError:
        ONCE_PLIST.unlink(missing_ok=True)
        raise
    print("已排定單次 " + target.isoformat(timespec="minutes") + "；" +
          "平日 %s、週末 %s 不變" % schedule())


def run_once(key):
    today = dt.datetime.now().astimezone().strftime("%Y%m%d")
    report = ROOT / ("once-" + key + ".json")
    try:
        if not key.startswith(today + "-"):
            secure_json(report, {"time": stamp(), "skipped": "單次排程日期已過"})
            return 1
        before = quota_snapshot()
        outcome = run("once")
        time.sleep(5)
        after = quota_snapshot()
        last_run = json.loads(ONCE_RESULT.read_text()) if ONCE_RESULT.exists() else None
        secure_json(report, {"scheduled": key, "before": before, "after": after,
                             "run_exit_code": outcome, "run_result": last_run})
        print("單次實驗紀錄：" + str(report), flush=True)
        return outcome
    finally:
        # 先刪 plist 再卸載自己；即使卸載中止目前行程，也不會在明年重跑。
        ONCE_PLIST.unlink(missing_ok=True)
        subprocess.run(["launchctl", "bootout", "gui/" + str(os.getuid()) +
                        "/" + ONCE_LABEL], capture_output=True)


def status_data():
    """現況的機器可讀版本，給 vault 的 facts.py 取用；欄位只增不改名。"""
    data = {"service": "codex", "installed": PLIST.exists(), "daily_time": None,
            "loaded": False, "once_scheduled": None, "kuma_configured": bool(push_url()),
            "last_daily": None, "last_once": None, "enabled": enabled()}
    if PLIST.exists():
        wd, we = schedule()
        data.update(weekday=wd, weekend=we, daily_time=we if dt.date.today().weekday() >= 5 else wd)
        data["loaded"] = subprocess.run(
            ["launchctl", "print", "gui/" + str(os.getuid()) + "/" + LABEL],
            capture_output=True).returncode == 0
    if ONCE_PLIST.exists():
        interval = plistlib.loads(ONCE_PLIST.read_bytes())["StartCalendarInterval"]
        data["once_scheduled"] = "%02d-%02d %02d:%02d" % (
            interval["Month"], interval["Day"], interval["Hour"], interval["Minute"]
        )
    for key, path in (("last_daily", DAILY_RESULT), ("last_once", ONCE_RESULT)):
        if path.exists():
            result = json.loads(path.read_text())
            data[key] = {
                "time": result["time"],
                "outcome": ("running" if result["status"] == "running" else
                            "disabled" if result.get("disabled") else
                            "ok" if result.get("ok") else "failed"),
                "detail": result.get("detail", ""),
                "kuma_delivery": result.get("kuma_delivery"),
            }
    return data


def card_data():
    schedule = status_data()
    card = {key: schedule[key] for key in ("daily_time", "enabled", "loaded")}
    card.update(quota_snapshot())
    if DAILY_RESULT.exists():
        run = json.loads(DAILY_RESULT.read_text())
        card["last_time"] = run.get("time")
        card["outcome"] = "running" if run.get("status") == "running" else (
            "disabled" if run.get("disabled") else "ok" if run.get("ok") else "failed")
        card["comparison"] = run.get("comparison")
        for key in ("before", "after", "confirm"):
            card[key] = (run.get(key) or {}).get("resets_at")
    return card


def status():
    print("排程：" + (str(PLIST) if PLIST.exists() else "尚未安裝"))
    print("預熱：" + ("開啟" if enabled() else "已關閉"))
    if PLIST.exists():
        print("觸發：平日 %s、週末 %s（機器當地時間）" % schedule())
        loaded = subprocess.run(["launchctl", "print", "gui/" + str(os.getuid()) +
                                 "/" + LABEL], capture_output=True)
        print("launchd：" + ("已載入" if loaded.returncode == 0 else "未載入"))
    if ONCE_PLIST.exists():
        interval = plistlib.loads(ONCE_PLIST.read_bytes())["StartCalendarInterval"]
        print("單次：%02d-%02d %02d:%02d" %
              (interval["Month"], interval["Day"], interval["Hour"], interval["Minute"]))
    print("Kuma Push：" + ("已設定" if push_url() else "未設定"))
    for name, path in (("每日", DAILY_RESULT), ("單次", ONCE_RESULT)):
        if not path.exists():
            print("上次" + name + "：尚無新版紀錄")
            continue
        result = json.loads(path.read_text())
        outcome = ("執行中" if result["status"] == "running" else
                   "已關閉" if result.get("disabled") else
                   "成功" if result.get("ok") else "失敗")
        print("上次" + name + "：" + result["time"] + "，" + outcome +
              "，階段=" + result["phase"] + "，" + result.get("detail", ""))
        print("  執行紀錄：" + result["record"])
        if name == "每日":
            print("  Kuma：" + result.get("kuma_delivery", "尚無結果"))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("manual", "run", "run-once", "install", "status",
                                           "on", "off", "time", "once", "quota", "card", "set-push-url"))
    parser.add_argument("value", nargs="?")
    parser.add_argument("--json", action="store_true", help="status 改以 JSON 輸出")
    args = parser.parse_args()
    if args.json and args.action != "status":
        parser.error("--json 只用於 status")
    if args.action in ("once", "run-once") and not args.value:
        parser.error(args.action + " 需要時間或排程識別")
    if args.action in ("manual", "run", "install", "status", "on", "off", "quota", "card", "set-push-url") and args.value:
        parser.error(args.action + " 不接受額外參數")
    try:
        if args.action == "manual":
            return run("manual")
        if args.action == "run":
            return run()
        if args.action == "run-once":
            return run_once(args.value)
        if args.action == "install":
            install()
        if args.action == "status":
            if args.json:
                print(json.dumps(status_data(), ensure_ascii=False))
            else:
                status()
        if args.action in ("on", "off"):
            set_enabled(args.action == "on")
        if args.action == "time":
            change_time(args.value)
        if args.action == "once":
            schedule_once(args.value)
        if args.action == "card":
            print(json.dumps(card_data(), ensure_ascii=False))
        if args.action == "quota":
            print(json.dumps(quota_snapshot(), ensure_ascii=False))
        if args.action == "set-push-url":
            set_push_url()
    except ValueError as exc:
        parser.error(str(exc))
    return 0


if __name__ == "__main__":
    sys.exit(main())
