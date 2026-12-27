pragma Singleton
import QtQuick
import QtMultimedia
import Quickshell
import Quickshell.Io

// Afterglow's own audio player for tracks that are not on Spotify (YouTube,
// YouTube Music, SoundCloud, links yt-dlp understands). The audio is fetched with
// yt-dlp into ~/.cache/afterglow/audio and played from disk: YouTube refuses its
// stream URLs to other players, and a cached file starts instantly next time.
Singleton {
    id: root

    property var item: null          // { title, artist, album, art, uri, source, length }
    // "idle" | "loading" | "ready" | "error"
    property string status: "idle"
    // Remembered between runs (Config.volume).
    property real volume: Config.volume
    onVolumeChanged: if (Math.abs(Config.volume - volume) > 0.001) Config.volume = volume

    readonly property bool active: item !== null
    // The player (and FFmpeg behind it) exists only while a track is loaded here.
    readonly property var media: holder.item
    readonly property bool isPlaying: media !== null && media.playbackState === MediaPlayer.PlayingState
    readonly property bool loading: status === "loading"
    // Times are the song's own: a sped-up or slowed effect file is mapped back
    // (position x speed), so lyrics and clips stay in step.
    readonly property real position: media ? media.position / 1000 * speed : 0
    readonly property real length: media && media.duration > 0 ? media.duration / 1000 * speed : (item?.length ?? 0)

    signal ended
    signal failed(string why)

    readonly property string cacheDir: Platform.cacheDir + "/audio"

    Loader {
        id: holder
        active: root.item !== null
        sourceComponent: MediaPlayer {
            audioOutput: AudioOutput { volume: root.volume }
            onMediaStatusChanged: if (mediaStatus === MediaPlayer.EndOfMedia) root.ended()
            onErrorOccurred: (error, message) => {
                root.status = "error";
                root.failed(message);
            }
        }
    }


    function hash(s) {
        let h = 5381;
        for (let i = 0; i < s.length; i++) h = ((h << 5) + h + s.charCodeAt(i)) | 0;
        return (h >>> 0).toString(16);
    }

    // YouTube throttles single-stream downloads; 512K chunks over 8 connections cut
    // a typical track from ~20 s to ~7 s. `alt` is the fallback format for a retry.
    // SoundCloud serves label tracks as encrypted HLS only ("DRM protected"), and
    // yt-dlp cannot play those. For such a track the same song is fetched from
    // YouTube instead (first search hit under 15 minutes), cached under the
    // SoundCloud link's name so replays and prefetch find it.
    property var fallbacks: ({})
    function noteFallback(t) {
        if (t && t.source === "soundcloud" && t.title && !(t.uri in fallbacks))
            fallbacks[t.uri] = "ytsearch5:" + (t.artist ? t.artist + " " : "") + t.title;
    }
    signal substituted(var item)

    // The retry also goes without browser cookies: a signed-in YouTube account is
    // pushed onto SABR-only web clients, and when yt-dlp's JS challenge solver lags
    // behind YouTube every format comes back "not available", while the same video
    // downloads fine anonymously. Once a cookie-less retry has rescued a track the
    // cookies are left out for the rest of the run, so no track waits for a doomed try.
    property bool cookiesBroken: false
    function fetchCommand(url, alt) {
        const fb = fallbacks[url] || "";
        const cookies = alt || cookiesBroken ? "" : Config.youtubeCookies;
        if (Platform.windows)
            return Platform.sys(["fetch", cacheDir, hash(url), url, alt ? "bestaudio/best" : "ba[ext=m4a]/ba/b",
                                 cookies, String(Cache.limitBytes(Config.audioCacheMB)), "512K", "--no-playlist"]
                                .concat(fb ? ["--fallback=" + fb] : []));
        return ["sh", "-c", Cache.pruneFn +
            'dir="$1"; id="$2"; mkdir -p "$dir"; ' +
            'f=$(ls "$dir/$id".* 2>/dev/null | grep -vE "\\.(part|ytdl)" | head -1); ' +
            'if [ -z "$f" ]; then ' +
            'if ! err=$(yt-dlp --no-warnings -q --no-playlist ${5:+--cookies-from-browser "$5"} -N 8 --http-chunk-size 512K -f "$4" -o "$dir/$id.%(ext)s" "$3" 2>&1 >/dev/null); then ' +
            'case "$err" in *"DRM protected"*) [ -n "$7" ] || { echo "$err" >&2; exit 1; }; ' +
            'yt-dlp --no-warnings -q --match-filter "duration<900" --max-downloads 1 -N 8 --http-chunk-size 512K -f "$4" -o "$dir/$id.%(ext)s" "$7" >/dev/null 2>&1; ' +
            'rc=$?; [ $rc = 0 ] || [ $rc = 101 ] || { echo "$err" >&2; exit 1; }; echo "via youtube";; ' +
            '*) echo "$err" >&2; exit 1;; esac; fi; ' +
            'f=$(ls "$dir/$id".* 2>/dev/null | grep -vE "\\.(part|ytdl)" | head -1); ' +
            '[ -n "$f" ] || { echo "$err" >&2; exit 1; }; fi; ' +
            'touch "$f"; ' +
            'prune "$dir" "$6"; ' +
            'echo "$f"',
            "sh", cacheDir, hash(url), url, alt ? "bestaudio/best" : "ba[ext=m4a]/ba/b", cookies,
            String(Cache.limitBytes(Config.audioCacheMB)), fb];
    }

    // One download process per track: a new track never reuses the process of
    // the one before (its late answer would play the old file under the new name).
    property var job: null
    function load(it) {
        if (media) { media.stop(); media.source = ""; }
        if (job) job.running = false;
        item = it;
        // The user's own file: nothing to fetch.
        if (String(it.uri).startsWith("file:")) {
            waitForPre = false;
            status = "ready";
            Qt.callLater(() => { if (item === it) root.begin(Platform.urlPath(it.uri)); });
            return;
        }
        noteFallback(it);
        status = "loading";
        // Already downloading in the background: wait for it instead of racing it.
        waitForPre = pre.running && pre.uri === it.uri;
        if (!waitForPre) startFetch(it.uri, false);
    }
    property bool waitForPre: false

    function startFetch(uri, alt) {
        job = fetchComp.createObject(root, { forUri: uri, retried: alt, command: fetchCommand(uri, alt) });
        job.running = true;
    }

    Component {
        id: fetchComp
        Process {
            id: fetch
            property string out: ""
            property string forUri: ""
            property string err: ""
            property bool retried: false
            property bool viaYoutube: false
            stdout: SplitParser { onRead: line => { if (line.trim() === "via youtube") fetch.viaYoutube = true; else fetch.out = line.trim(); } }
            stderr: SplitParser { onRead: line => fetch.err = line }
            onExited: code => {
                Qt.callLater(fetch.destroy);
                if (root.job !== fetch) return;
                root.job = null;
                if (forUri !== root.item?.uri) return;
                if (code === 0 && Platform.isAbs(out)) {
                    root.status = "ready";
                    if (retried && Config.youtubeCookies && !root.cookiesBroken) {
                        console.warn("Afterglow: downloads work without browser cookies only; leaving them out");
                        root.cookiesBroken = true;
                    }
                    if (viaYoutube) root.substituted(root.item);
                    root.begin(out);
                } else if (!retried && !/DRM protected/i.test(err)) {
                    // A DRM-locked track fails the same way in every format: no retry.
                    console.warn("Afterglow: audio fetch failed, retrying:", forUri, err);
                    root.startFetch(forUri, true);
                } else {
                    console.warn("Afterglow: audio fetch failed:", forUri, err);
                    root.status = "error";
                    root.failed(err || "yt-dlp не смог получить звук");
                }
            }
        }
    }

    // Warm the cache for what plays next, one download at a time.
    property var pending: []
    function prefetch(list) {
        list.forEach(noteFallback);
        const want = list.filter(t => t && t.source !== "spotify" && !String(t.uri).startsWith("file:")).map(t => t.uri);
        pending = want.filter(u => u !== pre.uri);
        if (!pre.running) pre.next();
    }
    Process {
        id: pre
        property string uri: ""
        function next() {
            if (root.pending.length === 0) { uri = ""; return; }
            uri = root.pending[0];
            root.pending = root.pending.slice(1);
            command = root.fetchCommand(uri, false);
            running = true;
        }
        onExited: {
            if (root.waitForPre && uri === root.item?.uri) {
                root.waitForPre = false;
                root.startFetch(uri, false);   // the file is cached now: starts at once
            }
            next();
        }
    }

    // ---- Sound effects (Config.soundFx): the track is rendered through an ffmpeg
    // filter into ~/.cache/afterglow/audio-fx (fx-render.py, about a second per
    // minute of music) and played from there. Until it is ready the plain file plays.
    // [key, name, ffmpeg -af chain, speed]
    readonly property var effects: [
        ["none", "Без эффекта", "", 1],
        ["nightcore", "Nightcore", "aresample=48000,asetrate=60000,aresample=48000", 1.25],
        ["slowed", "Slowed + Reverb", "aresample=48000,asetrate=40800,aresample=48000,aecho=0.8:0.88:60|120:0.35|0.25", 0.85],
        ["8d", "8D", "aformat=channel_layouts=stereo,apulsator=hz=0.08:amount=0.85", 1],
        ["bass", "Bass Boost", "bass=g=9:f=110,alimiter=limit=0.95", 1],
        ["echo", "Эхо", "aecho=0.8:0.9:420|840:0.35|0.2", 1]
    ]
    function effect(key) { return effects.find(e => e[0] === key) ?? effects[0]; }
    readonly property string fx: effect(Config.soundFx)[0]

    property string plainFile: ""     // the track's own file on disk
    property real speed: 1            // speed of what is loaded now (1 = the plain file)
    property bool onPlain: true       // the plain file is loaded, not an effect one
    property real pendingSeek: -1     // ms to jump to once the new file is loaded
    // A switch to the effect file (or back) carries on where the song was. A seek
    // sent while the new file is still opening can be dropped by the backend, so
    // it is sent again until the player is there (up to 3 s).
    Timer {
        id: seekFix
        property int tries: 0
        interval: 100
        repeat: true
        running: root.pendingSeek >= 0 && root.media !== null
        onRunningChanged: if (running) tries = 0
        onTriggered: {
            const m = root.media;
            if (++tries > 30) { root.pendingSeek = -1; return; }
            if (!m.seekable || (m.mediaStatus !== MediaPlayer.LoadedMedia && m.mediaStatus !== MediaPlayer.BufferedMedia)) return;
            if (Math.abs(m.position - root.pendingSeek) < 400) { root.pendingSeek = -1; return; }
            m.position = root.pendingSeek;
        }
    }
    property bool rendering: false
    property var fxJob: null
    readonly property string fxDir: Platform.cacheDir + "/audio-fx"

    // A new track's file is on disk: play it, with the chosen effect.
    function begin(file) {
        plainFile = file;
        if (!media) return;
        swap(file, 1, 0, true);
        if (fx !== "none") applyFx();
    }
    function swap(file, newSpeed, songSec, playing) {
        speed = newSpeed;
        onPlain = file === plainFile;
        pendingSeek = songSec > 0.5 ? songSec / newSpeed * 1000 : -1;
        media.source = Platform.fileUrl(file);
        if (playing) media.play();
    }
    // Render (or find) this track with the effect, then switch to it where the song is.
    function applyFx() {
        if (fxJob) { fxJob.running = false; fxJob = null; }
        rendering = false;
        if (!media || plainFile === "") return;
        const e = effect(Config.soundFx);
        if (e[0] === "none") {
            if (!onPlain) swap(plainFile, 1, position, isPlaying);
            return;
        }
        rendering = true;
        const forFile = plainFile, forFx = e[0];
        const job = fxComp.createObject(root, {
            command: Platform.py(Quickshell.shellDir + "/fx-render.py",
                [forFile, fxDir + "/" + hash(forFile) + "-" + forFx + ".m4a", e[2], "30"], true)
        });
        job.done.connect(out => {
            Qt.callLater(job.destroy);
            if (root.fxJob !== job) return;
            root.fxJob = null;
            root.rendering = false;
            if (forFile !== root.plainFile || forFx !== root.fx || !root.media) return;
            if (out === "") { Spotify.say("Эффект не получился (нужен ffmpeg)"); return; }
            root.swap(out, e[3], root.position, root.isPlaying);
        });
        fxJob = job;
        job.running = true;
    }
    Component {
        id: fxComp
        Process {
            id: fp
            signal done(string out)
            property string got: ""
            stdout: StdioCollector { onStreamFinished: fp.got = text.trim() }
            onExited: code => fp.done(code === 0 && Platform.isAbs(fp.got) ? fp.got : "")
        }
    }
    Connections {
        target: Config
        function onSoundFxChanged() { if (root.active && root.status === "ready") root.applyFx(); }
    }

    function play() { if (active && status === "ready" && media) media.play(); }
    function pause() { if (media) media.pause(); }
    function toggle() { if (isPlaying) pause(); else play(); }
    function seek(sec) { if (media?.seekable) media.position = Math.max(0, sec / speed * 1000); }

    function stop() {
        waitForPre = false;
        if (job) job.running = false;
        if (media) { media.stop(); media.source = ""; }
        item = null;
        status = "idle";
        plainFile = "";
        speed = 1;
        onPlain = true;
        pendingSeek = -1;
        if (fxJob) { fxJob.running = false; fxJob = null; }
        rendering = false;
    }
}
