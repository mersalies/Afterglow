"""One Afterglow at a time, and commands from the command line.

`Afterglow.exe toggle` (or next, previous, glow, lyrics, window, wallpaper,
mode, show, quit) finds the running copy through a local socket and hands it
the command; a second plain start just brings the window up."""

import getpass

from PySide6.QtCore import QObject
from PySide6.QtNetwork import QLocalServer, QLocalSocket

# Functions of the IpcHandler in shell.qml.
QML_COMMANDS = {"toggle", "next", "previous", "glow", "lyrics", "lyricsEarlier", "lyricsLater", "lyricsReset", "pickLyrics"}
HOST_COMMANDS = {"window", "wallpaper", "mode", "show", "quit"}
COMMANDS = QML_COMMANDS | HOST_COMMANDS


def server_name():
    try:
        user = getpass.getuser()
    except Exception:
        user = "user"
    return "afterglow-" + "".join(c for c in user if c.isalnum())


def send(command, timeout=800):
    """Hand `command` to a running Afterglow. False when none is running."""
    s = QLocalSocket()
    s.connectToServer(server_name())
    if not s.waitForConnected(timeout):
        return False
    s.write((command + "\n").encode("utf-8"))
    s.flush()
    s.waitForBytesWritten(timeout)
    s.disconnectFromServer()
    return True


class Server(QObject):
    def __init__(self, handler):
        super().__init__()
        self._handler = handler
        self._server = QLocalServer(self)
        self._server.setSocketOptions(QLocalServer.SocketOption.UserAccessOption)
        name = server_name()
        if not self._server.listen(name):
            # A crashed copy left its socket behind (Unix): take it over.
            QLocalServer.removeServer(name)
            self._server.listen(name)
        self._server.newConnection.connect(self._accept)

    def _accept(self):
        while self._server.hasPendingConnections():
            c = self._server.nextPendingConnection()
            c.readyRead.connect(lambda c=c: self._read(c))
            c.disconnected.connect(c.deleteLater)

    def _read(self, c):
        while c.canReadLine():
            cmd = bytes(c.readLine()).decode("utf-8", "replace").strip()
            if cmd in COMMANDS:
                self._handler(cmd)
