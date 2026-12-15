#!/usr/bin/env python3
"""prewarm — one command for the quota-window prewarm of Claude and Antigravity on the Mac mini.

  prewarm status [--json]                                  每家的開關、平日／週末時間、上次結果
  prewarm on|off <service>                                 開或關（Antigravity 會同時設兩組 Daily）
  prewarm group antigravity <Gemini|Claude> <daily|weekly> <on|off>
  prewarm set <service> <weekday HH:MM> <weekend HH:MM>
  prewarm now <service> [Gemini|Claude]                    立刻預熱一次（關掉時也會送）
  prewarm check                                            在登入階段檢查各家登入狀態（由 LaunchAgent 每 6 小時跑）
  prewarm doctor                                           這台 server 還缺什麼
  prewarm install-check-agent                              安裝上面那個 LaunchAgent

service: claude | antigravity

Each service keeps its own runner, launchd label and Kuma heartbeat; this command only
rewrites the schedule in that agent's plist (weekdays Mon–Fri and weekends Sat–Sun as
separate calendar entries) and flips the service's own enabled flag:
  claude       ~/Library/LaunchAgents/com.autowake.ping.plist, ENABLED in ~/.claude-autowake/local.env
  antigravity  ~/Library/LaunchAgents/com.yeh.agy-autowake.plist, "enabled" in ~/.agy-autowake/config.json
Do not run claude-autowake's sync.sh or toggle.sh on afterwards: they regenerate a
single daily schedule from PING_TIMES and would drop the weekday/weekend split.
"""
import argparse
import json
import os
import plistlib
import re
import subprocess
import sys
import tempfile
from pathlib import Path

HOME = Path.home()
BIN = HOME / ".local" / "bin"
AUTH = HOME / ".quotawindow" / "auth.json"
CHECK_LABEL = "com.yeh.prewarm.check"
CHECK_EVERY = 6 * 3600
AGENTS = HOME / "Library" / "LaunchAgents"
CONFIG = HOME / ".quotawindow" / "prewarm.json"
PY = "/usr/bin/python3"

SERVICES = {
    "claude": {
        "label": "com.autowake.ping",
        "env_file": HOME / ".claude-autowake" / "local.env",
        "status": ["/bin/bash", str(HOME / ".claude-autowake/bin/status.sh"), "--json"],
        "run": ["/bin/bash", str(HOME / ".claude-autowake/bin/autowake.sh")],
    },
    "antigravity": {
        "label": "com.yeh.agy-autowake",
        "config": HOME / ".agy-autowake" / "config.json",
        "status": [PY, str(HOME / ".agy-autowake/bin/agy_autowake.py"), "status", "--json"],
        "run": [PY, str(HOME / ".agy-autowake/bin/agy_autowake.py"), "ping"],
    },
}
WEEKDAYS = (1, 2, 3, 4, 5)   # launchd: 0 = Sunday
WEEKEND = (0, 6)
TIME_RE = re.compile(r"^([01]?\d|2[0-3]):([0-5]\d)$")


def parse_time(value):
    m = TIME_RE.match(value or "")
    if not m:
        raise SystemExit("時間格式要是 HH:MM：" + str(value))
    return int(m.group(1)), int(m.group(2))


def plist_path(svc):
    return AGENTS / (SERVICES[svc]["label"] + ".plist")


# ── enabled flag (owned by each service) ────────────────────────────────

def get_enabled(svc):
    s = SERVICES[svc]
    if svc == "claude":
        for line in s["env_file"].read_text().splitlines() if s["env_file"].exists() else []:
            if line.startswith("ENABLED="):
                return line.split("=", 1)[1].strip().strip("'\"") == "true"
        return True
    cfg = json.loads(s["config"].read_text()) if s["config"].exists() else {}
    return cfg.get("enabled", True)


def set_enabled(svc, on):
    s = SERVICES[svc]
    if svc == "claude":
        path = s["env_file"]
        lines = path.read_text().splitlines() if path.exists() else []
        out, done = [], False
        for line in lines:
            if line.startswith("ENABLED="):
                out.append("ENABLED=" + ("true" if on else "false")); done = True
            else:
                out.append(line)
        if not done:
            out.append("ENABLED=" + ("true" if on else "false"))
        write_private(path, "\n".join(out) + "\n")
    else:
        path = s["config"]
        cfg = json.loads(path.read_text()) if path.exists() else {}
        groups = cfg.get("groups") if isinstance(cfg.get("groups"), dict) else {
            "Gemini": {"daily": False, "weekly": True},
            "Claude": {"daily": bool(cfg.get("enabled", True)), "weekly": False},
        }
        for name in ("Gemini", "Claude"):
            groups.setdefault(name, {})["daily"] = bool(on)
        cfg["groups"] = groups
        cfg["enabled"] = bool(on)
        write_private(path, json.dumps(cfg, ensure_ascii=False, indent=2) + "\n")


def write_private(path, text):
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=str(path.parent))
    with os.fdopen(fd, "w") as fh:
        fh.write(text)
    os.chmod(tmp, 0o600)
    os.replace(tmp, path)


# ── schedule (written into the service's own plist) ──────────────────────

def read_schedule(svc):
    path = plist_path(svc)
    if not path.exists():
        return None, None
    sched = plistlib.loads(path.read_bytes()).get("StartCalendarInterval", [])
    items = sched if isinstance(sched, list) else [sched]
    weekday = weekend = None
    for it in items:
        t = "%02d:%02d" % (it.get("Hour", 0), it.get("Minute", 0))
        wd = it.get("Weekday")
        if wd is None:                       # a plain daily entry covers both
            weekday = weekday or t
            weekend = weekend or t
        elif wd in WEEKDAYS:
            weekday = weekday or t
        else:
            weekend = weekend or t
    return weekday, weekend


def write_schedule(svc, weekday, weekend):
    path = plist_path(svc)
    if not path.exists():
        raise SystemExit(svc + " 的排程還沒安裝：" + str(path))
    wh, wm = parse_time(weekday)
    eh, em = parse_time(weekend)
    data = plistlib.loads(path.read_bytes())
    data["StartCalendarInterval"] = (
        [{"Weekday": d, "Hour": wh, "Minute": wm} for d in WEEKDAYS] +
        [{"Weekday": d, "Hour": eh, "Minute": em} for d in WEEKEND])
    previous = path.read_bytes()
    with path.open("wb") as fh:
        plistlib.dump(data, fh)
    target = "gui/" + str(os.getuid())
    subprocess.run(["launchctl", "bootout", target + "/" + SERVICES[svc]["label"]], capture_output=True)
    try:
        subprocess.run(["launchctl", "bootstrap", target, str(path)], check=True, capture_output=True)
    except subprocess.CalledProcessError:
        path.write_bytes(previous)
        subprocess.run(["launchctl", "bootstrap", target, str(path)], capture_output=True)
        raise SystemExit("launchctl 載入失敗，已還原原本的排程")
    remember(svc, weekday=weekday, weekend=weekend)


def remember(svc, **fields):
    cfg = json.loads(CONFIG.read_text()) if CONFIG.exists() else {}
    cfg.setdefault(svc, {}).update(fields)
    write_private(CONFIG, json.dumps(cfg, ensure_ascii=False, indent=2) + "\n")


# ── commands ─────────────────────────────────────────────────────────────

def service_status(svc):
    s = SERVICES[svc]
    try:
        proc = subprocess.run(s["status"], capture_output=True, text=True, timeout=30)
        own = json.loads(proc.stdout.strip().splitlines()[-1]) if proc.stdout.strip() else {}
    except (subprocess.TimeoutExpired, ValueError, IndexError, OSError):
        own = {}
    weekday, weekend = read_schedule(svc)
    loaded = subprocess.run(["launchctl", "print", "gui/%d/%s" % (os.getuid(), s["label"])],
                            capture_output=True).returncode == 0
    last = own.get("last_run") or own.get("last_daily")
    data = {"service": svc, "enabled": get_enabled(svc), "loaded": loaded, "auth": auth_state(svc),
            "weekday": weekday, "weekend": weekend,
            "last": last, "last_manual": own.get("last_once"),
            "models": (last or {}).get("models") or (own.get("last_once") or {}).get("models"),
            "catalog": own.get("catalog")}
    if "groups" in own:
        data["groups"] = own["groups"]
    if "watch" in own:
        data["watch"] = own["watch"]
    return data


# ── sign-in state ────────────────────────────────────────────────────────
# Over SSH the GUI Keychain is out of reach, so `claude auth status` says loggedIn:false
# and agy says "authentication required" even when both are signed in. The check
# therefore only runs inside the login session (from a LaunchAgent) and writes AUTH;
# everything else reads that file. A stale file means nobody is logged in on the Mac mini.

def run_quiet(cmd, timeout=90, cwd=None):
    env = dict(os.environ, PATH=str(BIN) + ":/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin")
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, cwd=cwd,
                           env=env, stdin=subprocess.DEVNULL)
        return p.returncode, (p.stdout or "") + (p.stderr or "")
    except (subprocess.TimeoutExpired, OSError) as exc:
        return -1, type(exc).__name__


def check():
    import datetime as dt
    stamp = dt.datetime.now().astimezone().isoformat(timespec="seconds")
    work = Path(tempfile.mkdtemp())
    result = {"checked_at": stamp}

    rc, out = run_quiet([str(BIN / "claude"), "auth", "status"])
    try:
        logged = json.loads(out[out.index("{"):out.rindex("}") + 1]).get("loggedIn")
    except ValueError:
        logged = None
    result["claude"] = {"state": "ok" if logged else ("needs_sign_in" if logged is False else "error"),
                        "detail": "" if logged else out.strip()[-200:]}

    rc, out = run_quiet([str(BIN / "agy"), "-p", "/usage"], cwd=str(work))
    if "Limit Remaining" in out:
        state = "ok"
    elif "authentication" in out.lower() or "log in" in out.lower():
        state = "needs_sign_in"
    else:
        state = "error"
    result["antigravity"] = {"state": state, "detail": "" if state == "ok" else out.strip()[-200:]}

    rc, out = run_quiet([str(BIN / "codex"), "login", "status"])
    result["codex"] = {"state": "ok" if "Logged in" in out else "needs_sign_in", "detail": out.strip()[-200:]}

    write_private(AUTH, json.dumps(result, ensure_ascii=False, indent=2) + "\n")
    print(json.dumps(result, ensure_ascii=False))
    return 0


def auth_state(svc):
    """ok / needs_sign_in / error, or no_session when the check hasn't run lately."""
    import datetime as dt
    if not AUTH.exists():
        return {"state": "unknown", "checked_at": None}
    data = json.loads(AUTH.read_text())
    checked = data.get("checked_at")
    try:
        age = (dt.datetime.now().astimezone() - dt.datetime.fromisoformat(checked)).total_seconds()
    except (TypeError, ValueError):
        age = float("inf")
    entry = data.get(svc, {})
    state = entry.get("state", "unknown")
    if age > CHECK_EVERY + 3600:
        state = "no_session"
    return {"state": state, "checked_at": checked, "detail": entry.get("detail", "")}


def install_check_agent():
    path = AGENTS / (CHECK_LABEL + ".plist")
    config = {"Label": CHECK_LABEL,
              "ProgramArguments": [PY, str(HOME / ".quotawindow" / "prewarm.py"), "check"],
              "StartInterval": CHECK_EVERY, "RunAtLoad": True,
              "EnvironmentVariables": {"HOME": str(HOME),
                                       "PATH": str(BIN) + ":/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"},
              "StandardOutPath": str(HOME / ".quotawindow" / "check.log"),
              "StandardErrorPath": str(HOME / ".quotawindow" / "check.log")}
    with path.open("wb") as fh:
        plistlib.dump(config, fh)
    target = "gui/" + str(os.getuid())
    subprocess.run(["launchctl", "bootout", target + "/" + CHECK_LABEL], capture_output=True)
    subprocess.run(["launchctl", "bootstrap", target, str(path)], check=True)
    print("已安裝登入狀態檢查（每 6 小時，登入時也跑一次）：" + str(path))
    return 0


def doctor():
    """What this server still needs to prewarm on its own, forever."""
    rows = []

    def add(item, ok, fix=""):
        rows.append((item, ok, fix))

    pm = subprocess.run(["pmset", "-g"], capture_output=True, text=True).stdout
    sleep = re.search(r"^\s*sleep\s+(\d+)", pm, re.M)
    add("不睡眠（pmset sleep 0）", bool(sleep and sleep.group(1) == "0"), "sudo pmset -a sleep 0")
    restart = re.search(r"autorestart\s+(\d)", pm)
    add("停電後自動開機", bool(restart and restart.group(1) == "1"), "sudo pmset -a autorestart 1")
    auto = subprocess.run(["defaults", "read", "/Library/Preferences/com.apple.loginwindow", "autoLoginUser"],
                          capture_output=True, text=True)
    add("開機自動登入（LaunchAgent 與鑰匙圈要有登入階段）", auto.returncode == 0 and auto.stdout.strip() != "",
        "系統設定 → 使用者與群組 → 自動登入，選這個帳號（要輸入密碼，需本人操作）")
    for label in (SERVICES["claude"]["label"], SERVICES["antigravity"]["label"],
                  "com.yeh.agy-autowake.watch", "com.yeh.codex-autowake", CHECK_LABEL):
        loaded = subprocess.run(["launchctl", "print", "gui/%d/%s" % (os.getuid(), label)],
                                capture_output=True).returncode == 0
        add("排程已載入：" + label, loaded,
            "prewarm install-check-agent" if label == CHECK_LABEL else "在 repo 執行 ./install.sh server")
    w = service_status("antigravity").get("watch") or {}
    import datetime as dt
    last_ok = w.get("last_ok_poll")
    last_err = w.get("last_error")
    poll_ok = False
    if last_ok:
        try:
            iso = last_ok[:-1] + "+00:00" if last_ok.endswith("Z") else last_ok
            age = (dt.datetime.now().astimezone() - dt.datetime.fromisoformat(iso)).total_seconds()
            poll_ok = age <= 3600
        except ValueError:
            poll_ok = False
    add("Antigravity 額度輪詢最近一次成功（%s）" % (last_ok or "尚無"),
        poll_ok, last_err or "檢查 ~/.agy-autowake/watch.log 與登入狀態")
    for svc in ("claude", "antigravity", "codex"):
        a = auth_state(svc)
        hint = {"needs_sign_in": "螢幕分享進 Mac mini，在終端機重新登入 " + svc,
                "no_session": "登入檢查太久沒跑：Mac mini 可能停在登入畫面",
                "unknown": "還沒檢查過：prewarm install-check-agent"}.get(a["state"], a.get("detail", ""))
        add("%s 登入狀態（%s）" % (svc, a["state"]), a["state"] == "ok", hint)
    for item, ok, fix in rows:
        print(("OK  " if ok else "缺  ") + item + ("" if ok else "\n      → " + fix))
    missing = sum(1 for _, ok, _ in rows if not ok)
    print("\n" + ("全部到位" if not missing else "還缺 %d 項" % missing))
    return 0 if not missing else 1


NOW_LABEL = "com.yeh.prewarm.now"


def run_in_login_session(cmd, timeout=240):
    """在 Mac mini 的登入階段裡執行 cmd，等它結束並轉印輸出。

    從 SSH 進來時讀不到 GUI Keychain，agy 與 claude 都會以為沒登入而卡在登入提示；
    交給 launchd 的 gui 網域執行，就和每日排程走同一條路。已在登入階段時直接執行。
    """
    if not os.environ.get("SSH_CONNECTION"):
        return subprocess.run(cmd).returncode
    import time
    domain = "gui/" + str(os.getuid())
    target = domain + "/" + NOW_LABEL
    out = Path(tempfile.mkdtemp(prefix="prewarm-now-")) / "out.log"
    plist = HOME / "Library/LaunchAgents" / (NOW_LABEL + ".plist")
    subprocess.run(["launchctl", "bootout", target], capture_output=True)
    with plist.open("wb") as fh:
        plistlib.dump({"Label": NOW_LABEL, "ProgramArguments": list(cmd), "RunAtLoad": True,
                       "EnvironmentVariables": {"HOME": str(HOME),
                                                "PATH": "/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"},
                       "StandardOutPath": str(out), "StandardErrorPath": str(out)}, fh)
    rc = None
    try:
        subprocess.run(["launchctl", "bootstrap", domain, str(plist)], check=True)
        deadline = time.time() + timeout
        while time.time() < deadline:
            time.sleep(2)
            info = subprocess.run(["launchctl", "print", target], capture_output=True, text=True).stdout
            m = re.search(r"last exit code = (\d+)", info)
            if m and "state = running" not in info:
                rc = int(m.group(1))
                break
    finally:
        subprocess.run(["launchctl", "bootout", target], capture_output=True)
        plist.unlink(missing_ok=True)
        if out.exists():
            sys.stdout.write(out.read_text())
    if rc is None:
        print("prewarm now：登入階段裡的執行逾時（" + str(timeout) + " 秒）", file=sys.stderr)
        return 1
    return rc


def now(svc, extra=()):
    s = SERVICES[svc]
    if svc == "antigravity":
        return run_in_login_session(s["run"] + list(extra))
    if extra:
        raise SystemExit(svc + " 不支援指定群組")
    if not get_enabled(svc):
        # Claude runner skips while switched off; turn it on just for this one run.
        set_enabled(svc, True)
        try:
            return run_in_login_session(s["run"])
        finally:
            set_enabled(svc, False)
    return run_in_login_session(s["run"])


def set_group(svc, args):
    if svc != "antigravity":
        raise SystemExit("目前僅 antigravity 支援 group 設定")
    cmd = [PY, str(HOME / ".agy-autowake/bin/agy_autowake.py"), "group", *args]
    return subprocess.run(cmd).returncode


def main():
    ap = argparse.ArgumentParser(description="Quota-window prewarm for Claude and Antigravity")
    ap.add_argument("action", choices=("status", "on", "off", "set", "now", "group", "check", "doctor",
                                       "install-check-agent"))
    ap.add_argument("service", nargs="?", choices=tuple(SERVICES))
    ap.add_argument("times", nargs="*")
    ap.add_argument("--json", action="store_true")
    a = ap.parse_args()

    if a.action == "check":
        return check()
    if a.action == "doctor":
        return doctor()
    if a.action == "install-check-agent":
        return install_check_agent()
    if a.action == "status":
        data = {svc: service_status(svc) for svc in ([a.service] if a.service else SERVICES)}
        if a.json:
            print(json.dumps(data, ensure_ascii=False))
        else:
            for svc, d in data.items():
                last = d["last"] or {}
                print("%-12s %s  平日 %s  週末 %s  上次 %s %s  登入 %s" % (
                    svc, "開" if d["enabled"] else "關", d["weekday"], d["weekend"],
                    last.get("time", "-"), last.get("outcome", ""), d["auth"]["state"]))
                groups = d.get("groups")
                if groups:
                    parts = []
                    for g in ("Gemini", "Claude"):
                        gd = groups.get(g) or {}
                        pend = gd.get("pending")
                        p_str = " 待接續" if pend else ""
                        parts.append("%s(Daily %s, Weekly %s%s)" % (
                            g, "開" if gd.get("daily") else "關",
                            "開" if gd.get("weekly") else "關", p_str))
                    w = d.get("watch") or {}
                    err = "  錯誤=" + w["last_error"] if w.get("last_error") else ""
                    print("  " + " · ".join(parts) + "  上次輪詢 " + (w.get("last_poll") or "-") + err)
        return 0
    if not a.service:
        ap.error("要指定 service：claude 或 antigravity")
    if a.action == "group":
        return set_group(a.service, a.times)
    if a.action in ("on", "off"):
        set_enabled(a.service, a.action == "on")
        remember(a.service, enabled=(a.action == "on"))
        print(a.service, "已" + ("開啟" if a.action == "on" else "關閉") + "預熱")
        return 0
    if a.action == "set":
        if len(a.times) != 2:
            ap.error("set 要給兩個時間：平日 HH:MM、週末 HH:MM")
        write_schedule(a.service, a.times[0], a.times[1])
        print(a.service, "排程：平日 %s、週末 %s" % tuple(a.times))
        return 0
    return now(a.service, a.times)


if __name__ == "__main__":
    sys.exit(main())
