"""「打算的」那条线：工作日 / 周六 / 周日模板 + 日历里的会和课盖在上面。

计划只管大块（什么时候锻炼、工作、玩），不再每天让 agent 排。模板放在
templates/day-templates.json，改时间只改那个文件。会议和课从 reference 日历
（config.gcal_ref_ids）读，盖住模板里和它重叠的部分；读不到日历就只显示模板。

只用于显示，不往任何日历写。
"""

from __future__ import annotations

import datetime as dt
import json
from dataclasses import dataclass

from ..config import REPO_ROOT, config
from .gcal import BUCKETS

TEMPLATE_PATH = REPO_ROOT / "templates" / "day-templates.json"


@dataclass
class Block:
    start: dt.datetime
    end: dt.datetime
    bucket: str            # "" = from a calendar (meeting / class)
    label: str
    color: str = ""        # calendar event's own color, when bucket is ""


def _at(date: dt.date, hhmm: str) -> dt.datetime:
    """'HH:MM' on `date` as a local-aware datetime; HH ≥ 24 rolls into the next day (24:30 = 0:30)."""
    h, m = (int(x) for x in hhmm.split(":"))
    base = dt.datetime.combine(date, dt.time.min) + dt.timedelta(hours=h, minutes=m)
    return base.astimezone()


def _kind(date: dt.date) -> str:
    wd = date.weekday()
    return "saturday" if wd == 5 else "sunday" if wd == 6 else "weekday"


def load_templates() -> dict[str, list]:
    return json.loads(TEMPLATE_PATH.read_text(encoding="utf-8"))


def template_blocks(date: dt.date) -> list[Block]:
    """The bare template for `date` (no calendar overlay)."""
    rows = load_templates().get(_kind(date), [])
    out = []
    for start, end, bucket, label in rows:
        if bucket not in BUCKETS:
            raise ValueError(f"{TEMPLATE_PATH.name}: 未知 bucket {bucket!r}（只能是 {sorted(BUCKETS)}）")
        out.append(Block(_at(date, start), _at(date, end), bucket, label))
    return out


def _cut(blocks: list[Block], s: dt.datetime, e: dt.datetime) -> list[Block]:
    """Remove [s, e) from every block, splitting a block that straddles it."""
    out = []
    for b in blocks:
        if b.end <= s or b.start >= e:
            out.append(b)
            continue
        if b.start < s:
            out.append(Block(b.start, s, b.bucket, b.label, b.color))
        if b.end > e:
            out.append(Block(e, b.end, b.bucket, b.label, b.color))
    return out


def _calendar_events(date: dt.date) -> list:
    """Meetings / classes from the reference calendars. Never fatal: no config or no network → []."""
    if not config.gcal_ref_ids:
        return []
    try:
        from . import gcal
        return [e for e in gcal.list_ref_events(date) if not e.all_day]
    except Exception:  # noqa: BLE001 — the template alone is still a usable plan
        return []


def plan_for(date: dt.date, calendar: list | None = None) -> list[Block]:
    """Template for `date` with meetings / classes stamped over it, sorted by start.

    `calendar` lets callers (and tests) pass events in; None = read the reference calendars.
    """
    blocks = template_blocks(date)
    events = _calendar_events(date) if calendar is None else calendar
    for ev in events:
        s, e = ev.start.astimezone(), ev.end.astimezone()
        blocks = _cut(blocks, s, e)
        blocks.append(Block(s, e, "", ev.summary, ev.color_hex() or ""))
    return sorted(blocks, key=lambda b: b.start)
