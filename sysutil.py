#!/usr/bin/env python3
"""Afterglow's system helper for platforms without a POSIX shell (Windows).

On Linux the QML calls sh, du, find, curl and cava directly. On Windows the same
jobs go through this script, which needs nothing but the standard library
(the spectrum needs numpy and soundcard, both optional). Paths are printed with
forward slashes, the way the QML side stores them.

    sysutil.py mkdir DIR
    sysutil.py measure CACHE_DIR                       -> "clips N" / "audio N" / "art N" (bytes)
    sysutil.py prune CACHE_DIR CLIPS AUDIO ART         limits in bytes
    sysutil.py clear CACHE_DIR
    sysutil.py fetch DIR ID URL FORMAT COOKIES LIMIT CHUNK [--no-playlist]
                                                       -> path of the cached file
    sysutil.py cache-art DIR DST SRC LIMIT             SRC: http(s) URL or local file -> path
    sysutil.py find-lyrics DIR                         -> *.lrc / *.txt up to 3 levels deep
    sysutil.py cat FILE
    sysutil.py timeout SECONDS CMD...                  run CMD, kill it after SECONDS
    sysutil.py open URL                                open with the default handler
    sysutil.py spectrum BARS                           cava-style "v;v;...;" lines, 0..1000
"""

import os
import shutil
import subprocess
import sys
import time
import urllib.request

WINDOWS = os.name == "nt"
NO_WINDOW = 0x08000000 if WINDOWS else 0  # CREATE_NO_WINDOW: no console flashing up


def out(path):
    print(str(path).replace("\\", "/"), flush=True)


def mkdir(d):
    os.makedirs(d, exist_ok=True)


def dir_size(d):
    total = 0
    for root, _dirs, files in os.walk(d):
        for f in files:
            try:
                total += os.path.getsize(os.path.join(root, f))
            except OSError:
                pass
    return total


def prune(d, limit):
    """Keep folder d under limit bytes: newest files stay, oldest go first."""
    try:
        entries = [e for e in os.scandir(d) if e.is_file() and not e.name.endswith(".part")]
    except OSError:
        return
    entries.sort(key=lambda e: e.stat().st_mtime, reverse=True)
    total = 0
    for e in entries:
        try:
            total += e.stat().st_size
            if total > limit:
                os.remove(e.path)
        except OSError:
            pass


def sweep_parts(dirs, age=3600):
    """Downloads abandoned half-way (older than an hour)."""
    now = time.time()
    for d in dirs:
        try:
            for e in os.scandir(d):
                if ".part" in e.name and now - e.stat().st_mtime > age:
                    try:
                        os.remove(e.path)
                    except OSError:
                        pass
        except OSError:
            pass


def touch(p):
    try:
        os.utime(p, None)
    except OSError:
        pass


def cached(d, ident):
    try:
        for e in os.scandir(d):
            if e.is_file() and e.name.startswith(ident + ".") and not e.name.endswith(".part") and ".part-" not in e.name:
                return e.path
    except OSError:
        pass
    return ""


def cmd_fetch(d, ident, url, fmt, cookies, limit, chunk, *flags):
    mkdir(d)
    f = cached(d, ident)
    err = ""
    if not f:
        # --fallback=QUERY: what to fetch instead when the link is DRM-locked
        # (SoundCloud label tracks): the same song found on YouTube.
        fallback = next((x[len("--fallback="):] for x in flags if x.startswith("--fallback=")), "")
        base = ["yt-dlp", "--no-warnings", "-q"]
        if cookies:
            base += ["--cookies-from-browser", cookies]
        tail = ["-N", "8", "--http-chunk-size", chunk, "-f", fmt, "-o", os.path.join(d, ident + ".%(ext)s")]
        args = base + (["--no-playlist"] if "--no-playlist" in flags else []) + tail + [url]
        run = subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
                             text=True, errors="replace", creationflags=NO_WINDOW)
        err = (run.stderr or "").strip()
        if run.returncode != 0:
            if not (fallback and "DRM protected" in err):
                sys.stderr.write(err + "\n")
                return 1
            # The search runs without cookies, for the same reason the QML retry does.
            alt = subprocess.run(["yt-dlp", "--no-warnings", "-q", "--match-filter", "duration<900", "--max-downloads", "1"] + tail + [fallback],
                                 stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                                 creationflags=NO_WINDOW)
            if alt.returncode not in (0, 101):
                sys.stderr.write(err + "\n")
                return 1
            if cached(d, ident):
                out("via youtube")
        f = cached(d, ident)
    if not f:
        if err:
            sys.stderr.write(err + "\n")
        return 1
    touch(f)
    prune(d, int(limit))
    out(f)
    return 0


def cmd_cache_art(d, dst, src, limit):
    mkdir(d)
    remote = src.startswith("http")
    if not remote:
        # A player's file may be reused for another cover: its time stamp goes in the name.
        try:
            dst = "%s-%d" % (dst, int(os.path.getmtime(src)))
        except OSError:
            dst += "-0"
    if not (os.path.exists(dst) and os.path.getsize(dst) > 0):
        part = dst + ".part"
        try:
            if remote:
                req = urllib.request.Request(src, headers={"User-Agent": "Mozilla/5.0"})
                with urllib.request.urlopen(req, timeout=15) as r, open(part, "wb") as w:
                    shutil.copyfileobj(r, w)
            else:
                shutil.copyfile(src, part)
            os.replace(part, dst)
        except Exception:
            try:
                os.remove(part)
            except OSError:
                pass
            return 1
    touch(dst)
    prune(d, int(limit))
    out(dst)
    return 0


def cmd_find_lyrics(d):
    mkdir(d)
    for root, dirs, files in os.walk(d, followlinks=True):
        rel = os.path.relpath(root, d)
        depth = 0 if rel == "." else len(rel.replace("\\", "/").split("/"))
        if depth >= 2:
            dirs[:] = []
        for f in files:
            if f.lower().endswith((".lrc", ".txt")):
                out(os.path.join(root, f))
    return 0


def cmd_timeout(secs, *cmd):
    try:
        r = subprocess.run(list(cmd), stdin=subprocess.DEVNULL, capture_output=True,
                           timeout=float(secs), creationflags=NO_WINDOW)
    except subprocess.TimeoutExpired:
        return 124
    except OSError:
        return 127
    sys.stdout.buffer.write(r.stdout)
    sys.stdout.flush()
    return r.returncode


def cmd_power():
    """Prints "battery saver": 1/0 each, from GetSystemPowerStatus (Windows) or sysfs."""
    on_battery = saver = 0
    if WINDOWS:
        import ctypes

        class Status(ctypes.Structure):
            _fields_ = [("ac", ctypes.c_ubyte), ("flag", ctypes.c_ubyte), ("percent", ctypes.c_ubyte),
                        ("saver", ctypes.c_ubyte), ("life", ctypes.c_ulong), ("full", ctypes.c_ulong)]
        st = Status()
        if ctypes.windll.kernel32.GetSystemPowerStatus(ctypes.byref(st)):
            on_battery = 1 if st.ac == 0 else 0
            saver = 1 if st.saver & 1 else 0
    out(f"{on_battery} {saver}")
    return 0


def cmd_open(url):
    if WINDOWS:
        os.startfile(url)  # noqa: the protocol handler (spotify:, https:) decides
    else:
        import webbrowser
        webbrowser.open(url)
    return 0


def cmd_spectrum(bars):
    """Loopback capture of what the speakers play, as cava's ascii output.

    Needs `pip install numpy soundcard`. Without them it stays silent (no
    output, no exit), so Audio.qml does not restart it every two seconds."""
    bars = max(4, int(bars))
    try:
        import numpy as np
        import soundcard as sc
    except ImportError:
        print("spectrum: pip install numpy soundcard", file=sys.stderr, flush=True)
        while True:
            time.sleep(3600)

    rate, block = 44100, 1024
    # Log-spaced bands from 40 Hz to 12 kHz, like the cava config on Linux.
    edges = np.geomspace(40, 12000, bars + 1)
    freqs = np.fft.rfftfreq(block * 2, 1 / rate)
    idx = [(np.searchsorted(freqs, edges[i]), max(np.searchsorted(freqs, edges[i]) + 1, np.searchsorted(freqs, edges[i + 1])))
           for i in range(bars)]
    window = np.hanning(block * 2)
    peak = 1e-3
    smooth = np.zeros(bars)
    buf = np.zeros(block * 2)
    speaker = sc.default_speaker()
    mic = sc.get_microphone(id=str(speaker.name), include_loopback=True)
    with mic.recorder(samplerate=rate, channels=1, blocksize=block) as rec:
        while True:
            data = rec.record(numframes=block)[:, 0]
            buf = np.concatenate([buf[block:], data])
            spec = np.abs(np.fft.rfft(buf * window))
            levels = np.array([spec[a:b].mean() if b > a else 0.0 for a, b in idx])
            levels = np.log1p(levels * 4)
            # Autosens: follow the loudest band slowly, so quiet and loud tracks both fill the range.
            peak = max(peak * 0.995, levels.max(), 1e-3)
            levels = np.clip(levels / peak, 0, 1)
            smooth = smooth * 0.45 + levels * 0.55
            sys.stdout.write(";".join(str(int(v * 1000)) for v in smooth) + ";\n")
            sys.stdout.flush()


def main(argv):
    if not argv:
        print(__doc__, file=sys.stderr)
        return 2
    cmd, args = argv[0], argv[1:]
    if cmd == "mkdir":
        mkdir(args[0])
    elif cmd == "measure":
        for name in ("clips", "audio", "art"):
            print(name, dir_size(os.path.join(args[0], name)), flush=True)
    elif cmd == "prune":
        d = args[0]
        dirs = [os.path.join(d, n) for n in ("clips", "audio", "art")]
        sweep_parts(dirs)
        for sub, limit in zip(dirs, args[1:4]):
            prune(sub, int(limit))
    elif cmd == "clear":
        for name in ("clips", "audio", "art"):
            shutil.rmtree(os.path.join(args[0], name), ignore_errors=True)
            mkdir(os.path.join(args[0], name))
    elif cmd == "fetch":
        return cmd_fetch(*args)
    elif cmd == "cache-art":
        return cmd_cache_art(*args)
    elif cmd == "find-lyrics":
        return cmd_find_lyrics(args[0])
    elif cmd == "rm":
        for f in args:
            try:
                os.remove(f)
            except FileNotFoundError:
                pass
    elif cmd == "cat":
        with open(args[0], "rb") as f:
            sys.stdout.buffer.write(f.read())
    elif cmd == "timeout":
        return cmd_timeout(*args)
    elif cmd == "power":
        return cmd_power()
    elif cmd == "open":
        return cmd_open(args[0])
    elif cmd == "spectrum":
        return cmd_spectrum(args[0] if args else 24)
    else:
        print("unknown command: " + cmd, file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except KeyboardInterrupt:
        sys.exit(130)
