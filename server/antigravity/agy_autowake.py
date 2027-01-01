#!/usr/bin/env python3
"""在 Mac mini 定時呼叫 Antigravity CLI，依額度群組管理五小時預熱與每週視窗接續，並記錄額度歷史。

``install`` 安裝每日與每 15 分鐘額度輪詢 LaunchAgent；``time HH:MM`` 改每日時間；
``group <Gemini|Claude> <daily|weekly> <on|off>`` 設定單一群組的每日預熱或週視窗接續；
``once HH:MM`` 今天額外執行一次；``ping [Gemini|Claude]`` 立即於前景執行一次（不送 Kuma）；
``watch`` 輪詢 ``agy -p /usage``、寫入歷史並依群組狀態自動接續週視窗；
``history [--days N]`` 檢視重置時間變化與未使用時順延紀錄；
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
WATCH_AT_LABEL = LABEL + ".watch-at"
WATCH_LABEL = LABEL + ".watch"
ROOT = Path(os.environ.get("AGY_AUTOWAKE_ROOT") or str(Path.home() / ".agy-autowake"))
AGENTS_DIR = Path(os.environ.get("AGY_AUTOWAKE_AGENTS_DIR") or str(Path.home() / "Library" / "LaunchAgents"))
INSTALLED = ROOT / "bin" / "agy_autowake.py"
PLIST = AGENTS_DIR / (LABEL + ".plist")
ONCE_PLIST = AGENTS_DIR / (ONCE_LABEL + ".plist")
WATCH_AT_PLIST = AGENTS_DIR / (WATCH_AT_LABEL + ".plist")
WATCH_PLIST = AGENTS_DIR / (WATCH_LABEL + ".plist")
CONFIG = ROOT / "config.json"
RESULT = ROOT / "last-run.json"
DAILY_RESULT = ROOT / "last-daily.json"
ONCE_RESULT = ROOT / "last-once.json"
RESET_RESULT = ROOT / "last-reset.json"
WATCH_STATE = ROOT / "watch-state.json"
WATCH_RESULT = ROOT / "last-watch.json"
WATCH_EVENTS = ROOT / "watch-events.jsonl"
USAGE_HISTORY = ROOT / "usage-history.jsonl"
RUNS = ROOT / "runs"
LOCAL_ENV = ROOT / "local.env"
LOG = ROOT / "run.log"
ONCE_LOG = ROOT / "once.log"
WATCH_LOG = ROOT / "watch.log"
EVENTS = ROOT / "logs"
CATALOG = ROOT / "models.json"
def installed_at(name):
    """Where install.sh prewarm found a tool: a Mac in daily use may have it from npm, Homebrew or a desktop app."""
    try:
        return Path(json.loads((Path.home() / ".quotawindow" / "tools.json").read_text())[name])
    except (OSError, ValueError, KeyError):
        return Path("/nonexistent")


AGY = installed_at("agy") if installed_at("agy").exists() else Path.home() / ".local" / "bin" / "agy"
# Antigravity 的額度按模型群組各自計算，5 小時與每週視窗都在該群組第一次被使用時才開始，
# 所以每個群組各送一次。模型不寫死：每次預熱前先跑 `agy models`，依下列規則挑每組最輕的一個，
# 模型被下架也會自動換到現存的（2026-12-01 曾因寫死 gemini-3.8-flash-low 而失敗）。
# 家族排序：Gemini 以 hydrogen 最輕；Claude 與 GPT 群組優先挑 GPT-OSS（若清單上架），
# 其次 haiku／sonnet／gpt／opus。首次切到 GPT-OSS 時須人工比對預熱前後 `agy -p /usage` 的
# `Claude and GPT models` 剩餘 % 與重置時間，確認確實消耗同一額度池。
GROUP_NAMES = ("Gemini", "Claude")
GROUP_RULES = [
    ("Gemini", ("gemini-",), ("orchestrator",), ("hydrogen", "flash", "carbon", "neon", "argon")),
    ("Claude", ("claude-", "gpt-"), (), ("gpt-oss", "haiku", "sonnet", "gpt", "opus")),
]
EFFORT_ORDER = ("low", "medium", "high", "xhigh", "max")
# 查不到清單時的後備（最後一次實測可用的組合）
MODELS = [("Gemini", "gemini-4-hydrogen-low"),
          ("Claude", "claude-sonnet-5-5-low")]
MODEL = ", ".join(m for _, m in MODELS)
PROMPT = "Reply with exactly OK. Do not use tools."
DEFAULT_DAILY_TIME = "06:00"
WATCH_INTERVAL = 900
USAGE_HISTORY_MAX_BYTES = 2 * 1024 * 1024
USAGE_HISTORY_KEEP_DAYS = 30
RETRY_GUARD_SECONDS = 3600
USAGE_GROUP_MAP = {
    "Gemini Models": "Gemini",
    "Claude and GPT models": "Claude",
}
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


def read_config():
    if not CONFIG.exists():
        return {}
    return json.loads(CONFIG.read_text())


def update_config(**fields):
    cfg = read_config()
    cfg.update(fields)
    secure_json(CONFIG, cfg)
    return cfg


def normalize_group(name):
    key = (name or "").strip().lower()
    for g in GROUP_NAMES:
        if g.lower() == key:
            return g
    raise ValueError("群組必須是 Gemini 或 Claude：" + str(name))


def _migrated_groups(cfg):
    raw = cfg.get("groups")
    if isinstance(raw, dict):
        g = raw.get("Gemini") if isinstance(raw.get("Gemini"), dict) else {}
        c = raw.get("Claude") if isinstance(raw.get("Claude"), dict) else {}
        return {
            "Gemini": {"daily": bool(g.get("daily", False)), "weekly": bool(g.get("weekly", True))},
            "Claude": {"daily": bool(c.get("daily", True)), "weekly": bool(c.get("weekly", False))},
        }, False
    old_enabled = bool(cfg.get("enabled", True))
    return {
        "Gemini": {"daily": False, "weekly": True},
        "Claude": {"daily": old_enabled, "weekly": False},
    }, True


def ensure_config_migrated():
    cfg = read_config()
    groups, changed = _migrated_groups(cfg)
    any_daily = any(v["daily"] for v in groups.values())
    if changed or cfg.get("enabled") != any_daily:
        cfg["groups"] = groups
        cfg["enabled"] = any_daily
        secure_json(CONFIG, cfg)
    return groups


def group_flags():
    """回傳各群組的 daily / weekly 開關；舊設定自動以相容規則遷移。"""
    groups, _ = _migrated_groups(read_config())
    return groups


def set_group_flag(group, kind, on):
    canonical = normalize_group(group)
    k = (kind or "").strip().lower()
    if k not in ("daily", "weekly"):
        raise ValueError("開關類型必須是 daily 或 weekly：" + str(kind))
    flags = group_flags()
    flags[canonical][k] = bool(on)
    update_config(groups=flags, enabled=any(v["daily"] for v in flags.values()))
    return canonical, k, bool(on)


def enabled():
    """任一群組開啟每日預熱即回傳 True，供相容層讀取。"""
    return any(v["daily"] for v in group_flags().values())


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
    value = read_config().get("daily_time", DEFAULT_DAILY_TIME)
    parse_time(value)
    return value


def slot_times():
    """回傳目前排程的 (平日 HH:MM, 週末 HH:MM)；沒有 plist 時退回 daily_time()。"""
    fallback = daily_time()
    if not PLIST.exists():
        return fallback, fallback
    interval = plistlib.loads(PLIST.read_bytes()).get("StartCalendarInterval")
    if not interval:
        return fallback, fallback
    weekday, weekend = schedule_times(interval)
    return weekday or fallback, weekend or fallback


def parse_iso_dt(value):
    """解析 ISO-8601 時間字串（相容 Python 3.9 不支援結尾 Z 的限制）。"""
    text = (value or "").strip()
    if text.endswith("Z"):
        text = text[:-1] + "+00:00"
    parsed = dt.datetime.fromisoformat(text)
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=dt.datetime.now().astimezone().tzinfo)
    return parsed


def parse_usage(text):
    """解析 `agy -p /usage` 的 TSV 輸出為各群組額度字典；格式異常時丟出 ValueError。"""
    groups = {}
    for raw in (text or "").splitlines():
        line = raw.strip()
        if not line or "\t" not in line:
            continue
        # 週視窗尚未開始時，重置時間那一欄是空的（行尾只剩 tab），不能先 strip 再切。
        cols = [c.strip() for c in raw.rstrip("\r\n").split("\t")]
        # 週額度用完時，該組五小時欄位回 `disabled` 且沒有重置時間；記為無資料而非整輪失敗。
        if len(cols) >= 3 and cols[2].lower() == "disabled":
            group = USAGE_GROUP_MAP.get(cols[0], cols[0])
            entry = groups.setdefault(group, {
                "weekly": None, "weekly_reset": None, "five": None, "five_reset": None,
            })
            if "five hour" in cols[1].lower():
                entry["five_disabled"] = True
                continue
            raise ValueError("agy /usage 未知停用項目：" + cols[1])
        if len(cols) < 4 or not cols[2].endswith("%"):
            raise ValueError("agy /usage 欄位格式無效：" + line[:80])
        try:
            pct_val = float(cols[2][:-1].strip())
        except ValueError as exc:
            raise ValueError("agy /usage 百分比無效：" + cols[2]) from exc
        pct = int(pct_val) if pct_val.is_integer() else pct_val
        if cols[3] == "":
            reset = None
        else:
            try:
                reset = parse_iso_dt(cols[3])
            except ValueError as exc:
                raise ValueError("agy /usage 重置時間無效：" + cols[3]) from exc
            if reset.timestamp() < 86400:
                reset = None

        group = USAGE_GROUP_MAP.get(cols[0], cols[0])
        entry = groups.setdefault(group, {
            "weekly": None, "weekly_reset": None, "five": None, "five_reset": None,
        })
        label = cols[1].lower()
        if "weekly" in label:
            entry["weekly"] = pct
            entry["weekly_reset"] = reset
        elif "five hour" in label:
            entry["five"] = pct
            entry["five_reset"] = reset
        else:
            raise ValueError("agy /usage 未知額度項目：" + cols[1])
    if not groups:
        raise ValueError("agy /usage 沒有解析到任何額度資料")
    return groups


def read_usage(env, work):
    """執行唯讀指令 `agy -p /usage` 並回傳解析後的群組額度。"""
    proc = subprocess.run(
        [str(AGY), "-p", "/usage"],
        cwd=str(work),
        env=env,
        text=True,
        capture_output=True,
        timeout=90,
        stdin=subprocess.DEVNULL,
    )
    if proc.returncode != 0:
        msg = last_nonempty_line(proc.stderr) or last_nonempty_line(proc.stdout) or f"agy exit={proc.returncode}"
        raise RuntimeError(msg)
    return parse_usage(proc.stdout)


def serialize_usage(usage):
    out = {}
    for group, info in (usage or {}).items():
        out[group] = {
            "weekly": info.get("weekly"),
            "weekly_reset": info["weekly_reset"].isoformat() if info.get("weekly_reset") else None,
            "five": info.get("five"),
            "five_reset": info["five_reset"].isoformat() if info.get("five_reset") else None,
        }
    return out


def deserialize_usage(data):
    out = {}
    for group, info in (data or {}).items():
        if not isinstance(info, dict):
            continue
        wr = info.get("weekly_reset")
        fr = info.get("five_reset")
        out[group] = {
            "weekly": info.get("weekly"),
            "weekly_reset": parse_iso_dt(wr) if wr else None,
            "five": info.get("five"),
            "five_reset": parse_iso_dt(fr) if fr else None,
        }
    return out


def detect(prev, cur, now):
    """比較前後兩次用量快照，排除自然到期後回傳偵測到的 [(group, kind)]。"""
    detections = []
    for group, c in (cur or {}).items():
        p = (prev or {}).get(group)
        if not p:
            continue
        pw, cw, pwr = p.get("weekly"), c.get("weekly"), p.get("weekly_reset")
        if pw is not None and cw is not None and pwr is not None:
            if (cw - pw) >= 10 and cw >= 95 and pwr > now + dt.timedelta(minutes=60):
                detections.append((group, "weekly"))
        pf, cf, pfr = p.get("five"), c.get("five"), p.get("five_reset")
        if pf is not None and cf is not None and pfr is not None:
            if cf >= 100 and pf <= 90 and pfr > now + dt.timedelta(minutes=10):
                detections.append((group, "five_hour"))
    return detections


def slot_for(day, tz, weekday_slot=None, weekend_slot=None):
    if weekday_slot is None or weekend_slot is None:
        w_slot, e_slot = slot_times()
        weekday_slot = weekday_slot or w_slot
        weekend_slot = weekend_slot or e_slot
    slot_str = weekday_slot if day.weekday() < 5 else weekend_slot
    sh, sm = parse_time(slot_str)
    return dt.datetime(day.year, day.month, day.day, sh, sm, tzinfo=tz)


def _blocking_slot(now, weekday_slot=None, weekend_slot=None):
    """若 now 落在某日排程時間前 5 小時內 [slot-5h, slot)，回傳該 slot，否則回傳 None。"""
    if weekday_slot is None or weekend_slot is None:
        w_slot, e_slot = slot_times()
        weekday_slot = weekday_slot or w_slot
        weekend_slot = weekend_slot or e_slot
    for offset in (0, 1):
        slot_dt = slot_for(now.date() + dt.timedelta(days=offset), now.tzinfo, weekday_slot, weekend_slot)
        if slot_dt - dt.timedelta(hours=5) <= now < slot_dt:
            return slot_dt
    return None


def weekly_due(now, weekday_slot=None, weekend_slot=None):
    return _blocking_slot(now, weekday_slot, weekend_slot) is None


def weekly_next_allowed(now, weekday_slot=None, weekend_slot=None):
    return _blocking_slot(now, weekday_slot, weekend_slot) or now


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


WATCH_STALE_SECONDS = 2 * 3600


def watch_problem(now=None):
    """輪詢超過兩小時沒有成功時回傳說明；每日心跳據此回報 down，讓輪詢靜默中斷也會通知。"""
    if not _agent_loaded(WATCH_LABEL):
        return None
    now = now or dt.datetime.now().astimezone()
    last_ok = _load_watch_state_unlocked().get("last_ok_poll")
    if not last_ok:
        return "輪詢尚未成功過"
    try:
        age = (now - parse_iso_dt(last_ok)).total_seconds()
    except ValueError:
        return "輪詢紀錄無法判讀"
    if age > WATCH_STALE_SECONDS:
        return "輪詢自 " + parse_iso_dt(last_ok).astimezone().strftime("%m-%d %H:%M") + " 起未成功"
    return None


def kuma_push(ok, phase, kind="daily"):
    url = push_url()
    if not url:
        return "未設定"
    query = urllib.parse.urlencode({"status": "up" if ok else "down",
                                    "msg": "Antigravity " + kind + " " + ("ok" if ok else "failed: " + phase)})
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


def _load_watch_state_unlocked():
    empty = {"snapshot": {}, "pending": {}, "last_ok_poll": None,
             "last_attempt": {}, "last_fire": {}}
    if not WATCH_STATE.exists():
        return empty
    try:
        data = json.loads(WATCH_STATE.read_text())
        if not isinstance(data, dict):
            return empty
        return {
            "snapshot": data.get("snapshot") or {},
            "pending": dict(data.get("pending") or {}),
            "last_ok_poll": data.get("last_ok_poll"),
            "last_attempt": dict(data.get("last_attempt") or {}),
            "last_fire": dict(data.get("last_fire") or {}),
        }
    except (ValueError, OSError):
        return empty


def _mutate_watch_state(fn):
    ROOT.mkdir(mode=0o700, exist_ok=True)
    with (ROOT / "watch.lock").open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        state = _load_watch_state_unlocked()
        result = fn(state)
        secure_json(WATCH_STATE, state)
        return result


def _clear_pending(groups, clear_all=False):
    def _do(state):
        pending = state.setdefault("pending", {})
        if clear_all:
            pending.clear()
        else:
            for g in groups:
                pending.pop(g, None)
    _mutate_watch_state(_do)


def _append_jsonl(path, obj):
    ROOT.mkdir(mode=0o700, exist_ok=True)
    fd = os.open(str(path), os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
    with os.fdopen(fd, "a") as fh:
        fh.write(json.dumps(obj, ensure_ascii=False) + "\n")


def _append_usage_history(polled_at, cur, now_dt):
    entry = {"t": polled_at}
    for group, info in (cur or {}).items():
        entry[group] = {
            "w": info.get("weekly"),
            "wr": info["weekly_reset"].isoformat() if info.get("weekly_reset") else None,
            "f": info.get("five"),
            "fr": info["five_reset"].isoformat() if info.get("five_reset") else None,
        }
    _append_jsonl(USAGE_HISTORY, entry)
    try:
        if USAGE_HISTORY.stat().st_size > USAGE_HISTORY_MAX_BYTES:
            cutoff = now_dt - dt.timedelta(days=USAGE_HISTORY_KEEP_DAYS)
            kept = []
            for ln in USAGE_HISTORY.read_text().splitlines():
                if not ln.strip():
                    continue
                try:
                    row = json.loads(ln)
                    if parse_iso_dt(row["t"]) >= cutoff:
                        kept.append(ln)
                except (ValueError, KeyError):
                    continue
            tmp = USAGE_HISTORY.with_name(USAGE_HISTORY.name + "." + str(os.getpid()) + ".tmp")
            with tmp.open("w") as fh:
                os.fchmod(fh.fileno(), 0o600)
                if kept:
                    fh.write("\n".join(kept) + "\n")
            tmp.replace(USAGE_HISTORY)
    except OSError:
        pass


def daily_target_groups(now_dt, flags=None, pending=None, cur=None):
    """決定每日排程該送請求的群組：Daily 開啟者，加上此時到期的 Weekly 待接續群組。"""
    flags = flags if flags is not None else group_flags()
    pending = pending if pending is not None else {}
    targets = [g for g in GROUP_NAMES if flags.get(g, {}).get("daily")]
    if not weekly_due(now_dt):
        return targets
    for g in pending:
        if g in targets:
            continue
        if not flags.get(g, {}).get("weekly"):
            continue
        if cur is not None:
            g_cur = cur.get(g) or {}
            if g_cur.get("five") is not None and g_cur["five"] < 100:
                continue
        targets.append(g)
    return targets


def week_used_up(snapshot, group, now_dt):
    """依最近一次輪詢判斷：週額度剩 0，而且還沒到重置時間。重置時間已過或不明時照常送出。"""
    g = (snapshot or {}).get(group) or {}
    reset = parse_iso_dt(g["weekly_reset"]) if g.get("weekly_reset") else None
    return g.get("weekly") == 0 and reset is not None and now_dt < reset


def watch(dry_run=False, usage_file=None, now=None):
    """輪詢 Antigravity 用量、記錄歷史並依群組開關自動接續每週視窗。"""
    ROOT.mkdir(mode=0o700, exist_ok=True)
    now_dt = parse_iso_dt(now) if now else dt.datetime.now().astimezone()
    polled_at = now_dt.isoformat(timespec="seconds")

    try:
        if usage_file:
            cur = parse_usage(Path(usage_file).read_text())
        else:
            if not AGY.is_file():
                raise RuntimeError("Antigravity CLI 不存在：" + str(AGY))
            work = ROOT / "work"
            work.mkdir(mode=0o700, exist_ok=True)
            cur = read_usage(agy_env(), work)
    except Exception as exc:
        prev_ok = _load_watch_state_unlocked().get("last_ok_poll")
        secure_json(WATCH_RESULT, {
            "polled_at": polled_at,
            "last_ok_poll": prev_ok,
            "error": str(exc) or type(exc).__name__,
        })
        return 0

    _append_usage_history(polled_at, cur, now_dt)

    flags = ensure_config_migrated() if CONFIG.exists() else group_flags()
    w_slot, e_slot = slot_times()
    next_dt = weekly_next_allowed(now_dt, w_slot, e_slot)
    next_iso = next_dt.isoformat(timespec="seconds") if next_dt else None
    is_weekly_due = weekly_due(now_dt, w_slot, e_slot)

    def _update(state):
        prev = deserialize_usage(state.get("snapshot"))
        pending = state.setdefault("pending", {})
        last_attempt = state.setdefault("last_attempt", {})
        last_fire = state.setdefault("last_fire", {})
        detections = detect(prev, cur, now_dt)
        cur_serial = serialize_usage(cur)
        prev_serial = serialize_usage(prev)

        for group, kind in detections:
            acted = bool(flags.get(group, {}).get("weekly"))
            _append_jsonl(WATCH_EVENTS, {
                "time": polled_at,
                "group": group,
                "kind": kind,
                "acted": acted,
                "prev": prev_serial.get(group),
                "cur": cur_serial.get(group),
                "next_allowed_at": next_iso if acted else None,
            })
            if acted:
                pending[group] = {
                    "detected_at": polled_at,
                    "kind": kind,
                    "next_allowed_at": next_iso,
                }

        for group, info in cur.items():
            if flags.get(group, {}).get("weekly") and info.get("weekly_reset") is None:
                if group not in pending:
                    pending[group] = {
                        "detected_at": polled_at,
                        "kind": "not_running",
                        "next_allowed_at": next_iso,
                    }

        skipped = {}
        for group in list(pending):
            if not flags.get(group, {}).get("weekly"):
                skipped[group] = "weekly_disabled"
                pending.pop(group)
                continue
            g_cur = cur.get(group)
            if g_cur is not None and g_cur.get("five") is not None and g_cur["five"] < 100:
                skipped[group] = "five_hour_remaining=" + str(g_cur["five"]) + "% (<100%)"
                pending.pop(group)
                continue
            pending[group]["next_allowed_at"] = next_iso

        due = []
        if is_weekly_due:
            for group in list(pending):
                prev_try = last_attempt.get(group)
                prev_ok = (last_fire.get(group) or {}).get("ok")
                if prev_try and prev_ok is False:
                    try:
                        if (now_dt - parse_iso_dt(prev_try)).total_seconds() < RETRY_GUARD_SECONDS:
                            skipped[group] = "retry_guard (<60m)"
                            continue
                    except ValueError:
                        pass
                due.append(group)

        state["snapshot"] = cur_serial
        state["last_ok_poll"] = polled_at
        return detections, skipped, due, dict(pending), cur_serial

    detections, skipped, due, pending_after, cur_serial = _mutate_watch_state(_update)

    fired = []
    run_outcome = None
    if due:
        fired = list(due)
        if dry_run:
            print("[dry-run]", polled_at, "would fire:", ", ".join(fired), flush=True)
            _clear_pending(fired)
            for g in fired:
                pending_after.pop(g, None)
        else:
            def _mark_attempt(state):
                la = state.setdefault("last_attempt", {})
                for g in fired:
                    la[g] = polled_at
            _mutate_watch_state(_mark_attempt)

            rc = run(kind="reset", groups=fired)
            rr = {}
            if RESET_RESULT.exists():
                try:
                    rr = json.loads(RESET_RESULT.read_text())
                    run_outcome = {"ok": rr.get("ok"), "detail": rr.get("detail"), "time": rr.get("time")}
                except (ValueError, OSError):
                    rr = {}
            group_results = {r["group"]: r for r in (rr.get("groups") or []) if "group" in r}
            succeeded = []
            def _record_fire(state):
                lf = state.setdefault("last_fire", {})
                pend = state.setdefault("pending", {})
                for g in fired:
                    gr = group_results.get(g)
                    g_ok = bool(gr["ok"]) if gr is not None else (rc == 0)
                    lf[g] = {
                        "time": rr.get("time") or polled_at,
                        "ok": g_ok,
                        "detail": (gr or {}).get("detail") or rr.get("detail", ""),
                    }
                    if g_ok:
                        pend.pop(g, None)
                        succeeded.append(g)
            _mutate_watch_state(_record_fire)
            for g in succeeded:
                pending_after.pop(g, None)

    watch_at = None
    if not dry_run:
        try:
            watch_at = schedule_watch_at(cur, flags, now_dt)
        except Exception:
            watch_at = None

    report = {
        "watch_at": watch_at.isoformat(timespec="minutes") if watch_at else None,
        "polled_at": polled_at,
        "last_ok_poll": polled_at,
        "groups": cur_serial,
        "detections": [{"group": g, "kind": k, "acted": bool(flags.get(g, {}).get("weekly"))}
                       for g, k in detections],
        "pending": pending_after,
        "fired": fired,
        "skipped": skipped,
        "error": None,
    }
    if dry_run:
        report["dry_run"] = True
    if run_outcome is not None:
        report["run_result"] = run_outcome
    secure_json(WATCH_RESULT, report)
    return 0


def run(kind="daily", groups=None, note=None):
    ROOT.mkdir(mode=0o700, exist_ok=True)
    started = stamp()
    run_dir = RUNS / kind
    run_path = run_dir / (started.replace(":", "-").replace("+", "_") +
                          "-" + str(os.getpid()) + ".json")
    latest = {"daily": DAILY_RESULT, "once": ONCE_RESULT, "reset": RESET_RESULT}.get(kind, ONCE_RESULT)
    state = {"started_at": started, "time": started, "kind": kind,
             "status": "running", "phase": "start", "model": MODEL,
             "script_sha256": hashlib.sha256(Path(__file__).read_bytes()).hexdigest()[:12],
             "record": str(run_path)}
    if note:
        state["note"] = note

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

            if kind == "daily" and groups is None:
                flags = ensure_config_migrated() if CONFIG.exists() else group_flags()
                pending = _load_watch_state_unlocked().get("pending") or {}
                now_dt = dt.datetime.now().astimezone()
                cur_usage = None
                daily_on = {g for g in GROUP_NAMES if flags.get(g, {}).get("daily")}
                need_usage = any(
                    g not in daily_on and flags.get(g, {}).get("weekly")
                    for g in pending
                ) and weekly_due(now_dt)
                if need_usage and AGY.is_file():
                    wdir = ROOT / "work"
                    wdir.mkdir(mode=0o700, exist_ok=True)
                    try:
                        cur_usage = read_usage(agy_env(), wdir)
                        used_groups = [
                            g for g in pending
                            if (cur_usage.get(g) or {}).get("five") is not None and cur_usage[g]["five"] < 100
                        ]
                        if used_groups:
                            _clear_pending(used_groups)
                            for g in used_groups:
                                pending.pop(g, None)
                    except Exception:
                        cur_usage = None
                targets = daily_target_groups(now_dt, flags, pending, cur_usage)
                if not targets:
                    return finish(True, "預熱已關閉，沒有送出請求", "disabled", disabled=True)
                snapshot = _load_watch_state_unlocked().get("snapshot")
                skipped = [g for g in targets if week_used_up(snapshot, g, now_dt)]
                targets = [g for g in targets if g not in skipped]
                if not targets:
                    return finish(True, "這週的額度已用完，重置後照常送出（" + "、".join(skipped) + "）",
                                  "used_up", used_up=skipped)
                if skipped:
                    note = "、".join(skipped) + " 這週已用完"
                    state["note"] = note
                groups = targets
                if not daily_on and not skipped:
                    note = "weekly pending"
                    state["note"] = note

            record("preflight")
            if not AGY.is_file():
                return finish(False, "Antigravity CLI 不存在：" + str(AGY), "preflight")
            env = agy_env()

            # 在專屬空目錄執行，避開專案的 AGENTS.md、skills、hooks 與索引。
            work = ROOT / "work"
            work.mkdir(mode=0o700, exist_ok=True)
            record("models")
            chosen, catalog = choose_models(env, work)
            if groups is not None:
                wanted = set(groups)
                chosen = [(g, m) for g, m in chosen if g in wanted]
                if not chosen:
                    return finish(False, "找不到對應群組的模型：" + ", ".join(sorted(wanted)), "models")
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
            succeeded = [r["group"] for r in results if r["ok"]]
            if succeeded:
                _clear_pending(succeeded)
            if ok:
                suffix = "；" + note if note else ""
                detail = "Antigravity 回覆 OK（" + "、".join(r["group"] for r in results) + suffix + "）"
            else:
                detail = "Antigravity 失敗：" + "；".join(r["detail"] for r in results if not r["ok"])
            extra = {"groups": results,
                     "duration_seconds": round(time.monotonic() - begun, 2)}
            return finish(ok, detail, "response" if ok else "request", **extra)
    except Exception as exc:
        return finish(False, "未預期錯誤：" + type(exc).__name__, state["phase"])
    finally:
        if kind in ("daily", "reset"):
            ok, phase = state.get("ok", False), state["phase"]
            problem = watch_problem() if kind == "daily" else None
            if problem:
                ok, phase = False, problem
            delivery = kuma_push(ok, phase, kind=kind)
            record(state["phase"], kuma_delivery=delivery, watch_problem=problem)


def _bootstrap_agent(plist_path, label, config):
    previous = plist_path.read_bytes() if plist_path.exists() else None
    with plist_path.open("wb") as fh:
        plistlib.dump(config, fh)
    target = "gui/" + str(os.getuid())
    subprocess.run(["launchctl", "bootout", target + "/" + label], capture_output=True)
    try:
        subprocess.run(["launchctl", "bootstrap", target, str(plist_path)], check=True)
    except subprocess.CalledProcessError:
        if previous is not None:
            plist_path.write_bytes(previous)
            subprocess.run(["launchctl", "bootstrap", target, str(plist_path)], check=True)
        raise


def install(new_time=None):
    if not AGY.is_file():
        raise SystemExit("先安裝 Antigravity CLI：" + str(AGY))
    chosen = new_time or daily_time()
    hour, minute = parse_time(chosen)
    ROOT.mkdir(mode=0o700, exist_ok=True)
    ensure_config_migrated()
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
    env_vars = {"HOME": str(Path.home()),
                "PATH": "/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"}
    config = {
        "Label": LABEL,
        "ProgramArguments": ["/usr/bin/python3", str(INSTALLED), "run"],
        "StartCalendarInterval": keep or {"Hour": hour, "Minute": minute},
        "RunAtLoad": False,
        "EnvironmentVariables": env_vars,
        "StandardOutPath": str(LOG),
        "StandardErrorPath": str(LOG),
    }
    _bootstrap_agent(PLIST, LABEL, config)
    if new_time is not None:
        update_config(daily_time=chosen)
    print(("已安裝排程，沿用原本的平日與週末時間：" if keep else "已安裝每日 " + chosen + " 排程：") + str(PLIST))

    watch_config = {
        "Label": WATCH_LABEL,
        "ProgramArguments": ["/usr/bin/python3", str(INSTALLED), "watch"],
        "StartInterval": WATCH_INTERVAL,
        "RunAtLoad": True,
        "EnvironmentVariables": env_vars,
        "StandardOutPath": str(WATCH_LOG),
        "StandardErrorPath": str(WATCH_LOG),
    }
    prev_mtime = WATCH_RESULT.stat().st_mtime if WATCH_RESULT.exists() else 0
    _bootstrap_agent(WATCH_PLIST, WATCH_LABEL, watch_config)
    # RunAtLoad 會立刻在 GUI 登入階段跑第一輪輪詢，稍候寫檔再結束讓 doctor 能立即讀到。
    deadline = time.monotonic() + 10
    while time.monotonic() < deadline:
        if WATCH_RESULT.exists() and WATCH_RESULT.stat().st_mtime > prev_mtime:
            break
        time.sleep(0.3)
    print("已安裝重置偵測排程（每 15 分鐘）：" + str(WATCH_PLIST))


def change_time(value):
    if value is None:
        print("Antigravity 每日時間：" + daily_time())
        return
    parse_time(value)
    install(value)


def watch_at_target(cur, flags, now):
    """下一輪輪詢前若有開啟 On reset 的組要週重置，回傳重置後一到兩分鐘的整分時刻。"""
    target = None
    horizon = now + dt.timedelta(seconds=WATCH_INTERVAL + 60)
    for group, info in (cur or {}).items():
        reset = info.get("weekly_reset")
        if flags.get(group, {}).get("weekly") and reset and now < reset <= horizon:
            at = (reset + dt.timedelta(minutes=1)).astimezone(now.tzinfo)
            at = at.replace(second=0, microsecond=0) + dt.timedelta(minutes=1)
            target = at if target is None else min(target, at)
    return target


def schedule_watch_at(cur, flags, now):
    """週重置落在下一輪輪詢之前時，排一次重置後 1 分鐘的輪詢，讓 On reset 不必等滿 15 分鐘。

    已過時的單次輪詢在這裡卸載；每輪輪詢都重新判斷，所以最多只留一個。
    """
    target = watch_at_target(cur, flags, now)
    domain = "gui/" + str(os.getuid())
    if WATCH_AT_PLIST.exists():
        try:
            prev = plistlib.loads(WATCH_AT_PLIST.read_bytes()).get("StartCalendarInterval") or {}
            prev_at = now.replace(month=prev["Month"], day=prev["Day"], hour=prev["Hour"],
                                  minute=prev["Minute"], second=0, microsecond=0)
        except (ValueError, KeyError, OSError):
            prev_at = None
        if prev_at == target:
            return target
        subprocess.run(["launchctl", "bootout", domain + "/" + WATCH_AT_LABEL], capture_output=True)
        WATCH_AT_PLIST.unlink(missing_ok=True)
    if target is None:
        return None
    config = {"Label": WATCH_AT_LABEL,
              "ProgramArguments": ["/usr/bin/python3", str(INSTALLED), "watch"],
              "StartCalendarInterval": {"Month": target.month, "Day": target.day,
                                        "Hour": target.hour, "Minute": target.minute},
              "RunAtLoad": False,
              "EnvironmentVariables": {"HOME": str(Path.home()),
                                       "PATH": "/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"},
              "StandardOutPath": str(WATCH_LOG), "StandardErrorPath": str(WATCH_LOG)}
    with WATCH_AT_PLIST.open("wb") as fh:
        plistlib.dump(config, fh)
    subprocess.run(["launchctl", "bootstrap", domain, str(WATCH_AT_PLIST)], capture_output=True)
    return target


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


def _summarize_result(path):
    if not path.exists():
        return None
    result = json.loads(path.read_text())
    return {
        "time": result["time"],
        "outcome": ("running" if result["status"] == "running" else
                    "disabled" if result.get("disabled") else
                    "used_up" if result.get("used_up") else
                    "ok" if result.get("ok") else "failed"),
        "detail": result.get("detail", ""),
        "kuma_delivery": result.get("kuma_delivery"),
        "models": result.get("models"),
    }


def _last_watch_events_by_group():
    by_group = {}
    if not WATCH_EVENTS.exists():
        return by_group
    try:
        for ln in WATCH_EVENTS.read_text().splitlines():
            if not ln.strip():
                continue
            try:
                ev = json.loads(ln)
                if ev.get("group"):
                    by_group[ev["group"]] = ev
            except ValueError:
                continue
    except OSError:
        pass
    return by_group


def _agent_loaded(label):
    return subprocess.run(
        ["launchctl", "print", "gui/" + str(os.getuid()) + "/" + label],
        capture_output=True).returncode == 0


def status_data():
    """現況的機器可讀版本，給 vault 的 facts.py 取用；欄位只增不改名。"""
    flags = group_flags()
    data = {"service": "antigravity", "installed": PLIST.exists(), "daily_time": None,
            "loaded": False, "once_scheduled": None, "kuma_configured": bool(push_url()),
            "last_daily": None, "last_once": None, "last_reset": None,
            "enabled": any(v["daily"] for v in flags.values())}
    if PLIST.exists():
        interval = plistlib.loads(PLIST.read_bytes())["StartCalendarInterval"]
        weekday, weekend = schedule_times(interval)
        data["daily_time"] = weekday
        data["schedule"] = {"weekday": weekday, "weekend": weekend}
        data["loaded"] = _agent_loaded(LABEL)
    if ONCE_PLIST.exists():
        interval = plistlib.loads(ONCE_PLIST.read_bytes())["StartCalendarInterval"]
        data["once_scheduled"] = "%02d-%02d %02d:%02d" % (
            interval["Month"], interval["Day"], interval["Hour"], interval["Minute"]
        )
    for key, path in (("last_daily", DAILY_RESULT), ("last_once", ONCE_RESULT), ("last_reset", RESET_RESULT)):
        data[key] = _summarize_result(path)
    if CATALOG.exists():
        try:
            cat = json.loads(CATALOG.read_text())
            data["catalog"] = {"checked_at": cat.get("checked_at"), "changed_at": cat.get("changed_at"),
                               "added": cat.get("added", []), "removed": cat.get("removed", []),
                               "count": len(cat.get("models", []))}
        except (ValueError, OSError):
            pass

    last_watch = {}
    if WATCH_RESULT.exists():
        try:
            last_watch = json.loads(WATCH_RESULT.read_text())
        except (ValueError, OSError):
            last_watch = {}
    watch_state = _load_watch_state_unlocked()
    pending_map = watch_state.get("pending") or {}
    last_fire_map = watch_state.get("last_fire") or {}
    last_det_map = _last_watch_events_by_group()

    groups_out = {}
    for g in GROUP_NAMES:
        gf = flags[g]
        groups_out[g] = {
            "daily": gf["daily"],
            "weekly": gf["weekly"],
            "pending": pending_map.get(g),
            "last_detection": last_det_map.get(g),
            "last_fire": last_fire_map.get(g),
        }
    data["groups"] = groups_out
    data["watch"] = {
        "last_poll": last_watch.get("polled_at"),
        "last_ok_poll": last_watch.get("last_ok_poll") or watch_state.get("last_ok_poll"),
        "last_error": last_watch.get("error"),
        "agent_loaded": _agent_loaded(WATCH_LABEL),
    }
    return data


def status():
    st = status_data()
    print("排程：" + (str(PLIST) if PLIST.exists() else "尚未安裝"))
    if PLIST.exists():
        data = plistlib.loads(PLIST.read_bytes())
        weekday, weekend = schedule_times(data["StartCalendarInterval"])
        print("觸發：平日 %s、週末 %s（機器當地時間）" % (weekday, weekend))
        print("launchd：" + ("已載入" if st["loaded"] else "未載入"))
    if ONCE_PLIST.exists():
        interval = plistlib.loads(ONCE_PLIST.read_bytes())["StartCalendarInterval"]
        print("單次：%02d-%02d %02d:%02d" %
              (interval["Month"], interval["Day"], interval["Hour"], interval["Minute"]))
    print("Kuma Push：" + ("已設定" if push_url() else "未設定"))
    for g in GROUP_NAMES:
        gd = st["groups"][g]
        pend = gd.get("pending")
        pend_str = ("%s（%s）" % (pend.get("next_allowed_at") or "待命", pend.get("kind") or "")) if pend else "無"
        print("%-6s  Daily %s  Weekly %s  待接續 %s" % (
            g, "開" if gd["daily"] else "關", "開" if gd["weekly"] else "關", pend_str))
    w = st["watch"]
    w_parts = ["已載入" if w["agent_loaded"] else "未載入"]
    if w["last_poll"]:
        w_parts.append("上次輪詢 " + w["last_poll"])
    if w["last_error"]:
        w_parts.append("錯誤=" + w["last_error"])
    print("額度輪詢：" + "｜".join(w_parts))
    for name, path in (("每日", DAILY_RESULT), ("單次", ONCE_RESULT), ("週視窗接續", RESET_RESULT)):
        if not path.exists():
            if name != "週視窗接續":
                print("上次" + name + "：尚無紀錄")
            continue
        result = json.loads(path.read_text())
        outcome = ("執行中" if result["status"] == "running" else
                   "成功" if result.get("ok") else "失敗")
        print("上次" + name + "：" + result["time"] + "，" + outcome +
              "，階段=" + result["phase"] + "，" + result.get("detail", ""))
        print("  執行紀錄：" + result["record"])
        if name in ("每日", "週視窗接續"):
            print("  Kuma：" + result.get("kuma_delivery", "尚無結果"))


def group_cmd(values):
    if len(values) != 3 or values[2].lower() not in ("on", "off"):
        raise ValueError("group 用法：group <Gemini|Claude> <daily|weekly> <on|off>")
    canonical, kind, on = set_group_flag(values[0], values[1], values[2].lower() == "on")
    print(f"Antigravity {canonical} {kind} 已" + ("開啟" if on else "關閉"))
    return 0


def history_cmd(days=5, now=None):
    if not USAGE_HISTORY.exists():
        print("尚無額度歷史紀錄")
        return 0
    now_dt = parse_iso_dt(now) if now else dt.datetime.now().astimezone()
    cutoff = now_dt - dt.timedelta(days=days)
    entries = []
    for ln in USAGE_HISTORY.read_text().splitlines():
        if not ln.strip():
            continue
        try:
            row = json.loads(ln)
            if parse_iso_dt(row["t"]) >= cutoff:
                entries.append(row)
        except (ValueError, KeyError):
            continue
    if not entries:
        print(f"最近 {days} 天內尚無額度歷史紀錄")
        return 0

    extra_groups = []
    for row in entries:
        for k in row:
            if k != "t" and k not in GROUP_NAMES and k not in extra_groups:
                extra_groups.append(k)
    for group in list(GROUP_NAMES) + extra_groups:
        print(f"=== {group}（最近 {days} 天）===")
        prev = None
        samples = 0
        fr_unused = 0
        wr_changes = 0
        for row in entries:
            cur = row.get(group)
            if not isinstance(cur, dict):
                continue
            samples += 1
            if prev is not None:
                if cur.get("fr") != prev.get("fr"):
                    unused = prev.get("f") == 100 and cur.get("f") == 100
                    if unused:
                        fr_unused += 1
                    flag = " [advanced while unused]" if unused else ""
                    print(f"  {row['t']}  fr: {prev.get('fr')} -> {cur.get('fr')}  "
                          f"f: {prev.get('f')}% -> {cur.get('f')}%{flag}")
                if cur.get("wr") != prev.get("wr"):
                    wr_changes += 1
                    print(f"  {row['t']}  wr: {prev.get('wr')} -> {cur.get('wr')}  "
                          f"w: {prev.get('w')}% -> {cur.get('w')}%")
            prev = cur
        print(f"  樣本 {samples} 筆｜未使用時順延 {fr_unused} 次｜週重置變動 {wr_changes} 次")
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("run", "run-once", "ping", "install",
                                           "status", "time", "once", "set-push-url",
                                           "watch", "group", "history"))
    parser.add_argument("value", nargs="*")
    parser.add_argument("--json", action="store_true", help="status 改以 JSON 輸出")
    parser.add_argument("--dry-run", action="store_true", help="watch 僅模擬不送出請求")
    parser.add_argument("--usage-file", help="watch 改讀指定 /usage 檔案（測試用）")
    parser.add_argument("--now", help="watch/history 指定現在時間 ISO 字串（測試用）")
    parser.add_argument("--days", type=int, default=5, help="history 查詢天數（預設 5）")
    args = parser.parse_args()
    if args.json and args.action != "status":
        parser.error("--json 只用於 status")
    if (args.dry_run or args.usage_file) and args.action != "watch":
        parser.error("--dry-run / --usage-file 只用於 watch")
    if args.now and args.action not in ("watch", "history"):
        parser.error("--now 只用於 watch 或 history")
    if args.action in ("once", "run-once") and len(args.value) != 1:
        parser.error(args.action + " 需要時間或排程識別")
    if args.action == "time" and len(args.value) > 1:
        parser.error("time 最多接受一個 HH:MM 參數")
    if args.action == "ping" and len(args.value) > 1:
        parser.error("ping 最多接受一個群組名稱（Gemini 或 Claude）")
    if args.action in ("run", "install", "status", "set-push-url", "watch", "history") and args.value:
        parser.error(args.action + " 不接受額外參數")
    try:
        if args.action == "run":
            return run("daily")
        if args.action == "ping":
            groups = [normalize_group(args.value[0])] if args.value else None
            return run("once", groups=groups)
        if args.action == "run-once":
            return run_once(args.value[0])
        if args.action == "install":
            install()
        if args.action == "status":
            if args.json:
                print(json.dumps(status_data(), ensure_ascii=False))
            else:
                status()
        if args.action == "time":
            change_time(args.value[0] if args.value else None)
        if args.action == "once":
            schedule_once(args.value[0])
        if args.action == "set-push-url":
            set_push_url()
        if args.action == "watch":
            return watch(dry_run=args.dry_run, usage_file=args.usage_file, now=args.now)
        if args.action == "group":
            return group_cmd(args.value)
        if args.action == "history":
            return history_cmd(days=args.days, now=args.now)
    except ValueError as exc:
        parser.error(str(exc))
    return 0


if __name__ == "__main__":
    sys.exit(main())
