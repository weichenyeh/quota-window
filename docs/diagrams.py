#!/usr/bin/env python3
"""Draws the diagrams and icons used in the README files, in English and Traditional Chinese.

    python3 docs/diagrams.py

Icons: Lucide (ISC), copied into docs/icons.json. Provider logos: the ones in the app (CodexBar, MIT).
Every picture carries its own dark background, so it reads the same on GitHub's light and dark themes.
"""
import base64
import html
import json
from pathlib import Path

DOCS = Path(__file__).resolve().parent
ICONS = json.loads((DOCS / "icons.json").read_text())
LOGOS = DOCS.parent / "app/QuotaWindow/Assets"
BG, BOX, LINE, TEXT, DIM = "#1c1f26", "#272b34", "#3d4350", "#e8eaee", "#a3aab8"
BLUE, GREEN, ORANGE, RED = "#7aa2ff", "#5ecb7b", "#f0a24b", "#e8695e"
FONT = "-apple-system,BlinkMacSystemFont,'PingFang TC','Noto Sans TC','Segoe UI',sans-serif"


class Art:
    def __init__(self, w, h, label):
        self.w, self.h, self.label, self.out = w, h, label, []

    def add(self, s): self.out.append(s)

    def box(self, x, y, w, h, fill=BOX, stroke=LINE, dash=False, r=12):
        self.add(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}" fill="{fill}" stroke="{stroke}"'
                 + (' stroke-dasharray="5 5"' if dash else "") + "/>")

    def icon(self, name, x, y, size=22, color=BLUE):
        self.add(f'<g transform="translate({x} {y}) scale({size / 24})" fill="none" stroke="{color}" stroke-width="2" '
                 f'stroke-linecap="round" stroke-linejoin="round">{ICONS[name]}</g>')

    def logo(self, file, x, y, size=26):
        kind = "svg+xml" if file.endswith("svg") else "png"
        data = base64.b64encode((LOGOS / file).read_bytes()).decode()
        self.add(f'<image x="{x}" y="{y}" width="{size}" height="{size}" href="data:image/{kind};base64,{data}"/>')

    def text(self, s, x, y, size=15, color=TEXT, weight=400, anchor="start"):
        self.add(f'<text x="{x}" y="{y}" font-size="{size}" fill="{color}" font-weight="{weight}" text-anchor="{anchor}">{html.escape(s)}</text>')

    def arrow(self, pts, color=BLUE, both=False):
        d = "M" + " L".join(f"{x} {y}" for x, y in pts)
        self.add(f'<path d="{d}" fill="none" stroke="{color}" stroke-width="2" marker-end="url(#a{color[1:]})"'
                 + (f' marker-start="url(#a{color[1:]})"' if both else "") + "/>")

    def number(self, n, x, y):
        self.add(f'<circle cx="{x}" cy="{y}" r="12" fill="#ffd60a"/>')
        self.text(str(n), x, y + 5, 14, "#111", 700, "middle")

    def save(self, path):
        heads = "".join(f'<marker id="a{c[1:]}" viewBox="0 0 10 10" refX="8" refY="5" markerWidth="7" markerHeight="7" '
                        f'orient="auto-start-reverse"><path d="M0 0L10 5L0 10z" fill="{c}"/></marker>' for c in (BLUE, GREEN, ORANGE))
        path.write_text(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {self.w} {self.h}" width="{self.w}" height="{self.h}" '
                        f'role="img" aria-label="{html.escape(self.label)}" font-family="{FONT}"><defs>{heads}</defs>'
                        f'<rect width="{self.w}" height="{self.h}" rx="16" fill="{BG}"/>' + "".join(self.out) + "</svg>\n")


TOOLS = [("Claude Code", "Providers/Brand-ProviderIcon-claude.svg", "Anthropic"), ("Codex CLI", "Providers/Brand-ProviderIcon-codex.svg", "OpenAI"),
         ("Antigravity CLI", "Providers/Brand-ProviderIcon-antigravity.png", "Google")]


def how(t):
    a = Art(880, 352, t["how"])
    a.box(24, 24, 590, 304, "none", LINE, True)
    a.icon("laptop", 42, 38); a.text(t["mac"], 72, 55, 15, DIM, 600)
    a.box(654, 24, 202, 304, "none", LINE, True)
    a.icon("cloud", 672, 38); a.text(t["providers"], 702, 55, 15, DIM, 600)
    a.box(44, 102, 190, 176)
    a.logo("AppIcon_128.png", 113, 118, 52)
    a.text("QuotaWindow", 139, 194, 17, TEXT, 700, "middle")
    a.icon("shield", 62, 210, 18, GREEN); a.text(t["nocred"], 88, 224, 13.5, DIM)
    a.icon("offline", 62, 240, 18, GREEN); a.text(t["nonet"], 88, 254, 13.5, DIM)
    for i, (name, logo, company) in enumerate(TOOLS):
        y = 84 + i * 78
        a.box(384, y, 210, 62)
        a.logo(logo, 398, y + 18); a.text(name, 436, y + 27, 15, TEXT, 600)
        a.icon("key", 436, y + 36, 14, ORANGE); a.text(t["own"], 456, y + 48, 12.5, DIM)
        a.box(674, y, 162, 62); a.text(company, 755, y + 37, 15, TEXT, 600, "middle")
        a.arrow([(600, y + 31), (670, y + 31)], ORANGE, True)
        a.arrow([(240, 193), (310, 193), (310, y + 31), (380, y + 31)], BLUE, True)
    a.icon("search", 244, 148, 18); a.text(t["ask"], 244, 183, 12.5, BLUE, 600)
    a.icon("gauge", 244, 200, 18, GREEN)
    for i, line in enumerate(t["answer"]): a.text(line, 244, 236 + i * 17, 12.5, GREEN, 600)
    return a


def prewarm(t):
    """One worked example: a full window lasts 2.5 hours of work, which starts at 16:00."""
    a = Art(880, 330, t["prewarm"])
    x = lambda hour: 190 + (hour - 12) * 66
    for h in range(12, 23):
        a.add(f'<line x1="{x(h)}" y1="52" x2="{x(h)}" y2="262" stroke="{LINE}" stroke-width="1"/>'); a.text(f"{h}:00", x(h), 42, 12, DIM, 400, "middle")
    a.add(f'<line x1="{x(16)}" y1="48" x2="{x(16)}" y2="266" stroke="{TEXT}" stroke-width="2"/>')
    a.icon("work", x(16) - 9, 272, 18, TEXT); a.text(t["start"], x(16), 308, 13, TEXT, 600, "middle")
    def bar(y, h0, h1, color, label, icon):
        a.add(f'<rect x="{x(h0) + 2}" y="{y}" width="{x(h1) - x(h0) - 4}" height="34" rx="7" fill="{color}" fill-opacity=".26" stroke="{color}"/>')
        a.icon(icon, x(h0) + 10, y + 9, 16, color); a.text(label, x(h0) + 32, y + 22, 12.5, TEXT, 600)
    a.text(t["without"], 24, 94, 15, TEXT, 700); a.text(t["hours"][0], 24, 116, 13, RED, 600)
    bar(78, 16, 18.5, GREEN, t["working"], "gauge"); bar(78, 18.5, 21, RED, t["waiting"], "wait")
    a.icon("reset", x(21) - 9, 118, 18); a.text(t["reset"], x(21) + 14, 132, 12.5, BLUE, 600)
    a.text(t["with"], 24, 194, 15, TEXT, 700); a.text(t["hours"][1], 24, 216, 13, GREEN, 600)
    a.icon("send", x(12) - 9, 218, 18); a.text(t["sent"], x(12) + 14, 232, 12.5, BLUE, 600)
    a.add(f'<line x1="{x(12)}" y1="195" x2="{x(16)}" y2="195" stroke="{BLUE}" stroke-width="2" stroke-dasharray="3 5"/>')
    bar(178, 16, 17, GREEN, "", "gauge"); bar(178, 17, 19.5, GREEN, t["again"], "gauge"); bar(178, 19.5, 22, RED, t["waiting"], "wait")
    a.icon("reset", x(17) - 9, 218, 18); a.text(t["reset"], x(17) + 14, 232, 12.5, BLUE, 600)
    return a


def two(t):
    a = Art(880, 356, t["two"])
    a.box(24, 24, 246, 308, "none", LINE, True); a.icon("laptop", 42, 38); a.text(t["work"], 72, 55, 15, DIM, 600)
    a.box(396, 24, 460, 308, "none", LINE, True); a.icon("server", 414, 38); a.text(t["always"], 444, 55, 15, DIM, 600)
    a.box(44, 104, 206, 156); a.logo("AppIcon_128.png", 121, 118, 52)
    a.text("QuotaWindow", 147, 196, 17, TEXT, 700, "middle"); a.text(t["panel"], 147, 222, 13, DIM, 400, "middle"); a.text(t["panel2"], 147, 242, 13, DIM, 400, "middle")
    a.box(416, 104, 168, 156); a.icon("clock", 480, 122, 40); a.text(t["schedule"], 500, 196, 16, TEXT, 700, "middle"); a.text("prewarm", 500, 220, 13, DIM, 400, "middle")
    a.arrow([(254, 150), (412, 150)]); a.number(1, 333, 150); a.text(t["s1"], 333, 130, 13, BLUE, 600, "middle")
    a.arrow([(412, 222), (254, 222)], GREEN); a.number(4, 333, 222); a.text(t["s4"], 333, 251, 13, GREEN, 600, "middle")
    a.icon("lock", 322, 278, 16, DIM); a.text("SSH", 342, 291, 12.5, DIM)
    for i, (name, logo, _) in enumerate(TOOLS):
        y = 84 + i * 72
        a.box(666, y, 172, 56); a.logo(logo, 678, y + 15); a.text(name, 714, y + 33, 14.5, TEXT, 600)
        a.arrow([(584, 184), (626, 184), (626, y + 28), (662, y + 28)], ORANGE)
    a.number(2, 606, 184); a.text(t["s2"], 626, 72, 13, ORANGE, 600, "middle")
    a.number(3, 680, 310); a.text(t["s3"], 698, 315, 13, TEXT, 600)
    return a


WORDS = {
    "en": dict(how="QuotaWindow asks three command line tools on your Mac; each uses its own sign-in to reach its provider", mac="Your Mac", providers="Providers",
               nocred="Holds no credentials", nonet="Opens no connection", own="Your own sign-in", ask="Quota query", answer=["Share used,", "reset time"],
               prewarm="Without prewarm a window started at 16:00 resets at 21:00; with a message sent at 12:00 it resets at 17:00", without="Without prewarm", hours=["2.5 h of work", "3.5 h of work"],
               start="Work starts", working="In use", waiting="Used up", reset="Reset", sent="Message sent, window starts", again="In use", **{"with": "With prewarm"},
               two="The work Mac sets times over SSH; the always-on Mac sends the messages", work="Work Mac", always="Always-on Mac", panel="Quota and", panel2="schedule settings",
               schedule="Schedule", s1="Set the time", s2="Send at the set time", s3="The quota window starts", s4="Report the result"),
    "zh-TW": dict(how="QuotaWindow 向這台 Mac 上的三種命令列工具查詢額度，各工具以使用者自己的登入連線至服務商", mac="使用者的 Mac", providers="服務商",
                  nocred="不保存登入憑證", nonet="不直接連線網路", own="使用者自行登入", ask="查詢額度", answer=["已用比例", "重置時間"],
                  prewarm="未預熱時，16:00 起算的額度於 21:00 重置；12:00 預熱後，於 17:00 重置", without="未預熱", hours=["可工作 2.5 小時", "可工作 3.5 小時"],
                  start="開始工作", working="使用中", waiting="額度用盡", reset="重置", sent="送出訊息，開始計時", again="使用中", **{"with": "預熱"},
                  two="工作用的 Mac 經 SSH 設定時間，常開的 Mac 依排程送出訊息", work="工作用的 Mac", always="常開的 Mac", panel="顯示額度", panel2="設定排程",
                  schedule="預熱排程", s1="設定時間", s2="依時送出訊息", s3="額度開始計時", s4="回報結果"),
}

if __name__ == "__main__":
    out = DOCS / "images"
    for lang, t in WORDS.items():
        for name, draw in (("how-it-works", how), ("prewarm", prewarm), ("two-macs", two)):
            draw(t).save(out / f"{name}.{lang}.svg")
    (DOCS / "icons").mkdir(exist_ok=True)
    for name in ("shield", "gauge", "laptop", "send", "signin", "chart", "terminal", "clock", "server", "reset", "key", "lock", "battery", "moon", "file"):
        (DOCS / "icons" / f"{name}.svg").write_text(
            f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="24" height="24" fill="none" stroke="#5b8def" stroke-width="2" '
            f'stroke-linecap="round" stroke-linejoin="round">{ICONS[name]}</svg>\n')
