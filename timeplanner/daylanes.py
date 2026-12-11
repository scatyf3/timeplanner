"""Today's two lanes, 打算的 and 真过的, for the menu bar panel: the same merge the 今天 tab does in web/index.html.

打算的 = the day's template with the calendar's meetings laid over it.
真过的 = Time record + the app's own unsaved log + what's being recorded now; gaps of 10+ min are filled
from ActivityWatch (pc=True, drawn hatched). Nothing here writes anywhere.
Minutes count from 0:00 of the logical day, which starts at 4 am (playing until 1 am belongs to the day before).
Qt-free so it can be tested.
"""

from __future__ import annotations

import datetime as dt
from dataclasses import dataclass, replace

from . import app
from .core import app_state, running

LABEL = {"work": "工作", "life": "杂务", "health": "健康", "fun": "玩"}
PC_LABEL = {"work": "电脑：工作", "fun": "电脑：玩"}


@dataclass
class Block:
    s: int
    e: int
    c: str              # work / life / health / fun / other
    t: str = ""
    meet: bool = False
    run: bool = False   # being recorded right now
    pc: bool = False    # filled in from ActivityWatch
    play: int = 0       # minutes of fun on the computer inside a work block

    @property
    def name(self) -> str:
        return self.t or LABEL.get(self.c, "")


@dataclass
class Day:
    day: dt.date
    now: int
    plan: list[Block]
    actual: list[Block]
    note: str = ""

    def current(self) -> Block | None:
        return next((b for b in self.plan if b.s <= self.now < b.e), None)

    def next(self) -> Block | None:
        return next((b for b in self.plan if b.s > self.now), None)

    def worked(self) -> int:
        return sum(b.e - b.s for b in self.actual if b.c == "work")


def logical_day(now: dt.datetime) -> dt.date:
    return (now - dt.timedelta(hours=app.DAY_STARTS.hour)).date()


def _cut(xs: list[Block], s: int, e: int, keep: int) -> list[Block]:
    """xs with [s, e) taken out; pieces shorter than `keep` minutes are dropped."""
    out = []
    for x in xs:
        if e <= x.s or s >= x.e:
            out.append(x)
        else:
            out += [y for y in (replace(x, e=s), replace(x, s=e)) if y.e - y.s >= keep]
    return out


def plan_lane(tpl: list[dict], meets: list[Block]) -> list[Block]:
    p = [Block(int(x["s"]), int(x["e"]), x["c"], x.get("t") or "") for x in tpl]
    for m in meets:
        p = _cut(p, m.s, m.e, 5) + [replace(m, c="work", meet=True)]
    return sorted(p, key=lambda b: b.s)


def actual_lane(rec: list[Block], log: list[dict], run: Block | None, pc: list[Block]) -> list[Block]:
    def overlap(a, b) -> int:
        return min(a.e, b.e) - max(a.s, b.s)

    mine = [Block(int(x["s"]), int(x["e"]), x.get("c", "other"), x.get("t") or "") for x in log
            if x.get("e", 0) - x.get("s", 0) >= 5 and not x.get("p")]
    mine = [x for x in mine if not any(overlap(x, y) > (x.e - x.s) / 2 for y in rec)]
    out = rec + mine + ([run] if run else [])
    for x in out:
        if x.c == "work":
            x.play = sum(max(0, overlap(x, y)) for y in pc if y.c == "fun")
    for y in pc:                              # gaps nobody recorded: what the computer saw
        q = [y]
        for x in out:
            q = _cut(q, x.s, x.e, 1)
        out += [replace(z, pc=True, t=PC_LABEL.get(z.c, "电脑：其他")) for z in q if z.e - z.s >= 10]
    return sorted(out, key=lambda b: b.s)


def load(now: dt.datetime | None = None) -> Day:
    """Read everything for today. Slow on a cold cache (Google + ActivityWatch): call it off the UI thread."""
    now = (now or dt.datetime.now()).astimezone()
    day = logical_day(now)
    d0 = dt.datetime.combine(day, dt.time(0)).astimezone()

    def mins(t) -> int:
        return round(((t if isinstance(t, dt.datetime) else dt.datetime.fromisoformat(t)) - d0).total_seconds() / 60)

    def blocks(xs) -> list[Block]:
        return [Block(mins(x["s"]), mins(x["e"]), x.get("c", "work"), x.get("t", "")) for x in xs]

    notes = []
    try:
        cal = app.calendar_day(day)
    except Exception as e:  # noqa: BLE001 — the panel must open whatever the data sources do
        cal = {"meets": [], "rec": []}
        notes.append(f"读日历出错：{e}")
    if cal.get("note"):
        notes.append(cal["note"])
    try:
        pc = blocks(app.computer_day(day))
    except Exception:  # noqa: BLE001 — no ActivityWatch: just no hatched blocks
        pc = []
    try:
        tpl = app.template_day(day)["tpl"]
    except Exception as e:  # noqa: BLE001
        tpl = []
        notes.append(f"读 day-templates.json 出错：{e}")
    try:
        log = app_state.load().get("state", {}).get("log", {}).get(day.isoformat(), [])
    except Exception:  # noqa: BLE001
        log = []

    n = mins(now)
    run = None
    r = running.current()
    if r:
        s = max(mins(r.start), 0)
        run = Block(s, max(n, s + 1), "work" if r.bucket in ("main", "side") else r.bucket, r.summary, run=True)
    return Day(day, n, plan_lane(tpl, blocks(cal["meets"])), actual_lane(blocks(cal["rec"]), log, run, pc),
               "；".join(notes))


def hm(m: int) -> str:
    return f"{m // 60 % 24}:{m % 60:02d}"
