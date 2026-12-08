#!/usr/bin/env python3
"""QuotaWindow — 7-day usage habits from local logs (read-only, no network).

Reads Claude Code transcripts (~/.claude/projects/*/*.jsonl) and Antigravity CLI
transcripts (~/.gemini/antigravity-cli/brain/*/.system_generated/logs/transcript.jsonl)
and writes ~/.cache/quotawindow/habits.json for the menu bar app.

Per provider:
  first_use   typical first message of the day (median; days start at 04:00 local),
              split into weekdays and weekends
  suggest     prewarm time = first_use - 4 h, rounded down to :00/:30, so the first
              five-hour window resets about an hour into the work session
  context     prompt tokens per turn (input + cache read + cache write): median, p90,
              share of turns over 300k
  cache_hit   cache-read share of all prompt tokens
  cold        turns after > 5 min idle where < 10% of a > 20k prompt came from cache:
              the cache expired while idle, so the whole context was sent again at full
              price. Each one is listed (when, which session, idle minutes, tokens re-read).
"""
import collections
import datetime as dt
import glob
import json
import re
import os
import statistics

DAYS = 7
DAY_START_HOUR = 4
OUT = os.path.expanduser("~/.cache/quotawindow/habits.json")


def ts(s):
    return dt.datetime.fromisoformat(s.replace("Z", "+00:00"))


def claude_turns(since):
    for f in glob.glob(os.path.expanduser("~/.claude/projects/*/*.jsonl")):
        if os.path.getmtime(f) < since.timestamp():
            continue
        project = os.path.basename(os.path.dirname(f)).rsplit("-", 1)[-1] or "?"
        seen = set()
        with open(f, errors="ignore") as fh:
            for line in fh:
                if '"usage"' not in line or '"assistant"' not in line:
                    continue
                try:
                    d = json.loads(line)
                except ValueError:
                    continue
                m = d.get("message") or {}
                u = m.get("usage") if isinstance(m, dict) else None
                if d.get("type") != "assistant" or not u or d.get("isSidechain"):
                    continue
                if m.get("id") in seen:
                    continue
                seen.add(m.get("id"))
                t = ts(d["timestamp"])
                if t >= since:
                    yield ((project, d.get("sessionId")), t, u.get("input_tokens", 0),
                           u.get("cache_read_input_tokens", 0), u.get("cache_creation_input_tokens", 0))


def first_request(path, width=18):
    """The opening words of a conversation's first request, so a session reads as what it was about."""
    try:
        with open(path, errors="ignore") as fh:
            for line in fh:
                if '"USER_INPUT"' not in line:
                    continue
                text = json.loads(line).get("content", "")
                m = re.search(r"<USER_REQUEST>\s*(.*?)\s*(?:</USER_REQUEST>|$)", text, re.S)
                text = (m.group(1) if m else text).strip().splitlines()
                first = text[0].strip() if text else ""
                return (first[:width] + "…") if len(first) > width else first or None
    except (OSError, ValueError):
        return None
    return None


def agy_turns(since):
    # project names come from the agy-cache hook's state file when the session is still listed
    agy_projects = {}
    try:
        with open("/tmp/agy-cache-state.json") as fh:
            for cid, e in json.load(fh).get("sessions", {}).items():
                agy_projects[cid] = e.get("project") or cid[:8]
    except (OSError, ValueError):
        pass
    pattern = "~/.gemini/antigravity-cli/brain/*/.system_generated/logs/transcript.jsonl"
    for f in glob.glob(os.path.expanduser(pattern)):
        if os.path.getmtime(f) < since.timestamp():
            continue
        sid = f.split("/brain/")[1].split("/")[0]
        label = agy_projects.get(sid) or first_request(f) or sid[:8]
        with open(f, errors="ignore") as fh:
            for line in fh:
                if "PLANNER_RESPONSE" not in line:
                    continue
                try:
                    d = json.loads(line)
                except ValueError:
                    continue
                if d.get("input_tokens") is None:
                    continue
                t = ts(d["created_at"])
                if t >= since:
                    yield ((label, sid), t,
                           int(d.get("input_tokens") or 0), int(d.get("cache_read_tokens") or 0), 0)


def hhmm(minutes):
    minutes = int(minutes) % (24 * 60)
    return "%02d:%02d" % (minutes // 60, minutes % 60)


def summarize(turns, tz):
    turns = sorted(turns, key=lambda x: x[1])
    if not turns:
        return None
    sizes = sorted(x[2] + x[3] + x[4] for x in turns)
    total = sum(sizes) or 1
    read = sum(x[3] for x in turns)

    last, cold = {}, []
    for (label, sid), t, inp, rd, wr in turns:
        prev = last.get(sid)
        last[sid] = t
        prompt = inp + rd + wr
        if prev and (t - prev).total_seconds() > 300 and prompt > 20000 and rd < 0.1 * prompt:
            local = t.astimezone(tz)
            cold.append({"at": "%d/%d %s" % (local.month, local.day, local.strftime("%H:%M")),
                         "session": label,
                         "idle_min": int((t - prev).total_seconds() // 60),
                         "tokens": inp + wr})

    first = {}
    for _, t, *_ in turns:
        local = t.astimezone(tz)
        day = (local - dt.timedelta(hours=DAY_START_HOUR)).date()
        first.setdefault(day, local)
    groups = {"weekday": [], "weekend": []}
    for day, local in first.items():
        groups["weekend" if day.weekday() >= 5 else "weekday"].append(local.hour * 60 + local.minute)
    first_use, suggest = {}, {}
    for kind, mins in groups.items():
        if not mins:
            continue
        med = statistics.median(mins)
        first_use[kind] = hhmm(med)
        s = med - 4 * 60
        suggest[kind] = hhmm(s - s % 30)

    return {
        "turns": len(turns),
        "sessions": len({x[0][1] for x in turns}),
        "first_use": first_use,
        "suggest": suggest,
        "context": {"median": sizes[len(sizes) // 2], "p90": sizes[int(0.9 * (len(sizes) - 1))],
                    "over_300k": round(sum(1 for s in sizes if s > 300_000) / len(sizes), 3)},
        "cache_hit": round(read / total, 3),
        "cold": len(cold),
        "cold_events": cold[-5:],
    }


def main():
    now = dt.datetime.now(dt.timezone.utc)
    since = now - dt.timedelta(days=DAYS)
    tz = dt.datetime.now().astimezone().tzinfo
    result = {"generated_at": now.isoformat(timespec="seconds"), "days": DAYS, "providers": {}}
    for name, source in (("claude", claude_turns), ("antigravity", agy_turns)):
        summary = summarize(source(since), tz)
        if summary:
            result["providers"][name] = summary
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    tmp = OUT + ".tmp"
    with open(tmp, "w") as fh:
        json.dump(result, fh, ensure_ascii=False, indent=1)
    os.replace(tmp, OUT)


if __name__ == "__main__":
    main()
