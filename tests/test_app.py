"""python -m unittest discover tests"""

import datetime as dt
import http.client
import importlib.util
import json
import tempfile
import threading
import unittest
from pathlib import Path
from unittest import mock

from timeplanner import app
from timeplanner.config import config
from timeplanner.core import app_state, aw_spans, timeline


def ev(start, minutes, **data):
    return {"timestamp": start.isoformat(), "duration": minutes * 60, "data": data}


class Spans(unittest.TestCase):
    t = dt.datetime(2026, 12, 7, 19, 0, tzinfo=dt.timezone.utc)

    def day(self):
        m = lambda n: self.t + dt.timedelta(minutes=n)  # noqa: E731
        win = [ev(m(0), 30, app="Code", title="app.py"), ev(m(30), 30, app="Chrome", title="xx - YouTube"),
               ev(m(60), 60, app="Code", title="left open")]
        return win, [ev(m(0), 60, status="not-afk"), ev(m(60), 60, status="afk")]

    def test_work_then_fun_and_afk_ignored(self):
        got = [(int((s - self.t).total_seconds() / 60), int((e - self.t).total_seconds() / 60), c)
               for s, e, c in aw_spans.build(*self.day())]
        self.assertEqual(got, [(0, 30, "work"), (30, 60, "fun")])

    def test_standalone_exporter_matches(self):
        spec = importlib.util.spec_from_file_location("aw_export", Path(__file__).parents[1] / "scripts/aw_export.py")
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        self.assertEqual(mod.build_spans(*self.day()), aw_spans.build(*self.day()))
        self.assertEqual((mod.FUN, mod.WORK), (aw_spans.FUN, aw_spans.WORK))


class Server(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        for k, v in {"data_dir": Path(tmp.name), "backend": "local", "gcal_credentials": "/none",
                     "gcal_token": "/none", "aw_host": "http://127.0.0.1:9"}.items():
            p = mock.patch.object(config, k, v)
            p.start()
            self.addCleanup(p.stop)
        app.calendar_day.clear()
        self.srv = app.make_server("127.0.0.1", 0)
        threading.Thread(target=self.srv.serve_forever, daemon=True).start()
        self.addCleanup(self.srv.server_close)
        self.addCleanup(self.srv.shutdown)
        self.cookie = {"Cookie": f"tp={app_state.token()}"}

    def call(self, method, path, body=None, headers=None):
        c = http.client.HTTPConnection("127.0.0.1", self.srv.server_port)
        h = {**(self.cookie if headers is None else headers)}
        if body is not None:
            h.setdefault("Content-Type", "application/json")
        c.request(method, path, json.dumps(body) if body is not None else None, h)
        r = c.getresponse()
        raw = r.read()
        return r, json.loads(raw) if "json" in r.getheader("Content-Type") else raw

    def test_token_required(self):
        self.assertEqual(self.call("GET", "/", headers={})[0].status, 403)
        self.assertEqual(self.call("GET", "/?k=wrong", headers={})[0].status, 403)
        self.assertEqual(self.call("POST", "/api/state", {"a": 1}, headers={})[0].status, 403)
        self.assertEqual(self.call("POST", "/api/state", {"a": 1}, {**self.cookie, "Content-Type": "text/plain"})[0].status, 403)
        r, _ = self.call("GET", f"/?k={app_state.token()}", headers={})
        self.assertEqual(r.status, 200)
        self.assertIn("HttpOnly", r.getheader("Set-Cookie"))

    def test_fields_merge(self):
        self.call("POST", "/api/state", {"todos": [1], "till": "0:30"})
        self.call("POST", "/api/state", {"till": "1:00"})
        self.assertEqual(self.call("GET", "/api/state")[1], {"rev": 2, "state": {"todos": [1], "till": "1:00"}})
        self.assertEqual(self.call("GET", "/api/state?rev=2")[1], {"rev": 2})

    def test_record_shows_up_in_its_logical_day(self):
        s = dt.datetime(2026, 12, 8, 0, 30).astimezone()
        self.call("POST", "/api/record", {"s": s.isoformat(), "e": (s + dt.timedelta(hours=1)).isoformat(), "c": "fun", "t": "玩"})
        self.assertEqual(timeline.all_events("actual")[0].bucket, "fun")
        self.assertEqual([x["t"] for x in self.call("GET", "/api/day?date=2026-12-07")[1]["rec"]], ["玩"])
        self.assertEqual(self.call("GET", "/api/day?date=2026-12-08")[1]["rec"], [])

    def test_bad_input(self):
        self.assertEqual(self.call("GET", "/api/day?date=x")[0].status, 400)
        self.assertEqual(self.call("POST", "/api/record", {"s": "x"})[0].status, 400)

    def test_parse_tasks(self):
        self.assertEqual(app.parse_tasks('好 [{"t":"投岗","steps":["打开表",""]},{"t":1}] 。'), [{"t": "投岗", "steps": ["打开表"]}])


if __name__ == "__main__":
    unittest.main()
