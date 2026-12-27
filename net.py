#!/usr/bin/env python3
"""Afterglow's network: web requests and cover downloads, outside the app itself.

Qt's HTTP/2 code can crash the whole program when a connection breaks half-way
(QHttp2Stream::handleHEADERS / handleDATA in Qt 6.12), and it cannot be switched
off from QML. So Net.qml keeps this helper running and Qt never goes online.

One JSON object per line on stdin, one per answer on stdout, in any order:

  {"id": 1, "method": "GET", "url": "...", "headers": {}, "body": null, "timeout": 15}
      -> {"id": 1, "status": 200, "body": "...", "retryAfter": ""}
  {"id": 2, "art": "https://...", "file": "/.../art/5f3a", "limit": 94371840}
      -> {"id": 2, "file": "/.../art/5f3a"}      ("" when there is no such cover)

Status 0 means no answer at all. Ends when stdin closes.
"""

import json
import os
import ssl
import sys
import threading
import time
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor

AGENT = "Mozilla/5.0"
MAX_ART = 20 * 1048576
PRUNE_EVERY = 20       # covers saved between two sweeps of the folder

opener = urllib.request.build_opener(urllib.request.HTTPSHandler(context=ssl.create_default_context()))
out_lock = threading.Lock()
art_lock = threading.Lock()
saved = 0


def answer(obj):
    line = json.dumps(obj) + "\n"     # ASCII only: safe to cut anywhere
    with out_lock:
        sys.stdout.write(line)
        sys.stdout.flush()


def web(req):
    status, body, retry = 0, "", ""
    try:
        method = req.get("method") or "GET"
        data = req.get("body")
        data = data.encode() if data else (None if method == "GET" else b"")
        headers = {"User-Agent": AGENT, **(req.get("headers") or {})}
        r = urllib.request.Request(req["url"], data=data, headers=headers, method=method)
        try:
            with opener.open(r, timeout=req.get("timeout") or 15) as resp:
                status, body = resp.status, resp.read().decode("utf-8", "replace")
        except urllib.error.HTTPError as e:
            with e:
                status, retry = e.code, e.headers.get("Retry-After") or ""
                body = e.read().decode("utf-8", "replace")
    except Exception as e:
        status, body = 0, ""
        print("net: %s" % e, file=sys.stderr)
    answer({"id": req["id"], "status": status, "body": body, "retryAfter": retry})


def prune(d, limit):
    """Keep the folder under limit bytes: newest files stay."""
    total = 0
    files = []
    for e in os.scandir(d):
        try:
            if e.is_file() and ".part" not in e.name:
                files.append((e.stat().st_mtime, e.stat().st_size, e.path))
        except OSError:
            pass
    for _, size, path in sorted(files, reverse=True):
        total += size
        if total > limit:
            try:
                os.remove(path)
            except OSError:
                pass


def art(req):
    global saved
    dst, found = req["file"], ""
    part = "%s.part%d" % (dst, req["id"])
    try:
        if not req.get("fresh") and os.path.isfile(dst) and os.path.getsize(dst) > 0:
            os.utime(dst)
            found = dst
        else:
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            for attempt in (1, 2):
                try:
                    r = urllib.request.Request(req["art"], headers={"User-Agent": AGENT})
                    with opener.open(r, timeout=15) as resp:
                        # A Wi-Fi sign-in page, not a cover.
                        if resp.headers.get_content_maintype() == "text" and resp.headers.get("Content-Type"):
                            raise ValueError("not a picture")
                        data = resp.read(MAX_ART + 1)
                        if resp.length and len(data) <= MAX_ART:
                            raise ConnectionError("cut off half-way")
                    break
                except urllib.error.HTTPError:
                    raise              # the site said no: asking again will not help
                except Exception:
                    if attempt == 2:
                        raise
                    time.sleep(0.5)
            if 0 < len(data) <= MAX_ART:
                with open(part, "wb") as f:
                    f.write(data)
                os.replace(part, dst)
                found = dst
                with art_lock:
                    saved += 1
                    if saved % PRUNE_EVERY == 0 and req.get("limit"):
                        prune(os.path.dirname(dst), req["limit"])
    except Exception as e:
        print("net: cover: %s" % e, file=sys.stderr)
        try:
            os.remove(part)
        except OSError:
            pass
    answer({"id": req["id"], "file": found})


def main():
    # Covers have their own threads, so a page full of them never holds up a request.
    webs, arts = ThreadPoolExecutor(8), ThreadPoolExecutor(6)
    for line in sys.stdin.buffer:
        try:
            req = json.loads(line)
            req["id"]
        except (ValueError, KeyError, TypeError):
            continue
        if "art" in req:
            arts.submit(art, req)
        else:
            webs.submit(web, req)
    os._exit(0)     # Afterglow is gone: do not wait for downloads


if __name__ == "__main__":
    main()
