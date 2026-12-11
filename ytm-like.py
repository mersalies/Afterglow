#!/usr/bin/env python3
"""Like or unlike a YouTube Music track for Afterglow's heart button.

  ytm-like.py BROWSER VIDEO_ID like|remove

BROWSER is the `youtubeCookies` setting, in yt-dlp's --cookies-from-browser form
(firefox, chrome:Profile 1, firefox+gnomekeyring::container...). The browser's
YouTube sign-in is read locally by yt-dlp and sent only to music.youtube.com,
the same request the site makes when you press its thumbs-up.

Prints "ok" and exits 0 when YouTube Music took it; otherwise prints why on
stderr and exits 1.
"""

import hashlib
import json
import re
import sys
import time
import urllib.error
import urllib.request

ORIGIN = "https://music.youtube.com"
CLIENT = {"clientName": "WEB_REMIX", "clientVersion": "1.20251015.01.00", "hl": "ru"}
AGENT = "Mozilla/5.0 (X11; Linux x86_64; rv:140.0) Gecko/20100101 Firefox/140.0"
# yt-dlp's own pattern for --cookies-from-browser.
SPEC = re.compile(r"(?P<name>[^+:]+)(?:\s*\+\s*(?P<keyring>[^:]+))?"
                  r"(?:\s*:\s*(?!:)(?P<profile>.+?))?(?:\s*::\s*(?P<container>.+))?")


def fail(why):
    print(why, file=sys.stderr)
    sys.exit(1)


def cookies(spec):
    try:
        from yt_dlp.cookies import extract_cookies_from_browser
    except ImportError:
        fail("yt-dlp is not installed as a Python module")
    m = SPEC.fullmatch(spec.strip())
    if not m:
        fail("bad youtubeCookies value: " + spec)
    jar = extract_cookies_from_browser(m["name"].lower(), m["profile"],
                                       keyring=m["keyring"].upper() if m["keyring"] else None,
                                       container=m["container"])
    return {c.name: c.value for c in jar if c.domain.endswith("youtube.com")}


def main():
    if len(sys.argv) != 4 or sys.argv[3] not in ("like", "remove"):
        fail(__doc__.strip().splitlines()[2].strip())
    spec, video, action = sys.argv[1:]
    if not re.fullmatch(r"[\w-]{11}", video):
        fail("not a YouTube video id: " + video)

    jar = cookies(spec)
    sapisid = jar.get("SAPISID") or jar.get("__Secure-3PAPISID")
    if not sapisid:
        fail("not signed in to YouTube in " + spec)
    now = str(int(time.time()))
    digest = hashlib.sha1(f"{now} {sapisid} {ORIGIN}".encode()).hexdigest()

    endpoint = "like/like" if action == "like" else "like/removelike"
    body = json.dumps({"context": {"client": CLIENT}, "target": {"videoId": video}}).encode()
    req = urllib.request.Request(
        f"{ORIGIN}/youtubei/v1/{endpoint}?prettyPrint=false", data=body, method="POST",
        headers={
            "Content-Type": "application/json",
            "User-Agent": AGENT,
            "Origin": ORIGIN,
            "X-Origin": ORIGIN,
            "X-Goog-AuthUser": "0",
            "Authorization": f"SAPISIDHASH {now}_{digest}",
            "Cookie": "; ".join(f"{k}={v}" for k, v in jar.items()),
        })
    try:
        with urllib.request.urlopen(req, timeout=15) as r:
            r.read()
    except urllib.error.HTTPError as e:
        fail(f"YouTube Music answered {e.code}")
    except OSError as e:
        fail(f"no answer from YouTube Music: {e}")
    print("ok")


if __name__ == "__main__":
    main()
