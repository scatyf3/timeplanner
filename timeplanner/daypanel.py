"""The menu bar panel: click the dot in the menu bar (Windows: the tray) and today's timeline opens under it.

    ┌────────────────────────────────────┐
    │ 现在：工作，到 12:00                │
    │ ▶ 写 method · 0h23 · 今天工作 3h10 │
    │ [工作] [杂务] [健康] [玩]  [■ 停]    │
    │        打算的         真过的        │
    │  9:00 ┃▇▇ 工作 ▇▇┃  ┃▇▇ 写 method ┃│
    │ 10:00 ┃▇▇ 开会 ▇▇┃  ┃▒▒ 电脑：玩 ▒┃│   ▒ = filled in from ActivityWatch
    │ ───────────────── now ──────────── │
    │ 打开下一站                       ⋯  │
    └────────────────────────────────────┘

Opened from the 今天 ▾ button on the floating bar too (the dot can end up behind the notch).
The lanes are the 今天 tab's (daylanes.py). The buttons go through the softbar's own choose()/stop(), so its soft
prompts (收尾 before 玩, rest-day notes) still apply. Editing blocks lives in the 下一站 window, one click away.
"""

from __future__ import annotations

import datetime as dt
import subprocess
import sys
import threading
import time
from pathlib import Path

from PySide6.QtCore import QPointF, QRect, QRectF, QSize, Qt, QTimer, Signal
from PySide6.QtGui import (QBrush, QColor, QCursor, QFont, QGuiApplication, QKeySequence, QPainter, QPen,
                           QShortcut)
from PySide6.QtWidgets import (QFrame, QHBoxLayout, QLabel, QPushButton, QScrollArea, QToolTip, QVBoxLayout,
                               QWidget)

from . import app, daylanes
from .core import running
from .daylanes import LABEL, hm

COLORS = {"work": ("#039be5", "#04131c"), "life": ("#f6bf26", "#1c1400"), "health": ("#33b679", "#03170d"),
          "fun": ("#0b8043", "#ffffff"), "other": ("#9aa3ad", "#111111")}
START = {"work": "main", "life": "life", "health": "health", "fun": "fun"}
BG, INK, QUIET, LANE, RULE, NOW = "#1c1e22", "#f2f2f2", "#a9adb3", "#26292e", "#34383f", "#e0262c"
PX = 0.8            # pixels per minute
AXIS = 40
GAP = 8
SIZE = QSize(380, 660)
RELOAD_MS = 30_000
WATCH_MS = 120           # how often to look for a click outside the panel
NEXT_STOP = Path.home() / "Applications" / "下一站.app"


def _font(pt: int, bold: bool = False) -> QFont:
    f = QFont()
    f.setFamilies(["PingFang SC", "Microsoft YaHei UI", "Microsoft YaHei", "Noto Sans CJK SC", "sans-serif"])
    f.setPointSize(pt)
    f.setBold(bold)
    return f


class Lanes(QWidget):
    """The two lanes, painted. Hover a block for its times."""

    def __init__(self) -> None:
        super().__init__()
        self.day: daylanes.Day | None = None
        self.lo, self.hi = 9 * 60, 25 * 60
        self._hits: list[tuple[QRectF, daylanes.Block]] = []
        self.setMouseTracking(True)

    def set_day(self, d: daylanes.Day) -> None:
        self.day = d
        blocks = d.plan + d.actual
        self.lo = min([9 * 60, d.now] + [b.s for b in blocks]) // 60 * 60
        self.hi = -(-max([25 * 60, d.now] + [b.e for b in blocks]) // 60) * 60
        self.setFixedHeight(int((self.hi - self.lo) * PX) + 12)
        self.update()

    def y(self, m: float) -> float:
        return 6 + (m - self.lo) * PX

    def paintEvent(self, _e) -> None:  # noqa: N802 — Qt API
        d = self.day
        if d is None:
            return
        p = QPainter(self)
        p.setRenderHint(QPainter.RenderHint.Antialiasing)
        lw = (self.width() - AXIS - GAP) / 2
        xs = (AXIS, AXIS + lw + GAP)
        top, bottom = self.y(self.lo), self.y(self.hi)
        p.setPen(Qt.PenStyle.NoPen)
        p.setBrush(QColor(LANE))
        for x in xs:
            p.drawRoundedRect(QRectF(x, top, lw, bottom - top), 8, 8)
        p.setFont(_font(10))
        for m in range(self.lo + 60, self.hi, 60):
            yy = self.y(m)
            p.setPen(QColor(RULE))
            for x in xs:
                p.drawLine(QPointF(x, yy), QPointF(x + lw, yy))
            p.setPen(QColor(QUIET))
            p.drawText(QRectF(0, yy - 8, AXIS - 6, 16), Qt.AlignmentFlag.AlignRight | Qt.AlignmentFlag.AlignVCenter,
                       hm(m))
        self._hits = []
        for x, blocks in zip(xs, (d.plan, d.actual)):
            for b in blocks:
                r = QRectF(x + 3, self.y(b.s), lw - 6, max((b.e - b.s) * PX, 3))
                self._block(p, r, b)
                self._hits.append((r, b))
        yy = self.y(d.now)
        p.setPen(QPen(QColor(NOW), 2))
        p.drawLine(QPointF(AXIS - 4, yy), QPointF(self.width(), yy))
        p.setPen(Qt.PenStyle.NoPen)
        p.setBrush(QColor(NOW))
        p.drawEllipse(QPointF(AXIS - 4, yy), 3.5, 3.5)
        p.end()

    def _block(self, p: QPainter, r: QRectF, b: daylanes.Block) -> None:
        fill, ink = COLORS.get(b.c, COLORS["other"])
        p.setPen(QPen(QColor(LANE), 1))
        p.setBrush(QColor(fill))
        p.drawRoundedRect(r, 5, 5)
        if b.pc:                                   # filled in from ActivityWatch: pale and striped, like the web
            ink = "#111111"
            p.setPen(Qt.PenStyle.NoPen)
            p.setBrush(QColor(255, 255, 255, 165))
            p.drawRoundedRect(r, 5, 5)
            p.setBrush(QBrush(QColor(fill), Qt.BrushStyle.BDiagPattern))
            p.drawRoundedRect(r, 5, 5)
        if b.run:
            p.setPen(QPen(QColor(INK), 2))
            p.setBrush(Qt.BrushStyle.NoBrush)
            p.drawRoundedRect(r.adjusted(1, 1, -1, -1), 5, 5)
        if b.play >= 20:
            p.setPen(QPen(QColor("#ffffff"), 2))
            p.setBrush(QColor("#0b8043"))
            p.drawEllipse(QPointF(r.right() - 8, r.top() + 8), 4, 4)
        if r.height() < 12:
            return
        p.setPen(QColor(ink))
        p.setFont(_font(11, bold=True))
        w = int(r.width()) - 12 - (12 if b.play >= 20 else 0)
        name = p.fontMetrics().elidedText(b.name, Qt.TextElideMode.ElideRight, w)
        line = min(r.height(), 18)
        p.drawText(QRectF(r.left() + 6, r.top(), w, line), Qt.AlignmentFlag.AlignVCenter, name)
        if r.height() >= 34:
            p.setFont(_font(10))
            p.drawText(QRectF(r.left() + 6, r.top() + 16, w, 16), Qt.AlignmentFlag.AlignVCenter,
                       f"{hm(b.s)}–{hm(b.e)}")

    def mouseMoveEvent(self, e) -> None:  # noqa: N802
        for r, b in self._hits:
            if r.contains(e.position()):
                extra = f"，电脑上有 {b.play} 分钟在玩" if b.play >= 20 else ""
                extra += "（电脑活动补的，没记）" if b.pc else ""
                QToolTip.showText(e.globalPosition().toPoint(), f"{hm(b.s)}–{hm(b.e)} {b.name}{extra}", self)
                return
        QToolTip.hideText()


class DayPanel(QWidget):
    _loaded = Signal(object)          # worker thread → UI thread: a daylanes.Day or the exception

    def __init__(self, bar) -> None:
        # Not a Qt.Popup: on macOS a popup closes itself as soon as it sees the (menu-bar-only) app isn't active,
        # which is right after it opens. A plain on-top window, closed by _watch / Esc / the dot instead.
        super().__init__(None, Qt.WindowType.Tool | Qt.WindowType.FramelessWindowHint
                         | Qt.WindowType.WindowStaysOnTopHint)
        self.bar = bar
        self.setAttribute(Qt.WidgetAttribute.WA_TranslucentBackground)
        self.setFixedSize(SIZE)
        self.setFont(_font(12))
        self.day: daylanes.Day | None = None
        self._loading = False
        self._hidden_at = 0.0
        self._shown_at = 0.0
        self._anchor = QRect()
        self._was_active = False
        self._centered = False

        frame = QFrame(self)
        frame.setObjectName("panel")
        frame.setStyleSheet(
            f"#panel {{ background:{BG}; border-radius:12px; border:1px solid #3a3e45; }}"
            f"QLabel {{ color:{INK}; }}"
            f"QPushButton {{ color:{INK}; background:rgba(255,255,255,0.08); border:none; border-radius:13px;"
            " padding:4px 12px; }"
            "QPushButton:hover { background:rgba(255,255,255,0.16); }"
            "QScrollArea, QScrollArea > QWidget > QWidget { background:transparent; border:none; }"
            "QScrollBar:vertical { background:transparent; width:8px; margin:0; }"
            "QScrollBar::handle:vertical { background:rgba(255,255,255,0.22); border-radius:4px; min-height:30px; }"
            "QScrollBar::add-line, QScrollBar::sub-line, QScrollBar::add-page, QScrollBar::sub-page"
            " { background:none; height:0; }")
        outer = QVBoxLayout(self)
        outer.setContentsMargins(0, 0, 0, 0)
        outer.addWidget(frame)
        v = QVBoxLayout(frame)
        v.setContentsMargins(14, 12, 10, 10)
        v.setSpacing(8)

        self.title = QLabel()
        self.title.setFont(_font(16, bold=True))
        self.sub = QLabel()
        self.sub.setStyleSheet(f"color:{QUIET};")
        self.sub.setWordWrap(True)
        v.addWidget(self.title)
        v.addWidget(self.sub)

        row = QHBoxLayout()
        row.setSpacing(6)
        self.starts: dict[str, QPushButton] = {}
        for c in START:
            b = QPushButton(LABEL[c])
            b.setCursor(Qt.CursorShape.PointingHandCursor)
            b.clicked.connect(lambda _=False, c=c: self._act(lambda: self.bar.choose(START[c])))
            self.starts[c] = b
            row.addWidget(b)
        row.addStretch(1)
        self.stop_btn = QPushButton("■ 停")
        self.stop_btn.setCursor(Qt.CursorShape.PointingHandCursor)
        self.stop_btn.clicked.connect(lambda: self._act(self.bar.stop))
        row.addWidget(self.stop_btn)
        v.addLayout(row)

        head = QHBoxLayout()
        head.setContentsMargins(AXIS, 4, 14, 0)
        head.setSpacing(GAP)
        for t in ("打算的", "真过的"):
            lab = QLabel(t)
            lab.setFont(_font(12, bold=True))
            head.addWidget(lab, 1)
        v.addLayout(head)

        self.lanes = Lanes()
        self.scroll = QScrollArea()
        self.scroll.setWidget(self.lanes)
        self.scroll.setWidgetResizable(True)
        self.scroll.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        v.addWidget(self.scroll, 1)

        self.note = QLabel()
        self.note.setStyleSheet("color:#f6bf26;")
        self.note.setWordWrap(True)
        self.note.hide()
        v.addWidget(self.note)

        foot = QHBoxLayout()
        foot.setSpacing(6)
        open_btn = QPushButton("打开下一站")
        open_btn.setToolTip("改模板、补记录、存进 Time record、清单都在那边")
        open_btn.clicked.connect(self.open_app)
        self.bar_btn = QPushButton()
        self.bar_btn.clicked.connect(self._toggle_bar)
        more = self.more_btn = QPushButton("⋯")
        more.setToolTip("菜单（退出也在这里）")
        more.clicked.connect(self._more)
        foot.addWidget(open_btn)
        foot.addWidget(self.bar_btn)
        foot.addStretch(1)
        foot.addWidget(more)
        v.addLayout(foot)

        self._loaded.connect(self._show_day)
        self._timer = QTimer(self)
        self._timer.setInterval(RELOAD_MS)
        self._timer.timeout.connect(self.reload)
        self._watcher = QTimer(self)
        self._watcher.setInterval(WATCH_MS)
        self._watcher.timeout.connect(self._watch)
        QShortcut(QKeySequence(Qt.Key.Key_Escape), self, self.hide)
        QGuiApplication.instance().applicationStateChanged.connect(self._app_state)

    # ---- showing ----

    def toggle(self, anchor: QRect | None = None) -> None:
        """Open under the menu bar dot (anchor = its screen rect), or close if open."""
        if self.isVisible():
            self.hide()
            return
        if time.monotonic() - self._hidden_at < 0.4:   # this click on the dot is what just closed it
            return
        self._place(anchor)
        self._render()
        self._shown_at = time.monotonic()
        self._was_active = False
        self.show()
        _activate()
        self.activateWindow()
        QTimer.singleShot(0, self._center)   # once shown, so the viewport has its real height
        self.reload()

    def _center(self) -> None:
        """Scroll so that now sits a third of the way down."""
        if self.day:
            self.scroll.verticalScrollBar().setValue(
                int(self.lanes.y(self.day.now) - self.scroll.viewport().height() / 3))
            self._centered = True

    def _place(self, anchor: QRect | None) -> None:
        if anchor is None or anchor.isEmpty():
            anchor = QRect(QCursor.pos(), QSize(1, 1))
        self._anchor = anchor.adjusted(-4, -4, 4, 4)
        screen = QGuiApplication.screenAt(anchor.center()) or QGuiApplication.primaryScreen()
        ag = screen.availableGeometry()
        w, h = SIZE.width(), SIZE.height()
        x = min(max(anchor.center().x() - w // 2, ag.left() + 6), ag.right() - w - 6)
        below = anchor.center().y() < ag.center().y()        # macOS menu bar on top, Windows tray at the bottom
        y = anchor.bottom() + 6 if below else anchor.top() - h - 6
        y = min(max(y, ag.top() + 4), ag.bottom() - h - 4)
        self.move(x, y)

    def showEvent(self, e) -> None:  # noqa: N802
        super().showEvent(e)
        self._timer.start()
        self._watcher.start()
        from .softbar import _mac_pin
        _mac_pin(self, True)      # also over full-screen apps and on every Space

    def hideEvent(self, e) -> None:  # noqa: N802
        super().hideEvent(e)
        self._hidden_at = time.monotonic()
        self._timer.stop()
        self._watcher.stop()
        self._centered = False

    def _watch(self) -> None:
        """Close on a click anywhere else: another app, the desktop, a window. Clicks on the dot are left to
        toggle(); on the floating bar or the ⋯ menu they keep the panel open."""
        if time.monotonic() - self._shown_at < 0.3 or not _mouse_down():
            return
        pos = QCursor.pos()
        keep = [self.frameGeometry(), self._anchor]
        if self.bar.isVisible():
            keep.append(self.bar.frameGeometry())
        menu = getattr(self.bar, "_tray_menu", None)
        if menu is not None and menu.isVisible():
            keep.append(menu.geometry())
        if not any(r.contains(pos) for r in keep):
            self.hide()

    def _app_state(self, state) -> None:
        """Switching away (e.g. ⌘-Tab) closes it, but only once it really was the active app."""
        if not self.isVisible():
            return
        if state == Qt.ApplicationState.ApplicationActive:
            self._was_active = True
        elif self._was_active:
            self.hide()

    # ---- data ----

    def reload(self) -> None:
        if self._loading:
            return
        self._loading = True

        def work():
            try:
                self._loaded.emit(daylanes.load())
            except Exception as e:  # noqa: BLE001 — say what broke instead of a blank panel
                self._loaded.emit(e)
        threading.Thread(target=work, daemon=True).start()

    def _show_day(self, d) -> None:
        self._loading = False
        if isinstance(d, Exception):
            self._say(f"读不到今天的数据：{d}")
            return
        self.day = d
        self._say(d.note)
        self._render()

    def _render(self) -> None:
        d = self.day
        r = running.current()
        if d:
            cur = d.current()
            if cur:
                self.title.setText(f"现在：{'开会' if cur.meet else LABEL.get(cur.c, cur.c)}，到 {hm(cur.e)}")
            else:
                nxt = d.next()
                self.title.setText(f"现在没安排，{hm(nxt.s)} {nxt.name}" if nxt else "现在没安排")
            self.lanes.set_day(d)
            if not self._centered and self.isVisible():
                QTimer.singleShot(0, self._center)
        else:
            self.title.setText("正在读今天…")
        parts = []
        if d and (cur := d.current()) and cur.t and not cur.meet:
            parts.append(cur.t)
        parts.append(f"▶ 正在记：{r.summary} · {running._fmt(r.elapsed())}" if r else "没在记")
        if d and d.worked():
            parts.append(f"今天工作 {running._fmt(dt.timedelta(minutes=d.worked()))}")
        self.sub.setText(" · ".join(parts))
        on = ("work" if r.bucket in ("main", "side") else r.bucket) if r else None
        for c, b in self.starts.items():
            fill, ink = COLORS[c]
            b.setStyleSheet(f"background:{fill}; color:{ink}; font-weight:700;" if c == on else
                            f"border:2px solid {fill}; background:transparent; color:{INK};")
        self.stop_btn.setVisible(bool(r))
        self.bar_btn.setText("显示浮动条")
        self.bar_btn.setVisible(not self.bar.isVisible())

    def _say(self, text: str) -> None:
        self.note.setText(text)
        self.note.setVisible(bool(text))

    # ---- actions ----

    def _act(self, fn) -> None:
        fn()
        app.calendar_day.clear()          # the segment just written should show up now, not in a minute
        self._render()
        QTimer.singleShot(300, self.reload)

    def _more(self) -> None:
        menu = getattr(self.bar, "_tray_menu", None)
        if menu is not None:
            menu.popup(self.more_btn.mapToGlobal(self.more_btn.rect().bottomLeft()))

    def _toggle_bar(self) -> None:
        self.bar.untuck()
        self._render()

    def open_app(self) -> None:
        """The full 下一站 window: editing blocks, the 现在 flow, the list."""
        self.hide()
        self.bar.ignore_show(20)          # 下一站 starts the bar too; that must not pop the tucked bar out
        quiet = {"stdin": subprocess.DEVNULL, "stdout": subprocess.DEVNULL, "stderr": subprocess.DEVNULL}
        if sys.platform == "darwin" and NEXT_STOP.exists():
            subprocess.Popen(["open", str(NEXT_STOP)], **quiet)
        else:
            subprocess.Popen([sys.executable, "-m", "timeplanner.cli", "app", "--no-bar"], start_new_session=True,
                             **quiet)


def _mouse_down() -> bool:
    """Is a mouse button down anywhere on screen (not just over our windows)? No permissions needed."""
    try:
        import ctypes
        if sys.platform == "darwin":
            import ctypes.util
            objc = ctypes.cdll.LoadLibrary(ctypes.util.find_library("objc"))
            objc.objc_getClass.restype = ctypes.c_void_p
            objc.sel_registerName.restype = ctypes.c_void_p
            send = objc.objc_msgSend
            send.restype = ctypes.c_ulong
            send.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
            return bool(send(objc.objc_getClass(b"NSEvent"), objc.sel_registerName(b"pressedMouseButtons")))
        if sys.platform == "win32":
            key = ctypes.windll.user32.GetAsyncKeyState
            return bool((key(0x01) | key(0x02)) & 0x8000)      # left / right button
    except Exception:  # noqa: BLE001
        pass
    return QGuiApplication.mouseButtons() != Qt.MouseButton.NoButton


def _activate() -> None:
    """macOS: the softbar is a menu-bar (accessory) app; bring it forward so a click elsewhere closes the panel."""
    if sys.platform != "darwin":
        return
    try:
        import ctypes
        import ctypes.util
        objc = ctypes.cdll.LoadLibrary(ctypes.util.find_library("objc"))
        objc.objc_getClass.restype = ctypes.c_void_p
        objc.sel_registerName.restype = ctypes.c_void_p
        send = objc.objc_msgSend
        send.restype = ctypes.c_void_p
        send.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
        nsapp = send(objc.objc_getClass(b"NSApplication"), objc.sel_registerName(b"sharedApplication"))
        send.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_bool]
        send(nsapp, objc.sel_registerName(b"activateIgnoringOtherApps:"), True)
    except Exception:  # noqa: BLE001 — best effort
        pass
