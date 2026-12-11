#!/usr/bin/env python3
"""Render a track with a sound effect for Afterglow's own player.

  fx-render.py SRC DST FILTER [KEEP]

Runs ffmpeg's audio FILTER (an -af chain) over SRC into DST (.m4a), through a
.part file so a half-written result is never played. A DST that is already
there is used as it is. Keeps the newest KEEP files (default 30) in DST's folder.
Prints DST; exit 1 with ffmpeg's last line on stderr when it fails.
"""

import os
import shutil
import subprocess
import sys
from pathlib import Path

NO_WINDOW = getattr(subprocess, "CREATE_NO_WINDOW", 0)


def ffmpeg():
    found = shutil.which("ffmpeg")
    if found:
        return found
    here = Path(sys.executable).parent
    for cand in (here / "ffmpeg.exe", here / "ffmpeg"):
        if cand.exists():
            return str(cand)
    return None


def prune(folder, keep):
    files = sorted((p for p in folder.iterdir() if p.is_file() and p.suffix == ".m4a"),
                   key=lambda p: p.stat().st_mtime, reverse=True)
    for p in files[keep:]:
        try:
            p.unlink()
        except OSError:
            pass


def main():
    if len(sys.argv) < 4:
        print(__doc__.strip().splitlines()[2].strip(), file=sys.stderr)
        return 2
    src, dst, flt = Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3]
    keep = int(sys.argv[4]) if len(sys.argv) > 4 else 30
    dst.parent.mkdir(parents=True, exist_ok=True)
    if dst.exists() and dst.stat().st_size > 0:
        os.utime(dst)
        print(str(dst).replace("\\", "/"), flush=True)
        return 0
    exe = ffmpeg()
    if not exe:
        print("ffmpeg не найден", file=sys.stderr)
        return 1
    part = dst.with_name(dst.name + ".part")
    r = subprocess.run([exe, "-v", "error", "-y", "-i", str(src), "-vn", "-af", flt,
                        "-c:a", "aac", "-b:a", "192k", "-f", "mp4", str(part)],
                       capture_output=True, text=True, creationflags=NO_WINDOW)
    if r.returncode != 0 or not part.exists():
        try:
            part.unlink()
        except OSError:
            pass
        lines = (r.stderr or "").strip().splitlines()
        print(lines[-1] if lines else "ffmpeg failed", file=sys.stderr)
        return 1
    os.replace(part, dst)
    prune(dst.parent, keep)
    print(str(dst).replace("\\", "/"), flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
