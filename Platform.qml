pragma Singleton
import QtQuick
import Quickshell

// Where Afterglow runs and how it reaches the system there.
//
// On Linux it runs under Quickshell, and the shell commands, XDG folders and
// MPRIS stay exactly as before. On Windows it runs under the PySide6 host in
// windows/, which provides the Quickshell types itself; there the shell
// snippets are replaced by sysutil.py, and folders follow %APPDATA% and
// %LOCALAPPDATA%. Every place that touches the file system or starts a
// program asks this singleton instead of assuming Linux.
Singleton {
    id: root

    // AFTERGLOW_PLATFORM=windows runs the Windows code paths on Linux (for testing the host).
    readonly property bool windows: Qt.platform.os === "windows" || Quickshell.env("AFTERGLOW_PLATFORM") === "windows"

    // ---- Folders (no trailing slash, always forward slashes)

    function slashes(p) { return String(p || "").replace(/\\/g, "/").replace(/\/+$/, ""); }
    readonly property string home: slashes(Quickshell.env("HOME") || Quickshell.env("USERPROFILE"))
    readonly property string roaming: slashes(Quickshell.env("APPDATA")) || home + "/AppData/Roaming"
    readonly property string localData: slashes(Quickshell.env("LOCALAPPDATA")) || home + "/AppData/Local"

    // Settings (config.json), personal data (history, likes, queue, lyrics), caches.
    readonly property string configDir: windows ? roaming + "/afterglow"
        : (Quickshell.env("XDG_CONFIG_HOME") || home + "/.config") + "/afterglow"
    readonly property string dataDir: windows ? roaming + "/afterglow"
        : (Quickshell.env("XDG_DATA_HOME") || home + "/.local/share") + "/afterglow"
    readonly property string cacheDir: windows ? localData + "/afterglow/cache"
        : (Quickshell.env("XDG_CACHE_HOME") || home + "/.cache") + "/afterglow"
    readonly property string runtimeDir: windows ? slashes(Quickshell.env("TEMP")) || localData + "/Temp"
        : Quickshell.env("XDG_RUNTIME_DIR") || "/tmp"

    // ---- Paths and file URLs

    // "/home/x" on Linux, "C:/Users/x" on Windows.
    function isAbs(p) { return /^\//.test(p) || /^[A-Za-z]:[\\/]/.test(p); }
    function fileUrl(p) {
        p = slashes(p);
        return p.startsWith("/") ? "file://" + p : "file:///" + p;
    }
    // file:///C:/x -> C:/x, file:///home/x -> /home/x; anything else unchanged.
    function urlPath(u) {
        u = String(u || "");
        if (!u.startsWith("file://")) return u;
        const p = decodeURIComponent(u.slice(7));
        return /^\/[A-Za-z]:/.test(p) ? p.slice(1) : p;
    }
    function baseName(p) { p = slashes(p); return p.slice(p.lastIndexOf("/") + 1); }

    // ---- Python helpers (catalog.py, spotify-auth.py, lyrics-ytm.py, clip-search.py, sysutil.py)

    // The Windows host says which interpreter to use: a real python.exe while
    // running from source, or the packaged Afterglow.exe itself (with "--py").
    readonly property string python: Quickshell.env("AFTERGLOW_PYTHON") || (windows ? "python" : "python3")
    readonly property string pythonArgs: Quickshell.env("AFTERGLOW_PYTHON_ARGS")
    readonly property string sysutil: Quickshell.shellDir + "/sysutil.py"

    // Command line that runs a helper script. `isolated` adds -I (ignore the
    // user's site-packages and the current folder), as the Linux code always did.
    function py(script, args, isolated) {
        let pre = pythonArgs ? pythonArgs.split(" ").filter(a => a) : (isolated ? ["-I"] : []);
        // Windows Python reads, writes and prints in the ANSI code page unless told
        // otherwise (and -I ignores PYTHONUTF8): Cyrillic titles need UTF-8 mode.
        if (windows && !pythonArgs) pre = ["-X", "utf8"].concat(pre);
        return [python].concat(pre, [script], args || []);
    }
    function sys(args, isolated) { return py(sysutil, args, isolated !== false); }

    // ---- Small commands

    function mkdirCmd(dir) { return windows ? sys(["mkdir", dir]) : ["mkdir", "-p", dir]; }
    function rmCmd(file) { return windows ? sys(["rm", file]) : ["rm", "-f", "--", file]; }

    // ---- Window mode: an ordinary window, or the desktop wallpaper (Windows host only)

    readonly property bool canWallpaper: Quickshell.hostCanWallpaper === true
    readonly property bool wallpaper: Quickshell.hostWallpaper === true
    function setWallpaper(on) { if (canWallpaper) Quickshell.hostWallpaper = on; }
}
