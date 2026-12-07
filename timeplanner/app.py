"""`timeplanner app`: the day app (现在 / 今天 / 清单) as a window on the Mac and a page on the phone.

A small stdlib HTTP server serves web/index.html plus a JSON API over the existing core modules:
calendar and Time record via core.gcal / core.backend, ActivityWatch via core.aw_spans, task
breakdown via the Claude Agent SDK. Every request needs the token (data/app_token): it arrives once
in the URL as ?k=…, then lives in a cookie. The server listens on this machine only unless --lan.
"""

from __future__ import annotations

import asyncio
import datetime as dt
import hmac
import ipaddress
import http.client
import json
import re
import socket
import threading
import time
from http.cookies import CookieError, SimpleCookie
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

from .core import app_state, aw_spans, backend, daytemplate, gcal, running, weekly

WEB = Path(__file__).parent / "web"
DAY_STARTS = dt.time(4)          # 4 am: playing until 1 am still belongs to the day before
MAX_BODY = 2_000_000
FILES = {"/": ("index.html", "text/html; charset=utf-8"), "/icon.png": ("icon.png", "image/png")}
PUBLIC = {"/icon.png"}           # iOS fetches it without cookies
# No web manifest on purpose: its start_url would replace the ?k= link saved on the iPhone home screen.
BUCKETS = {"work": "main", "life": "life", "health": "health", "fun": "fun"}

SPLIT_PROMPT = """下面是一个容易启动困难的人随口说的要做的事。把不同的事分开；每件事拆成 3 到 6 个具体动作，按顺序做就能做完。
第一步要小到 2 分钟内能开始，其余每步 10 分钟左右，每步不超过 14 个字，动词开头。不要加对方没提的事。
只输出 JSON 数组，格式 [{"t":"事情，不超过 16 个字","steps":["动作"]}]。"""


def _cached(seconds: int):
    """Tiny per-argument cache: several open devices poll, Google and AW should not feel it."""
    def wrap(fn):
        store: dict = {}
        lock = threading.Lock()

        def inner(*a):
            with lock:
                hit = store.get(a)
                if hit and time.monotonic() - hit[0] < seconds:
                    return hit[1]
                val = fn(*a)
                store.clear() if len(store) > 20 else None
                store[a] = (time.monotonic(), val)
                return val
        inner.clear = store.clear
        return inner
    return wrap


def _window(date: dt.date) -> tuple[dt.datetime, dt.datetime]:
    return (dt.datetime.combine(date, DAY_STARTS).astimezone(),
            dt.datetime.combine(date + dt.timedelta(days=1), DAY_STARTS).astimezone())


def _days(date: dt.date, fetch) -> list:
    return [x for d in (date, date + dt.timedelta(days=1)) for x in fetch(d)]


@_cached(60)
def calendar_day(date: dt.date) -> dict:
    """Meetings (Plan calendar's external events + subscribed calendars) and the Time record."""
    lo, hi = _window(date)
    out: dict = {"meets": [], "rec": [], "note": ""}

    def keep(events):
        seen = {}
        for e in events:
            if not e.all_day and e.start.astimezone() < hi and e.end.astimezone() > lo:
                seen[(e.summary, e.start, e.end)] = e     # multi-day fetches and calendars can repeat an event
        return sorted(seen.values(), key=lambda e: e.start)

    if gcal.is_configured():
        try:
            out["meets"] = [{"s": e.start.isoformat(), "e": e.end.isoformat(), "t": e.summary}
                            for e in daytemplate.meetings(date)]
        except Exception as e:  # noqa: BLE001 — calendar trouble must not take the app down
            out["note"] = f"读会议出错：{e}"
    else:
        out["note"] = "还没配 Google 日历，会议不显示。"
    try:
        rec = keep(_days(date, lambda d: backend.list_events(d, "actual")))
        out["rec"] = [{"s": e.start.isoformat(), "e": e.end.isoformat(), "t": e.summary, "c": weekly.bucket_of(e)}
                      for e in rec]
    except Exception as e:  # noqa: BLE001
        out["note"] = f"读 Time record 出错：{e}"
    return out


@_cached(60)
def computer_day(date: dt.date) -> list[dict]:
    lo, hi = _window(date)
    return [{"s": max(s, lo).isoformat(), "e": min(e, hi).isoformat(), "c": c}
            for s, e, c in _days(date, aw_spans.all_spans) if s < hi and e > lo]


_tpl_lock = threading.Lock()
KINDS = ("weekday", "saturday", "sunday")


def _minutes(hhmm: str) -> int:
    h, m = (int(x) for x in hhmm.split(":"))
    return h * 60 + m


def template_day(date: dt.date) -> dict:
    """The day's template from templates/day-templates.json (the TUI's 「打算的」), minutes from 0:00."""
    kind = daytemplate._kind(date)
    rows = daytemplate.load_templates().get(kind, [])
    return {"kind": kind, "tpl": [{"s": _minutes(a), "e": _minutes(b), "c": "work" if k in ("main", "side") else k,
                                   "b": k, "t": t} for a, b, k, t in rows]}


def all_templates() -> dict:
    """Every kind, for the iPhone app to keep offline: {"weekday": [{s, e, c, b, t}], ...}."""
    doc = daytemplate.load_templates()
    return {k: [{"s": _minutes(a), "e": _minutes(b), "c": "work" if x in ("main", "side") else x, "b": x, "t": t}
                for a, b, x, t in doc.get(k, [])] for k in KINDS}


def save_template(body: dict) -> None:
    """Replace one kind's rows in day-templates.json; the other kinds and the note stay as they are."""
    kind, rows = body["kind"], body["rows"]
    if kind not in KINDS or not isinstance(rows, list) or len(rows) > 40:
        raise ValueError("模板格式不对")
    out = []
    for r in rows:
        s, e, c, t = int(r["s"]), int(r["e"]), str(r["c"]), str(r.get("t") or "")[:60]
        if not 0 <= s < e <= 30 * 60 or c not in BUCKETS:
            raise ValueError("模板里有一块时间或类别不对")
        b = r.get("b") if c == "work" and r.get("b") in ("main", "side") else BUCKETS[c]
        out.append([f"{s // 60:02d}:{s % 60:02d}", f"{e // 60:02d}:{e % 60:02d}", b, t])
    out.sort()
    with _tpl_lock:
        doc = daytemplate.load_templates()
        doc[kind] = out
        dump = lambda v: json.dumps(v, ensure_ascii=False)  # noqa: E731
        parts = [f"  {dump(k)}: " + ("[\n" + ",\n".join(f"    {dump(x)}" for x in v) + "\n  ]" if k in KINDS else dump(v))
                 for k, v in doc.items()]
        path = daytemplate.TEMPLATE_PATH
        tmp = path.with_name(path.name + ".tmp")
        tmp.write_text("{\n" + ",\n".join(parts) + "\n}\n", encoding="utf-8")
        tmp.replace(path)


def running_now() -> dict | None:
    """What the softbar / `timeplanner rec` / this app is recording right now (data/running.json)."""
    r = running.current()
    return r and {"c": "work" if r.bucket in ("main", "side") else r.bucket, "b": r.bucket, "t": r.summary,
                  "s": r.start.isoformat()}


def set_running(body: dict) -> dict:
    """Start (c, t) or stop ({"stop": true}) the shared recording; finished segments go straight to ②Actual."""
    if body.get("stop"):
        written = running.stop()
    else:
        bucket = body["b"] if body.get("b") in BUCKETS.values() or body.get("b") == "side" else BUCKETS[body["c"]]
        _, written = running.start(bucket, str(body.get("t") or "")[:200])
    calendar_day.clear()
    return {"run": running_now(), "written": len(written)}


def record(item: dict) -> None:
    """Write one finished stretch to ②Actual (local file or the Time record calendar)."""
    start, end = dt.datetime.fromisoformat(item["s"]), dt.datetime.fromisoformat(item["e"])
    if end <= start:
        raise ValueError("结束要晚于开始")
    ev = gcal.Event(summary=str(item["t"])[:200], start=start, end=end, bucket=BUCKETS[item["c"]])
    backend._m().append_actual(ev)
    calendar_day.clear()


def parse_tasks(text: str) -> list[dict]:
    m = re.search(r"\[.*\]", text, re.S)
    rows = json.loads(m.group(0)) if m else []
    out = []
    for r in rows[:8]:
        if isinstance(r, dict) and isinstance(r.get("t"), str) and r["t"].strip() and isinstance(r.get("steps"), list):
            steps = [s.strip()[:40] for s in r["steps"] if isinstance(s, str) and s.strip()][:6]
            out.append({"t": r["t"].strip()[:60], "steps": steps})
    return out


async def _ask(text: str) -> str:
    import claude_agent_sdk as sdk
    opts = sdk.ClaudeAgentOptions(system_prompt=SPLIT_PROMPT, tools=[], max_turns=1, setting_sources=[])
    chunks = []
    async for msg in sdk.query(prompt=text, options=opts):
        if isinstance(msg, sdk.AssistantMessage):
            chunks += [b.text for b in msg.content if isinstance(b, sdk.TextBlock)]
    return "".join(chunks)


def split(text: str) -> list[dict]:
    try:
        tasks = parse_tasks(asyncio.run(asyncio.wait_for(_ask(text[:2000]), 90)))
    except ImportError:
        raise RuntimeError("没装 Claude Agent SDK：pip install -e '.[agent]'") from None
    except TimeoutError:
        raise RuntimeError("Claude 太久没回") from None
    if not tasks:
        raise RuntimeError("Claude 没给出步骤")
    return tasks


TAILNET = ipaddress.ip_network("100.64.0.0/10")    # Tailscale hands out addresses from this range


def tailnet_peer(ip: str) -> bool:
    a = ipaddress.ip_address(ip)
    return a.is_loopback or a in TAILNET


def tailscale_ip() -> str | None:
    """This Mac's Tailscale address, or None when Tailscale is not up."""
    import subprocess
    try:
        out = subprocess.run(["ifconfig"], capture_output=True, text=True, timeout=5).stdout
    except (OSError, subprocess.SubprocessError):
        return None
    return next((ip for ip in re.findall(r"inet (\d+\.\d+\.\d+\.\d+)", out)
                 if ipaddress.ip_address(ip) in TAILNET), None)


def phone_link(port: int = 8737) -> str:
    """What to open on the phone (with --tailscale). The link is the key: anyone holding it can get in."""
    ip = tailscale_ip()
    if not ip:
        return ("Tailscale 没连上：Mac 和 iPhone 都装 Tailscale、登同一个账号、打开它，再跑 timeplanner app --link。")
    return f"http://{ip}:{port}/?k={app_state.token()}"


class Handler(BaseHTTPRequestHandler):
    token = ""
    only_tailnet = False

    def log_message(self, *a):  # quiet, and the token never reaches a log
        pass

    def _send(self, code: int, body: bytes, ctype: str, **headers):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("X-Frame-Options", "DENY")
        for k, v in headers.items():
            self.send_header(k.replace("_", "-"), v)
        self.end_headers()
        self.wfile.write(body)

    def _json(self, data, code: int = 200):
        self._send(code, json.dumps(data, ensure_ascii=False).encode(), "application/json; charset=utf-8")

    def _same(self, value: str) -> bool:
        return hmac.compare_digest(value.encode(), self.token.encode())

    def _peer_ok(self) -> bool:
        """--tailscale: only this Mac and devices on your tailnet may connect (not the rest of the Wi-Fi)."""
        return not self.only_tailnet or tailnet_peer(self.client_address[0])

    def _allowed(self) -> bool:
        try:
            c = SimpleCookie(self.headers.get("Cookie", "")).get("tp")
        except CookieError:
            return False
        return bool(c) and self._same(c.value)

    def do_GET(self):
        if not self._peer_ok():
            return self._send(403, b"", "text/plain")
        url = urlsplit(self.path)
        q = parse_qs(url.query)
        if "k" in q and url.path == "/" and self._same(q["k"][0]):
            # Served directly, no redirect: a page added to the iPhone home screen keeps ?k= and
            # can sign itself in again (home-screen apps have their own cookie jar).
            f, t = FILES["/"]
            return self._send(200, (WEB / f).read_bytes(), t, Set_Cookie=f"tp={self.token}; Path=/; HttpOnly; "
                              "SameSite=Strict; Max-Age=31536000")
        if url.path not in PUBLIC and not self._allowed():
            return self._send(403, "用 timeplanner app 打印的链接打开。".encode(), "text/plain; charset=utf-8")
        if url.path in FILES:
            f, t = FILES[url.path]
            return self._send(200, (WEB / f).read_bytes(), t)
        try:
            if url.path == "/api/state":
                doc = app_state.load()
                return self._json({"rev": doc["rev"]} if q.get("rev") == [str(doc["rev"])] else doc)
            if url.path == "/api/running":
                return self._json({"run": running_now()})
            if url.path == "/api/templates":
                return self._json(all_templates())
            if url.path == "/api/day":
                d = dt.date.fromisoformat(q["date"][0])
                try:
                    tpl = template_day(d)
                except Exception as e:  # noqa: BLE001 — a broken template must not hide the calendar
                    tpl = {"kind": daytemplate._kind(d), "tpl": None, "tplErr": f"读 day-templates.json 出错：{e}"}
                return self._json({**calendar_day(d), "pc": computer_day(d), **tpl})
        except (KeyError, ValueError) as e:
            return self._json({"error": str(e)}, 400)
        self._json({"error": "没有这个地址"}, 404)

    def do_POST(self):
        if not self._peer_ok():
            return self._send(403, b"", "text/plain")
        # JSON content type forces a CORS preflight, which this server never answers.
        if not self._allowed() or self.headers.get_content_type() != "application/json":
            return self._json({"error": "没有权限"}, 403)
        try:
            n = int(self.headers.get("Content-Length", 0))
            if not 0 < n <= MAX_BODY:
                raise ValueError("内容太大或为空")
            body = json.loads(self.rfile.read(n))
            if not isinstance(body, dict):
                raise ValueError("格式不对")
            if self.path == "/api/state":
                return self._json({"rev": app_state.patch(body)})
            if self.path == "/api/record":
                record(body)
                return self._json({"ok": True})
            if self.path == "/api/running":
                return self._json(set_running(body))
            if self.path == "/api/template":
                save_template(body)
                return self._json({"ok": True})
            if self.path == "/api/split":
                return self._json({"tasks": split(str(body["text"]))})
        except (KeyError, ValueError, TypeError) as e:
            return self._json({"error": str(e)}, 400)
        except Exception as e:  # noqa: BLE001 — show the reason in the app instead of a dropped connection
            return self._json({"error": str(e)}, 502)
        self._json({"error": "没有这个地址"}, 404)


def make_server(host: str, port: int, only_tailnet: bool = False) -> ThreadingHTTPServer:
    handler = type("H", (Handler,), {"token": app_state.token(), "only_tailnet": only_tailnet})
    srv = ThreadingHTTPServer((host, port), handler)
    srv.daemon_threads = True
    return srv


def _lan_ip() -> str:
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        try:
            s.connect(("192.0.2.1", 9))      # no packet is sent; it only picks the outgoing interface
            return s.getsockname()[0]
        except OSError:
            return socket.gethostname()


def _ours(port: int) -> bool:
    """Is a timeplanner app already serving on this port?"""
    try:
        c = http.client.HTTPConnection("127.0.0.1", port, timeout=2)
        c.request("GET", "/icon.png")
        r = c.getresponse()
        return r.status == 200 and r.getheader("Content-Type") == "image/png"
    except OSError:
        return False


def _dock_icon() -> None:
    """macOS shows the Python rocket for a pywebview window; use the app's own icon instead."""
    try:
        from AppKit import NSApplication, NSImage
        img = NSImage.alloc().initWithContentsOfFile_(str(WEB / "icon.png"))
        NSApplication.sharedApplication().setApplicationIconImage_(img)
    except Exception:  # noqa: BLE001 — cosmetic only
        pass


def _open_window(url: str) -> None:
    import webview
    webview.create_window("下一站", url, width=460, height=860, min_size=(360, 560))
    webview.start(_dock_icon, private_mode=False)


def _start_bar() -> None:
    """Bring up the floating softbar next to the app. It is its own process (Qt), so closing the app leaves it
    running; a second start just calls the running bar back on screen."""
    import importlib.util
    import subprocess
    import sys
    if importlib.util.find_spec("PySide6") is None:
        print("（没装浮条：pip install -e '.[softbar]'）")
        return
    subprocess.Popen([sys.executable, "-m", "timeplanner.cli", "softbar"], start_new_session=True,
                     stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def run(port: int = 8737, lan: bool = False, browser: bool = False, bar: bool = True,
        tailscale: bool = False) -> int:
    if bar:
        _start_bar()
    try:
        srv = make_server("0.0.0.0" if lan or tailscale else "127.0.0.1", port, only_tailnet=tailscale and not lan)
    except OSError as e:
        if _ours(port) and not lan:
            # Already running (e.g. opened again from the Dock): just open another window onto it.
            url = f"http://127.0.0.1:{port}/?k={app_state.token()}"
            try:
                _open_window(url)
            except ImportError:
                import webbrowser
                webbrowser.open(url)
            return 0
        print(f"⚠️  端口 {port} 用不了（{e}）。可能已经开着一个，或换一个：timeplanner app --port {port + 1}")
        return 1
    url = f"http://127.0.0.1:{port}/?k={srv.RequestHandlerClass.token}"
    if tailscale and not lan:
        print(f"📱 手机打开（走 Tailscale，加密；手机上 Tailscale 要开着）：\n   {phone_link(port)}\n"
              "   链接就是钥匙，别发给别人。Safari 里「分享 → 添加到主屏幕」就像 app 一样。")
    if lan:
        print(f"📱 手机打开（同一个 Wi-Fi）：\n   http://{_lan_ip()}:{port}/?k={srv.RequestHandlerClass.token}\n"
              "   链接就是钥匙，别发给别人。Safari 里「分享 → 添加到主屏幕」就像 app 一样。")
    try:
        if not browser:
            try:
                import webview
            except ImportError:
                print("（没装桌面窗口，先用浏览器打开。想要独立窗口：pip install -e '.[app]'）")
                browser = True
        if browser:
            import webbrowser
            print("按 Ctrl+C 退出。")
            threading.Timer(0.3, webbrowser.open, [url]).start()
            srv.serve_forever()
        else:
            threading.Thread(target=srv.serve_forever, daemon=True).start()
            _open_window(url)
    except KeyboardInterrupt:
        print()
    finally:
        srv.server_close()
    return 0
