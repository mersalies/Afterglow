"""Quickshell, Quickshell.Widgets, Quickshell.Wayland and Quickshell.Hyprland
for the Windows host. Window types and ClippingRectangle are QML files in
host/qml; the rest is here."""

import os
import sys
from enum import IntEnum

from PySide6.QtCore import Property, QEnum, QObject, QSize, QUrl, Signal, Slot
from PySide6.QtGui import QColor, QGuiApplication, QImageReader, QScreen
from PySide6.QtQml import (QmlAttached, qmlRegisterSingletonInstance, qmlRegisterSingletonType, qmlRegisterType,
                           qmlRegisterUncreatableType)

QML_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "qml")


# ---------------------------------------------------------------- Quickshell singleton

class QuickshellHost(QObject):
    """`Quickshell.env()`, `.shellDir`, `.clipboardText`, plus the host's own
    `hostWallpaper` switch (read by Platform.qml). `.screens` is added in
    qml/Quickshell.qml: windows only take Qt Quick's own screen objects."""

    clipboardTextChanged = Signal()
    hostWallpaperChanged = Signal()

    # Set by register() before QML creates the singleton.
    shell_dir = ""
    windowing = None

    def __init__(self, parent=None):
        super().__init__(parent)
        self._shell_dir = QuickshellHost.shell_dir.replace("\\", "/")
        self._windowing = windowing = QuickshellHost.windowing
        app = QGuiApplication.instance()
        app.clipboard().dataChanged.connect(self.clipboardTextChanged)
        windowing.wallpaperChanged.connect(self.hostWallpaperChanged)

    @Slot(str, result=str)
    def env(self, name):
        return os.environ.get(name, "")

    @Property(str, constant=True)
    def shellDir(self):
        return self._shell_dir

    def _get_clip(self):
        return QGuiApplication.clipboard().text()

    def _set_clip(self, v):
        QGuiApplication.clipboard().setText(v or "")

    clipboardText = Property(str, _get_clip, _set_clip, notify=clipboardTextChanged)

    @Property(str, constant=True)
    def hostPlatform(self):
        return sys.platform

    @Property(bool, constant=True)
    def hostCanWallpaper(self):
        return self._windowing.can_wallpaper

    def _get_wp(self):
        return self._windowing.wallpaper

    def _set_wp(self, v):
        self._windowing.set_wallpaper(bool(v))

    hostWallpaper = Property(bool, _get_wp, _set_wp, notify=hostWallpaperChanged)

    @Slot(QObject, str)
    def registerWindow(self, window, kind):
        self._windowing.adopt(window, kind)

    @Slot()
    def quit(self):
        QGuiApplication.quit()


class Region(QObject):
    """Accepted for `mask:` and `blurRegion:`; the host only looks at `item`."""
    itemChanged = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self._item = None

    def _get_item(self):
        return self._item

    def _set_item(self, v):
        self._item = v
        self.itemChanged.emit()

    item = Property(QObject, _get_item, _set_item, notify=itemChanged)


class ExclusionMode(QObject):
    class Mode(IntEnum):
        Normal = 0
        Ignore = 1
        Auto = 2

    QEnum(Mode)


# ---------------------------------------------------------------- ColorQuantizer

def median_cut(pixels, depth):
    """2^depth average colours of the boxes of a median cut."""
    boxes = [pixels]
    for _ in range(depth):
        nxt = []
        for box in boxes:
            if len(box) < 2:
                nxt.append(box)
                continue
            ranges = [max(p[c] for p in box) - min(p[c] for p in box) for c in range(3)]
            ch = ranges.index(max(ranges))
            box = sorted(box, key=lambda p: p[ch])
            mid = len(box) // 2
            nxt += [box[:mid], box[mid:]]
        boxes = nxt
    out = []
    for box in boxes:
        if not box:
            continue
        n = len(box)
        out.append(QColor(sum(p[0] for p in box) // n, sum(p[1] for p in box) // n, sum(p[2] for p in box) // n))
    return out


class ColorQuantizer(QObject):
    sourceChanged = Signal()
    depthChanged = Signal()
    rescaleSizeChanged = Signal()
    colorsChanged = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self._source = ""
        self._depth = 0
        self._rescale = 0
        self._colors = []

    def _get_source(self):
        return self._source

    def _set_source(self, v):
        v = v.toString() if isinstance(v, QUrl) else (v or "")
        if v != self._source:
            self._source = v
            self.sourceChanged.emit()
            self._run()

    source = Property(str, _get_source, _set_source, notify=sourceChanged)

    def _get_depth(self):
        return self._depth

    def _set_depth(self, v):
        self._depth = int(v)
        self.depthChanged.emit()
        self._run()

    depth = Property(int, _get_depth, _set_depth, notify=depthChanged)

    def _get_rescale(self):
        return self._rescale

    def _set_rescale(self, v):
        self._rescale = float(v)
        self.rescaleSizeChanged.emit()
        self._run()

    rescaleSize = Property(float, _get_rescale, _set_rescale, notify=rescaleSizeChanged)

    @Property(list, notify=colorsChanged)
    def colors(self):
        return self._colors

    def _run(self):
        src = self._source
        if src.startswith("file:"):
            path = QUrl(src).toLocalFile()
        elif os.path.isabs(src):
            path = src
        else:
            path = ""
        colors = []
        if path and os.path.exists(path):
            r = QImageReader(path)
            if self._rescale > 0:
                s = r.size()
                if s.isValid() and max(s.width(), s.height()) > self._rescale:
                    k = self._rescale / max(s.width(), s.height())
                    r.setScaledSize(QSize(max(1, int(s.width() * k)), max(1, int(s.height() * k))))
            img = r.read()
            if not img.isNull():
                px = []
                for y in range(img.height()):
                    for x in range(img.width()):
                        c = img.pixelColor(x, y)
                        if c.alpha() > 127:
                            px.append((c.red(), c.green(), c.blue()))
                colors = median_cut(px, max(0, self._depth))
        self._colors = colors
        self.colorsChanged.emit()


# ---------------------------------------------------------------- Quickshell.Wayland

class BackgroundEffectAttached(QObject):
    blurRegionChanged = Signal()
    windowing = None

    def __init__(self, parent=None):
        super().__init__(parent)
        self._region = None

    def _get(self):
        return self._region

    def _set(self, v):
        self._region = v
        self.blurRegionChanged.emit()
        if BackgroundEffectAttached.windowing is not None:
            BackgroundEffectAttached.windowing.request_backdrop(self.parent(), v is not None)

    blurRegion = Property(QObject, _get, _set, notify=blurRegionChanged)


@QmlAttached(BackgroundEffectAttached)
class BackgroundEffect(QObject):
    @staticmethod
    def qmlAttachedProperties(_cls, obj):
        return BackgroundEffectAttached(obj)


class WlrLayer(QObject):
    class Layer(IntEnum):
        Background = 0
        Bottom = 1
        Top = 2
        Overlay = 3

    QEnum(Layer)


class WlrKeyboardFocus(QObject):
    Focus = IntEnum("Focus", {"None": 0, "Exclusive": 1, "OnDemand": 2})
    QEnum(Focus)


class WlrLayershellAttached(QObject):
    """Layer-shell settings have no Windows meaning: kept, not used."""
    changed = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self._ns, self._layer, self._focus = "", 2, 0

    def _g_ns(self):
        return self._ns

    def _s_ns(self, v):
        self._ns = v
        self.changed.emit()

    def _g_layer(self):
        return self._layer

    def _s_layer(self, v):
        self._layer = int(v)
        self.changed.emit()

    def _g_focus(self):
        return self._focus

    def _s_focus(self, v):
        self._focus = int(v)
        self.changed.emit()

    namespace = Property(str, _g_ns, _s_ns, notify=changed)
    layer = Property(int, _g_layer, _s_layer, notify=changed)
    keyboardFocus = Property(int, _g_focus, _s_focus, notify=changed)


@QmlAttached(WlrLayershellAttached)
class WlrLayershell(QObject):
    @staticmethod
    def qmlAttachedProperties(_cls, obj):
        return WlrLayershellAttached(obj)


# ---------------------------------------------------------------- Quickshell.Hyprland (absent on Windows)

class ObjectList(QObject):
    valuesChanged = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self._values = []

    @Property(list, notify=valuesChanged)
    def values(self):
        return self._values

    def set(self, values):
        self._values = list(values)
        self.valuesChanged.emit()


class HyprlandToplevel(QObject):
    pass


class HyprlandHost(QObject):
    def __init__(self):
        super().__init__()
        self._toplevels = ObjectList(self)

    @Property(QObject, constant=True)
    def toplevels(self):
        return self._toplevels

    @Slot()
    def refreshWorkspaces(self):
        pass

    @Slot()
    def refreshMonitors(self):
        pass

    @Slot()
    def refreshToplevels(self):
        pass


# ---------------------------------------------------------------- registration

_keep = []


def qml(name):
    return QUrl.fromLocalFile(os.path.join(QML_DIR, name + ".qml"))


def register(shell_dir, windowing):
    BackgroundEffectAttached.windowing = windowing

    QuickshellHost.shell_dir = shell_dir
    QuickshellHost.windowing = windowing
    hy = HyprlandHost()
    _keep.append(hy)

    qmlRegisterType(QuickshellHost, "AfterglowHost", 1, 0, "QuickshellBase")
    qmlRegisterSingletonType(qml("Quickshell"), "Quickshell", 1, 0, "Quickshell")
    for name in ("ShellRoot", "Singleton", "Scope", "FloatingWindow", "PanelWindow", "Variants"):
        qmlRegisterType(qml(name), "Quickshell", 1, 0, name)
    qmlRegisterType(Region, "Quickshell", 1, 0, "Region")
    qmlRegisterType(ColorQuantizer, "Quickshell", 1, 0, "ColorQuantizer")
    qmlRegisterUncreatableType(QScreen, "Quickshell", 1, 0, "ShellScreen", "screens come from Quickshell.screens")
    qmlRegisterUncreatableType(ExclusionMode, "Quickshell", 1, 0, "ExclusionMode", "enum")

    qmlRegisterType(qml("ClippingRectangle"), "Quickshell.Widgets", 1, 0, "ClippingRectangle")

    qmlRegisterType(BackgroundEffect, "Quickshell.Wayland", 1, 0, "BackgroundEffect")
    qmlRegisterType(WlrLayershell, "Quickshell.Wayland", 1, 0, "WlrLayershell")
    qmlRegisterUncreatableType(WlrLayer, "Quickshell.Wayland", 1, 0, "WlrLayer", "enum")
    qmlRegisterUncreatableType(WlrKeyboardFocus, "Quickshell.Wayland", 1, 0, "WlrKeyboardFocus", "enum")

    qmlRegisterSingletonInstance(HyprlandHost, "Quickshell.Hyprland", 1, 0, "Hyprland", hy)
    qmlRegisterUncreatableType(HyprlandToplevel, "Quickshell.Hyprland", 1, 0, "HyprlandToplevel", "not on Windows")
