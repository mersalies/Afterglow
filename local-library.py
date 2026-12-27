#!/usr/bin/env python3
"""List the music files in the user's folders for Afterglow's "My files" library.

  local-library.py CACHE_DIR [FOLDER...]

Without folders the system's music folder is used (xdg-user-dir MUSIC on Linux,
~/Music on Windows and as a fallback).

Walks each folder (subfolders too, symlinks followed) for audio files, reads
their tags and length with ffprobe and finds a cover for each: an image in the
file's folder (cover / folder / front / album .jpg .png), else the picture
embedded in the file, saved once per album into CACHE_DIR/covers. What was read
is kept in CACHE_DIR/local.json by path, size and modification time, so the next
scan only probes new or changed files.

Prints {"tracks": [{title, artist, album, art, uri, source, length, track,
disc}]}: file:// URIs, sorted by artist, album, disc and track number.
"""

import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

AUDIO = {".mp3", ".flac", ".m4a", ".aac", ".ogg", ".oga", ".opus", ".wav", ".wma", ".alac", ".aiff", ".aif", ".ape", ".wv"}
COVER_NAMES = ("cover", "folder", "front", "album", "albumart", "albumartsmall")
COVER_EXT = (".jpg", ".jpeg", ".png", ".webp")


def tool(name):
    """ffprobe / ffmpeg from PATH, or next to the running executable (Windows build)."""
    found = shutil.which(name)
    if found:
        return found
    here = Path(sys.executable).parent
    for cand in (here / (name + ".exe"), here / name):
        if cand.exists():
            return str(cand)
    return None


FFPROBE = tool("ffprobe")
FFMPEG = tool("ffmpeg")
NO_WINDOW = getattr(subprocess, "CREATE_NO_WINDOW", 0)


def tags_of(path):
    if not FFPROBE:
        return {}, 0.0, False
    try:
        out = subprocess.run([FFPROBE, "-v", "quiet", "-print_format", "json", "-show_format", "-show_streams", str(path)],
                             capture_output=True, timeout=20, creationflags=NO_WINDOW).stdout
        d = json.loads(out or b"{}")
    except (OSError, subprocess.SubprocessError, ValueError):
        return {}, 0.0, False
    fmt = d.get("format", {})
    tags = {k.lower(): v for k, v in (fmt.get("tags") or {}).items()}
    picture = False
    for s in d.get("streams", []):
        # Ogg/Opus keep tags on the audio stream.
        for k, v in (s.get("tags") or {}).items():
            tags.setdefault(k.lower(), v)
        if s.get("codec_type") == "video" or s.get("disposition", {}).get("attached_pic"):
            picture = True
    try:
        length = float(fmt.get("duration") or 0)
    except ValueError:
        length = 0.0
    return tags, length, picture


def number(v):
    m = re.match(r"\s*(\d+)", str(v or ""))
    return int(m.group(1)) if m else 0


def folder_cover(folder, memo):
    if folder in memo:
        return memo[folder]
    found = ""
    try:
        names = {p.name.lower(): p for p in folder.iterdir() if p.is_file()}
    except OSError:
        names = {}
    for base in COVER_NAMES:
        for ext in COVER_EXT:
            if base + ext in names:
                found = str(names[base + ext])
                break
        if found:
            break
    if not found:
        # Any single image in an album folder is its cover.
        imgs = [p for n, p in names.items() if n.endswith(COVER_EXT)]
        if len(imgs) == 1:
            found = str(imgs[0])
    memo[folder] = found
    return found


def embedded_cover(path, key, covers):
    """The picture inside the file, saved once per album key."""
    out = covers / (hashlib.sha1(key.encode()).hexdigest()[:16] + ".jpg")
    if out.exists() and out.stat().st_size > 0:
        return str(out)
    if not FFMPEG:
        return ""
    covers.mkdir(parents=True, exist_ok=True)
    try:
        subprocess.run([FFMPEG, "-v", "quiet", "-y", "-i", str(path), "-an", "-frames:v", "1", "-vf", "scale='min(600,iw)':-2", str(out)],
                       capture_output=True, timeout=20, creationflags=NO_WINDOW)
    except (OSError, subprocess.SubprocessError):
        return ""
    return str(out) if out.exists() and out.stat().st_size > 0 else ""


def read(path, covers, memo):
    tags, length, picture = tags_of(path)
    stem = path.stem
    # Without tags: "Artist - Title" file names, else the file name as the title.
    artist = tags.get("artist") or tags.get("album_artist") or ""
    title = tags.get("title") or ""
    if not title:
        m = re.match(r"^\s*(?:\d+[\s.\-_]+)?(.+?)\s+-\s+(.+)$", stem)
        if m and not artist:
            artist, title = m.group(1), m.group(2)
        else:
            title = re.sub(r"^\s*\d+[\s.\-_]+", "", stem) or stem
    album = tags.get("album") or (path.parent.name if path.parent else "")
    art = folder_cover(path.parent, memo)
    if not art and picture:
        art = embedded_cover(path, (tags.get("album_artist") or artist) + "\x01" + album + "\x01" + str(path.parent), covers)
    return {
        "title": title.strip(), "artist": artist.strip(), "album": album.strip(),
        "albumArtist": (tags.get("album_artist") or tags.get("albumartist") or artist).strip(),
        "art": Path(art).as_uri() if art else "",
        "uri": path.as_uri(), "source": "local", "length": round(length, 2),
        "track": number(tags.get("track")), "disc": number(tags.get("disc")),
    }


def default_folders():
    out = []
    if os.name != "nt" and shutil.which("xdg-user-dir"):
        try:
            d = subprocess.run(["xdg-user-dir", "MUSIC"], capture_output=True, text=True, timeout=5).stdout.strip()
            if d and Path(d) != Path.home():
                out.append(Path(d))
        except (OSError, subprocess.SubprocessError):
            pass
    music = Path.home() / "Music"
    if music not in out:
        out.append(music)
    return [p for p in out if p.is_dir()]


def main():
    if len(sys.argv) < 2:
        print(__doc__.strip().splitlines()[2].strip(), file=sys.stderr)
        sys.exit(2)
    cache_dir = Path(sys.argv[1])
    folders = [Path(os.path.expanduser(f.strip())).resolve() for f in sys.argv[2:] if f.strip()] or default_folders()
    covers = cache_dir / "covers"
    index_file = cache_dir / "local.json"
    try:
        index = json.loads(index_file.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        index = {}

    files = []
    for root in folders:
        if not root.is_dir():
            continue
        for dirpath, _dirs, names in os.walk(root, followlinks=True):
            for n in names:
                if os.path.splitext(n)[1].lower() in AUDIO and not n.startswith("."):
                    files.append(Path(dirpath) / n)

    memo, fresh, todo = {}, {}, []
    for f in files:
        try:
            st = f.stat()
        except OSError:
            continue
        stamp = f"{st.st_size}:{int(st.st_mtime)}"
        old = index.get(str(f))
        if old and old.get("stamp") == stamp:
            fresh[str(f)] = old
        else:
            todo.append((f, stamp))

    with ThreadPoolExecutor(max_workers=min(8, (os.cpu_count() or 2))) as pool:
        for (f, stamp), t in zip(todo, pool.map(lambda x: read(x[0], covers, memo), todo)):
            t["stamp"] = stamp
            fresh[str(f)] = t

    try:
        cache_dir.mkdir(parents=True, exist_ok=True)
        index_file.write_text(json.dumps(fresh, ensure_ascii=False), encoding="utf-8")
    except OSError:
        pass

    tracks = [dict(t) for t in fresh.values()]
    # A track with no picture of its own takes its album's (a sibling in the same folder).
    album_art = {}
    for path, t in fresh.items():
        if t["art"]:
            album_art.setdefault((str(Path(path).parent), t["album"]), t["art"])
    for path, t in zip(fresh.keys(), tracks):
        t.pop("stamp", None)
        if not t["art"]:
            t["art"] = album_art.get((str(Path(path).parent), t["album"]), "")
    tracks.sort(key=lambda t: (t["albumArtist"].lower(), t["album"].lower(), t["disc"], t["track"], t["title"].lower()))
    sys.stdout.write(json.dumps({"tracks": tracks, "probe": bool(FFPROBE),
                                 "folders": [str(f) for f in folders]}, ensure_ascii=False) + "\n")


if __name__ == "__main__":
    main()
