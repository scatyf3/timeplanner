"""Cross-machine ActivityWatch via derived daily snapshots (a lightweight alternative to aw-sync).

Each machine exports its day's local AW observation to a JSON snapshot in a shared folder
(Syncthing / WebDAV / anything that mirrors a directory); the collector reads every machine's
snapshots and merges them with its own live AW into one Observed. Conflict-free by construction:
snapshots are named `<host>-<date>.json`, each host owns its files, and merging is just addition.

The shared folder is `config.aw_sync_dir` (env `TIMEPLANNER_AW_SYNC_DIR`); unset = single-machine,
everything below no-ops and the observed line is just the local aw-server as before.

Snapshot schema (v1):
  {"host": str, "date": "YYYY-MM-DD", "active_minutes": float,
   "focus_blocks": [["<iso start>", "<iso end>"], ...],
   "top_apps": [["app", minutes], ...], "exported_at": "<iso>",
   "spans": [["<iso start>", "<iso end>", "work|fun|other"], ...]   # optional, see core/aw_spans.py (下一站 app)
   # optional (older snapshots lack them): timed spans for the 「真过的」 lane
   "active_spans": [["<iso start>", "<iso end>"], ...],
   "app_spans": [["<iso start>", "<iso end>", "app", "title"], ...]}

Machines without timeplanner (e.g. a macOS laptop) can produce the same schema with the
standalone `scripts/aw_export.py`.
"""

from __future__ import annotations

import datetime as dt
import json
import re
import socket
from collections import defaultdict

from ..config import config
from . import activitywatch
from .activitywatch import FocusBlock, Observed

SCHEMA = 1

# Win↔Mac app-name mapping. Dropping `.exe` + case-folding (activitywatch.app_key) already
# merges most pairs (Code.exe↔Code, vivaldi.exe↔Vivaldi, Discord.exe↔Discord). This table
# covers the ones whose names differ beyond that; keys are app_key form, value is the display.
_APP_ALIAS = {
    "wechat": "微信", "weixin": "微信", "微信": "微信",
    "chrome": "Chrome", "google chrome": "Chrome",
    "msedge": "Edge", "microsoft edge": "Edge",
    "windowsterminal": "Terminal", "terminal": "Terminal",
    "code - insiders": "Code",
}


def _canonical_app(name: str) -> tuple[str, str]:
    """(merge key, display name) for an app, unifying Win/Mac variants."""
    key = activitywatch.app_key(name)          # strip .exe + lower
    if key in _APP_ALIAS:
        disp = _APP_ALIAS[key]
        return activitywatch.app_key(disp), disp
    s = name.strip()
    if s.lower().endswith(".exe"):
        s = s[:-4]
    return key, s


def _nicer(cur: str | None, new: str) -> str:
    """Pick the better display among variants sharing a key: prefer one with caps/non-ascii over all-lowercase."""
    if cur is None:
        return new
    cased = lambda x: any(c.isupper() for c in x) or any(ord(c) > 127 for c in x)  # noqa: E731
    return new if (cased(new) and not cased(cur)) else cur


def slug(host: str) -> str:
    """Filename-safe host token. Keeps `<host>-<date>.json` parseable and path-injection free."""
    return re.sub(r"[^A-Za-z0-9_.]+", "-", host).strip("-.") or "unknown"


def local_host() -> str:
    """This machine's stable snapshot identity.

    Prefers TIMEPLANNER_AW_HOST_NAME: socket.gethostname() is DHCP-derived on some networks and
    changes with the IP, which would strand a stale snapshot under the old name — merged_observe
    would then add it on top of this host's live AW data.
    """
    return slug(config.aw_host_name or socket.gethostname())


def _snap_path(host: str, date: dt.date):
    return config.aw_sync_dir / f"{slug(host)}-{date:%Y-%m-%d}.json"


def export_day(date: dt.date | None = None) -> "object | None":
    """Write this machine's local AW observation for `date` as a snapshot. No-op (None) when the
    sync dir isn't configured or AW has no data for the day."""
    date = date or dt.date.today()
    if not config.aw_sync_dir:
        return None
    obs = activitywatch.observe(date)
    if not obs.available:
        return None
    from . import aw_spans                                # imports this module, so not at the top
    snap = {
        "schema": SCHEMA,
        "host": local_host(),
        "date": f"{date:%Y-%m-%d}",
        "active_minutes": round(obs.active_minutes, 3),
        "focus_blocks": [[b.start.isoformat(), b.end.isoformat()] for b in obs.focus_blocks],
        "top_apps": [[a, round(m, 3)] for a, m in obs.top_apps],
        "spans": [[s.isoformat(), e.isoformat(), c] for s, e, c in aw_spans.local_spans(date)],
        "exported_at": dt.datetime.now().astimezone().isoformat(),
    }
    act = activitywatch.day_activity(date)
    if act:
        active, apps = act
        snap["active_spans"] = [[a.isoformat(), b.isoformat()] for a, b in _coarse(active)]
        snap["app_spans"] = [[a.isoformat(), b.isoformat(), app, title]
                             for a, b, app, title in _coarse_apps(apps)]
    config.aw_sync_dir.mkdir(parents=True, exist_ok=True)
    p = _snap_path(local_host(), date)
    tmp = p.with_suffix(".json.tmp")
    tmp.write_text(json.dumps(snap, ensure_ascii=False, indent=2), encoding="utf-8")
    tmp.replace(p)                                        # atomic; Syncthing then mirrors it
    return p


def _coarse(spans, gap_s: int = 60, min_s: int = 30):
    """Join spans less than gap_s apart and drop crumbs shorter than min_s (keeps snapshots small)."""
    out: list[list] = []
    for a, b in sorted(spans):
        if out and (a - out[-1][1]).total_seconds() <= gap_s:
            out[-1][1] = max(out[-1][1], b)
        else:
            out.append([a, b])
    return [(a, b) for a, b in out if (b - a).total_seconds() >= min_s]


def _coarse_apps(spans, gap_s: int = 60, min_s: int = 30):
    """Same as _coarse, per (app, title): consecutive spans of the same window merge into one."""
    out: list[list] = []
    for a, b, app, title in sorted(spans):
        title = (title or "")[:80]
        if out and out[-1][2:] == [app, title] and (a - out[-1][1]).total_seconds() <= gap_s:
            out[-1][1] = max(out[-1][1], b)
        else:
            out.append([a, b, app, title])
    return [tuple(x) for x in out if (x[1] - x[0]).total_seconds() >= min_s]


def merged_activity(date: dt.date | None = None):
    """Local live AW timed spans + every other host's snapshot spans: (active_spans, app_spans).

    Hosts whose snapshot predates the span fields simply contribute nothing here.
    """
    date = date or dt.date.today()
    local = activitywatch.day_activity(date)
    active, apps = (list(local[0]), list(local[1])) if local else ([], [])
    host = local_host()
    for snap in load_snapshots(date):
        if slug(str(snap.get("host", "?"))) == host:
            continue
        try:
            active += [(dt.datetime.fromisoformat(a), dt.datetime.fromisoformat(b))
                       for a, b in snap.get("active_spans", [])]
            apps += [(dt.datetime.fromisoformat(a), dt.datetime.fromisoformat(b), app, title)
                     for a, b, app, title in snap.get("app_spans", [])]
        except (ValueError, TypeError):
            continue
    return active, apps


def load_snapshots(date: dt.date) -> list[dict]:
    """Every host's snapshot for `date` found in the shared folder (empty if none / not configured)."""
    if not config.aw_sync_dir or not config.aw_sync_dir.is_dir():
        return []
    out: list[dict] = []
    for p in config.aw_sync_dir.glob(f"*-{date:%Y-%m-%d}.json"):
        try:
            out.append(json.loads(p.read_text(encoding="utf-8")))
        except (json.JSONDecodeError, OSError):
            continue
    return out


def merged_observe(date: dt.date | None = None) -> Observed:
    """Local live AW for `date` merged with every *other* host's snapshot into one Observed.

    Local data comes from the live aw-server (always fresh); other hosts come from snapshots.
    A host's own snapshot is skipped here so live data isn't double-counted.
    """
    date = date or dt.date.today()
    local = activitywatch.observe(date)
    host = local_host()

    blocks: list[FocusBlock] = list(local.focus_blocks)
    active = local.active_minutes if local.available else 0.0
    app_min: dict[str, float] = defaultdict(float)   # canonical key -> minutes
    app_disp: dict[str, str] = {}                    # canonical key -> display name
    hosts: list[str] = [host] if local.available else []

    def _add_app(name: str, mins: float) -> None:
        key, disp = _canonical_app(name)             # merge Win/Mac variants of the same app
        app_min[key] += mins
        app_disp[key] = _nicer(app_disp.get(key), disp)

    for a, m in local.top_apps:
        _add_app(a, m)

    for snap in load_snapshots(date):
        snap_host = slug(str(snap.get("host", "?")))
        if snap_host == host:                            # local host already covered by live data
            continue
        hosts.append(snap_host)
        active += float(snap.get("active_minutes", 0))
        for s, e in snap.get("focus_blocks", []):
            try:
                blocks.append(FocusBlock(dt.datetime.fromisoformat(s), dt.datetime.fromisoformat(e)))
            except ValueError:
                continue
        for a, m in snap.get("top_apps", []):
            _add_app(a, float(m))

    blocks.sort(key=lambda b: b.start)
    # Win/Mac variants merged by canonical key; ignored apps dropped
    top_apps = sorted(((app_disp[k], m) for k, m in app_min.items() if not activitywatch.ignored_app(k)),
                      key=lambda x: -x[1])[:8]
    note = ""
    if len(hosts) > 1:
        note = f"（合并 {len(hosts)} 台：{', '.join(hosts)}）"
    elif not local.available and not hosts:
        note = local.note                                # AW down and no snapshots → surface the reason
    return Observed(date=date, active_minutes=active, focus_blocks=blocks,
                    top_apps=top_apps, available=bool(hosts) or local.available, note=note)


def summary(date: dt.date | None = None) -> str:
    """Observed summary over the merged multi-host view (drop-in for activitywatch.summary)."""
    return activitywatch.format_observed(merged_observe(date or dt.date.today()))
