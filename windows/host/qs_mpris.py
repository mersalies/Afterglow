"""Quickshell.Services.Mpris on Windows: the players come from the system media
sessions (GlobalSystemMediaTransportControls) — the same list the volume flyout
shows: Spotify, browsers (YouTube Music, VK, Yandex Music in a tab), the
Yandex Music app, Media Player, AIMP, and so on.

Needs the pywinrt packages (see windows/requirements.txt). Without them, or on
other systems, the player list stays empty and Afterglow still plays its own
queue."""

import asyncio
import datetime
import hashlib
import os
import sys
import threading
import time

from PySide6.QtCore import Property, QObject, Signal, Slot
from PySide6.QtQml import qmlRegisterSingletonInstance, qmlRegisterUncreatableType

URI = "Quickshell.Services.Mpris"


def log(*a):
    if os.environ.get("AFTERGLOW_DEBUG"):
        print("[mpris]", *a, file=sys.stderr, flush=True)


# App ids (AUMIDs) of the media sessions -> name shown, short key for the source.
KNOWN = [
    ("spotify", "Spotify", "spotify"),
    ("yandex.music", "Яндекс Музыка", "yandex"),
    ("yandexmusic", "Яндекс Музыка", "yandex"),
    ("yandex", "Яндекс Браузер", "yandex-browser"),
    ("msedge", "Microsoft Edge", "edge"),
    ("chrome", "Google Chrome", "chrome"),
    ("308046b0af4a39cb", "Firefox", "firefox"),
    ("firefox", "Firefox", "firefox"),
    ("opera", "Opera", "opera"),
    ("brave", "Brave", "brave"),
    ("vivaldi", "Vivaldi", "vivaldi"),
    ("zunemusic", "Медиаплеер", "mediaplayer"),
    ("aimp", "AIMP", "aimp"),
    ("foobar2000", "foobar2000", "foobar2000"),
    ("vlc", "VLC", "vlc"),
    ("applemusic", "Apple Music", "apple"),
    ("tidal", "TIDAL", "tidal"),
    ("deezer", "Deezer", "deezer"),
]


def describe(aumid):
    low = (aumid or "").lower()
    for needle, name, key in KNOWN:
        if needle in low:
            return name, key
    base = low.split("!")[-1].split("_")[0].replace(".exe", "")
    base = base.split(".")[-1] or "player"
    return base.capitalize(), base


class MprisPlayer(QObject):
    """One media session, with the members Player.qml reads."""

    changed = Signal()
    positionChanged = Signal()
    volumeChanged = Signal()

    def __init__(self, key, backend, parent=None):
        super().__init__(parent)
        self._key = key
        self._backend = backend
        self._s = {}
        self._pos_seen = 0.0

    def update(self, s):
        old = self._s
        self._s = s
        if any(old.get(k) != s.get(k) for k in ("title", "artist", "album", "art", "playing", "status", "length",
                                                 "canToggle", "canNext", "canPrev", "canSeek", "shuffle", "canShuffle", "app")):
            self.changed.emit()
        if old.get("position") != s.get("position") or old.get("updated") != s.get("updated"):
            self.positionChanged.emit()

    def _g(self, k, d=None):
        return self._s.get(k, d)

    @Property(str, notify=changed)
    def identity(self):
        return describe(self._g("app", ""))[0]

    @Property(str, notify=changed)
    def dbusName(self):
        return "org.mpris.MediaPlayer2." + describe(self._g("app", ""))[1]

    @Property(str, notify=changed)
    def desktopEntry(self):
        return describe(self._g("app", ""))[1]

    @Property(str, notify=changed)
    def uniqueId(self):
        return self._key

    @Property(str, notify=changed)
    def trackTitle(self):
        return self._g("title", "")

    @Property(str, notify=changed)
    def trackArtist(self):
        return self._g("artist", "")

    @Property(str, notify=changed)
    def trackAlbum(self):
        return self._g("album", "")

    @Property(str, notify=changed)
    def trackArtUrl(self):
        return self._g("art", "")

    @Property(bool, notify=changed)
    def isPlaying(self):
        return bool(self._g("playing", False))

    @Property(float, notify=changed)
    def length(self):
        return float(self._g("length", 0.0))

    @Property(bool, notify=changed)
    def lengthSupported(self):
        return self.length > 0

    def _get_pos(self):
        pos = float(self._g("position", 0.0))
        if self._g("playing"):
            pos += max(0.0, time.time() - float(self._g("updated", time.time())))
        n = self.length
        return min(pos, n) if n > 0 else pos

    def _set_pos(self, sec):
        self._backend.command(self._key, "seek", float(sec))

    position = Property(float, _get_pos, _set_pos, notify=positionChanged)

    @Property(bool, notify=changed)
    def positionSupported(self):
        return bool(self._g("canSeek", False))

    @Property(bool, notify=changed)
    def canSeek(self):
        return bool(self._g("canSeek", False))

    @Property(bool, notify=changed)
    def canTogglePlaying(self):
        return bool(self._g("canToggle", False))

    @Property(bool, notify=changed)
    def canPlay(self):
        return bool(self._g("canToggle", False))

    @Property(bool, notify=changed)
    def canPause(self):
        return bool(self._g("canToggle", False))

    @Property(bool, notify=changed)
    def canGoNext(self):
        return bool(self._g("canNext", False))

    @Property(bool, notify=changed)
    def canGoPrevious(self):
        return bool(self._g("canPrev", False))

    @Property(bool, notify=changed)
    def canControl(self):
        return True

    @Property(bool, notify=changed)
    def shuffleSupported(self):
        return bool(self._g("canShuffle", False))

    def _get_shuffle(self):
        return bool(self._g("shuffle", False))

    def _set_shuffle(self, on):
        self._backend.command(self._key, "shuffle", bool(on))

    shuffle = Property(bool, _get_shuffle, _set_shuffle, notify=changed)

    # The media sessions have no per-app volume.
    def _get_vol(self):
        return 1.0

    def _set_vol(self, _v):
        pass

    volume = Property(float, _get_vol, _set_vol, notify=volumeChanged)

    @Property(bool, constant=True)
    def volumeSupported(self):
        return False

    @Property("QVariantMap", notify=changed)
    def metadata(self):
        return {"xesam:title": self.trackTitle, "xesam:artist": [self.trackArtist], "xesam:album": self.trackAlbum,
                "mpris:artUrl": self.trackArtUrl, "mpris:length": int(self.length * 1e6), "xesam:url": ""}

    @Slot()
    def togglePlaying(self):
        self._backend.command(self._key, "toggle")

    @Slot()
    def play(self):
        self._backend.command(self._key, "play")

    @Slot()
    def pause(self):
        self._backend.command(self._key, "pause")

    @Slot()
    def stop(self):
        self._backend.command(self._key, "stop")

    @Slot()
    def next(self):
        self._backend.command(self._key, "next")

    @Slot()
    def previous(self):
        self._backend.command(self._key, "previous")

    @Slot(float)
    def seek(self, offset):
        self._backend.command(self._key, "seek", self._get_pos() + float(offset))


class PlayerList(QObject):
    valuesChanged = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self._values = []

    @Property(list, notify=valuesChanged)
    def values(self):
        return self._values


class MprisHost(QObject):
    """`Mpris.players.values`: one MprisPlayer per media session."""
    snapshot = Signal(list)

    def __init__(self, art_dir):
        super().__init__()
        self._list = PlayerList(self)
        self._players = {}
        self.snapshot.connect(self._apply)
        self.backend = GsmtcBackend(self.snapshot, art_dir) if sys.platform == "win32" else NullBackend()
        self.backend.start()

    @Property(QObject, constant=True)
    def players(self):
        return self._list

    @Slot(list)
    def _apply(self, sessions):
        seen = set()
        changed = False
        for s in sessions:
            key = s["key"]
            seen.add(key)
            p = self._players.get(key)
            if p is None:
                p = MprisPlayer(key, self.backend, self)
                self._players[key] = p
                changed = True
            p.update(s)
        for key in list(self._players):
            if key not in seen:
                self._players.pop(key).deleteLater()
                changed = True
        if changed:
            self._list._values = list(self._players.values())
            self._list.valuesChanged.emit()


class NullBackend:
    def start(self):
        pass

    def command(self, *_a):
        pass


class GsmtcBackend:
    """Polls the media sessions on an asyncio loop in its own thread."""

    def __init__(self, signal, art_dir):
        self._signal = signal
        self._art_dir = art_dir
        self._loop = None
        self._sessions = {}
        self._art = {}

    def start(self):
        threading.Thread(target=self._thread, name="gsmtc", daemon=True).start()

    def command(self, key, what, arg=None):
        if self._loop:
            asyncio.run_coroutine_threadsafe(self._command(key, what, arg), self._loop)

    # -- worker thread

    def _thread(self):
        try:
            try:
                from winrt.windows.media.control import \
                    GlobalSystemMediaTransportControlsSessionManager as Manager
            except ImportError:
                from winsdk.windows.media.control import \
                    GlobalSystemMediaTransportControlsSessionManager as Manager
        except ImportError:
            print("Afterglow: pip install winrt-Windows.Media.Control winrt-Windows.Storage.Streams "
                  "winrt-Windows.Foundation — без них плееры Windows не видны", file=sys.stderr)
            return
        self._loop = asyncio.new_event_loop()
        asyncio.set_event_loop(self._loop)
        self._loop.run_until_complete(self._run(Manager))

    async def _run(self, Manager):
        mgr = await Manager.request_async()
        while True:
            try:
                self._signal.emit(await self._poll(mgr))
            except Exception as e:  # a session that vanished mid-read, and so on
                log("poll", e)
            await asyncio.sleep(0.5)

    async def _poll(self, mgr):
        out = []
        current = {}
        counts = {}
        for s in mgr.get_sessions():
            app = s.source_app_user_model_id or ""
            n = counts.get(app, 0)
            counts[app] = n + 1
            key = app if n == 0 else "%s#%d" % (app, n)
            current[key] = s
            info = s.get_playback_info()
            ctl = info.controls
            status = int(info.playback_status) if info.playback_status is not None else 0
            try:
                props = await s.try_get_media_properties_async()
            except Exception:
                props = None
            tl = s.get_timeline_properties()
            title = getattr(props, "title", "") or ""
            artist = getattr(props, "artist", "") or ""
            album = getattr(props, "album_title", "") or ""
            art = await self._thumbnail(key, (title, artist, album), getattr(props, "thumbnail", None))
            out.append({
                "key": key, "app": app,
                "title": title, "artist": artist, "album": album, "art": art,
                "status": status, "playing": status == 4,  # 4 = Playing
                "canToggle": bool(ctl.is_play_pause_toggle_enabled or ctl.is_play_enabled or ctl.is_pause_enabled),
                "canNext": bool(ctl.is_next_enabled), "canPrev": bool(ctl.is_previous_enabled),
                "shuffle": bool(info.is_shuffle_active), "canShuffle": bool(ctl.is_shuffle_enabled),
                "canSeek": bool(ctl.is_playback_position_enabled),
                "position": seconds(tl.position), "length": seconds(tl.end_time) - seconds(tl.start_time),
                "updated": stamp(tl.last_updated_time),
            })
        self._sessions = current
        return out

    async def _thumbnail(self, key, track, ref):
        """The cover as a file in the art cache (written once per track)."""
        if ref is None or not track[0]:
            return ""
        tag = hashlib.sha1(("%s|%s|%s|%s" % ((key,) + track)).encode("utf-8")).hexdigest()[:16]
        path = os.path.join(self._art_dir, "session-" + tag + ".img")
        if self._art.get(key, ("", ""))[0] == tag and os.path.exists(path):
            return self._art[key][1]
        if not os.path.exists(path):
            try:
                data = await read_stream(ref)
                if not data:
                    return ""
                os.makedirs(self._art_dir, exist_ok=True)
                with open(path + ".part", "wb") as f:
                    f.write(data)
                os.replace(path + ".part", path)
            except Exception as e:
                log("thumbnail", e)
                return ""
        url = "file:///" + path.replace("\\", "/").lstrip("/")
        self._art[key] = (tag, url)
        return url

    async def _command(self, key, what, arg):
        s = self._sessions.get(key)
        if s is None:
            return
        try:
            if what == "toggle":
                await s.try_toggle_play_pause_async()
            elif what == "play":
                await s.try_play_async()
            elif what == "pause":
                await s.try_pause_async()
            elif what == "stop":
                await s.try_stop_async()
            elif what == "next":
                await s.try_skip_next_async()
            elif what == "previous":
                await s.try_skip_previous_async()
            elif what == "shuffle":
                await s.try_change_shuffle_active_async(arg)
            elif what == "seek":
                await s.try_change_playback_position_async(int(max(0.0, arg) * 10_000_000))
        except Exception as e:
            log("command", what, e)


def seconds(v):
    if v is None:
        return 0.0
    if isinstance(v, datetime.timedelta):
        return v.total_seconds()
    dur = getattr(v, "duration", None)  # older projections: TimeSpan(duration=100ns ticks)
    return float(dur) / 1e7 if dur is not None else float(v)


def stamp(v):
    if isinstance(v, datetime.datetime):
        if v.tzinfo is None:
            v = v.replace(tzinfo=datetime.timezone.utc)
        t = v.timestamp()
        # Sessions that never reported a time give year 1601.
        return t if t > 0 else time.time()
    return time.time()


async def read_stream(ref):
    try:
        from winrt.windows.storage.streams import Buffer, DataReader, InputStreamOptions
    except ImportError:
        from winsdk.windows.storage.streams import Buffer, DataReader, InputStreamOptions
    stream = await ref.open_read_async()
    size = int(stream.size)
    if size <= 0:
        return b""
    buf = Buffer(size)
    await stream.read_async(buf, size, InputStreamOptions.READ_AHEAD)
    try:
        return bytes(memoryview(buf))
    except TypeError:
        reader = DataReader.from_buffer(buf)
        data = bytearray(buf.length)
        reader.read_bytes(data)
        return bytes(data)


_keep = []


def register(art_dir):
    m = MprisHost(art_dir)
    _keep.append(m)
    qmlRegisterSingletonInstance(MprisHost, URI, 1, 0, "Mpris", m)
    qmlRegisterUncreatableType(MprisPlayer, URI, 1, 0, "MprisPlayer", "players come from Mpris.players")
    return m
