"""Window modes of the Windows host.

- "window": the app is an ordinary (frameless, glass) window;
- "wallpaper": the same window is drawn on the desktop under the icons, on
  the monitor it was on. Mouse clicks there go to the desktop, so control
  moves to the tray icon, media keys and `afterglow <command>`.

The mode is remembered in host.json next to config.json. Off Windows there is
no wallpaper mode, except a rough stand-in for testing
(AFTERGLOW_FAKE_WALLPAPER=1: full screen, below other windows)."""

import json
import os
import sys

from PySide6.QtCore import QObject, QTimer, Qt, Signal

WINDOWS = sys.platform == "win32"
if WINDOWS:
    from . import winapi


class Windowing(QObject):
    wallpaperChanged = Signal()

    def __init__(self, config_dir, start_mode=None):
        super().__init__()
        self._file = os.path.join(config_dir, "host.json")
        self.can_wallpaper = WINDOWS or os.environ.get("AFTERGLOW_FAKE_WALLPAPER") == "1"
        self.wallpaper = False
        self._state = self._read()
        if self.can_wallpaper:
            self.wallpaper = start_mode == "wallpaper" if start_mode else bool(self._state.get("wallpaper"))
        self.floating = []
        self.panels = []
        self._saved = {}
        self._backdrop = os.environ.get("AFTERGLOW_BACKDROP", "acrylic")

    # -- persistence

    def _read(self):
        try:
            with open(self._file, encoding="utf-8") as f:
                return json.load(f)
        except (OSError, ValueError):
            return {}

    def _write(self):
        self._state["wallpaper"] = self.wallpaper
        try:
            os.makedirs(os.path.dirname(self._file), exist_ok=True)
            with open(self._file, "w", encoding="utf-8") as f:
                json.dump(self._state, f, indent=2)
        except OSError:
            pass

    # -- windows from QML (FloatingWindow.qml / PanelWindow.qml)

    def adopt(self, window, kind):
        if kind == "panel":
            self.panels.append(window)
            return
        self.floating.append(window)
        window.destroyed.connect(lambda *_a, w=window: self.floating.remove(w) if w in self.floating else None)
        # After the native window exists.
        QTimer.singleShot(0, lambda w=window: self._prepare(w))

    def _prepare(self, w):
        if WINDOWS and self._backdrop != "none" and self._wants_backdrop(w):
            winapi.backdrop(int(w.winId()), self._backdrop)
        if self.wallpaper:
            self._enter(w)

    _blur = set()

    def _wants_backdrop(self, w):
        return id(w) in self._blur

    def request_backdrop(self, window, on):
        """BackgroundEffect.blurRegion was set on this window."""
        if window is None:
            return
        if on:
            self._blur.add(id(window))
            if WINDOWS and self._backdrop != "none" and window in self.floating:
                winapi.backdrop(int(window.winId()), self._backdrop)
        else:
            self._blur.discard(id(window))

    # -- mode switch

    def set_wallpaper(self, on):
        on = bool(on) and self.can_wallpaper
        if on == self.wallpaper:
            return
        self.wallpaper = on
        self._write()
        for w in list(self.floating):
            self._enter(w) if on else self._leave(w)
        self.wallpaperChanged.emit()

    def toggle(self):
        self.set_wallpaper(not self.wallpaper)

    def _enter(self, w):
        if w in self._saved:
            return
        self._saved[w] = {"geometry": w.geometry(), "flags": w.flags(), "native": None}
        w.setProperty("hostWallpaper", True)
        screen = w.screen()
        if screen is not None:
            w.setGeometry(screen.geometry())
        if WINDOWS:
            w.show()
            self._saved[w]["native"] = winapi.attach(int(w.winId()))
        else:
            w.setFlags(Qt.Window | Qt.FramelessWindowHint | Qt.WindowStaysOnBottomHint | Qt.Tool)
            w.show()

    def _leave(self, w):
        saved = self._saved.pop(w, None)
        if saved is None:
            return
        if WINDOWS and saved["native"]:
            winapi.detach(int(w.winId()), saved["native"])
        w.setFlags(saved["flags"])
        w.setGeometry(saved["geometry"])
        w.setProperty("hostWallpaper", False)
        w.show()
        w.raise_()
        w.requestActivate()

    def show_main(self):
        """Second start of Afterglow, or "Show" in the tray: bring the window up."""
        for w in self.floating:
            if self.wallpaper:
                continue
            w.show()
            if w.visibility() == w.Visibility.Minimized:
                w.showNormal()
            w.raise_()
            w.requestActivate()
