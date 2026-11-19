#!/usr/bin/env python3
"""Package Afterglow for Windows into windows/dist/Afterglow/Afterglow.exe.

    pip install -r windows/requirements.txt
    python windows/build.py

The QML app goes inside as app/ (with its generated qmldir); the Python
helpers run through Afterglow.exe itself (`Afterglow.exe --py script.py`), so
the target machine needs no Python. yt-dlp.exe is looked up on PATH
(winget install yt-dlp) or bundled next to the exe if found in windows/bin/."""

import os
import shutil
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
BUILD = os.path.join(HERE, "build")
sys.path.insert(0, HERE)
from host import stage  # noqa: E402


def icon(path):
    """afterglow.svg -> .ico for the exe."""
    from PySide6.QtGui import QGuiApplication, QIcon
    app = QGuiApplication.instance() or QGuiApplication([])  # noqa: F841
    img = QIcon(os.path.join(ROOT, "dist", "afterglow.svg")).pixmap(256, 256).toImage()
    return path if img.save(path) else None


def helper_imports():
    """Modules the helper scripts import: PyInstaller only sees afterglow.py's."""
    import re
    mods = set()
    for f in stage.HELPERS:
        with open(os.path.join(ROOT, f), encoding="utf-8") as fh:
            for m in re.finditer(r"^\s*(?:import|from)\s+([\w.]+)", fh.read(), re.M):
                mods.add(m.group(1))
    return sorted(mods - {"soundcard", "numpy"})


def main():
    import PyInstaller.__main__

    shutil.rmtree(BUILD, ignore_errors=True)
    os.makedirs(BUILD)
    app = stage.stage(ROOT, os.path.join(BUILD, "app"))
    ico = icon(os.path.join(BUILD, "afterglow.ico"))
    sep = os.pathsep
    args = [
        os.path.join(HERE, "afterglow.py"),
        "--name", "Afterglow",
        "--windowed",
        "--noconfirm",
        "--distpath", os.path.join(HERE, "dist"),
        "--workpath", os.path.join(BUILD, "work"),
        "--specpath", BUILD,
        "--add-data", app + sep + "app",
        "--add-data", os.path.join(HERE, "host", "qml") + sep + os.path.join("host", "qml"),
        "--collect-submodules", "winrt",
        "--collect-all", "soundcard",
    ]
    # The helpers import these at run time, through Afterglow.exe --py.
    for m in helper_imports():
        args += ["--hidden-import", m]
    if ico:
        args += ["--icon", ico]
    bundled = os.path.join(HERE, "bin")
    if os.path.isdir(bundled):
        for f in os.listdir(bundled):
            args += ["--add-binary", os.path.join(bundled, f) + sep + "."]
    PyInstaller.__main__.run(args)
    print("\nГотово:", os.path.join(HERE, "dist", "Afterglow", "Afterglow.exe"))


if __name__ == "__main__":
    main()
