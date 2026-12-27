#!/usr/bin/env python3
"""Find a track's music video for Afterglow's clip backdrop.

  clip-search.py [--skip=ID,ID] ARTIST TITLE -- YT-DLP-COMMAND...

First asks YouTube Music, which marks the label's own uploads as official music
videos (MUSIC_VIDEO_TYPE_OMV). When one of those is this song by this artist,
that is the answer. Otherwise the yt-dlp YouTube search after "--" runs too and
its results follow the official ones.

--skip leaves out videos that turned out to be blocked or removed: when the
official one is among them, the YouTube search runs as well.

Prints {"entries": [{id, title, channel, duration, official}], "skipped": bool}, the
shape of `yt-dlp --flat-playlist -J`; skipped = a --skip video was among the finds. Exit 1 only when nothing could be asked at all, so
Afterglow never mistakes a failed search for "this track has no clip".
"""

import json
import re
import subprocess
import sys
import urllib.request

WEB = ({"clientName": "WEB_REMIX", "clientVersion": "1.20251015.01.00", "hl": "ru"},
       "Mozilla/5.0 (X11; Linux x86_64; rv:140.0) Gecko/20100101 Firefox/140.0")
VIDEOS_ONLY = "EgWKAQIQAWoKEAMQBBAJEAoQBQ%3D%3D"


def plain(s):
    """Lowercase, no punctuation: the same as plain() in Clip.qml."""
    s = re.sub(r"[^\w\sЀ-ӿ]+", "", (s or "").lower())
    return re.sub(r"\s+", " ", s).strip()


def first_artist(artist):
    return plain(re.split(r",|&|\bx\b|\bw/|\bfeat|\bft\.", artist or "", flags=re.I)[0])


def seconds(text):
    m = re.fullmatch(r"(?:(\d+):)?(\d+):(\d\d)", text.strip())
    if not m:
        return 0
    h, mnt, s = m.groups()
    return int(h or 0) * 3600 + int(mnt) * 60 + int(s)


def items(obj):
    if isinstance(obj, dict):
        if "musicResponsiveListItemRenderer" in obj:
            yield obj["musicResponsiveListItemRenderer"]
        for v in obj.values():
            yield from items(v)
    elif isinstance(obj, list):
        for v in obj:
            yield from items(v)


def column(item, n):
    cols = item.get("flexColumns") or []
    if n >= len(cols):
        return ""
    runs = cols[n].get("musicResponsiveListItemFlexColumnRenderer", {}).get("text", {}).get("runs", [])
    return "".join(r.get("text", "") for r in runs)


def official_videos(artist, title):
    body = {"query": artist + " " + title, "params": VIDEOS_ONLY, "context": {"client": WEB[0]}}
    req = urllib.request.Request(
        "https://music.youtube.com/youtubei/v1/search?prettyPrint=false",
        data=json.dumps(body).encode(),
        headers={"Content-Type": "application/json", "User-Agent": WEB[1]})
    with urllib.request.urlopen(req, timeout=10) as r:
        data = json.load(r)
    out = []
    for it in items(data):
        if "MUSIC_VIDEO_TYPE_OMV" not in json.dumps(it):
            continue
        vid = (it.get("playlistItemData") or {}).get("videoId")
        if not vid:
            continue
        # "Big Baby Tape • 10 млн просмотров • 2:54"
        info = [p.strip() for p in column(it, 1).split("•")]
        out.append({"id": vid, "title": column(it, 0), "channel": info[0] if info else "",
                    "duration": seconds(info[-1]) if info else 0, "official": True})
    return out


# Covers, remixes, live takes: the same list as `bad` in Clip.qml (labels upload those too).
BAD = re.compile(r"lyric|текст|\baudio\b|альбом|album|slowed|sped up|speed up|reverb|remix|\brmx\b|\blive\b|cover|"
                 r"karaoke|караоке|nightcore|\b8d\b|instrumental|минус|reacts?\b|reaction|реакц|смотрит|"
                 r"слушает|разбор|разбира|breakdown|review|обзор|пароди|parody|tiktok|visualizer|snippet")


def matches(e, artist, title):
    want, who = plain(title), first_artist(artist)
    t, ch = plain(e["title"]), plain(e["channel"])
    if BAD.search(t) and not BAD.search(title.lower()):
        return False
    return bool(want) and want in t and (not who or who in ch or who in t)


def main():
    skip = set()
    if len(sys.argv) > 1 and sys.argv[1].startswith("--skip="):
        skip = set(sys.argv.pop(1)[len("--skip="):].split(","))
    if len(sys.argv) < 4 or sys.argv[3] != "--":
        print(__doc__.strip(), file=sys.stderr)
        sys.exit(2)
    artist, title, ytdlp = sys.argv[1], sys.argv[2], sys.argv[4:]

    asked = False
    official = []
    skipped = False
    try:
        found = official_videos(artist, title)
        official = [e for e in found if e["id"] not in skip]
        skipped = len(official) < len(found)
        asked = True
    except Exception as e:  # no network, YouTube Music changed: fall back to YouTube
        print("YouTube Music: " + str(e), file=sys.stderr)

    if any(matches(e, artist, title) for e in official):
        print(json.dumps({"entries": official, "skipped": skipped}, ensure_ascii=False))
        return

    # No official match: only an answer from the YouTube search can say "no clip".
    entries = list(official)
    if ytdlp:
        asked = False
        try:
            p = subprocess.run(ytdlp, capture_output=True, text=True, timeout=60)
            if p.returncode == 0:
                found = [e for e in json.loads(p.stdout).get("entries") or [] if e]
                skipped = skipped or any(e.get("id") in skip for e in found)
                # An official video comes from both: once, with its mark.
                have = skip | {e["id"] for e in official}
                entries += [e for e in found if e.get("id") not in have]
                asked = True
            else:
                sys.stderr.write(p.stderr)
        except Exception as e:
            print("yt-dlp: " + str(e), file=sys.stderr)

    print(json.dumps({"entries": entries, "skipped": skipped}, ensure_ascii=False))
    sys.exit(0 if asked else 1)


if __name__ == "__main__":
    main()
