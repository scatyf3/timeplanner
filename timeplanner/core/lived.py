"""「真过的」那条线：只在显示时合并，不改任何原始数据。

GCal（Time record / Actual）和 ActivityWatch 仍然各存各的，永不混写（principles.md）。
这里按分钟合成一条显示用的线：

    手表或手动记过          → 以记录为准
    没记，但电脑在用        → 用 ActivityWatch 补，按前台应用分工作或玩
    没记，电脑也没用        → 留空（灰），不要求回忆
    记的是工作，游戏前台 ≥20 分钟 → 仍显示工作，带一个小点

记录先粗化：短于 5 分钟的不单独算，同类相邻（间隔 ≤5 分钟）并成一条。
"""

from __future__ import annotations

import datetime as dt
from dataclasses import dataclass

from . import classify, weekly

MIN_RECORD_MIN = 5          # records shorter than this don't count on their own
JOIN_GAP_MIN = 5            # same-bucket records this close merge into one
GAME_DOT_MIN = 20           # fun-app minutes inside a work record before it gets a dot
_HORIZON_MIN = 27 * 60      # the day runs to 03:00 next morning (late play / 0:30 bedtime)


@dataclass
class Rec:
    start: dt.datetime
    end: dt.datetime
    bucket: str             # weekly.bucket_of form: work / life / health / fun / other
    label: str


@dataclass
class Seg:
    start: dt.datetime
    end: dt.datetime
    bucket: str             # work / life / health / fun / other
    label: str
    source: str             # "record" | "aw"
    dot: bool = False       # recorded as work, but a game was in front ≥ GAME_DOT_MIN


def coarsen(records: list[Rec]) -> list[Rec]:
    """Merge same-bucket neighbours (gap ≤ JOIN_GAP_MIN), then drop what is still under MIN_RECORD_MIN."""
    out: list[Rec] = []
    for r in sorted(records, key=lambda r: r.start):
        if out and out[-1].bucket == r.bucket and (r.start - out[-1].end) <= dt.timedelta(minutes=JOIN_GAP_MIN):
            prev = out[-1]
            prev.end = max(prev.end, r.end)
            if r.label and r.label not in prev.label.split(" / "):
                prev.label = f"{prev.label} / {r.label}" if prev.label else r.label
        else:
            out.append(Rec(r.start, r.end, r.bucket, r.label))
    return [r for r in out if (r.end - r.start) >= dt.timedelta(minutes=MIN_RECORD_MIN)]


def merge(date: dt.date, records: list[Rec], active: list, apps: list) -> list[Seg]:
    """Pure merge (no I/O): records + AW timed spans → display segments for `date`.

    `active` = [(start, end)] not-afk spans; `apps` = [(start, end, app, title)] foreground windows.
    All datetimes are compared as local-aware.
    """
    day0 = dt.datetime.combine(date, dt.time.min).astimezone()
    n = _HORIZON_MIN

    def idx(t: dt.datetime) -> int:
        return max(0, min(n, int((t.astimezone() - day0).total_seconds() // 60)))

    def paint(arr, s, e, val):
        for m in range(idx(s), idx(e)):
            arr[m] = val

    recs = coarsen(records)
    rec_at: list[int] = [-1] * n
    for i, r in enumerate(recs):
        paint(rec_at, r.start, r.end, i)
    is_active = [False] * n
    for s, e in active:
        paint(is_active, s, e, True)
    app_at: list[str | None] = [None] * n
    for s, e, app, title in sorted(apps, key=lambda x: x[0]):
        paint(app_at, s, e, classify.app_bucket(app, title))

    # dot: a work record with a game in front for ≥ GAME_DOT_MIN minutes (afk or not — a gamepad isn't "input")
    dots = set()
    for i, r in enumerate(recs):
        if r.bucket == "work" and sum(1 for m in range(idx(r.start), idx(r.end)) if app_at[m] == "fun") >= GAME_DOT_MIN:
            dots.add(i)

    def key(m: int):
        if rec_at[m] >= 0:
            return ("record", rec_at[m])
        if is_active[m] and app_at[m]:
            return ("aw", "work" if app_at[m] == "main" else app_at[m])
        return None

    segs: list[Seg] = []
    m = 0
    while m < n:
        k = key(m)
        j = m + 1
        while j < n and key(j) == k:
            j += 1
        if k is not None:
            start, end = day0 + dt.timedelta(minutes=m), day0 + dt.timedelta(minutes=j)
            if k[0] == "record":
                r = recs[k[1]]
                segs.append(Seg(start, end, r.bucket, r.label, "record", k[1] in dots))
            else:
                segs.append(Seg(start, end, k[1], "电脑·玩" if k[1] == "fun" else "电脑·工作", "aw"))
        m = j
    return segs


def lived_for(date: dt.date) -> list[Seg]:
    """Read records (Actual / Time record) and AW (local + synced snapshots) and merge them for display."""
    from . import aw_sync, backend
    records = [Rec(e.start, e.end, weekly.bucket_of(e), e.summary.strip())
               for e in backend.list_events(date, "actual") if not e.all_day]
    try:
        active, apps = aw_sync.merged_activity(date)
    except Exception:  # noqa: BLE001 — AW trouble just means no fill, records still show
        active, apps = [], []
    return merge(date, records, active, apps)
