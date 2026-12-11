"""python -m unittest discover tests"""

import datetime as dt
import unittest
from unittest import mock

from timeplanner import daylanes
from timeplanner.core import running
from timeplanner.daylanes import Block


class Lanes(unittest.TestCase):
    def test_meeting_cuts_the_template(self):
        p = daylanes.plan_lane([{"s": 540, "e": 720, "c": "work", "t": ""}], [Block(600, 660, "work", "组会")])
        self.assertEqual([(b.s, b.e, b.meet) for b in p], [(540, 600, False), (600, 660, True), (660, 720, False)])

    def test_computer_fills_only_unrecorded_gaps(self):
        rec = [Block(540, 600, "work", "写 method")]
        pc = [Block(500, 640, "fun"), Block(700, 705, "work")]
        a = daylanes.actual_lane(rec, [], None, pc)
        self.assertEqual([(b.s, b.e, b.pc) for b in a], [(500, 540, True), (540, 600, False), (600, 640, True)])
        self.assertEqual(a[1].play, 60)            # the work block had fun on the computer all along
        self.assertEqual(a[0].name, "电脑：玩")

    def test_app_log_kept_unless_saved_or_covered(self):
        rec = [Block(540, 600, "work")]
        log = [{"s": 550, "e": 590, "c": "work", "t": "dup"}, {"s": 620, "e": 650, "c": "life", "t": "采购"},
               {"s": 660, "e": 690, "c": "fun", "t": "saved", "p": 1}, {"s": 700, "e": 702, "c": "fun", "t": "tiny"}]
        self.assertEqual([b.t for b in daylanes.actual_lane(rec, log, None, [])], ["", "采购"])

    def test_load_reads_running_and_day_starts_at_4am(self):
        now = dt.datetime(2026, 12, 10, 1, 30).astimezone()      # 1:30 am still belongs to the 9th
        r = running.Running("side", "lc", now - dt.timedelta(minutes=50))
        cal = {"meets": [], "rec": [], "note": ""}
        with mock.patch.object(daylanes.app, "calendar_day", return_value=cal), \
                mock.patch.object(daylanes.app, "computer_day", return_value=[]), \
                mock.patch.object(daylanes.app, "template_day", return_value={"tpl": []}), \
                mock.patch.object(daylanes.app_state, "load", return_value={"rev": 0, "state": {}}), \
                mock.patch.object(daylanes.running, "current", return_value=r):
            d = daylanes.load(now)
        self.assertEqual(d.day, dt.date(2026, 12, 9))
        self.assertEqual(d.now, 25 * 60 + 30)
        self.assertEqual([(b.s, b.e, b.c, b.run) for b in d.actual], [(24 * 60 + 40, 25 * 60 + 30, "work", True)])
        self.assertEqual(d.worked(), 50)


if __name__ == "__main__":
    unittest.main()
