pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Finds a music video for the current track and keeps a
// muted copy (480p by default, see clipQuality) in ~/.cache/afterglow/clips for the backdrop. YouTube refuses
// direct playback of its stream URLs outside yt-dlp, so the clip is cached first.
// clip-search.py asks YouTube Music first, which marks the label's own uploads as
// official music videos; only without one does the YouTube search (yt-dlp) count.
// Only uploads that look like real clips are picked automatically; the user can
// step through other candidates, and the choice per track is remembered.
// The playing track's clip always comes first; once it is settled, the next
// track's clip is found and downloaded ahead (see UpNext).
Singleton {
    id: root

    readonly property string key: keyFor(Player.artist, Player.title)
    // "idle" | "searching" | "loading" | "ready" | "none"
    property string status: "idle"
    property var candidates: []     // [{ id, title, duration, score, clip }]
    property int choice: -1
    property string videoId: ""
    property string videoTitle: ""
    property real videoDuration: 0
    property string streamUrl: ""   // file:// URL of the cached clip

    // A clip much longer or shorter than the track cannot follow it: loop it instead.
    readonly property bool synced: videoDuration > 0 && Player.length > 0
        && Math.abs(videoDuration - Player.length) < 25

    // Light mode: no clips (no downloads, no video decoding); the cover shows instead.
    readonly property bool enabled: Config.videoBackground && !Power.light
    onEnabledChanged: {
        if (!enabled) {
            if (waitAhead) status = "idle";   // its job stops here: look again when clips are back
            dropAhead();
        } else if (status === "idle") debounce.restart();
        else prepare();
    }
    // Nothing more to do for the playing track (UpNext waits for this).
    readonly property bool settled: !enabled || status === "ready" || status === "none"

    readonly property string cacheDir: Platform.cacheDir
    readonly property string clipsDir: cacheDir + "/clips"
    // Video only (the backdrop is muted), no taller than the chosen quality.
    readonly property int quality: [144, 480, 720, 1080].includes(Config.clipQuality) ? Config.clipQuality : 480
    readonly property string format: "bv*[height<=Q][ext=mp4][vcodec^=avc1]/bv*[height<=Q][ext=mp4]/bv*[height<=Q]/bv*".replace(/Q/g, quality)

    function keyFor(artist, title) { return title ? artist + "\u0001" + title : ""; }

    onKeyChanged: {
        status = "idle";
        candidates = [];
        choice = -1;
        videoId = "";
        videoTitle = "";
        videoDuration = 0;
        streamUrl = "";
        cancel();
        waitAhead = false;
        // Prepared ahead (or played before): no need to wait for tidier tags.
        debounce.interval = cache.picks[key] || ahead?.key === key ? 250 : 1200;
        debounce.restart();
    }

    Timer {
        id: debounce
        interval: 1200
        onTriggered: root.start()
    }

    function start() {
        if (!enabled || key === "") return;
        // Already on its way from the time it was "next": wait for that instead of
        // downloading the same file twice. Work for any other track steps aside.
        if (ahead?.key === key) {
            waitAhead = true;
            status = ahead.stage === "search" ? "searching" : "loading";
            return;
        }
        dropAhead();
        const saved = cache.picks[key];
        if (saved?.none) { status = "none"; return; }
        if (saved?.id) { use(saved); return; }
        find(false);
    }

    // ---- Search and ranking

    // What the song is called and who sings it, as a clip on YouTube would name them.
    // Players and uploads hand us all sorts: "Lil Peep & XXXTentacion - Falling Down"
    // as the title (the artist up front), "castles w/ lil tracy (prod. nedarb)",
    // "UFO LUV - Live Version", artists styled as "☆LiL PEEP☆".
    function song(artist, title) {
        let a = Array.from(artist || "").map(c => c.toLowerCase() !== c.toUpperCase() || /[\w\s.&'$!+-]/.test(c) ? c : " ")
            .join("").replace(/\s+/g, " ").trim();
        let t = (title || "").replace(/\s*[\(\[].*?[\)\]]/g, "");
        const dash = t.match(/^(.*?)\s+[-–—]\s+(.*)$/);
        if (dash) {
            const tail = /\b(live|version|remaster(ed)?|edit|mix|remix|demo|acoustic|bonus|mono|stereo|instrumental|sped up|slowed)\b|версия|ремикс/i;
            if (tail.test(dash[2])) t = dash[1];
            else { t = dash[2]; a = dash[1].trim() || a; }
        }
        t = t.replace(/\s+(w\/|feat\.?|ft\.?|featuring|prod\.?)\s.*$/i, "").trim();
        return { artist: a, title: t || (title || "").trim() };
    }

    // Lowercase, without punctuation: "LET'S BURN" matches "Lets Burn".
    function plain(s) { return s.toLowerCase().replace(/[^\w\sЀ-ӿ]+/g, "").replace(/\s+/g, " ").trim(); }

    function cleanTitle(t) { return song("", t).title; }

    function query(artist, title) {
        const s = song(artist, title);
        return "ytsearch8:" + s.artist + " " + s.title + " official video";
    }

    readonly property string helper: Quickshell.shellDir + "/clip-search.py"
    function searchCommand(artist, title) {
        const s = song(artist, title);
        return Platform.py(helper, [s.artist, s.title, "--", "yt-dlp", "--no-warnings"]
            .concat(Config.ytCookieArgs(), ["--flat-playlist", "-J", query(artist, title)]), true);
    }

    function rank(entries, artist, title, length) {
        const s = song(artist, title);
        const want = plain(s.title);
        const who = plain(s.artist.split(/,|&|\bx\b|\bw\/|\bfeat|\bft\./i)[0]);
        // Reactions and breakdowns name the clip too ("… СМОТРИТ КЛИП: …").
        const bad = /lyric|текст|\baudio\b|альбом|album|slowed|sped up|speed up|reverb|remix|\blive\b|cover|karaoke|караоке|nightcore|\b8d\b|instrumental|минус|reacts?\b|reaction|реакц|смотрит|слушает|разбор|разбира|breakdown|review|обзор|пароди|parody|tiktok|visualizer|snippet/;
        return entries.filter(e => e && e.id).map(e => {
            const t = plain(e.title || "");
            const ch = plain(e.channel || e.uploader || "");
            let s = 0;
            const match = !!want && t.includes(want);
            s += match ? 3 : -4;
            if (who && (t.includes(who) || ch.includes(who))) s += 2;
            if (who && ch.includes(who)) s += 1;   // the artist's own channel
            // Loose on purpose: uploaders misspell "Official" ("Offical Video") all the time.
            const clip = !!e.official || /\bvideo\b|видео|клип|\bclip\b|\bmv\b/.test(t) || ch.endsWith("vevo");
            if (clip) s += 3;
            if (e.official) s += 4;               // YouTube Music: the label's official video
            const junk = bad.test(t) && !bad.test(title.toLowerCase());
            if (junk) s -= 5;
            const d = e.duration || 0;
            if (!d) s -= 1;
            else if (length > 0) s += (d - length >= -15 && d - length <= 120) ? 2 : -2;
            return { id: e.id, title: e.title || "", duration: d, score: s, clip, match, junk, official: !!e.official };
        }).sort((a, b) => b.score - a.score);
    }

    // Picked on its own only when it is this song: the artist's official videos of
    // other songs score high too.
    function good(c) { return c && c.clip && c.match && !c.junk && c.score >= 5; }

    function parse(text) {
        try { return JSON.parse(text).entries || []; } catch (e) { return []; }
    }

    // One process per search and per download: a new request never reuses the
    // process of the one before, whose late answer would show the wrong clip.
    property var searchJob: null
    property var fetchJob: null
    function cancel() {
        if (searchJob) searchJob.running = false;
        if (fetchJob) fetchJob.running = false;
        searchJob = null;
        fetchJob = null;
    }

    property bool pickAny: false   // user asked for "another clip": take whatever comes next
    function find(any) {
        pickAny = any;
        takeOver();
        if (searchJob) return;     // already looking for this track
        status = "searching";
        searchJob = searchComp.createObject(root, {
            command: searchCommand(Player.artist, Player.title)
        });
        searchJob.running = true;
    }

    Component {
        id: searchComp
        Process {
            id: search
            property string found: ""
            stdout: StdioCollector { onStreamFinished: search.found = text }
            onExited: code => {
                Qt.callLater(search.destroy);
                if (root.searchJob !== search) return;
                root.searchJob = null;
                const ranked = code === 0 ? root.rank(root.parse(found), Player.artist, Player.title, Player.length) : [];
                root.candidates = ranked;
                const best = ranked[0];
                if (best && (root.pickAny || root.good(best))) {
                    root.choice = 0;
                    root.use(best);
                    root.remember(root.key, best);
                } else {
                    root.status = "none";
                }
            }
        }
    }

    // ---- Download into the cache (or reuse), then play from disk

    // Browser cookies only on the first try. With them yt-dlp is held to YouTube's
    // web clients, which need its JS challenge solver; when the solver lags behind
    // YouTube no format is left, while the same clip downloads fine anonymously.
    // The backdrop is muted and public, so the retry goes without cookies, and once
    // that has rescued a download (here or in LocalPlayer) cookies stay out.
    function cookiesFor(retry) {
        return retry || LocalPlayer.cookiesBroken ? "" : Config.youtubeCookies;
    }

    function fetchCommand(id, retry) {
        const cookies = cookiesFor(retry);
        if (Platform.windows)
            return Platform.sys(["fetch", clipsDir, quality === 480 ? id : id + "-" + quality, "https://www.youtube.com/watch?v=" + id,
                                 format, cookies, String(Cache.limitBytes(Config.clipCacheMB)), "2M"]);
        return ["sh", "-c", Cache.pruneFn +
            'dir="$1"; id="$2"; vid="$6"; mkdir -p "$dir"; ' +
            'f=$(ls "$dir/$id".* 2>/dev/null | grep -vE "\\.(part|ytdl)" | head -1); ' +
            // Stopped (another track plays now): yt-dlp must stop too, not download on.
            'if [ -z "$f" ]; then trap \'kill "$pid" 2>/dev/null; exit 1\' TERM; yt-dlp --no-warnings -q ${4:+--cookies-from-browser "$4"} -N 8 --http-chunk-size 2M -f "$3" -o "$dir/$id.%(ext)s" "https://www.youtube.com/watch?v=$vid" & pid=$!; wait "$pid" || exit 1; ' +
            'f=$(ls "$dir/$id".* 2>/dev/null | grep -vE "\\.(part|ytdl)" | head -1); fi; ' +
            '[ -n "$f" ] || exit 1; touch "$f"; ' +
            'prune "$dir" "$5"; ' +
            'echo "$f"',
            "sh", clipsDir, quality === 480 ? id : id + "-" + quality, format, cookies,
            String(Cache.limitBytes(Config.clipCacheMB)), id];
    }

    // A download that failed with cookies and then worked without them.
    function noteRescue() {
        if (Config.youtubeCookies && !LocalPlayer.cookiesBroken) {
            console.warn("Afterglow: clips download without browser cookies only; leaving them out");
            LocalPlayer.cookiesBroken = true;
        }
    }

    function use(c) {
        takeOver();
        videoId = c.id;
        videoTitle = c.title || "";
        videoDuration = c.duration || 0;
        streamUrl = "";
        status = "loading";
        startFetch(c.id, false);
    }

    function startFetch(id, retry) {
        if (fetchJob) fetchJob.running = false;
        fetchJob = fetchComp.createObject(root, { videoId: id, retried: retry, command: fetchCommand(id, retry) });
        fetchJob.running = true;
    }

    // A new quality applies to the clip on screen right away.
    Connections {
        target: Config
        function onClipQualityChanged() {
            if (root.videoId !== "" && !root.searchJob)
                root.use({ id: root.videoId, title: root.videoTitle, duration: root.videoDuration });
        }
    }

    Component {
        id: fetchComp
        Process {
            id: fetch
            property string videoId: ""
            property bool retried: false
            property string out: ""
            stdout: SplitParser { onRead: line => fetch.out = line.trim() }
            onExited: code => {
                Qt.callLater(fetch.destroy);
                if (root.fetchJob !== fetch) return;
                root.fetchJob = null;
                if (code === 0 && Platform.isAbs(out)) {
                    if (retried) root.noteRescue();
                    root.streamUrl = Platform.fileUrl(out);
                    root.status = "ready";
                } else if (!retried && root.cookiesFor(false) !== "" && videoId === root.videoId) {
                    root.startFetch(videoId, true);
                } else {
                    root.status = "none";
                }
            }
        }
    }

    // ---- User choices

    // Step to the next candidate (searching first if needed) and remember it.
    function next() {
        if (key === "") return;
        if (candidates.length === 0) { find(true); return; }
        choice = (choice + 1) % candidates.length;
        const c = candidates[choice];
        use(c);
        remember(key, c);
    }

    // "No clip for this track", remembered.
    function hide() {
        if (key === "") return;
        cancel();
        takeOver();
        const picks = Object.assign({}, cache.picks);
        picks[key] = { none: true };
        cache.picks = picks;
        streamUrl = "";
        status = "none";
    }

    function remember(k, c) {
        const picks = Object.assign({}, cache.picks);
        picks[k] = { id: c.id, title: c.title, duration: c.duration };
        cache.picks = picks;
    }

    // ---- The next track's clip, while this one plays

    property var ahead: null         // { key, track, stage: "search" | "fetch", job }
    property bool waitAhead: false   // the playing track is the one being prepared

    readonly property string aheadKey: UpNext.prepare
    onAheadKeyChanged: prepare()

    function dropAhead() {
        const a = ahead;
        ahead = null;
        waitAhead = false;
        if (a?.job) a.job.running = false;
    }

    // The user (or a fresh search) decides about the playing track now: what was
    // prepared for it must not download beside that, nor overwrite the choice.
    function takeOver() { if (ahead?.key === key) dropAhead(); }

    function prepare() {
        const k = aheadKey, t = UpNext.track;
        if (!enabled || !t || k === "" || k === key || ahead?.key === k) return;
        dropAhead();
        const saved = cache.picks[k];
        if (saved?.none) return;
        const a = { key: k, stage: "", job: null, track: t };
        ahead = a;
        // A remembered clip may have been cleared from the disk since: this checks too.
        if (saved?.id) aheadFetch(a, saved.id, false);
        else aheadRun(a, "search", searchCommand(a.track.artist, a.track.title), (code, out) => aheadFound(a, code, out));
    }

    function aheadRun(a, stage, command, done) {
        a.stage = stage;
        if (waitAhead) status = stage === "search" ? "searching" : "loading";
        a.job = aheadComp.createObject(root, { command, done: (code, out) => { if (root.ahead === a) done(code, out); } });
        a.job.running = true;
    }

    // Only a search that answered can say "no clip": a failed one (no network,
    // yt-dlp broken) leaves the track to be looked up again when it plays.
    function aheadFound(a, code, out) {
        let entries = null;
        if (code === 0) try { entries = JSON.parse(out).entries; } catch (e) {}
        if (!Array.isArray(entries)) { aheadDone(); return; }
        const best = rank(entries, a.track.artist, a.track.title, a.track.length)[0];
        if (good(best)) {
            remember(a.key, best);
            aheadFetch(a, best.id, false);
        } else {
            const picks = Object.assign({}, cache.picks);
            picks[a.key] = { none: true };
            cache.picks = picks;
            aheadDone();
        }
    }

    function aheadFetch(a, id, retry) {
        aheadRun(a, "fetch", fetchCommand(id, retry), code => {
            if (code !== 0 && !retry && cookiesFor(false) !== "") { aheadFetch(a, id, true); return; }
            if (code === 0 && retry) noteRescue();
            aheadDone();
        });
    }

    // Its track may be playing by now: carry on from what is known and on disk.
    function aheadDone() {
        const waited = waitAhead;
        ahead = null;
        waitAhead = false;
        if (waited) start();
    }

    Component {
        id: aheadComp
        Process {
            id: ap
            property var done
            property string out: ""
            stdout: StdioCollector { onStreamFinished: ap.out = text }
            onExited: code => {
                Qt.callLater(ap.destroy);
                ap.done(code, ap.out);
            }
        }
    }

    // ---- Remembered choices

    FileView {
        id: file
        path: root.cacheDir + "/clips.json"
        onAdapterUpdated: writeAdapter()
        onLoadFailed: error => { if (error === FileViewError.FileNotFound) mkdir.running = true; }
        // "No clip" marks from before version 2 came from failed downloads and
        // searches, and from titles read wrongly: let those tracks be looked up again.
        onLoaded: {
            if (cache.version >= 2) return;
            const picks = {};
            for (const k in cache.picks)
                if (!cache.picks[k]?.none) picks[k] = cache.picks[k];
            cache.picks = picks;
            cache.version = 2;
            if (root.status === "none") root.start();
        }

        JsonAdapter {
            id: cache
            property int version: 0
            property var picks: ({})
        }
    }

    Process {
        id: mkdir
        command: Platform.mkdirCmd(root.cacheDir)
        onExited: file.writeAdapter()
    }
}
