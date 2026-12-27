#!/usr/bin/env python3
"""Afterglow for Windows: runs the same QML as the Linux (Quickshell) build,
with the Quickshell types provided by the PySide6 host in host/.

    python windows/afterglow.py                 start (or bring up the running copy)
    python windows/afterglow.py --mode wallpaper  start as the desktop wallpaper
    python windows/afterglow.py toggle|next|previous|glow|lyrics
    python windows/afterglow.py window|wallpaper|mode|show|quit

Packaged (windows/build.py) the same commands go to Afterglow.exe.
"""

import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
FROZEN = getattr(sys, "frozen", False)


def run_helper(argv):
    """`Afterglow.exe --py script.py args`: the packaged app runs the Python
    helpers (catalog.py, sysutil.py, ...) with its own interpreter."""
    import runpy
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8")
        except Exception:
            pass
    script, sys.argv = argv[0], argv
    sys.path.insert(0, os.path.dirname(os.path.abspath(script)))
    runpy.run_path(script, run_name="__main__")
    sys.exit(0)


if len(sys.argv) > 2 and sys.argv[1] == "--py":
    run_helper(sys.argv[2:])

import argparse  # noqa: E402

from PySide6.QtCore import QCoreApplication, Qt, QUrl  # noqa: E402
from PySide6.QtGui import QAction, QColor, QIcon, QPainter, QPixmap  # noqa: E402
from PySide6.QtQml import QQmlApplicationEngine  # noqa: E402
from PySide6.QtQuick import QQuickWindow, QSGRendererInterface  # noqa: E402
from PySide6.QtWidgets import QApplication, QMenu, QSystemTrayIcon  # noqa: E402

sys.path.insert(0, HERE)
from host import autostart, ipc, qs_core, qs_io, qs_mpris, stage, windowing  # noqa: E402


# ---------------------------------------------------------------- folders (as in Platform.qml)

def windows_paths():
    return sys.platform == "win32" or os.environ.get("AFTERGLOW_PLATFORM") == "windows"


def folders():
    home = os.path.expanduser("~")
    if windows_paths():
        roaming = os.environ.get("APPDATA") or os.path.join(home, "AppData", "Roaming")
        local = os.environ.get("LOCALAPPDATA") or os.path.join(home, "AppData", "Local")
        return os.path.join(roaming, "afterglow"), os.path.join(local, "afterglow", "cache"), os.path.join(local, "afterglow")
    config = os.path.join(os.environ.get("XDG_CONFIG_HOME") or os.path.join(home, ".config"), "afterglow")
    cache = os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.join(home, ".cache"), "afterglow")
    return config, cache, os.path.join(cache, "host")


def app_source():
    """The QML app: next to the exe when packaged, the repository otherwise."""
    if FROZEN:
        return os.path.join(getattr(sys, "_MEIPASS", os.path.dirname(sys.executable)), "app")
    return os.path.dirname(HERE)


# ---------------------------------------------------------------- tray

def tray_icon(app_dir):
    icon = QIcon(os.path.join(app_dir, "dist", "afterglow.svg"))
    if not icon.isNull() and icon.availableSizes() or not icon.pixmap(32).isNull():
        return icon
    pm = QPixmap(64, 64)
    pm.fill(Qt.transparent)
    p = QPainter(pm)
    p.setRenderHint(QPainter.Antialiasing)
    p.setBrush(QColor("#ff7a59"))
    p.setPen(Qt.NoPen)
    p.drawEllipse(6, 6, 52, 52)
    p.end()
    return QIcon(pm)


def make_tray(app, app_dir, run, win):
    if not QSystemTrayIcon.isSystemTrayAvailable():
        return None
    tray = QSystemTrayIcon(tray_icon(app_dir), app)
    tray.setToolTip("Afterglow")
    menu = QMenu()

    def item(text, cmd):
        a = QAction(text, menu)
        a.triggered.connect(lambda: run(cmd))
        menu.addAction(a)
        return a

    item("Показать окно", "show")
    wp = item("Обои рабочего стола", "mode")
    wp.setCheckable(True)
    wp.setEnabled(win.can_wallpaper)
    wp.setChecked(win.wallpaper)
    win.wallpaperChanged.connect(lambda: wp.setChecked(win.wallpaper))
    menu.addSeparator()
    item("Пауза / воспроизведение", "toggle")
    item("Следующий трек", "next")
    item("Предыдущий трек", "previous")
    menu.addSeparator()
    item("Подсветка экрана", "glow")
    item("Текст песни", "lyrics")
    menu.addSeparator()
    if autostart.available():
        auto = QAction("Запускать вместе с Windows", menu)
        auto.setCheckable(True)
        auto.setChecked(autostart.enabled())
        auto.toggled.connect(autostart.set_enabled)
        menu.addAction(auto)
    item("Выйти", "quit")
    tray.setContextMenu(menu)
    tray.activated.connect(lambda reason: run("show") if reason == QSystemTrayIcon.ActivationReason.Trigger else None)
    tray.show()
    tray._menu = menu  # keep the menu alive
    return tray


# ---------------------------------------------------------------- main

def main():
    ap = argparse.ArgumentParser(prog="afterglow", description="Afterglow music companion")
    ap.add_argument("command", nargs="?", choices=sorted(ipc.COMMANDS), help="send a command to the running Afterglow")
    ap.add_argument("--mode", choices=("window", "wallpaper"), help="start as a window or as the desktop wallpaper")
    ap.add_argument("--app-dir", help="QML app folder (default: the repository / the packaged copy)")
    args = ap.parse_args()

    QCoreApplication.setOrganizationName("afterglow")
    QCoreApplication.setApplicationName("afterglow")
    QCoreApplication.setAttribute(Qt.AA_ShareOpenGLContexts)
    rhi = os.environ.get("AFTERGLOW_RHI", "")
    apis = {"opengl": QSGRendererInterface.GraphicsApi.OpenGL, "d3d11": QSGRendererInterface.GraphicsApi.Direct3D11,
            "d3d12": QSGRendererInterface.GraphicsApi.Direct3D12, "vulkan": QSGRendererInterface.GraphicsApi.Vulkan,
            "software": QSGRendererInterface.GraphicsApi.Software}
    if rhi in apis:
        QQuickWindow.setGraphicsApi(apis[rhi])

    app = QApplication(sys.argv)
    app.setQuitOnLastWindowClosed(False)
    app.setDesktopFileName("afterglow")

    # Already running: hand over the command (or just show it) and leave.
    if ipc.send(args.command or (args.mode or "show")):
        return 0
    if args.command and args.command not in ("show", "window", "wallpaper", "mode"):
        print("Afterglow is not running", file=sys.stderr)
        return 1

    if FROZEN:
        # yt-dlp.exe and ffmpeg.exe may come bundled next to Afterglow.exe.
        here = [getattr(sys, "_MEIPASS", ""), os.path.dirname(sys.executable)]
        os.environ["PATH"] = os.pathsep.join([p for p in here if p] + [os.environ.get("PATH", "")])

    config_dir, cache_dir, host_dir = folders()
    app_dir = stage.stage(args.app_dir or app_source(), os.path.join(host_dir, "app"))

    # The helpers run with this interpreter: python.exe from source, Afterglow.exe packaged.
    os.environ.setdefault("AFTERGLOW_PYTHON", sys.executable)
    if FROZEN:
        os.environ.setdefault("AFTERGLOW_PYTHON_ARGS", "--py")

    start_mode = args.mode or (args.command if args.command in ("window", "wallpaper") else None)
    win = windowing.Windowing(config_dir, start_mode)
    qs_core.register(app_dir, win)
    qs_io.register()
    qs_mpris.register(os.path.join(cache_dir, "art"))

    engine = QQmlApplicationEngine()
    engine.warnings.connect(lambda ws: [print(w.toString(), file=sys.stderr) for w in ws])
    engine.load(QUrl.fromLocalFile(os.path.join(app_dir, "shell.qml")))
    if not engine.rootObjects():
        print("Afterglow: shell.qml failed to load", file=sys.stderr)
        return 1

    def run(cmd):
        if cmd in ipc.QML_COMMANDS:
            qs_io.IpcHandler.call("afterglow", cmd)
        elif cmd == "show":
            win.show_main()
        elif cmd == "mode":
            win.toggle()
        elif cmd in ("window", "wallpaper"):
            win.set_wallpaper(cmd == "wallpaper")
        elif cmd == "quit":
            app.quit()

    server = ipc.Server(run)  # noqa: F841 (kept alive by this frame)
    tray = make_tray(app, app_dir, run, win)  # noqa: F841

    # Development: AFTERGLOW_SNAPSHOT=out.png saves the window after a few seconds and quits.
    snap = os.environ.get("AFTERGLOW_SNAPSHOT")
    if snap:
        from PySide6.QtCore import QTimer

        def shoot():
            if win.floating:
                win.floating[0].grabWindow().save(snap)
            app.quit()
        QTimer.singleShot(int(os.environ.get("AFTERGLOW_SNAPSHOT_DELAY", "5000")), shoot)
    return app.exec()


if __name__ == "__main__":
    sys.exit(main())
