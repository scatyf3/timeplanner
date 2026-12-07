"""Centralized config. All paths/keys read from .env, with sensible defaults."""

from __future__ import annotations

import os
from dataclasses import dataclass, field
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent

try:
    from dotenv import load_dotenv

    load_dotenv(REPO_ROOT / ".env")  # anchor to the repo's .env so it's found from any directory
except ImportError:  # dotenv is a soft dependency; runs without it (just won't auto-read .env)
    pass


def _get(key: str, default: str = "") -> str:
    return os.environ.get(key, default)


def _repo_path(s: str) -> Path:
    """Relative paths anchor to the repo root, absolute paths as-is. For credentials etc., so it doesn't break when run from another directory."""
    p = Path(s).expanduser()
    return p if p.is_absolute() else REPO_ROOT / p


@dataclass
class Config:
    vault: Path = field(default_factory=lambda: Path(_get("TIMEPLANNER_VAULT")).expanduser())
    daily_glob: str = field(default_factory=lambda: _get(
        "TIMEPLANNER_DAILY_GLOB", "0. PeriodicNotes/{year}/Daily/{month}"))
    # weekly-note folder. {year} is the ISO year (isocalendar().year), not the calendar year —
    # a late-Dec day can fall in W01 of the next ISO year. No {month} segment (unlike daily_glob).
    weekly_glob: str = field(default_factory=lambda: _get(
        "TIMEPLANNER_WEEKLY_GLOB", "0. PeriodicNotes/{year}/Weekly"))

    aw_host: str = field(default_factory=lambda: _get("AW_HOST", "http://localhost:5600"))
    # cross-machine AW: a Syncthing-shared folder of per-host daily observation snapshots
    # (<host>-<date>.json). Empty = single-machine, feature off. See core/aw_sync.py.
    aw_sync_dir: Path | None = field(default_factory=lambda: (
        Path(_get("TIMEPLANNER_AW_SYNC_DIR")).expanduser() if _get("TIMEPLANNER_AW_SYNC_DIR") else None))
    # Stable identity for this machine's snapshots. socket.gethostname() is DHCP-derived on some
    # networks (e.g. `10-20-89-245.dynapool…`), so it changes with the IP — which would write a
    # second snapshot per day per name and make the merge double-count. Set this on every synced
    # machine, and pass the same value to scripts/aw_export.py --host.
    aw_host_name: str = field(default_factory=lambda: _get("TIMEPLANNER_AW_HOST_NAME"))
    # app names to drop from the AW breakdown (noise like the macOS lock screen). Comma-separated,
    # case-insensitive. Applied on the timeplanner side, so snapshots stay faithful.
    aw_ignore_apps: set = field(default_factory=lambda: {
        s.strip().lower() for s in _get("TIMEPLANNER_AW_IGNORE_APPS", "loginwindow").split(",") if s.strip()})
    # extra game apps counted as 玩 in the 「真过的」 lane (classify.FUN_APPS has the defaults).
    fun_apps: set = field(default_factory=lambda: {
        s.strip().lower() for s in _get("TIMEPLANNER_FUN_APPS").split(",") if s.strip()})

    lat: float = field(default_factory=lambda: float(_get("TIMEPLANNER_LAT", "40.7291")))
    lon: float = field(default_factory=lambda: float(_get("TIMEPLANNER_LON", "-73.9965")))
    timezone: str = field(default_factory=lambda: _get("TIMEPLANNER_TIMEZONE", "America/New_York"))

    gcal_credentials: str = field(
        default_factory=lambda: str(_repo_path(_get("GCAL_CREDENTIALS", "credentials.json"))))
    gcal_token: str = field(
        default_factory=lambda: str(_repo_path(_get("GCAL_TOKEN", "token.json"))))
    gcal_plan_id: str = field(default_factory=lambda: _get("GCAL_PLAN_ID"))
    gcal_actual_id: str = field(default_factory=lambda: _get("GCAL_ACTUAL_ID"))
    # subscribed (read-only reference) calendars in the same account: comma-separated
    # calendar IDs. Their events are surfaced as external fixed constraints (🔒), never
    # written to. Discover IDs with `timeplanner calendars`.
    gcal_ref_ids: list[str] = field(default_factory=lambda: [
        s.strip() for s in _get("TIMEPLANNER_GCAL_REFS", "").split(",") if s.strip()])

    # storage backend: local (local data/*.json) | gcal (real calendar)
    backend: str = field(default_factory=lambda: _get("TIMEPLANNER_BACKEND", "local"))

    tg_bot_token: str = field(default_factory=lambda: _get("TG_BOT_TOKEN"))
    tg_chat_id: str = field(default_factory=lambda: _get("TG_CHAT_ID"))

    # Cubox read API (key from https://<domain>/my/settings/extensions)
    cubox_key: str = field(default_factory=lambda: _get("TIMEPLANNER_CUBOX_KEY"))
    cubox_domain: str = field(default_factory=lambda: _get("TIMEPLANNER_CUBOX_DOMAIN", "cubox.cc"))
    # folders synced locally as agent search/reflect material (comma-separated names)
    cubox_folders: list[str] = field(default_factory=lambda: [
        s.strip() for s in _get("TIMEPLANNER_CUBOX_FOLDERS", "科学学习,科学工作,health,心理").split(",")
        if s.strip()])

    # rest & recovery (core/recovery.py). rest_weekday: the weekly full day off
    # (mon..sun / 周一..周日 / 0..6 Mon=0; empty = off). Event keywords are matched
    # case-insensitively against calendar/timeline event summaries and 📅 deadlines.
    rest_weekday: str = field(default_factory=lambda: _get("TIMEPLANNER_REST_WEEKDAY", "sat"))
    big_event_keywords: list[str] = field(default_factory=lambda: [
        s.strip().lower() for s in _get(
            "TIMEPLANNER_BIG_EVENT_KEYWORDS",
            "onsite,终面,final round,deadline,ddl,投稿,submission,答辩,defense,大面").split(",")
        if s.strip()])
    minor_event_keywords: list[str] = field(default_factory=lambda: [
        s.strip().lower() for s in _get(
            "TIMEPLANNER_MINOR_EVENT_KEYWORDS",
            "面试,interview,phone screen,oa,coding test").split(",")
        if s.strip()])

    # softbar auto-stop: end the running segment when the computer sleeps or sits idle this long.
    # Only for buckets done at the computer — life/health keep running while you're away.
    autostop_idle_min: float = field(default_factory=lambda: float(_get("TIMEPLANNER_AUTOSTOP_IDLE_MIN", "20")))
    autostop_buckets: set = field(default_factory=lambda: {
        s.strip().lower() for s in _get("TIMEPLANNER_AUTOSTOP_BUCKETS", "main,side,fun").split(",") if s.strip()})

    # principles library
    principles_path: Path = field(default_factory=lambda: REPO_ROOT / "principles.md")

    # planner memory cache directory (inside repo, gitignored, never touches the vault)
    cache_dir: Path = field(default_factory=lambda: REPO_ROOT / ".cache")
    # local timeline data (Plan/Actual, gitignored, your real schedule)
    data_dir: Path = field(default_factory=lambda: REPO_ROOT / "data")

    def vault_ok(self) -> bool:
        return self.vault.is_dir()


config = Config()
