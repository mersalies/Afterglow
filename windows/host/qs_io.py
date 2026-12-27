"""Quickshell.Io for the Windows host: Process, SplitParser, StdioCollector,
FileView, JsonAdapter, FileViewError and IpcHandler, with the behaviour the
Afterglow QML relies on."""

import codecs
import json
import os
import sys
import time
from enum import IntEnum

from PySide6.QtCore import (ClassInfo, Property, QEnum, QFileSystemWatcher, QObject, QProcess,
                            QProcessEnvironment, QTimer, Signal, Slot, QMetaObject)
from PySide6.QtQml import ListProperty, QJSValue, qmlRegisterType, qmlRegisterUncreatableType

WINDOWS = sys.platform == "win32"
URI = "Quickshell.Io"


def log(*a):
    if os.environ.get("AFTERGLOW_DEBUG"):
        print("[io]", *a, file=sys.stderr, flush=True)


def plain(v):
    """QML values (QJSValue, nested lists/maps) as plain Python for JSON."""
    if isinstance(v, QJSValue):
        v = v.toVariant()
    if isinstance(v, dict):
        return {str(k): plain(x) for k, x in v.items()}
    if isinstance(v, (list, tuple)):
        return [plain(x) for x in v]
    if hasattr(v, "name") and hasattr(v, "alpha"):  # QColor
        return v.name()
    return v


# ---------------------------------------------------------------- stream parsers

class DataStreamParser(QObject):
    def feed(self, text):
        pass

    def finish(self):
        pass


class SplitParser(DataStreamParser):
    """Emits read(data) for every piece of output between split markers (lines)."""
    read = Signal(str, arguments=["data"])
    splitMarkerChanged = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self._marker = "\n"
        self._buf = ""

    def _get_marker(self):
        return self._marker

    def _set_marker(self, v):
        self._marker = v or "\n"
        self.splitMarkerChanged.emit()

    splitMarker = Property(str, _get_marker, _set_marker, notify=splitMarkerChanged)

    def _emit(self, piece):
        if self._marker == "\n" and piece.endswith("\r"):
            piece = piece[:-1]  # Windows programs end lines with \r\n
        self.read.emit(piece)

    def feed(self, text):
        self._buf += text
        while True:
            i = self._buf.find(self._marker)
            if i < 0:
                break
            piece, self._buf = self._buf[:i], self._buf[i + len(self._marker):]
            self._emit(piece)

    def finish(self):
        if self._buf:
            piece, self._buf = self._buf, ""
            self._emit(piece)


class StdioCollector(DataStreamParser):
    """Collects all output; `text` is complete when streamFinished fires."""
    textChanged = Signal()
    waitForEndChanged = Signal()
    streamFinished = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self._text = ""
        self._parts = []
        self._wait = True

    def _get_text(self):
        return self._text

    text = Property(str, _get_text, notify=textChanged)

    def _get_wait(self):
        return self._wait

    def _set_wait(self, v):
        self._wait = bool(v)
        self.waitForEndChanged.emit()

    waitForEnd = Property(bool, _get_wait, _set_wait, notify=waitForEndChanged)

    def feed(self, text):
        self._parts.append(text)
        if not self._wait:
            self._text = "".join(self._parts).replace("\r\n", "\n")
            self.textChanged.emit()

    def finish(self):
        self._text = "".join(self._parts).replace("\r\n", "\n")
        self._parts = []
        self.textChanged.emit()
        self.streamFinished.emit()


# ---------------------------------------------------------------- Process

class Process(QObject):
    """A child process. `running = true` starts `command`, `running = false`
    kills it; output goes to the `stdout` / `stderr` parsers, then `exited`."""

    commandChanged = Signal()
    runningChanged = Signal()
    environmentChanged = Signal()
    clearEnvironmentChanged = Signal()
    workingDirectoryChanged = Signal()
    stdoutChanged = Signal()
    stderrChanged = Signal()
    processIdChanged = Signal()
    stdinEnabledChanged = Signal()
    started = Signal()
    exited = Signal(int, int, arguments=["exitCode", "exitStatus"])

    def __init__(self, parent=None):
        super().__init__(parent)
        self._command = []
        self._running = False
        self._env = {}
        self._clear_env = False
        self._cwd = ""
        self._stdout = None
        self._stderr = None
        self._proc = None
        self._pending = False
        self._stdin = False
        self._dec_out = None
        self._dec_err = None

    # -- properties

    def _get_command(self):
        return self._command

    def _set_command(self, v):
        v = plain(v) or []
        self._command = [str(x) for x in v]
        self.commandChanged.emit()

    command = Property(list, _get_command, _set_command, notify=commandChanged)

    def _get_env(self):
        return self._env

    def _set_env(self, v):
        self._env = plain(v) or {}
        self.environmentChanged.emit()

    environment = Property("QVariantMap", _get_env, _set_env, notify=environmentChanged)

    def _get_clear(self):
        return self._clear_env

    def _set_clear(self, v):
        self._clear_env = bool(v)
        self.clearEnvironmentChanged.emit()

    clearEnvironment = Property(bool, _get_clear, _set_clear, notify=clearEnvironmentChanged)

    def _get_cwd(self):
        return self._cwd

    def _set_cwd(self, v):
        self._cwd = v or ""
        self.workingDirectoryChanged.emit()

    workingDirectory = Property(str, _get_cwd, _set_cwd, notify=workingDirectoryChanged)

    def _get_stdout(self):
        return self._stdout

    def _set_stdout(self, v):
        self._stdout = v
        self.stdoutChanged.emit()

    stdout = Property(QObject, _get_stdout, _set_stdout, notify=stdoutChanged)

    def _get_stderr(self):
        return self._stderr

    def _set_stderr(self, v):
        self._stderr = v
        self.stderrChanged.emit()

    stderr = Property(QObject, _get_stderr, _set_stderr, notify=stderrChanged)

    def _get_pid(self):
        return int(self._proc.processId()) if self._proc else 0

    processId = Property(int, _get_pid, notify=processIdChanged)

    def _get_stdin(self):
        return self._stdin

    def _set_stdin(self, v):
        self._stdin = bool(v)
        self.stdinEnabledChanged.emit()

    stdinEnabled = Property(bool, _get_stdin, _set_stdin, notify=stdinEnabledChanged)

    def _get_running(self):
        return self._running

    def _set_running(self, v):
        v = bool(v)
        if v == self._running:
            return
        if v:
            # Deferred: a QML object sets `running` and `command` in any order.
            self._running = True
            self._pending = True
            self.runningChanged.emit()
            QTimer.singleShot(0, self._launch)
        else:
            self._stop()

    running = Property(bool, _get_running, _set_running, notify=runningChanged)

    # -- lifecycle

    def _environment(self):
        env = QProcessEnvironment() if self._clear_env else QProcessEnvironment.systemEnvironment()
        env.insert("PYTHONIOENCODING", "utf-8")
        env.insert("PYTHONUTF8", "1")
        for k, v in self._env.items():
            if v is None:
                env.remove(k)
            else:
                env.insert(k, str(v))
        return env

    def _launch(self):
        if not self._pending:
            return
        self._pending = False
        if not self._command:
            log("empty command")
            self._running = False
            self.runningChanged.emit()
            return
        p = QProcess(self)
        p.setProgram(self._command[0])
        p.setArguments(self._command[1:])
        p.setProcessEnvironment(self._environment())
        if self._cwd:
            p.setWorkingDirectory(self._cwd)
        if WINDOWS:
            hide_console(p)
        if not self._stdin:
            p.setStandardInputFile(QProcess.nullDevice())
        self._dec_out = codecs.getincrementaldecoder("utf-8")("replace")
        self._dec_err = codecs.getincrementaldecoder("utf-8")("replace")
        p.readyReadStandardOutput.connect(lambda p=p: self._read(p, False))
        p.readyReadStandardError.connect(lambda p=p: self._read(p, True))
        p.finished.connect(lambda code, status, p=p: self._finished(p, code, int(status.value) if hasattr(status, "value") else int(status)))
        p.errorOccurred.connect(lambda err, p=p: self._error(p, err))
        p.started.connect(self.started)
        p.started.connect(self.processIdChanged)
        self._proc = p
        log("start", self._command)
        p.start()

    def _read(self, p, err):
        if p is not self._proc:
            return
        data = bytes(p.readAllStandardError() if err else p.readAllStandardOutput())
        text = (self._dec_err if err else self._dec_out).decode(data)
        parser = self._stderr if err else self._stdout
        if parser is not None and text:
            parser.feed(text)

    def _flush(self, p):
        self._read(p, False)
        self._read(p, True)
        for parser, dec in ((self._stdout, self._dec_out), (self._stderr, self._dec_err)):
            if parser is not None:
                tail = dec.decode(b"", final=True) if dec else ""
                if tail:
                    parser.feed(tail)
                parser.finish()

    def _finished(self, p, code, status):
        if p is not self._proc:
            return
        self._flush(p)
        self._proc = None
        p.deleteLater()
        self._running = False
        self.runningChanged.emit()
        log("exit", code, self._command[:3])
        self.exited.emit(code, status)

    def _error(self, p, err):
        if err == QProcess.ProcessError.FailedToStart and p is self._proc:
            log("failed to start", self._command[:1])
            self._flush(p)
            self._proc = None
            p.deleteLater()
            self._running = False
            self.runningChanged.emit()
            self.exited.emit(127, 1)  # like a shell that cannot find the program

    def _stop(self):
        self._pending = False
        p = self._proc
        if p is None:
            self._running = False
            self.runningChanged.emit()
            return
        p.kill()
        if not p.waitForFinished(1000) and p is self._proc:
            # Did not report back in time: let it go and finish here.
            self._proc = None
            self._running = False
            self.runningChanged.emit()
            self.exited.emit(-1, 1)

    @Slot(int)
    def signal(self, _sig):
        if self._proc:
            self._proc.terminate()

    @Slot(str)
    def write(self, data):
        if self._proc:
            self._proc.write(data.encode("utf-8"))

    @Slot()
    def startDetached(self):
        if self._command:
            QProcess.startDetached(self._command[0], self._command[1:], self._cwd)


def hide_console(p):
    """Console programs (python.exe, yt-dlp.exe) would flash a black window."""
    try:
        def modifier(args):
            args.flags |= 0x08000000  # CREATE_NO_WINDOW
        p.setCreateProcessArgumentsModifier(modifier)
    except Exception:
        pass


# ---------------------------------------------------------------- FileView + JsonAdapter

class FileViewError(QObject):
    class Error(IntEnum):
        Success = 0
        Unknown = 1
        FileNotFound = 2
        PermissionDenied = 3
        NotAFile = 4

    QEnum(Error)


class JsonAdapter(QObject):
    """Its QML-declared properties are the JSON file's keys."""
    adapterUpdated = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self._hooked = False
        self._quiet = 0

    def props(self):
        mo = self.metaObject()
        start = JsonAdapter.staticMetaObject.propertyCount()
        return [mo.property(i) for i in range(start, mo.propertyCount())]

    def hook(self):
        if self._hooked:
            return
        self._hooked = True
        mo = self.metaObject()
        slot = mo.method(mo.indexOfSlot("_changed()"))
        for p in self.props():
            if p.hasNotifySignal():
                QObject.connect(self, p.notifySignal(), self, slot)

    @Slot()
    def _changed(self):
        if not self._quiet:
            self.adapterUpdated.emit()

    def to_json(self):
        return {p.name(): plain(self.property(p.name())) for p in self.props()}

    def load(self, data):
        if not isinstance(data, dict):
            return
        self._quiet += 1
        try:
            for p in self.props():
                if p.name() in data:
                    self.setProperty(p.name(), data[p.name()])
        finally:
            self._quiet -= 1


@ClassInfo(DefaultProperty="data")
class FileView(QObject):
    """A file on disk: text(), setText(), reload(); a JsonAdapter child keeps
    its properties in sync with the file's JSON (writeAdapter() saves them)."""

    pathChanged = Signal()
    watchChangesChanged = Signal()
    loaded = Signal()
    loadFailed = Signal(int, arguments=["error"])
    fileChanged = Signal()
    adapterUpdated = Signal()
    saved = Signal()
    saveFailed = Signal(int, arguments=["error"])
    textChanged = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self._path = ""
        self._text = ""
        self._watch = False
        self._children = []
        self._adapter = None
        self._watcher = None
        self._load_timer = QTimer(self, singleShot=True, interval=0)
        self._load_timer.timeout.connect(self._load)
        self._self_write = 0.0

    def _append(self, obj):
        self._children.append(obj)
        if isinstance(obj, JsonAdapter):
            self._adapter = obj
            obj.adapterUpdated.connect(self.adapterUpdated)
            QTimer.singleShot(0, obj.hook)

    def _count(self):
        return len(self._children)

    def _at(self, i):
        return self._children[i]

    data = ListProperty(QObject, append=_append, count=_count, at=_at)

    def _get_path(self):
        return self._path

    def _set_path(self, v):
        v = (v or "").replace("file://", "", 1) if (v or "").startswith("file://") else (v or "")
        if v == self._path:
            return
        self._path = v
        self.pathChanged.emit()
        self._rewatch()
        if v:
            self._load_timer.start()

    path = Property(str, _get_path, _set_path, notify=pathChanged)

    def _get_watch(self):
        return self._watch

    def _set_watch(self, v):
        self._watch = bool(v)
        self.watchChangesChanged.emit()
        self._rewatch()

    watchChanges = Property(bool, _get_watch, _set_watch, notify=watchChangesChanged)

    # Accepted and ignored (loading is always quick here).
    def _noop_get(self):
        return False

    def _noop_set(self, _v):
        pass

    blockLoading = Property(bool, _noop_get, _noop_set)
    blockWrites = Property(bool, _noop_get, _noop_set)
    atomicWrites = Property(bool, _noop_get, _noop_set)
    printErrors = Property(bool, _noop_get, _noop_set)
    preload = Property(bool, _noop_get, _noop_set)

    def _rewatch(self):
        if not self._watch or not self._path:
            if self._watcher:
                self._watcher.deleteLater()
                self._watcher = None
            return
        if self._watcher is None:
            self._watcher = QFileSystemWatcher(self)
            self._watcher.fileChanged.connect(self._on_disk_change)
            self._watcher.directoryChanged.connect(self._on_disk_change)
        old = self._watcher.files() + self._watcher.directories()
        if old:
            self._watcher.removePaths(old)
        if os.path.exists(self._path):
            self._watcher.addPath(self._path)
        d = os.path.dirname(self._path)
        if os.path.isdir(d):
            self._watcher.addPath(d)

    def _on_disk_change(self, _p=""):
        # Editors (and our own atomic writes) replace the file: watch the new one.
        if self._watcher and os.path.exists(self._path) and self._path not in self._watcher.files():
            self._watcher.addPath(self._path)
        try:
            body = open(self._path, encoding="utf-8").read()
        except OSError:
            return
        if body != self._text:
            self.fileChanged.emit()

    def _load(self):
        p = self._path
        if not p:
            return
        if not os.path.exists(p):
            log("missing", p)
            self.loadFailed.emit(int(FileViewError.Error.FileNotFound))
            return
        if not os.path.isfile(p):
            self.loadFailed.emit(int(FileViewError.Error.NotAFile))
            return
        try:
            with open(p, encoding="utf-8") as f:
                self._text = f.read()
        except PermissionError:
            self.loadFailed.emit(int(FileViewError.Error.PermissionDenied))
            return
        except (OSError, UnicodeDecodeError):
            self.loadFailed.emit(int(FileViewError.Error.Unknown))
            return
        if self._adapter is not None:
            self._adapter.hook()
            try:
                self._adapter.load(json.loads(self._text) if self._text.strip() else {})
            except ValueError:
                log("bad json", p)
        self.textChanged.emit()
        self.loaded.emit()

    def _write(self, body):
        p = self._path
        try:
            os.makedirs(os.path.dirname(p), exist_ok=True)
            tmp = p + ".tmp"
            with open(tmp, "w", encoding="utf-8", newline="\n") as f:
                f.write(body)
            os.replace(tmp, p)
        except OSError as e:
            log("save failed", p, e)
            self.saveFailed.emit(int(FileViewError.Error.PermissionDenied if isinstance(e, PermissionError)
                                     else FileViewError.Error.Unknown))
            return
        self._text = body
        self._rewatch()
        self.saved.emit()

    @Slot(result=str)
    def text(self):
        return self._text

    @Slot(str)
    def setText(self, body):
        self._write(body)

    @Slot()
    def reload(self):
        self._load()

    @Slot()
    def writeAdapter(self):
        if self._adapter is not None and self._path:
            self._write(json.dumps(self._adapter.to_json(), ensure_ascii=False, indent=2))


# ---------------------------------------------------------------- IpcHandler

class IpcHandler(QObject):
    """`afterglow <fn>` from the command line calls function fn of the handler
    with that target (see host/ipc.py)."""
    registry = {}

    targetChanged = Signal()
    enabledChanged = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self._target = ""
        self._enabled = True

    def _get_target(self):
        return self._target

    def _set_target(self, v):
        if IpcHandler.registry.get(self._target) is self:
            del IpcHandler.registry[self._target]
        self._target = v or ""
        if self._target:
            IpcHandler.registry[self._target] = self
        self.targetChanged.emit()

    target = Property(str, _get_target, _set_target, notify=targetChanged)

    def _get_enabled(self):
        return self._enabled

    def _set_enabled(self, v):
        self._enabled = bool(v)
        self.enabledChanged.emit()

    enabled = Property(bool, _get_enabled, _set_enabled, notify=enabledChanged)

    @staticmethod
    def call(target, fn):
        h = IpcHandler.registry.get(target)
        if h is None or not h._enabled:
            return False
        return bool(QMetaObject.invokeMethod(h, fn))


def register():
    for cls in (Process, SplitParser, StdioCollector, FileView, JsonAdapter, IpcHandler):
        qmlRegisterType(cls, URI, 1, 0, cls.__name__)
    qmlRegisterUncreatableType(DataStreamParser, URI, 1, 0, "DataStreamParser", "abstract")
    qmlRegisterUncreatableType(FileViewError, URI, 1, 0, "FileViewError", "enum")
