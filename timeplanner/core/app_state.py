"""State of the app (to-dos, weekly template, today's progress, time log), one JSON file.

Devices send only the top-level fields they changed, so a phone ticking a to-do does not
overwrite what the Mac did to the template. Same field from two devices: the later write wins.
"""

from __future__ import annotations

import json
import os
import secrets
import threading

from ..config import config

_lock = threading.Lock()


def _file():
    return config.data_dir / "app.json"


def _write(path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(path.name + ".tmp")
    tmp.write_text(text, encoding="utf-8")
    os.chmod(tmp, 0o600)
    tmp.replace(path)


def load() -> dict:
    """{"rev": int, "state": {...}}. A damaged file raises: never start over on top of real data."""
    p = _file()
    if not p.is_file():
        return {"rev": 0, "state": {}}
    return json.loads(p.read_text(encoding="utf-8"))


def patch(fields: dict) -> int:
    with _lock:
        doc = load()
        doc["state"].update(fields)
        doc["rev"] += 1
        _write(_file(), json.dumps(doc, ensure_ascii=False))
        return doc["rev"]


def token() -> str:
    """Access token for the app's server; made once and kept, so a phone bookmark keeps working."""
    p = config.data_dir / "app_token"
    if p.is_file():
        return p.read_text(encoding="utf-8").strip()
    t = secrets.token_urlsafe(24)
    _write(p, t)
    return t
