"""Prepare the folder the QML runs from.

Quickshell finds the app's singletons (Config, Player, ...) by their
`pragma Singleton` line; plain Qt needs a qmldir listing them. Rather than
keep a qmldir in the repository (Quickshell writes its own), the host copies
the app into a folder of its own and writes the qmldir there."""

import os
import re
import shutil

HELPERS = ("net.py", "catalog.py", "spotify-auth.py", "lyrics-ytm.py", "clip-search.py", "ytm-like.py", "local-library.py", "fx-render.py", "sysutil.py")
FILES = HELPERS
FOLDERS = {"fonts": (".ttf", ".otf", ".txt"), "shaders": (".qsb",)}
SINGLETON = re.compile(r"^\s*pragma\s+Singleton\b", re.M)


def qml_files(src):
    return sorted(f for f in os.listdir(src) if f.endswith(".qml"))


def qmldir(src):
    lines = []
    for f in qml_files(src):
        name = f[:-4]
        if name == "shell":
            continue
        with open(os.path.join(src, f), encoding="utf-8") as fh:
            head = fh.read(2000)
        lines.append(("singleton %s 1.0 %s" if SINGLETON.search(head) else "%s 1.0 %s") % (name, f))
    return "\n".join(lines) + "\n"


def stage(src, dst):
    """Copy the app from src (the repository, or the packaged copy) to dst."""
    if os.path.isdir(dst):
        shutil.rmtree(dst, ignore_errors=True)
    os.makedirs(dst, exist_ok=True)
    for f in os.listdir(src):
        p = os.path.join(src, f)
        if os.path.isfile(p) and (f.endswith(".qml") or f in FILES):
            shutil.copy2(p, dst)
    for folder, exts in FOLDERS.items():
        s = os.path.join(src, folder)
        if not os.path.isdir(s):
            continue
        os.makedirs(os.path.join(dst, folder), exist_ok=True)
        for f in os.listdir(s):
            if f.endswith(exts):
                shutil.copy2(os.path.join(s, f), os.path.join(dst, folder))
    icon = os.path.join(src, "dist", "afterglow.svg")
    if os.path.exists(icon):
        os.makedirs(os.path.join(dst, "dist"), exist_ok=True)
        shutil.copy2(icon, os.path.join(dst, "dist"))
    with open(os.path.join(dst, "qmldir"), "w", encoding="utf-8") as fh:
        fh.write(qmldir(src))
    return dst
