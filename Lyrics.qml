pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Time-synced lyrics for the playing track: the user's own .lrc files first, then
// LRCLIB (https://lrclib.net), NetEase Cloud Music and YouTube Music.
Singleton {
    id: root

    // [{ time: seconds, text: string }]
    property var lines: []
    property bool synced: false
    // "idle" | "loading" | "ready" | "none"
    property string status: "idle"

    readonly property string key: Player.title !== "" ? Player.artist + "\u0001" + Player.title : ""
    property var cache: ({})

    // Playback time used for lyrics: a little ahead so a line appears as it is
    // sung, plus the user's own corrections: `lyricsOffset` in config.json for
    // every song, and this song's own nudge (keys [ and ], kept in lyrics-offsets.json).
    readonly property real now: Player.position + 0.2 + Config.lyricsOffset + trackOffset

    // ---- This song's timing nudge, seconds; positive = words come earlier.

    readonly property real trackOffset: key !== "" ? (offsets.songs[key] ?? 0) : 0
    // Bumped on every nudge so the timing chip can show itself for a moment.
    property int nudged: 0

    function nudge(delta) {
        if (key === "") return;
        setOffset(Math.round((trackOffset + delta) * 100) / 100);
    }
    function resetOffset() { setOffset(0); }
    function setOffset(v) {
        v = Math.max(-10, Math.min(10, v));
        const songs = Object.assign({}, offsets.songs);
        if (Math.abs(v) < 0.001) delete songs[key]; else songs[key] = v;
        offsets.songs = songs;   // a new object, so bindings and the file update
        nudged++;
    }
    // "вовремя", "раньше на 0,25 с", "позже на 1 с"
    function offsetText(v) {
        if (Math.abs(v) < 0.001) return "вовремя";
        const n = String(Math.round(Math.abs(v) * 100) / 100).replace(".", ",");
        return (v > 0 ? "раньше на " : "позже на ") + n + " с";
    }

    FileView {
        id: offsetsFile
        path: Platform.dataDir + "/lyrics-offsets.json"
        onAdapterUpdated: writeAdapter()
        onLoadFailed: error => { if (error === FileViewError.FileNotFound) offsetsDir.running = true; }
        JsonAdapter {
            id: offsets
            property var songs: ({})
        }
    }
    Process {
        id: offsetsDir
        command: Platform.mkdirCmd(Platform.dataDir)
        onExited: offsetsFile.writeAdapter()
    }

    readonly property int index: {
        if (!synced || lines.length === 0) return -1;
        const t = now;
        let lo = 0, hi = lines.length - 1, res = -1;
        while (lo <= hi) {
            const mid = (lo + hi) >> 1;
            if (lines[mid].time <= t) { res = mid; lo = mid + 1; } else hi = mid - 1;
        }
        return res;
    }
    readonly property string current: index >= 0 ? lines[index].text : ""
    readonly property string currentAdlib: index >= 0 ? (lines[index].adlib ?? "") : ""
    // 0..1 progress through the current line (karaoke sweep)
    readonly property real lineProgress: {
        if (index < 0) return 0;
        const start = lines[index].time;
        const end = index + 1 < lines.length ? lines[index + 1].time : Math.max(start + 4, Player.length);
        return Math.max(0, Math.min(1, (now - start) / Math.max(0.5, end - start)));
    }

    // ---- Instrumental stretches: the intro before the first line, and any gap
    // where the current line has been sung (same pace estimate as the stage:
    // ~0.22 s + 0.05 s per letter a word) and the next one is still 6 s or more off.
    readonly property real minInterlude: 6
    // Seconds at which the singing of line i is over (estimated).
    function sungEnd(i) {
        if (i < 0) return 0;
        const text = (lines[i].text || "").trim();
        if (text === "" || text === "♪") return lines[i].time;
        const words = text.split(/\s+/);
        return lines[i].time + words.reduce((a, w) => a + 0.22 + 0.05 * w.length, 0);
    }
    readonly property real gapStart: synced && index + 1 < lines.length ? sungEnd(index) : 0
    readonly property real gapEnd: synced && index + 1 < lines.length ? lines[index + 1].time : 0
    readonly property bool interlude: status === "ready" && synced && gapEnd - gapStart >= minInterlude
        && now >= gapStart + 1 && now < gapEnd
    readonly property real interludeLeft: interlude ? gapEnd - now : 0
    // 1 → 0 through the stretch.
    readonly property real interludeFrac: interlude ? Math.max(0, Math.min(1, interludeLeft / (gapEnd - gapStart - 1))) : 0

    onKeyChanged: debounce.restart()

    Timer {
        id: debounce
        interval: 400
        onTriggered: root.load()
    }

    function apply(entry) {
        lines = entry.lines;
        synced = entry.synced;
        picked = entry.picked === true;
        status = entry.lines.length ? "ready" : "none";
    }

    readonly property string folder: Platform.dataDir + "/lyrics"
    // Lyrics picked by hand ("Другой текст") are saved here as the user's own
    // .lrc, so they win over anything found online from then on.
    readonly property string pickedDir: folder + "/picked"
    // The words on screen are a hand-picked version.
    property bool picked: false
    // Asks the window to open "Другой текст" (IPC pickLyrics).
    signal pickRequested
    readonly property string ytmHelper: Quickshell.shellDir + "/lyrics-ytm.py"

    // Nothing more to do for the playing track (UpNext waits for this).
    readonly property bool settled: key !== "" && loadedKey === key && (status === "ready" || status === "none")
    property string loadedKey: ""

    function load() {
        const k = key;
        loadedKey = k;
        if (k === "") { apply({ lines: [], synced: false }); status = "idle"; return; }
        if (cache[k]) { apply(cache[k]); return; }
        status = "loading";
        lines = [];
        lookup(k, { artist: Player.artist, title: Player.title, album: Player.album, len: Player.length });
    }

    // The next track's words, looked up while this one plays (see UpNext).
    readonly property string aheadKey: settled ? UpNext.prepare : ""
    onAheadKeyChanged: {
        const t = UpNext.track;
        if (aheadKey === "" || !t || cache[aheadKey]) return;
        lookup(aheadKey, { artist: t.artist, title: t.title, album: t.album, len: t.length });
    }

    // Lookups under way: a track that starts to play while its words are already
    // being looked up waits for that answer.
    property var inflight: ({})

    // Sources in order; each calls back with { synced, plain } (LRC text, plain
    // text, or empty). The first synced result wins; the first plain one is kept
    // in case nothing synced turns up.
    //   1. the user's own .lrc in ~/.local/share/afterglow/lyrics (always wins)
    //   2. LRCLIB   3. NetEase Cloud Music   4. YouTube Music (unofficial)
    function lookup(k, info) {
        if (inflight[k]) return;
        inflight[k] = true;
        const t = Object.assign({}, info, {
            first: info.artist.split(/\/|,|&| feat\.?| ft\.?| x /i)[0].trim(),
            clean: cleanTitle(info.title)
        });
        const sources = [fromFolder, fromLrclib, fromNetease, fromYoutubeMusic];

        const done = (synced, plain, picked) => {
            delete inflight[k];
            if (cache[k]) return;      // picked by hand meanwhile
            // Nothing found ahead of time may be a network hiccup: ask again when it plays.
            if (k !== root.key && !synced && !plain) return;
            finish(k, synced, plain, picked);
        };
        let fallback = "";
        const next = i => {
            // Neither playing nor next any more: stop asking.
            if (k !== root.key && k !== UpNext.key && k !== UpNext.prepare) { delete inflight[k]; return; }
            if (i >= sources.length) { done("", fallback); return; }
            sources[i](t, res => {
                if (res?.synced) { done(res.synced, "", res.picked); return; }
                if (res?.plain && !fallback) fallback = res.plain;
                // A plain file of the user's own beats anything found online.
                if (i === 0 && fallback) { done("", fallback, res.picked); return; }
                next(i + 1);
            });
        };
        next(0);
    }

    // Lowercase letters and digits only, so "Artist - Title (Live).lrc" and the
    // player's tags compare equal.
    function norm(s) {
        return (s || "").toLowerCase().replace(/ё/g, "е").replace(/[\s.,'"`’!?¿¡()\[\]{}\-–—_&:;\/\\|+*#@$%^~<>=]+/g, "");
    }

    // ---- 1. Own files: "Artist - Title.lrc" or "Title.lrc", any case, subfolders too.
    // A file without time stamps counts as plain lyrics.
    function fromFolder(t, done) {
        const want = [norm(t.artist + t.title), norm(t.first + t.title), norm(t.first + t.clean),
                      norm(t.title), norm(t.clean)];
        run(Platform.windows ? Platform.sys(["find-lyrics", folder])
            : ["sh", "-c", 'mkdir -p "$1"; find -L "$1" -maxdepth 3 -type f \\( -iname "*.lrc" -o -iname "*.txt" \\)', "sh", folder], text => {
            const files = text.split("\n").filter(f => f);
            const name = f => norm(Platform.baseName(f).replace(/\.(lrc|txt)$/i, ""));
            let hit = "";
            for (const w of want) {
                hit = files.find(f => name(f) === w) || "";
                if (hit) break;
            }
            if (!hit) { done(null); return; }
            const mine = Platform.slashes(hit).startsWith(Platform.slashes(root.pickedDir) + "/");
            run(Platform.windows ? Platform.sys(["cat", hit]) : ["cat", hit], body => done(/\[\d+:\d+(\.\d+)?\]/.test(body) ? { synced: body, picked: mine } : { plain: body, picked: mine }));
        });
    }

    // A helper process per request: cb(stdout) exactly once, when it has ended.
    // (A shared process restarted for the next track answered for it with the
    // cut-off output of the one before.)
    function run(command, cb) {
        runComp.createObject(root, { command, cb, running: true });
    }
    Component {
        id: runComp
        Process {
            id: rp
            property var cb
            property string got: ""
            stdout: StdioCollector { onStreamFinished: rp.got = text }
            onExited: { rp.cb(rp.got); Qt.callLater(rp.destroy); }
        }
    }

    // ---- 2. LRCLIB, most exact first:
    //   exact match with album and duration, without album, field search
    //   (track + first artist), free-text search. Results ranked by synced
    //   lyrics, then by closeness of duration.
    function fromLrclib(t, done) {
        const enc = encodeURIComponent;
        const base = "https://lrclib.net/api/";
        const pick = list => {
            if (!Array.isArray(list) || !list.length) return null;
            const near = x => t.len > 0 && x.duration ? Math.abs(x.duration - t.len) : 0;
            const ok = list.filter(x => !t.len || !x.duration || near(x) < 12);
            ok.sort((a, b) => (!!b.syncedLyrics - !!a.syncedLyrics) || (near(a) - near(b)));
            return ok[0] ?? null;
        };
        const steps = [];
        if (t.album && t.len > 0) steps.push(base + "get?artist_name=" + enc(t.artist) + "&track_name=" + enc(t.title) + "&album_name=" + enc(t.album) + "&duration=" + Math.round(t.len));
        steps.push(base + "get?artist_name=" + enc(t.first) + "&track_name=" + enc(t.clean) + (t.len > 0 ? "&duration=" + Math.round(t.len) : ""));
        steps.push(base + "search?track_name=" + enc(t.clean) + "&artist_name=" + enc(t.first));
        steps.push(base + "search?q=" + enc(t.clean + " " + t.first));

        let plain = "";
        const next = i => {
            if (i >= steps.length) { done({ plain: plain }); return; }
            request(steps[i], (ok, data) => {
                const hit = Array.isArray(data) ? pick(data) : (ok ? data : null);
                if (hit?.syncedLyrics) { done({ synced: hit.syncedLyrics }); return; }
                if (hit?.plainLyrics && !plain) plain = hit.plainLyrics;
                next(i + 1);
            });
        };
        next(0);
    }

    // ---- 3. NetEase Cloud Music: big catalogue with synced lyrics, also for
    // Russian and Asian music. Its search is loose, so a hit must match the first
    // artist, the title and (when known) the duration.
    function fromNetease(t, done) {
        const a = norm(t.first), c = norm(t.clean);
        if (!a || !c) { done(null); return; }
        const q = encodeURIComponent(t.first + " " + t.clean);
        request("https://music.163.com/api/search/get?type=1&limit=10&s=" + q, (ok, data) => {
            const songs = ok ? (data?.result?.songs ?? []) : [];
            const song = songs.find(s => {
                const name = norm(s.name), artists = norm((s.artists || []).map(x => x.name).join(""));
                const len = (s.duration || 0) / 1000;
                return artists.includes(a) && (name === c || name.startsWith(c) || c.startsWith(name) && name.length > 2)
                    && (!t.len || !len || Math.abs(len - t.len) < 12);
            });
            if (!song) { done(null); return; }
            request("https://music.163.com/api/song/lyric?lv=1&id=" + song.id, (ok2, lyr) => {
                const text = ok2 ? (lyr?.lrc?.lyric ?? "") : "";
                // Drop the credit lines NetEase puts first ("作词 : …", "作曲 : …").
                const body = text.split("\n").filter(l => !/^\s*(\[[^\]]*\])+\s*[一-鿿]+\s*[:：]/.test(l)).join("\n");
                if (/\[\d+:\d+(\.\d+)?\]\s*\S/.test(body)) done({ synced: body });
                else done(null);
            });
        });
    }

    // ---- 4. YouTube Music through lyrics-ytm.py: often has Russian lyrics,
    // synced when the app shows them in time. Unofficial, may stop working.
    function fromYoutubeMusic(t, done) {
        run(Platform.windows ? Platform.sys(["timeout", "25"].concat(Platform.py(ytmHelper, [t.artist, t.title], true)))
                         : ["timeout", "25", "python3", "-I", ytmHelper, t.artist, t.title], text => {
            const lrc = /^\[\d+:\d+(\.\d+)?\]/m.test(text);
            done(text.trim() === "" ? null : lrc ? { synced: text } : { plain: text });
        });
    }

    function finish(k, synced, plain, picked) {
        let entry = { lines: [], synced: false };
        if (synced) entry = { lines: parseLrc(synced).map(splitAdlibs), synced: true };
        else if (plain) entry = {
            lines: plain.split("\n").filter(l => l.trim() !== "").map(t => splitAdlibs({ time: 0, text: t })),
            synced: false
        };
        entry.picked = picked === true;
        cache[k] = entry;
        if (k === key) apply(entry);
    }

    // ---- Picking lyrics by hand: other versions from LRCLIB and NetEase.

    // cb(list, finished) as answers come in; list items:
    // { from, id, title, artist, album, length, synced (bool|null), text }
    function findCandidates(query, cb) {
        const q = query.trim();
        if (q === "") { cb([], true); return; }
        let list = [], left = 2;
        const add = (items) => {
            list = list.concat(items);
            left--;
            // Synced first, then LRCLIB's own order; NetEase after its synced ones are unknown.
            list.sort((a, b) => (b.synced === true) - (a.synced === true));
            cb(list, left === 0);
        };
        request("https://lrclib.net/api/search?q=" + encodeURIComponent(q), (ok, data) => {
            add((ok && Array.isArray(data) ? data : []).filter(x => x.syncedLyrics || x.plainLyrics).slice(0, 15).map(x => ({
                from: "LRCLIB", id: String(x.id), title: x.trackName || "", artist: x.artistName || "", album: x.albumName || "",
                length: x.duration || 0, synced: !!x.syncedLyrics, text: x.syncedLyrics || x.plainLyrics
            })));
        });
        request("https://music.163.com/api/search/get?type=1&limit=10&s=" + encodeURIComponent(q), (ok, data) => {
            add((ok ? (data?.result?.songs ?? []) : []).map(s => ({
                from: "NetEase", id: String(s.id), title: s.name || "", artist: (s.artists || []).map(a => a.name).join(", "),
                album: s.album?.name ?? "", length: (s.duration || 0) / 1000, synced: null, text: ""
            })));
        });
    }

    // Put a candidate on screen for the playing song and keep it as the user's own file.
    // cb(ok, why)
    function choose(c, cb) {
        const k = key;
        if (k === "") { cb?.(false, "Ничего не играет"); return; }
        const use = text => {
            if (!text || !text.trim()) { cb?.(false, "У этой версии нет текста"); return; }
            const isLrc = /\[\d+:\d+(\.\d+)?\]/.test(text);
            savePick(text, isLrc);
            if (k === key) finish(k, isLrc ? text : "", isLrc ? "" : text, true);
            cb?.(true, "");
        };
        if (c.from === "NetEase" && !c.text) {
            request("https://music.163.com/api/song/lyric?lv=1&id=" + c.id, (ok, lyr) => {
                const text = ok ? (lyr?.lrc?.lyric ?? "") : "";
                use(text.split("\n").filter(l => !/^\s*(\[[^\]]*\])+\s*[一-鿿]+\s*[:：]/.test(l)).join("\n"));
            });
        } else use(c.text);
    }

    // "Artist - Title.lrc" (or .txt without time stamps), safe on every file system.
    function pickPath(ext) {
        const name = (Player.artist ? Player.artist + " - " : "") + Player.title;
        return pickedDir + "/" + name.replace(/[\/\\:*?"<>|\x00-\x1f]+/g, " ").replace(/\s+/g, " ").trim().slice(0, 150) + ext;
    }
    function savePick(text, isLrc) {
        const path = pickPath(isLrc ? ".lrc" : ".txt");
        const other = pickPath(isLrc ? ".txt" : ".lrc");
        const job = writeComp.createObject(root, { target: path, body: text, command: Platform.mkdirCmd(pickedDir) });
        job.running = true;
        // A pick of the other kind made before would win the next lookup: drop it.
        run(Platform.rmCmd(other), () => {});
    }
    Component {
        id: writeComp
        Process {
            id: wp
            property string target
            property string body
            onExited: {
                const f = fileComp.createObject(root, { path: wp.target });
                f.setText(wp.body);
                Qt.callLater(() => { f.destroy(); wp.destroy(); });
            }
        }
    }
    Component {
        id: fileComp
        FileView { blockWrites: true }
    }

    // Back to what Afterglow finds by itself.
    function unpick() {
        const k = key;
        let n = 2;
        const again = () => { if (--n === 0 && k === key) { delete cache[k]; load(); } };
        run(Platform.rmCmd(pickPath(".lrc")), again);
        run(Platform.rmCmd(pickPath(".txt")), again);
    }

    // Adlibs: the short "(yeah)", "(uh)", "(е-е)" sung around a line leave the line
    // and go to `adlib`, shown small beside it. A line that is all in brackets
    // (a backing line of its own) stays as it is.
    function splitAdlibs(line) {
        const re = /\s*\(([^()]{1,40})\)\s*/g;
        const found = [];
        const main = line.text.replace(re, (m, inner) => { found.push(inner.trim()); return " "; })
            .replace(/\s+/g, " ").replace(/\s+([,.!?;:…])/g, "$1").trim();
        if (found.length === 0 || main === "" || main === "♪") return { time: line.time, text: line.text, adlib: "" };
        return { time: line.time, text: main, adlib: found.join(" · ") };
    }

    function cleanTitle(t) {
        return t.replace(/\s*[\(\[].*?[\)\]]/g, "").replace(/\s+-\s+.*$/, "").replace(/\s+(feat|ft)\.?\s.*$/i, "").trim();
    }

    function parseLrc(text) {
        const out = [];
        const re = /\[(\d+):(\d+(?:\.\d+)?)\]/g;
        for (const raw of text.split("\n")) {
            const stamps = [];
            let m;
            re.lastIndex = 0;
            while ((m = re.exec(raw)) !== null) stamps.push(parseInt(m[1]) * 60 + parseFloat(m[2]));
            const body = raw.replace(re, "").trim();
            for (const s of stamps) out.push({ time: s, text: body || "♪" });
        }
        out.sort((a, b) => a.time - b.time);
        return out;
    }

    // A site that does not answer in 12 s counts as "nothing found", so the
    // next source gets its turn instead of "loading" for ever.
    function request(url, cb) {
        let over = false;
        const guard = guardComp.createObject(root, { hit: () => {
            if (over) return;
            over = true;
            cb(false, null);
        } });
        Net.request({ url, timeout: 12 }, (status, text) => {
            if (over) return;
            over = true;
            guard.destroy();
            let data = null, ok = status === 200;
            if (ok) try { data = JSON.parse(text); } catch (e) { ok = false; }
            cb(ok, data);
        });
    }
    Component {
        id: guardComp
        Timer {
            property var hit
            interval: 12000
            running: true
            onTriggered: { hit(); destroy(); }
        }
    }
}
