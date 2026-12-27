#!/usr/bin/env python3
"""Probe: Afterglow's edge glow on PySide6 + layer-shell-qt, without Quickshell.

    python probe/glow.py [SECONDS]        (default 20)

Needs pyside6 and layer-shell-qt. One click-through overlay per screen; screens
plugged in later get one too. Prints the frame rate of each when it ends.
"""

import os
import signal
import sys

from PySide6.QtCore import QTimer, QUrl
from PySide6.QtGui import QGuiApplication
from PySide6.QtQml import QQmlComponent, QQmlEngine

HERE = os.path.dirname(os.path.abspath(__file__))
SHADER = os.path.join(os.path.dirname(HERE), "shaders", "edge.frag.qsb")


def main():
    seconds = float(sys.argv[1]) if len(sys.argv) > 1 else 20
    # Python sees Ctrl+C only when its own code runs, which is almost never here:
    # let the system end the program at once.
    signal.signal(signal.SIGINT, signal.SIG_DFL)
    app = QGuiApplication(sys.argv[:1])
    app.setQuitOnLastWindowClosed(False)
    engine = QQmlEngine()
    component = QQmlComponent(engine, QUrl.fromLocalFile(os.path.join(HERE, "Glow.qml")))
    if component.isError():
        sys.exit("\n".join(e.toString() for e in component.errors()))
    windows = {}

    def add(screen):
        w = component.createWithInitialProperties({"shader": QUrl.fromLocalFile(SHADER).toString()})
        w.setScreen(screen)
        w.setGeometry(screen.geometry())
        w.show()
        windows[screen.name()] = w

    def remove(screen):
        w = windows.pop(screen.name(), None)
        if w:
            w.close()
            w.deleteLater()

    for s in app.screens():
        add(s)
    app.screenAdded.connect(add)
    app.screenRemoved.connect(remove)

    def finish():
        for name, w in windows.items():
            print("%s: %.0f fps" % (name, w.property("frames") / seconds), flush=True)
        app.quit()

    QTimer.singleShot(int(seconds * 1000), finish)
    app.exec()
    windows.clear()


if __name__ == "__main__":
    main()
