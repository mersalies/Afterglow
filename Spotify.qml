pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris

// Optional Spotify Web API layer: playlists, liked songs, the real queue, and
// starting playback. Sign-in is handled by spotify-auth.py (PKCE).
// Without a connection everything falls back to MPRIS OpenUri on the desktop app.
Singleton {
    id: root

    readonly property string helper: Quickshell.shellDir + "/spotify-auth.py"
    readonly property string redirectUri: "http://127.0.0.1:8898/callback"

    property string token: ""
    readonly property bool connected: token !== ""
    // "idle" | "signing-in" | "ready" | "error"
    property string status: "idle"
    property string error: ""

    // track: { title, artist, album, art, uri, source }
    property var playlists: []   // [{ id, name, image, count, uri }]
    property var liked: []
    property var queue: []
    // Where Spotify is playing from: { uri, name }, null when unknown or a lone track.
    property var context: null
    property var openList: null  // { id, name, uri, tracks, loading, message }
    // Short confirmation shown above the transport bar.
    property string notice: ""

    Component.onCompleted: fetchToken(null)

    // ---- Auth

    // Everyone who asked for a fresh token while one is being fetched is answered
    // by that one fetch (several requests hit an expired token at the same time).
    // `then` is null for a plain (re)load of the library.
    property var tokenWaiters: []
    function fetchToken(then) {
        tokenWaiters.push(then);
        if (!tokenProc.running) tokenProc.running = true;
    }

    Process {
        id: tokenProc
        command: Platform.py(root.helper, ["token"])
        property string out: ""
        stdout: SplitParser { onRead: line => tokenProc.out = line.trim() }
        onExited: code => {
            const waiters = root.tokenWaiters;
            root.tokenWaiters = [];
            if (code === 0 && out) {
                root.token = out;
                root.status = "ready";
                root.error = "";
                tokenRetry.stop();
                if (waiters.includes(null)) root.loadAll();
            } else if (code === 2) {
                root.token = "";
                root.status = "idle";
            } else {
                // No network, or Spotify did not answer: the sign-in itself is fine.
                // Stay signed in when we were, and try again shortly.
                if (!root.connected) { root.status = "error"; root.error = "Не удалось обновить вход в Spotify"; }
                waiters.push(null);
                tokenRetry.restart();
            }
            out = "";
            // The waiting requests go out again (and report their own failure if any).
            for (const w of waiters) if (w) w();
            if (tokenRetry.running) root.tokenWaiters = [null];
        }
    }
    Timer {
        id: tokenRetry
        interval: 30000
        onTriggered: if (!tokenProc.running) tokenProc.running = true
    }

    function login() {
        if (!Config.spotifyClientId) return;
        error = "";
        status = "signing-in";
        loginProc.err = "";
        loginProc.running = true;
    }

    Process {
        id: loginProc
        command: Platform.py(root.helper, ["login", Config.spotifyClientId])
        property string err: ""
        stderr: SplitParser { onRead: line => loginProc.err += (loginProc.err ? "\n" : "") + line }
        onExited: code => {
            if (code === 0) {
                root.fetchToken(null);
            } else {
                root.status = "error";
                root.error = err || "Вход не завершён";
            }
        }
    }

    function logout() {
        logoutProc.running = true;
        tokenRetry.stop();
        tokenWaiters = [];
        cacheFile.setText("{}");
        token = "";
        status = "idle";
        playlists = [];
        liked = [];
        queue = [];
        context = null;
        openList = null;
    }

    Process {
        id: logoutProc
        command: Platform.py(root.helper, ["logout"])
    }

    // ---- Web API
    // Spotify limits how often an app may call it, per kind of request. On "429
    // Too Many Requests" that kind of request rests for as long as Spotify asks
    // (Retry-After, remembered across restarts) and answers 429 at once meanwhile,
    // so a blocked endpoint is not hammered further.

    property var blocked: ({})          // { "/me/tracks": until-ms }
    property double limitedUntil: 0     // the latest of them, for messages
    function apiKey(path) {
        return path.replace(/^https:\/\/api\.spotify\.com\/v1/, "").split("?")[0]
            .replace(/\/(playlists|albums|artists|tracks)\/[^/]+/, "/$1/:id");
    }
    function isBlocked(path) { return (blocked[apiKey(path)] ?? 0) > Date.now(); }
    function block(path, seconds) {
        const until = Date.now() + Math.max(30, seconds || 60) * 1000;
        const next = Object.assign({}, blocked);
        next[apiKey(path)] = until;
        blocked = next;
        limitedUntil = Math.max(limitedUntil, until);
        saveCache.restart();
        console.warn("Afterglow: Spotify limited", apiKey(path), "for", Math.round((until - Date.now()) / 60000), "min");
    }
    // When a rest is over, load what could not be loaded (what is still resting
    // answers 429 at once, without a request).
    Timer {
        running: root.limitedUntil > 0
        interval: 60000
        repeat: true
        onTriggered: {
            const now = Date.now(), left = {};
            for (const k in root.blocked) if (root.blocked[k] > now) left[k] = root.blocked[k];
            if (Object.keys(left).length === Object.keys(root.blocked).length) return;
            root.blocked = left;
            root.limitedUntil = Math.max(0, ...Object.values(left));
            saveCache.restart();
            if (root.connected) root.loadAll();
        }
    }
    readonly property string limitText: limitedUntil > Date.now()
        ? "Spotify временно ограничил запросы, до " + new Date(limitedUntil).toLocaleString(Qt.locale("ru_RU"), "d MMMM HH:mm") : ""

    function api(method, path, body, cb, retried) {
        if (isBlocked(path)) { if (cb) Qt.callLater(() => cb(429, null)); return; }
        const headers = { "Authorization": "Bearer " + token };
        if (body) headers["Content-Type"] = "application/json";
        Net.request({
            method, headers,
            url: path.startsWith("http") ? path : "https://api.spotify.com/v1" + path,
            body: body ? JSON.stringify(body) : null
        }, (status, text, retryAfter) => {
            if (status === 401 && !retried) {
                fetchToken(() => api(method, path, body, cb, true));
                return;
            }
            if (status === 429) block(path, parseInt(retryAfter));
            let data = null;
            try { data = text ? JSON.parse(text) : null; } catch (e) {}
            if (cb) cb(status, data);
        });
    }

    function trackFrom(t) {
        if (!t) return null;
        const images = t.album?.images ?? t.images ?? [];
        return {
            title: t.name || "",
            artist: t.artists ? t.artists.map(a => a.name).join(", ") : (t.show?.name ?? ""),
            lead: t.artists?.[0]?.name ?? "",
            album: t.album?.name ?? "",
            art: (images[1] ?? images[0])?.url ?? "",
            uri: t.uri || "",
            length: (t.duration_ms || 0) / 1000,
            source: "spotify"
        };
    }

    function loadAll() {
        loadPlaylists();
        loadAlbums();
        loadLiked();
        loadQueue();
    }

    // ---- Library cache (~/.cache/afterglow/spotify.json): the library shows at
    // once from disk, and the liked songs (thousands, dozens of requests) are only
    // fetched again when Spotify reports a different count or newest song.

    readonly property string cachePath: Platform.cacheDir + "/spotify.json"
    property bool cacheLoaded: false
    FileView {
        id: cacheFile
        path: root.cachePath
        onLoaded: {
            try {
                const d = JSON.parse(text());
                if (root.liked.length === 0) { root.liked = d.liked || []; root.likedTotal = root.liked.length; }
                if (root.playlists.length === 0) root.playlists = d.playlists || [];
                if (root.albums.length === 0) root.albums = d.albums || [];
                if (!root.userId) root.userId = d.userId || "";
                const now = Date.now(), b = {};
                for (const k in (d.blocked || {})) if (d.blocked[k] > now) b[k] = d.blocked[k];
                root.blocked = b;
                root.limitedUntil = Math.max(0, ...Object.values(b));
            } catch (e) {}
            root.cacheLoaded = true;
        }
        onLoadFailed: root.cacheLoaded = true
    }
    Timer {
        id: saveCache
        interval: 2000
        onTriggered: {
            if (!root.connected) return;
            mkCacheDir.running = true;
        }
    }
    Process {
        id: mkCacheDir
        command: Platform.mkdirCmd(root.cachePath.replace(/\/[^/]*$/, ""))
        onExited: cacheFile.setText(JSON.stringify({ userId: root.userId, liked: root.liked, playlists: root.playlists,
                                                      albums: root.albums, blocked: root.blocked }))
    }

    // Follows Spotify's `next` links until everything is in (or `max` items).
    function pages(url, max, each, done) {
        let got = 0;
        const step = u => api("GET", u, null, (code, d) => {
            if (code !== 200 || !d) { done(code, got); return; }
            got += each(d.items || []);
            if (d.next && got < max) step(d.next);
            else done(200, got);
        });
        step(url);
    }

    property string userId: ""
    // Liked songs as one thing to play (the desktop app knows the short form).
    readonly property string likedUri: userId ? "spotify:user:" + userId + ":collection" : "spotify:collection:tracks"
    property int likedTotal: 0

    function loadPlaylists() {
        if (!userId) api("GET", "/me", null, (code, d) => { if (code === 200 && d) { userId = d.id; saveCache.restart(); } });
        const all = [];
        pages("/me/playlists?limit=50", 500, items => {
            for (const p of items) {
                if (!p) continue;
                all.push({
                    id: p.id,
                    name: p.name,
                    image: p.images?.[0]?.url ?? "",
                    count: p.items?.total ?? p.tracks?.total ?? 0,
                    uri: p.uri,
                    owner: p.owner?.id ?? ""
                });
            }
            return items.length;
        }, code => { if (code === 200) { playlists = all; saveCache.restart(); } });
    }

    // Saved albums.
    property var albums: []   // [{ id, name, artist, image, uri, count }]
    function loadAlbums() {
        const all = [];
        pages("/me/albums?limit=50", 500, items => {
            for (const i of items) {
                const a = i?.album;
                if (!a) continue;
                all.push({ id: a.id, name: a.name, artist: (a.artists || []).map(x => x.name).join(", "),
                           image: a.images?.[1]?.url ?? a.images?.[0]?.url ?? "", uri: a.uri, count: a.total_tracks ?? 0 });
            }
            return items.length;
        }, code => { if (code === 200) { albums = all; saveCache.restart(); } });
    }

    // Tracks of a playlist, album or the liked songs: cb(tracks) once all pages are in.
    // entry: { kind: "playlist" | "album" | "liked", id, image? }
    function collect(entry, cb) {
        if (entry.kind === "liked") { cb(liked.slice()); return; }
        const all = [];
        if (entry.kind === "album") {
            pages("/albums/" + entry.id + "/tracks?limit=50", 500, items => {
                for (const t of items) {
                    const tr = trackFrom(t);
                    if (tr && tr.uri) { tr.art = tr.art || entry.image || ""; tr.album = entry.name || ""; all.push(tr); }
                }
                return items.length;
            }, () => cb(all));
            return;
        }
        const each = items => {
            for (const i of items) { const t = trackFrom(i?.item ?? i?.track); if (t && t.uri) all.push(t); }
            return items.length;
        };
        pages("/playlists/" + entry.id + "/items?limit=100", 3000, each, code => {
            if (code === 404 && all.length === 0) pages("/playlists/" + entry.id + "/tracks?limit=100", 3000, each, () => cb(all));
            else cb(all);
        });
    }

    // All liked songs (up to 5000), in Spotify's order, newest first. One small
    // request first: same count and same newest song as the cache, nothing to do.
    // A failed load keeps what was there.
    property bool likedPending: false
    onCacheLoadedChanged: if (cacheLoaded && likedPending) { likedPending = false; loadLiked(); }
    function loadLiked() {
        if (!cacheLoaded) { likedPending = true; return; }
        api("GET", "/me/tracks?limit=1", null, (code, d) => {
            if (code !== 200 || !d) return;
            const newest = trackFrom(d.items?.[0]?.track)?.uri ?? "";
            if (liked.length && d.total === liked.length && newest === liked[0]?.uri) return;
            const all = [];
            pages("/me/tracks?limit=50", 5000, items => {
                for (const i of items) {
                    const t = trackFrom(i.track);
                    if (t) all.push(t);
                }
                // Nothing cached: show the first page at once, the rest when it is all in.
                if (liked.length === 0) liked = all.slice();
                return items.length;
            }, code => {
                if (code !== 200 && all.length < liked.length) return;
                liked = all;
                likedTotal = all.length;
                saveCache.restart();
            });
        });
    }

    // Add a track to (or take it out of) the user's liked songs. Spotify's newer
    // API saves through /me/library; the older one through /me/tracks.
    function setLiked(t, on) {
        const id = t.uri.split(":").pop();
        const method = on ? "PUT" : "DELETE";
        const done = code => {
            if (code >= 200 && code < 300) {
                liked = on ? [Object.assign({}, t, { source: "spotify" })].concat(liked.filter(x => x.uri !== t.uri))
                           : liked.filter(x => x.uri !== t.uri);
                likedTotal = liked.length;
                saveCache.restart();
                say(on ? "В любимых Spotify: " + t.title : "Убрано из любимых Spotify");
            } else if (code === 401 || code === 403) {
                say("Лайки в Spotify: выйди и войди заново, нужно новое разрешение");
            } else if (code === 429) {
                say("Spotify ограничил запросы, попробуй позже");
            } else {
                say("Spotify не принял лайк");
            }
        };
        api(method, "/me/library?uris=" + encodeURIComponent(t.uri), null, code => {
            if (code === 404 || code === 400 || code === 405) api(method, "/me/tracks?ids=" + id, null, done);
            else done(code);
        });
    }

    function loadQueue() {
        if (!connected) return;
        api("GET", "/me/player/queue", null, (code, d) => {
            if (code === 200 && d?.queue) {
                // Spotify repeats the playing track and loops short contexts: keep each track once.
                const now = d.currently_playing?.uri ?? Player.trackUri;
                const seen = new Set([now]);
                queue = d.queue.map(trackFrom).filter(t => t && t.uri && !seen.has(t.uri) && seen.add(t.uri)).slice(0, 20);
            }
            else if (code === 204) queue = [];
        });
        // What the queue comes from: the user may have started it in the Spotify app.
        api("GET", "/me/player/currently-playing", null, (code, d) => {
            if (code === 204 || (code === 200 && !d?.context)) { context = null; return; }
            if (code !== 200) return;
            const uri = d.context.uri ?? "";
            if (context?.uri === uri) return;
            context = uri ? { uri, name: contextName(uri) } : null;
        });
    }

    // A readable name for a context URI, from what Afterglow already knows.
    function contextName(uri, fallback) {
        if (!uri) return "";
        if (uri === likedUri || /:collection(:tracks)?$/.test(uri)) return "Любимые треки";
        const pl = playlists.find(p => p.uri === uri);
        if (pl) return pl.name;
        if (openList?.uri === uri) return openList.name;
        if (fallback) return fallback;
        return uri.includes(":album:") ? "Альбом" : uri.includes(":artist:") ? "Исполнитель" : "Плейлист";
    }
    function setContext(uri, name) {
        context = uri ? { uri, name: contextName(uri, name) } : null;
    }

    function open(pl) {
        if (pl.id === "liked") {
            openList = { id: "liked", name: "Любимые треки", uri: likedUri, tracks: liked, loading: false,
                         message: liked.length ? "" : (limitText ? limitText + ". Включить их целиком можно кнопками выше." : "Любимых треков нет") };
            return;
        }
        openList = { id: pl.id, name: pl.name, uri: pl.uri, tracks: [], loading: true, message: "" };
        const all = [];
        const collect = items => {
            for (const i of items) {
                const t = trackFrom(i?.item ?? i?.track);
                if (t && t.uri) all.push(t);
            }
            if (openList?.id === pl.id && openList.tracks.length === 0 && all.length)
                openList = Object.assign({}, openList, { tracks: all.slice() });
            return items.length;
        };
        const done = code => {
            if (openList?.id !== pl.id) return;
            openList = Object.assign({}, openList, {
                tracks: all,
                loading: false,
                message: all.length ? ""
                    : "Spotify не показывает треки чужих плейлистов (правило с 2026 года). Включить его целиком можно кнопками выше."
            });
        };
        pages("/playlists/" + pl.id + "/items?limit=100", 3000, collect, code => {
            // Older API revision: /tracks
            if (code === 404 && all.length === 0) pages("/playlists/" + pl.id + "/tracks?limit=100", 3000, collect, done);
            else done(code);
        });
    }

    // Play a whole playlist (or liked songs) in Spotify, optionally shuffled.
    // Works for playlists whose tracks the API will not list.
    // In order it starts on the first track; shuffled, on a random one (Spotify alone
    // tends to start on the first).
    function playContext(contextUri, shuffle, name) {
        if (!contextUri) return;
        Queue.park();
        setContext(contextUri, name);
        wishShuffle(shuffle);
        if (!connected) { playViaApp(contextUri); return; }
        const t = ++playTicket;
        const body = { context_uri: contextUri };
        const n = contextSize(contextUri);
        if (!shuffle) body.offset = { position: 0 };
        else if (n > 1) body.offset = { position: Math.floor(Math.random() * n) };
        pickDevice(id => {
            if (t !== playTicket) return;
            const dev = id ? "&device_id=" + id : "";
            api("PUT", "/me/player/shuffle?state=" + (shuffle ? "true" : "false") + dev, null,
                () => { if (t === playTicket) sendPlay(body, contextUri); });
        });
    }
    // Spotify may ignore the shuffle request (no active device yet, a slow start) and
    // carry on the old way: once it plays, ask what it really does and set it again
    // until it agrees. The player's own `shuffle` is no proof: it shows what we wrote
    // before Spotify has answered. null = nothing asked, or done.
    property var shuffleWish: null
    function wishShuffle(on) {
        shuffleWish = on;
        wishCheck.sets = 0;
        wishCheck.ticks = 0;
        wishCheck.restart();
    }
    Timer {
        id: wishCheck
        property int sets: 0
        property int ticks: 0
        interval: 1500
        onTriggered: {
            const want = root.shuffleWish, p = Player.playerFor("spotify");
            if (want === null) return;
            // Up to a minute for an app that is only starting.
            if (Queue.active || ++ticks > 40 || sets >= 4) { root.shuffleWish = null; return; }
            if (root.waiting !== null || !p?.isPlaying) { restart(); return; }
            const settle = real => {
                if (root.shuffleWish !== want) return;
                if (real === want) { root.shuffleWish = null; return; }
                sets++;
                if (p?.shuffleSupported) p.shuffle = want;
                if (root.connected) root.api("PUT", "/me/player/shuffle?state=" + want, null, null);
                restart();
            };
            if (!root.connected) { settle(p.shuffle); return; }
            root.api("GET", "/me/player", null, (code, d) => settle(code === 200 && d ? d.shuffle_state === true : p?.shuffle));
        }
    }

    // How many tracks a context holds, when known (0 otherwise).
    function contextSize(uri) {
        if (uri === likedUri) return liked.length;
        if (openList?.uri === uri && openList.tracks.length) return openList.tracks.length;
        return playlists.find(p => p.uri === uri)?.count ?? 0;
    }

    // A track from what plays next: inside the current context, so Spotify carries on
    // there; with no context, through Afterglow's queue.
    function playNext(t) {
        if (connected && context?.uri && t?.source === "spotify") {
            Queue.park();
            play(t.uri, context.uri);
        } else {
            Queue.playNow(t);
        }
    }

    // ---- Where to play
    // With the desktop app running, Spotify plays there as usual. Without it,
    // Afterglow uses another Spotify device (e.g. a spotifyd daemon named
    // Config.spotifyDevice), or starts the app and waits for it to come up.

    function appRunning() {
        return Mpris.players.values.some(p => /spotify/i.test(p.dbusName || p.identity || "")
                                             && !/spotifyd/i.test(p.dbusName || ""));
    }

    // cb(deviceId or ""): the active device, else the spotifyd device, else any computer.
    function pickDevice(cb) {
        api("GET", "/me/player/devices", null, (code, d) => {
            const ds = code === 200 ? (d?.devices ?? []) : [];
            const want = (Config.spotifyDevice || "").toLowerCase();
            const dev = ds.find(x => x.is_active)
                ?? (want ? ds.find(x => (x.name || "").toLowerCase() === want) : null)
                ?? ds.find(x => x.type === "Computer");
            cb(dev?.id ?? "");
        });
    }

    // PUT /me/player/play with `body`; without the app, or when Spotify reports no
    // active device, it is retried on a picked device; last resort is the app.
    // Every step checks playTicket: once something else was asked to play (another
    // track, or Afterglow's own player), a late step must not start Spotify.
    property int playTicket: 0
    function cancelPlay() {
        playTicket++;
        context = null;
        waiting = null;
        devicePoll.stop();
    }
    function sendPlay(body, fallbackUri) {
        const t = playTicket;
        const live = () => t === playTicket;
        const send = (dev, retry) => api("PUT", "/me/player/play" + (dev ? "?device_id=" + dev : ""), body, code => {
            if (code >= 200 && code < 300) { refresh.restart(); return; }
            if (!live()) return;
            if (retry) pickDevice(id => { if (live()) id ? send(id, false) : launchAndPlay(body, fallbackUri); });
            else playViaApp(fallbackUri);
        });
        if (appRunning()) send("", true);
        else pickDevice(id => { if (live()) id ? send(id, false) : launchAndPlay(body, fallbackUri); });
    }

    // No Spotify device at all: start the desktop app, wait for it to register
    // as a device (up to ~20 s), then play there.
    property var waiting: null   // { body, uri, tries, ticket }
    function launchAndPlay(body, uri) {
        say("Запускаю Spotify…");
        waiting = { body, uri, tries: 0, ticket: playTicket };
        launch.running = true;
        devicePoll.restart();
    }
    // On Hyprland the app opens straight into the hidden special:spotify workspace,
    // so it only plays: no window pops up. Toggling the special workspace "spotify"
    // shows it. Lua-configured Hyprland takes Lua dispatchers, older ones the
    // [rules] form; either answers "ok". Elsewhere the app opens as usual.
    readonly property string hiddenLaunch:
        "command -v spotify >/dev/null || { xdg-open spotify: >/dev/null 2>&1 & exit 0; }\n"
        + "if [ -n \"$HYPRLAND_INSTANCE_SIGNATURE\" ] && command -v hyprctl >/dev/null; then\n"
        + "  [ \"$(hyprctl dispatch 'hl.dsp.exec_cmd(\"spotify\", { workspace = \"special:spotify silent\" })' 2>&1)\" = ok ] && exit 0\n"
        + "  [ \"$(hyprctl dispatch exec '[workspace special:spotify silent] spotify' 2>&1)\" = ok ] && exit 0\n"
        + "fi\n"
        + "setsid spotify >/dev/null 2>&1 &\n"
    Process {
        id: launch
        command: Platform.windows ? Platform.sys(["open", "spotify:"]) : ["sh", "-c", root.hiddenLaunch]
    }
    Timer {
        id: devicePoll
        interval: 1500
        repeat: true
        onTriggered: {
            const w = root.waiting;
            if (!w) { stop(); return; }
            if (++w.tries > 14) { stop(); root.waiting = null; root.say("Spotify не запустился"); return; }
            root.pickDevice(id => {
                if (!id || root.waiting !== w || w.ticket !== root.playTicket) return;
                devicePoll.stop();
                root.waiting = null;
                root.api("PUT", "/me/player/play?device_id=" + id, w.body, code => {
                    if (code >= 200 && code < 300) refresh.restart();
                    else root.playViaApp(w.uri);
                });
            });
        }
    }

    // Start a track, optionally inside its playlist so "next" continues there.
    function play(uri, contextUri) {
        if (!uri) return;
        playTicket++;
        setContext(contextUri);
        if (!connected) { playViaApp(uri); return; }
        sendPlay(contextUri ? { context_uri: contextUri, offset: { uri } } : { uris: [uri] }, uri);
    }

    function playTrack(uri) { play(uri, ""); }

    // Add to Spotify's own "next up" (plays before the rest of the playlist).
    function enqueue(t) {
        api("POST", "/me/player/queue?uri=" + encodeURIComponent(t.uri), null, code => {
            if (code >= 200 && code < 300) { say("Следующим в Spotify: " + t.title); refresh.restart(); }
            else if (code === 429) say("Spotify ограничил запросы, попробуй позже");
            else say("Spotify не добавил трек в очередь");
        });
    }

    function say(text) {
        notice = text;
        noticeTimer.restart();
    }

    Timer {
        id: noticeTimer
        interval: 2600
        onTriggered: root.notice = ""
    }

    function playViaApp(uri) {
        const p = Player.playerFor("spotify");
        if (p) p.openUri(uri);
        else {
            say("Нет устройства Spotify: запусти spotifyd или приложение Spotify");
            Qt.openUrlExternally(uri);
        }
    }

    // ---- Keep the queue fresh

    Timer {
        id: refresh
        interval: 1500
        onTriggered: root.loadQueue()
    }

    Connections {
        target: Player
        function onTrackUriChanged() { if (root.connected && Player.source === "spotify") refresh.restart(); }
        // Shuffle turned on or off: what comes next is different now.
        // Turned the other way while we were still asking: that was the user, in Spotify.
        function onShuffleChanged() {
            if (Player.source !== "spotify" || Queue.active) return;
            if (root.shuffleWish !== null && Player.shuffle !== root.shuffleWish) root.shuffleWish = null;
            if (root.connected) refresh.restart();
        }
    }

    Timer {
        running: root.connected && Player.isPlaying && Player.source === "spotify"
        interval: 60000
        repeat: true
        onTriggered: root.loadQueue()
    }
}
