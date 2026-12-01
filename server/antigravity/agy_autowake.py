#!/usr/bin/env python3
"""在 Mac mini 定時呼叫 Antigravity CLI（Gemini 家族），提早啟動五小時訂閱用量視窗。

``install`` 安裝每日 LaunchAgent；``time HH:MM`` 改每日時間；
``once HH:MM`` 今天額外執行一次；``ping`` 立即於前景執行一次（不送 Kuma）；
``status`` 讀排程及上次結果，``status --json`` 是同一份現況給程式讀的版本。
"""

import argparse
import datetime as dt
import fcntl
import getpass
import hashlib
import json
import os
import plistlib
import shutil
import subprocess
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path


LABEL = "com.yeh.agy-autowake"
ONCE_LABEL = LABEL + ".once"
ROOT = Path.home() / ".agy-autowake"
INSTALLED = ROOT / "bin" / "agy_autowake.py"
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
CATALOG = ROOT / "models.json"
AGY = Path.home() / ".local" / "bin" / "agy"
# Antigravity 的額度按模型群組各自計算，5 小時與每週視窗都在該群組第一次被使用時才開始，
# 所以每個群組各送一次。模型不寫死：每次預熱前先跑 `agy models`，依下列規則挑每組最輕的一個，
# 模型被下架也會自動換到現存的（2026-12-01 曾因寫死 gemini-3.8-flash-low 而失敗）。
# 家族排序是推論：Antigravity 自己的監控用 hydrogen；Claude 與 GPT 群組目前只有 Opus／Sonnet。
GROUP_RULES = [
    ("Gemini", ("gemini-",), ("orchestrator",), ("hydrogen", "flash", "carbon", "neon", "argon")),
    ("Claude", ("claude-", "gpt-"), (), ("haiku", "sonnet", "gpt", "opus")),
]
EFFORT_ORDER = ("low", "medium", "high", "xhigh", "max")
# 查不到清單時的後備（最後一次實測可用的組合）
MODELS = [("Gemini", "gemini-4-hydrogen-low"),
          ("Claude", "claude-sonnet-5-5-low")]
MODEL = ", ".join(m for _, m in MODELS)
PROMPT = "Reply with exactly OK. Do not use tools."
DEFAULT_DAILY_TIME = "06:00"
PRINT_TIMEOUT = "150s"
SUBPROCESS_TIMEOUT = 180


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
        raise ValueError("時間必須是 24 小時制 HH:MM，例如 06:00") from exc
    if parsed.strftime("%H:%M") != value:
        raise ValueError("時間必須是 24 小時制 HH:MM，例如 06:00")
    return parsed.hour, parsed.minute


def enabled():
    """預熱開關，由 prewarm 指令寫入 config.json；關掉時排程照跑、不送請求、照樣回報 Kuma。"""
    if not CONFIG.exists():
        return True
    return json.loads(CONFIG.read_text()).get("enabled", True)


def schedule_times(interval):
    """把 StartCalendarInterval（單一 dict 或 prewarm 寫的平日／週末清單）讀成 (平日, 週末)。"""
    items = interval if isinstance(interval, list) else [interval]
    weekday = weekend = None
    for it in items:
        t = "%02d:%02d" % (it.get("Hour", 0), it.get("Minute", 0))
        wd = it.get("Weekday")
        if wd is None:
            weekday, weekend = weekday or t, weekend or t
        elif wd in (1, 2, 3, 4, 5):
            weekday = weekday or t
        else:
            weekend = weekend or t
    return weekday, weekend


def daily_time():
    if not CONFIG.exists():
        return DEFAULT_DAILY_TIME
    value = json.loads(CONFIG.read_text()).get("daily_time", DEFAULT_DAILY_TIME)
    parse_time(value)
    return value


def agy_env():
    env = os.environ.copy()
    # 移除可能繞過訂閱 OAuth 改走按量計費 API 的環境變數。
    for key in ("GEMINI_API_KEY", "GOOGLE_API_KEY", "GOOGLE_GENAI_USE_VERTEXAI"):
        env.pop(key, None)
    env["PATH"] = str(AGY.parent) + ":/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    return env


def _rank(model_id, order):
    for i, key in enumerate(order):
        if key in model_id:
            return i
    return len(order)


def choose_models(env, work):
    """查 `agy models`，回傳 (每組選中的模型, 清單變化)。查不到時用 MODELS 後備。"""
    try:
        proc = subprocess.run([str(AGY), "models"], cwd=str(work), env=env, text=True,
                              capture_output=True, timeout=90, stdin=subprocess.DEVNULL)
        ids = [line.split("\t", 1)[0].strip() for line in proc.stdout.splitlines()
               if "\t" in line and not line.startswith(" ")]
    except (subprocess.TimeoutExpired, OSError):
        ids = []
    if not ids:
        return list(MODELS), {"error": "agy models 沒有回傳清單，改用後備模型"}

    chosen = []
    for group, prefixes, excluded, families in GROUP_RULES:
        cands = [m for m in ids if m.startswith(prefixes) and not any(x in m for x in excluded)]
        if not cands:
            continue
        cands.sort(key=lambda m: (_rank(m, families), _rank(m, EFFORT_ORDER), m))
        chosen.append((group, cands[0]))

    previous = []
    if CATALOG.exists():
        try:
            previous = json.loads(CATALOG.read_text()).get("models", [])
        except (ValueError, OSError):
            previous = []
    change = {"count": len(ids)}
    added = sorted(set(ids) - set(previous))
    removed = sorted(set(previous) - set(ids))
    if previous and (added or removed):
        change.update(added=added, removed=removed)
    if added or removed or not previous:
        last = {}
        if CATALOG.exists():
            try:
                last = json.loads(CATALOG.read_text())
            except (ValueError, OSError):
                last = {}
        record = {"checked_at": stamp(), "models": ids,
                  "changed_at": stamp() if previous else last.get("changed_at"),
                  "added": added if previous else [], "removed": removed if previous else []}
        secure_json(CATALOG, record)
    return chosen or list(MODELS), change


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
    value = getpass.getpass("Antigravity Kuma Push URL（輸入不顯示）：").strip()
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
    print("Antigravity Kuma Push URL 已儲存；不顯示內容。每日執行才會送出心跳。")


def kuma_push(ok, phase):
    url = push_url()
    if not url:
        return "未設定"
    query = urllib.parse.urlencode({"status": "up" if ok else "down",
                                    "msg": "Antigravity daily " + ("ok" if ok else "failed: " + phase)})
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
    paths = (EVENTS / (name + ".json"), EVENTS / (name + ".stderr.log"))
    for path, content in zip(paths, (stdout, stderr)):
        with path.open("w") as fh:
            os.fchmod(fh.fileno(), 0o600)
            fh.write(content or "")
    for pattern in ("*.json", "*.stderr.log"):
        for stale in sorted(EVENTS.glob(pattern), reverse=True)[14:]:
            stale.unlink()
    return str(paths[0]), str(paths[1])


def parse_json_output(stdout):
    text = (stdout or "").strip()
    if not text:
        return None
    try:
        data = json.loads(text)
        return data if isinstance(data, dict) else None
    except json.JSONDecodeError:
        pass
    for line in reversed(text.splitlines()):
        line = line.strip()
        if not line.startswith("{"):
            continue
        try:
            data = json.loads(line)
            if isinstance(data, dict):
                return data
        except json.JSONDecodeError:
            continue
    return None


def last_nonempty_line(text, limit=300):
    lines = [line.strip() for line in (text or "").splitlines() if line.strip()]
    return lines[-1][-limit:] if lines else ""


def error_detail(payload, stderr):
    if payload:
        value = payload.get("error") or payload.get("message")
        if isinstance(value, dict):
            value = value.get("message") or value
        if value:
            return str(value)[-400:]
    return last_nonempty_line(stderr)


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
                return finish(False, "已有一次 Antigravity 請求正在執行", "lock")

            if not enabled():
                return finish(True, "預熱已關閉，沒有送出請求", "disabled", disabled=True)

            record("preflight")
            if not AGY.is_file():
                return finish(False, "Antigravity CLI 不存在：" + str(AGY), "preflight")
            env = agy_env()

            # 在專屬空目錄執行，避開專案的 AGENTS.md、skills、hooks 與索引。
            work = ROOT / "work"
            work.mkdir(mode=0o700, exist_ok=True)
            record("models")
            chosen, catalog = choose_models(env, work)
            record("request", models={g: m for g, m in chosen}, catalog=catalog)
            begun = time.monotonic()
            results = []
            for group, model in chosen:
                command = [
                    str(AGY),
                    "-p", PROMPT,
                    "--model", model,
                    "--disable-slash-commands",
                    "--sandbox",
                    "--print-timeout", PRINT_TIMEOUT,
                    "--output-format", "json",
                ]
                one = {"group": group, "model": model}
                t0 = time.monotonic()
                try:
                    proc = subprocess.run(command, cwd=str(work), env=env, text=True,
                                          capture_output=True, timeout=SUBPROCESS_TIMEOUT,
                                          stdin=subprocess.DEVNULL)
                except subprocess.TimeoutExpired as exc:
                    out = exc.stdout.decode(errors="replace") if isinstance(exc.stdout, bytes) else exc.stdout
                    err = exc.stderr.decode(errors="replace") if isinstance(exc.stderr, bytes) else exc.stderr
                    one["events"], one["stderr_log"] = save_events(started + "-" + group, out, err)
                    one.update(ok=False, detail=group + " 執行逾時（" + str(SUBPROCESS_TIMEOUT) + " 秒）")
                    results.append(one)
                    continue
                except OSError as exc:
                    one.update(ok=False, detail=group + " 無法啟動：" + type(exc).__name__)
                    results.append(one)
                    continue

                one["events"], one["stderr_log"] = save_events(started + "-" + group, proc.stdout, proc.stderr)
                payload = parse_json_output(proc.stdout)
                status_val = payload.get("status") if payload else None
                answer = (payload.get("response") or "").strip() if payload else ""
                err_msg = error_detail(payload, proc.stderr)
                ok = proc.returncode == 0 and status_val == "SUCCESS" and answer == "OK"
                if ok:
                    detail = group + " OK"
                elif err_msg:
                    detail = group + " 失敗：" + err_msg
                elif proc.returncode != 0:
                    detail = group + " 未完成；exit=" + str(proc.returncode)
                elif payload is None:
                    detail = group + " 未輸出有效 JSON"
                elif status_val != "SUCCESS":
                    detail = group + " 狀態異常：" + str(status_val)
                else:
                    detail = group + " 回覆不符：" + answer[:100]
                one.update(ok=ok, detail=detail, exit_code=proc.returncode, agy_status=status_val,
                           duration_seconds=round(time.monotonic() - t0, 2))
                if payload:
                    if payload.get("conversation_id"):
                        one["conversation_id"] = payload["conversation_id"]
                    if isinstance(payload.get("usage"), dict):
                        one["usage"] = payload["usage"]
                results.append(one)

            record("response")
            ok = all(r["ok"] for r in results)
            if ok:
                detail = "Antigravity 回覆 OK（" + "、".join(r["group"] for r in results) + "）"
            else:
                detail = "Antigravity 失敗：" + "；".join(r["detail"] for r in results if not r["ok"])
            extra = {"groups": results,
                     "duration_seconds": round(time.monotonic() - begun, 2)}
            return finish(ok, detail, "response" if ok else "request", **extra)
    except Exception as exc:
        return finish(False, "未預期錯誤：" + type(exc).__name__, state["phase"])
    finally:
        if kind == "daily":
            delivery = kuma_push(state.get("ok", False), state["phase"])
            record(state["phase"], kuma_delivery=delivery)


def install(new_time=None):
    if not AGY.is_file():
        raise SystemExit("先安裝 Antigravity CLI：" + str(AGY))
    chosen = new_time or daily_time()
    hour, minute = parse_time(chosen)
    ROOT.mkdir(mode=0o700, exist_ok=True)
    INSTALLED.parent.mkdir(mode=0o700, exist_ok=True)
    if Path(__file__).resolve() != INSTALLED.resolve():
        shutil.copy2(Path(__file__).resolve(), INSTALLED)
    PLIST.parent.mkdir(parents=True, exist_ok=True)
    # prewarm 寫的平日／週末排程（清單）在重新安裝時保留，除非明確指定新時間
    keep = None
    if new_time is None and PLIST.exists():
        current = plistlib.loads(PLIST.read_bytes()).get("StartCalendarInterval")
        if isinstance(current, list):
            keep = current
    config = {
        "Label": LABEL,
        "ProgramArguments": ["/usr/bin/python3", str(INSTALLED), "run"],
        "StartCalendarInterval": keep or {"Hour": hour, "Minute": minute},
        "RunAtLoad": False,
        "EnvironmentVariables": {"HOME": str(Path.home()),
                                 "PATH": "/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"},
        "StandardOutPath": str(LOG),
        "StandardErrorPath": str(LOG),
    }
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
        cfg = json.loads(CONFIG.read_text()) if CONFIG.exists() else {}
        cfg["daily_time"] = chosen
        secure_json(CONFIG, cfg)
    print("已安裝每日 " + chosen + " 排程：" + str(PLIST))


def change_time(value):
    if value is None:
        print("Antigravity 每日時間：" + daily_time())
        return
    parse_time(value)
    install(value)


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
    print("已排定單次 " + target.isoformat(timespec="minutes") + "；每日 " +
          daily_time() + " 不變")


def run_once(key):
    today = dt.datetime.now().astimezone().strftime("%Y%m%d")
    report = ROOT / ("once-" + key + ".json")
    try:
        if not key.startswith(today + "-"):
            secure_json(report, {"time": stamp(), "skipped": "單次排程日期已過"})
            return 1
        outcome = run("once")
        last_run = json.loads(ONCE_RESULT.read_text()) if ONCE_RESULT.exists() else None
        secure_json(report, {"scheduled": key, "run_exit_code": outcome,
                             "run_result": last_run})
        print("單次實驗紀錄：" + str(report), flush=True)
        return outcome
    finally:
        # 先刪 plist 再卸載自己；即使卸載中止目前行程，也不會在明年重跑。
        ONCE_PLIST.unlink(missing_ok=True)
        subprocess.run(["launchctl", "bootout", "gui/" + str(os.getuid()) +
                        "/" + ONCE_LABEL], capture_output=True)


def status_data():
    """現況的機器可讀版本，給 vault 的 facts.py 取用；欄位只增不改名。"""
    data = {"service": "antigravity", "installed": PLIST.exists(), "daily_time": None,
            "loaded": False, "once_scheduled": None, "kuma_configured": bool(push_url()),
            "last_daily": None, "last_once": None, "enabled": enabled()}
    if PLIST.exists():
        interval = plistlib.loads(PLIST.read_bytes())["StartCalendarInterval"]
        weekday, weekend = schedule_times(interval)
        data["daily_time"] = weekday
        data["schedule"] = {"weekday": weekday, "weekend": weekend}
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
                "models": result.get("models"),
            }
    if CATALOG.exists():
        try:
            cat = json.loads(CATALOG.read_text())
            data["catalog"] = {"checked_at": cat.get("checked_at"), "changed_at": cat.get("changed_at"),
                               "added": cat.get("added", []), "removed": cat.get("removed", []),
                               "count": len(cat.get("models", []))}
        except (ValueError, OSError):
            pass
    return data


def status():
    print("排程：" + (str(PLIST) if PLIST.exists() else "尚未安裝"))
    if PLIST.exists():
        data = plistlib.loads(PLIST.read_bytes())
        weekday, weekend = schedule_times(data["StartCalendarInterval"])
        print("觸發：平日 %s、週末 %s（機器當地時間）；預熱%s" %
              (weekday, weekend, "開啟" if enabled() else "關閉"))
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
            print("上次" + name + "：尚無紀錄")
            continue
        result = json.loads(path.read_text())
        outcome = ("執行中" if result["status"] == "running" else
                   "成功" if result.get("ok") else "失敗")
        print("上次" + name + "：" + result["time"] + "，" + outcome +
              "，階段=" + result["phase"] + "，" + result.get("detail", ""))
        print("  執行紀錄：" + result["record"])
        if name == "每日":
            print("  Kuma：" + result.get("kuma_delivery", "尚無結果"))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("run", "run-once", "ping", "install",
                                           "status", "time", "once", "set-push-url"))
    parser.add_argument("value", nargs="?")
    parser.add_argument("--json", action="store_true", help="status 改以 JSON 輸出")
    args = parser.parse_args()
    if args.json and args.action != "status":
        parser.error("--json 只用於 status")
    if args.action in ("once", "run-once") and not args.value:
        parser.error(args.action + " 需要時間或排程識別")
    if args.action in ("run", "ping", "install", "status", "set-push-url") and args.value:
        parser.error(args.action + " 不接受額外參數")
    try:
        if args.action == "run":
            return run("daily")
        if args.action == "ping":
            return run("once")
        if args.action == "run-once":
            return run_once(args.value)
        if args.action == "install":
            install()
        if args.action == "status":
            if args.json:
                print(json.dumps(status_data(), ensure_ascii=False))
            else:
                status()
        if args.action == "time":
            change_time(args.value)
        if args.action == "once":
            schedule_once(args.value)
        if args.action == "set-push-url":
            set_push_url()
    except ValueError as exc:
        parser.error(str(exc))
    return 0


if __name__ == "__main__":
    sys.exit(main())
