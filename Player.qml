pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris

// What is playing, wherever it plays: Afterglow's own LocalPlayer while the queue
// runs a non-Spotify track, otherwise the "current" MPRIS player (Spotify,
// browsers, mpv, ...). Also derives a colour palette from the cover.
Singleton {
    id: root

    property MprisPlayer last: null
    readonly property MprisPlayer active: {
        const ps = Mpris.players.values;
        if (Config.source !== "auto") {
            const own = ps.filter(p => sourceKey(p) === Config.source);
            if (own.length) return own.find(p => p.isPlaying) ?? own[0];
        }
        // Two players at once: the one the user picked in "which one?" while it plays.
        if (followKey !== "") {
            const picked = ps.find(p => p.isPlaying && sourceKey(p) === followKey);
            if (picked) return picked;
        }
        const playing = ps.find(p => p.isPlaying);
        if (playing) return playing;
        // Nothing plays: the default player from the settings, when it is open.
        if (Config.defaultPlayer) {
            const fav = ps.find(p => sourceKey(p) === Config.defaultPlayer);
            if (fav) return fav;
        }
        if (last && ps.includes(last)) return last;
        return ps[0] ?? null;
    }
    // ---- Two players at once ("Играют два плеера"): which one to follow and hear.

    // The source the user picked while more than one played ("" = none).
    property string followKey: ""
    // Kinds of player playing right now, e.g. ["spotify", "youtube"].
    readonly property var playingKeys: {
        const out = [];
        for (const p of Mpris.players.values)
            if (p.isPlaying) { const k = sourceKey(p); if (!out.includes(k)) out.push(k); }
        return out;
    }
    // The set the user already answered for with "keep both": not asked again.
    property string settled: ""
    // Ask while two kinds play, in "auto", and Afterglow's own player is not the one sounding.
    readonly property var conflict: Config.source === "auto" && !local && playingKeys.length > 1
        && settled !== playingKeys.slice().sort().join("|") ? playingKeys : []
    onPlayingKeysChanged: if (playingKeys.length <= 1) settled = ""

    // Hear only `key`: the others are paused.
    function hearOnly(key) {
        followKey = key;
        for (const p of Mpris.players.values)
            if (p.isPlaying && sourceKey(p) !== key && p.canPause) p.pause();
    }
    // Keep both playing; show `key`.
    function followBoth(key) {
        followKey = key;
        settled = playingKeys.slice().sort().join("|");
    }

    // Deferred so writing `last` does not re-enter the `active` binding.
    onActiveChanged: if (active) Qt.callLater(() => { if (active) last = active; })

    // Afterglow is playing a queued track itself.
    readonly property bool local: Queue.localActive
    readonly property var item: LocalPlayer.item

    readonly property bool hasPlayer: local || active !== null
    readonly property bool isPlaying: local ? LocalPlayer.isPlaying : (active?.isPlaying ?? false)
    readonly property string title: local ? (item?.title ?? "") : (active?.trackTitle || "")
    readonly property string artist: local ? (item?.artist ?? "") : (active?.trackArtist || "")
    readonly property string album: local ? (item?.album ?? "") : (active?.trackAlbum || "")
    readonly property string artUrl: local ? (item?.art ?? "") : (active?.trackArtUrl || "")
    readonly property real length: local ? LocalPlayer.length : (active?.length ?? 0)
    readonly property real position: local ? LocalPlayer.position : (active?.position ?? 0)
    readonly property real progress: length > 0 ? Math.min(1, position / length) : 0
    readonly property string identity: local ? "Afterglow" : (active?.identity || "")
    readonly property string source: local ? (item?.source ?? "") : sourceKey(active)
    readonly property string sourceLabel: local ? "Afterglow · " + sourceName(source, null) : sourceName(source, active)

    readonly property bool canSeek: local ? LocalPlayer.status === "ready" : (active?.canSeek ?? false)
    readonly property bool canToggle: local ? LocalPlayer.status === "ready" : (active?.canTogglePlaying ?? false)
    readonly property bool canNext: Queue.active ? true : (active?.canGoNext ?? false)
    readonly property bool canPrevious: Queue.active ? true : (active?.canGoPrevious ?? false)
    readonly property bool volumeSupported: local || (active?.volumeSupported ?? false)
    readonly property real volume: local ? LocalPlayer.volume : (active?.volume ?? 0)

    function setVolume(v) {
        v = Math.max(0, Math.min(1, v));
        if (local) LocalPlayer.volume = v;
        else if (active?.volumeSupported) active.volume = v;
    }
    function setPosition(sec) {
        if (local) LocalPlayer.seek(sec);
        else if (active?.canSeek) active.position = Math.max(0, sec);
    }

    // ---- Shuffle: of our queue while it plays, otherwise the player's own (as it
    // reports it, so a change made in the Spotify app shows here too).

    readonly property bool queueLeads: Queue.active || active === null
    readonly property bool canShuffle: queueLeads ? Queue.canShuffle : (active?.shuffleSupported ?? false)
    readonly property bool shuffle: queueLeads ? Queue.shuffled : canShuffle && (active?.shuffle ?? false)
    function toggleShuffle() {
        if (!canShuffle) return;
        if (queueLeads) { Queue.setShuffle(!Queue.shuffled); return; }
        const on = !active.shuffle;
        active.shuffle = on;
        if (source === "spotify") Spotify.wishShuffle(on);   // make sure it took
    }

    // spotify:track:ID for Spotify, otherwise the page URL the player reports
    readonly property string trackUri: {
        if (local) return item?.uri ?? "";
        const id = String(active?.metadata?.["mpris:trackid"] ?? "");
        // The desktop app reports /com/spotify/track/ID, spotifyd a path of its own;
        // both end in spotify/track/ID. Fall back to an open.spotify.com URL.
        const url = String(active?.metadata?.["xesam:url"] ?? "");
        const m = id.match(/spotify\/track\/(\w+)/) || url.match(/open\.spotify\.com\/track\/(\w+)/);
        if (m) return "spotify:track:" + m[1];
        return String(active?.metadata?.["xesam:url"] ?? "");
    }

    // ---- Sources: one entry per kind of player (Spotify app, a browser tab on VK, ...)

    function sourceKey(p) {
        if (!p) return "";
        const id = (p.identity || "").toLowerCase();
        const bus = (p.dbusName || "").toLowerCase();
        if (id.includes("spotify") || bus.includes("spotify")) return "spotify";
        if (id.includes("yandex") || bus.includes("yandex")) return "yandex";
        const url = String(p.metadata?.["xesam:url"] ?? "");
        const host = (url.match(/^https?:\/\/([^/]+)/) || [])[1] || "";
        if (host.includes("music.youtube")) return "youtube-music";
        if (host.includes("youtube") || host.includes("youtu.be")) return "youtube";
        if (host.includes("vk.com") || host.includes("vk.ru")) return "vk";
        if (host.includes("soundcloud")) return "soundcloud";
        if (host.includes("music.yandex")) return "yandex";
        if (host.includes("music.apple")) return "apple";
        if (host.includes("open.spotify")) return "spotify-web";
        return bus.replace(/^org\.mpris\.mediaplayer2\./, "").split(".")[0] || id || "player";
    }

    readonly property var sourceNames: ({
        "spotify": "Spotify", "spotify-web": "Spotify Web", "yandex": "Яндекс Музыка",
        "youtube-music": "YouTube Music", "youtube": "YouTube", "vk": "VK Музыка", "soundcloud": "SoundCloud",
        "apple": "Apple Music", "local": "Мои файлы"
    })
    readonly property var sourceColors: ({
        "spotify": "#1ed760", "spotify-web": "#1ed760", "yandex": "#ffcc00",
        "youtube-music": "#ff2d55", "youtube": "#ff2d55", "vk": "#2787f5", "soundcloud": "#ff6a1f",
        "apple": "#fa2d48", "local": "#9b8cff"
    })
    function sourceName(key, p) { return sourceNames[key] ?? p?.identity ?? key; }
    function sourceColor(key) { return sourceColors[key] ?? "#c8c8d0"; }

    // [{ key, name, color, playing, title }]
    readonly property var sources: {
        const out = [];
        for (const p of Mpris.players.values) {
            const key = sourceKey(p);
            const prev = out.find(o => o.key === key);
            if (prev) { if (p.isPlaying) { prev.playing = true; prev.title = p.trackTitle; } continue; }
            out.push({ key, name: sourceName(key, p), color: sourceColor(key), playing: p.isPlaying, title: p.trackTitle || "" });
        }
        return out;
    }

    function playerFor(key) {
        const own = Mpris.players.values.filter(p => sourceKey(p) === key);
        return own.find(p => p.isPlaying) ?? own[0] ?? null;
    }

    function toggle() {
        if (local) LocalPlayer.toggle();
        else if (active?.canTogglePlaying) active.togglePlaying();
        else if (!active) startDefault();
    }

    // Play with no player around: start the default one from the settings.
    readonly property var defaultPages: ({
        "youtube-music": "https://music.youtube.com", "yandex": "https://music.yandex.ru",
        "vk": "https://vk.com/audio", "soundcloud": "https://soundcloud.com", "apple": "https://music.apple.com"
    })
    function startDefault() {
        const d = Config.defaultPlayer;
        if (d === "spotify") {
            if (Spotify.connected) Spotify.launchAndPlay(null, "");
            else Qt.openUrlExternally("spotify:");
        }
        else if (defaultPages[d]) Qt.openUrlExternally(defaultPages[d]);
        else Queue.resume();
    }
    // While Afterglow's queue runs, next/previous walk the queue, not the player's own list.
    function next() {
        if (Queue.active) Queue.advance();
        else if (active?.canGoNext) active.next();
    }
    function previous() {
        if (Queue.active) Queue.back();
        else if (active?.canGoPrevious) active.previous();
    }
    function seekTo(fraction) {
        if (length > 0) setPosition(fraction * length);
    }

    function fmt(sec) {
        if (!isFinite(sec) || sec < 0) sec = 0;
        const m = Math.floor(sec / 60);
        const s = Math.floor(sec % 60);
        return m + ":" + (s < 10 ? "0" : "") + s;
    }

    // MPRIS does not push position updates; poll while an MPRIS player plays:
    // smoothly while the window is on screen, once a second when it is not.
    Timer {
        running: root.isPlaying && !root.local
        interval: AppWindow.visibleNow ? 80 : 1000
        repeat: true
        onTriggered: root.active?.positionChanged()
    }

    // ---- Cover art: remote covers are cached locally so the quantizer can read them.

    readonly property string cacheDir: Platform.cacheDir + "/art"
    property string localArt: ""

    function hash(s) { return Art.hash(s); }

    // Covers are copied into ~/.cache so history keeps them after the player forgets
    // them (browsers hand out temporary files and delete them on the next track).
    // Until the copy of this track's cover is there, the cover is shown straight
    // from its URL (never the previous track's file); a copy that finishes after
    // the track changed is ignored. One process per cover, so a slow one cannot
    // answer for the next.
    onArtUrlChanged: artDebounce.restart()
    // Players change title and cover in separate updates: settle first.
    Timer {
        id: artDebounce
        interval: 120
        onTriggered: root.cacheArt()
    }
    function cacheArt() {
        const url = artUrl;
        if (url === "") { localArt = ""; return; }
        // From the web: through the cover cache, where the next track's already waits.
        if (Art.remote(url)) {
            localArt = Art.known(url);
            Art.want(url);     // also checks that the file is still on disk
            return;
        }
        const file = url.startsWith("file://") ? Platform.urlPath(url) : Platform.isAbs(url) ? url : "";
        if (!file) { localArt = url; return; }
        // Already ours (a cover from the history or the queue).
        if (Platform.slashes(file).startsWith(cacheDir + "/")) { localArt = Platform.fileUrl(file); return; }
        localArt = Platform.fileUrl(file);
        // A player's file may be reused for another cover: its time stamp goes in the name.
        artComp.createObject(root, {
            url,
            command: Platform.windows
                ? Platform.sys(["cache-art", cacheDir, cacheDir + "/" + hash(url), file, String(Cache.limitBytes(Config.artCacheMB))])
                : ["sh", "-c", Cache.pruneFn +
                'mkdir -p "$1" || exit 1; dst="$2-$(stat -c %Y "$3" 2>/dev/null || echo 0)"; ' +
                '[ -s "$dst" ] || { cp "$3" "$dst.part" && mv "$dst.part" "$dst"; } || exit 1; touch "$dst"; prune "$1" "$4"; echo "$dst"',
                "sh", cacheDir, cacheDir + "/" + hash(url), file, String(Cache.limitBytes(Config.artCacheMB))],
            running: true
        });
    }
    Connections {
        target: Art
        function onReady(url, file) { if (file !== "" && url === root.artUrl) root.localArt = file; }
    }
    Component {
        id: artComp
        Process {
            id: ap
            property string url
            property string out: ""
            stdout: SplitParser { onRead: line => ap.out = line.trim() }
            onExited: code => {
                if (code === 0 && Platform.isAbs(ap.out) && ap.url === root.artUrl) root.localArt = Platform.fileUrl(ap.out);
                Qt.callLater(ap.destroy);
            }
        }
    }

    // ---- Palette

    ColorQuantizer {
        id: quant
        source: root.localArt
        depth: 3
        rescaleSize: 64
    }

    readonly property var palette: pickPalette(quant.colors)
    readonly property color accent: palette[0]
    readonly property color accent2: palette[1]
    readonly property color accent3: palette[2]
    // Dark tint for the glass card.
    readonly property color tint: Qt.hsva(accent.hsvHue, Math.min(0.6, accent.hsvSaturation), 0.18, 1)

    function pickPalette(cols) {
        const fallback = [Qt.color("#8b5cf6"), Qt.color("#ec4899"), Qt.color("#38bdf8")];
        if (!cols || cols.length === 0) return fallback;

        const scored = [];
        for (let i = 0; i < cols.length; i++) {
            const c = cols[i];
            const score = c.hsvSaturation * 0.7 + c.hsvValue * 0.3 - (c.hsvValue < 0.15 ? 1 : 0);
            scored.push({ c, score });
        }
        scored.sort((a, b) => b.score - a.score);

        const out = [];
        const hueDist = (a, b) => {
            const d = Math.abs(a.hsvHue - b.hsvHue);
            return Math.min(d, 1 - d);
        };
        for (const s of scored) {
            if (out.length >= 3) break;
            if (out.every(o => hueDist(o, s.c) > 0.06 || Math.abs(o.hsvValue - s.c.hsvValue) > 0.3)) out.push(s.c);
        }
        while (out.length < 3) out.push(out.length ? Qt.lighter(out[0], 1.3 + out.length * 0.2) : fallback[out.length]);

        // Make the glow colours bright enough to read as light.
        return out.map(c => Qt.hsva(c.hsvHue, Math.max(c.hsvSaturation, 0.35), Math.max(c.hsvValue, 0.75), 1));
    }
}
