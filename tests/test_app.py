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
from timeplanner.core import app_state, aw_spans, daytemplate, timeline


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
        tpl = Path(tmp.name) / "day-templates.json"
        tpl.write_text(daytemplate.TEMPLATE_PATH.read_text(encoding="utf-8"), encoding="utf-8")
        p = mock.patch.object(daytemplate, "TEMPLATE_PATH", tpl)
        p.start()
        self.addCleanup(p.stop)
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

    def test_template_from_file_and_back(self):
        d = self.call("GET", "/api/day?date=2026-12-07")[1]          # a Monday
        self.assertEqual(d["kind"], "weekday")
        work = [x for x in d["tpl"] if x["c"] == "work"]
        self.assertTrue(work and all(x["b"] in ("main", "side") for x in work))
        rows = d["tpl"] + [{"s": 24 * 60, "e": 24 * 60 + 30, "c": "health", "t": "拉伸"}]
        self.assertEqual(self.call("POST", "/api/template", {"kind": "weekday", "rows": rows})[0].status, 200)
        back = self.call("GET", "/api/day?date=2026-12-08")[1]["tpl"]
        self.assertEqual(back[-1], {"s": 1440, "e": 1470, "c": "health", "b": "health", "t": "拉伸"})
        self.assertEqual([x["t"] for x in back[:-1]], [x["t"] for x in sorted(d["tpl"], key=lambda x: x["s"])])
        self.assertIn('"24:00", "24:30", "health", "拉伸"', daytemplate.TEMPLATE_PATH.read_text(encoding="utf-8"))
        self.assertEqual(len(daytemplate.template_blocks(dt.date(2026, 12, 13))), 5)   # Sunday untouched
        bad = [{"s": 600, "e": 500, "c": "work"}]
        self.assertEqual(self.call("POST", "/api/template", {"kind": "weekday", "rows": bad})[0].status, 400)
        self.assertEqual(self.call("POST", "/api/template", {"kind": "monday", "rows": []})[0].status, 400)

    def test_running_is_shared_with_the_softbar(self):
        from timeplanner.core import running
        self.assertEqual(self.call("GET", "/api/running")[1], {"run": None})
        r = self.call("POST", "/api/running", {"c": "work", "t": "改 app"})[1]
        self.assertEqual((r["run"]["c"], r["run"]["t"], r["written"]), ("work", "改 app", 0))
        self.assertEqual((running.current().bucket, running.current().summary), ("main", "改 app"))
        running.start("fun", "玩")                                   # the softbar switches
        self.assertEqual(self.call("GET", "/api/running")[1]["run"]["c"], "fun")
        r = self.call("POST", "/api/running", {"stop": True})[1]
        self.assertEqual((r["run"], r["written"]), (None, 1))
        self.assertEqual([e.bucket for e in timeline.all_events("actual")], ["main", "fun"])
        self.assertEqual(self.call("POST", "/api/running", {"c": "nap"})[0].status, 400)
        r = self.call("POST", "/api/running", {"b": "side", "t": "看论文"})[1]["run"]   # the iPhone sends buckets
        self.assertEqual((r["c"], r["b"]), ("work", "side"))
        self.call("POST", "/api/running", {"stop": True})

    def test_all_templates_for_the_phone(self):
        t = self.call("GET", "/api/templates")[1]
        self.assertEqual(sorted(t), ["saturday", "sunday", "weekday"])
        self.assertEqual(t["weekday"][0], {"s": 540, "e": 600, "c": "life", "b": "life", "t": "起床、早饭、收拾 10 分钟"})

    def test_tailnet_only(self):
        self.assertTrue(app.tailnet_peer("127.0.0.1") and app.tailnet_peer("100.101.2.3"))
        self.assertFalse(app.tailnet_peer("10.17.54.63") or app.tailnet_peer("100.128.0.1"))
        srv = app.make_server("127.0.0.1", 0, only_tailnet=True)     # loopback still gets in
        threading.Thread(target=srv.serve_forever, daemon=True).start()
        self.addCleanup(srv.server_close)
        self.addCleanup(srv.shutdown)
        c = http.client.HTTPConnection("127.0.0.1", srv.server_port)
        c.request("GET", "/api/state", headers=self.cookie)
        self.assertEqual(c.getresponse().status, 200)

    def test_bad_input(self):
        self.assertEqual(self.call("GET", "/api/day?date=x")[0].status, 400)
        self.assertEqual(self.call("POST", "/api/record", {"s": "x"})[0].status, 400)

    def test_parse_tasks(self):
        self.assertEqual(app.parse_tasks('好 [{"t":"投岗","steps":["打开表",""]},{"t":1}] 。'), [{"t": "投岗", "steps": ["打开表"]}])


if __name__ == "__main__":
    unittest.main()
