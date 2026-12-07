"""ActivityWatch → coarse work/fun spans ("what was the computer used for, when").

activitywatch.observe() gives focus blocks and per-app totals, but not *which stretch* was work
and which was play. This lays window events (clipped to not-AFK time) onto 5-minute slots, labels
each slot by its dominant category, and joins neighbours. Only the category leaves this module:
no app names or window titles end up in a span (or in a synced snapshot).
"""

from __future__ import annotations

import datetime as dt
from collections import defaultdict

import requests

from ..config import config
from . import activitywatch, aw_sync

SLOT_S = 300
MIN_ACTIVE_S = 120      # a slot counts as used only if the computer was active this long
JOIN_GAP_SLOTS = 1      # bridge one idle slot between two of the same category

# Substring match on "app title", lower-case. Fun wins: a YouTube tab is in a work browser too.
FUN = ("steam", "tarkov", "塔科夫", "l4d2", "left 4 dead", "readyornot", "ready or not", "youtube", "bilibili", "哔哩",
       "netflix", "twitch", "小红书", "微博", "reddit", "game")
WORK = ("code", "cursor", "xcode", "terminal", "iterm", "warp", "powershell", "jupyter", "obsidian", "overleaf",
        "arxiv", "github", "leetcode", "zoom", "claude", "chatgpt", "slides", "powerpoint", "keynote", "word",
        "excel", "google docs", "google sheets", "brightspace", "gradescope", "openreview", "zotero", "preview",
        "linkedin", "greenhouse", "workday", ".pdf", "wandb", "slack")

Span = tuple[dt.datetime, dt.datetime, str]


def categorize(app: str, title: str) -> str:
    text = f"{app} {title}".lower()
    if any(k in text for k in FUN):
        return "fun"
    if any(k in text for k in WORK):
        return "work"
    return "other"


def _ranges(events: list[dict]):
    for e in events:
        s = dt.datetime.fromisoformat(e["timestamp"]).timestamp()
        yield s, s + float(e.get("duration", 0)), e.get("data", {})


def build(window_events: list[dict], afk_events: list[dict]) -> list[Span]:
    """Pure part: raw AW events → merged spans."""
    active = sorted((s, e) for s, e, d in _ranges(afk_events) if d.get("status") == "not-afk")
    slots: dict[int, dict[str, float]] = defaultdict(lambda: defaultdict(float))
    i = 0
    for s, e, d in sorted(_ranges(window_events), key=lambda x: x[0]):
        if activitywatch.ignored_app(d.get("app", "")):
            continue
        cat = categorize(d.get("app", ""), d.get("title", ""))
        while i < len(active) and active[i][1] <= s:
            i += 1
        j = i
        while j < len(active) and active[j][0] < e:
            a, b = max(s, active[j][0]), min(e, active[j][1])
            while a < b:                                  # spread across slots
                n = int(a // SLOT_S)
                end = min(b, (n + 1) * SLOT_S)
                slots[n][cat] += end - a
                a = end
            j += 1

    out: list[list] = []                                  # [first slot, last slot, category]
    for n in sorted(slots):
        by = slots[n]
        if sum(by.values()) < MIN_ACTIVE_S:
            continue
        cat = max(by, key=by.get)
        if out and out[-1][2] == cat and n - out[-1][1] <= JOIN_GAP_SLOTS + 1:
            out[-1][1] = n
        else:
            out.append([n, n, cat])

    def local(x: int) -> dt.datetime:
        return dt.datetime.fromtimestamp(x * SLOT_S).astimezone()

    return [(local(a), local(b + 1), c) for a, b, c in out]


def local_spans(date: dt.date) -> list[Span]:
    """This machine's spans for one calendar day. [] when aw-server is down."""
    start, end = activitywatch._day_range(date)
    try:
        buckets = activitywatch._buckets()
        _, win = activitywatch._pick_bucket(buckets, "currentwindow", start, end)
        _, afk = activitywatch._pick_bucket(buckets, "afkstatus", start, end)
    except requests.RequestException:
        return []
    return build(win, afk)


def all_spans(date: dt.date) -> list[Span]:
    """Local live spans plus the ones other machines put in their snapshots."""
    out = local_spans(date)
    if config.aw_sync_dir:
        me = aw_sync.local_host()
        for snap in aw_sync.load_snapshots(date):
            if aw_sync.slug(str(snap.get("host", "?"))) == me:
                continue
            for row in snap.get("spans", []):             # absent in snapshots from older exporters
                try:
                    out.append((dt.datetime.fromisoformat(row[0]), dt.datetime.fromisoformat(row[1]), str(row[2])))
                except (ValueError, IndexError, TypeError):
                    continue
    return sorted(out)
