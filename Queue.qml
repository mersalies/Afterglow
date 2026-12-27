pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Afterglow's own play queue, across services. Spotify tracks are started in
// Spotify; everything else plays in LocalPlayer. When a track ends the next one
// starts by itself. If the user changes the track in Spotify mid-song, the
// engine steps back (the queue stays) and can be resumed.
// Upcoming items persist in ~/.local/share/afterglow/queue.json.
Singleton {
    id: root

    // item: { title, artist, album, art, uri, source, length }
    property var items: []
    property var current: null
    property bool active: false        // the engine is driving playback

    readonly property bool localActive: active && current !== null && current.source !== "spotify"
    readonly property bool spotifyActive: active && current !== null && current.source === "spotify"

    // ---- Editing

    function norm(t) {
        return {
            title: t.title || "",
            artist: t.artist || "",
            lead: t.lead || "",       // first artist alone, as Spotify's app reports it
            album: t.album || "",
            art: t.art || "",
            uri: t.uri || "",
            source: t.source || (String(t.uri).startsWith("spotify:") ? "spotify" : "youtube"),
            length: t.length || 0,
            auto: t.auto === true      // picked by autoplay, not by the user
        };
    }

    // ---- Shuffle. Shuffled tracks remember their place in the list (`ord`), so
    // turning it off puts what is left back in order. Tracks added by hand later
    // have no such place and stay where the user put them.

    property bool shuffled: false
    readonly property bool canShuffle: shuffled || items.filter(x => !x.auto).length > 1
    function plain(t) {
        const y = Object.assign({}, t);
        delete y.ord;
        return y;
    }

    function mixed(list) {
        const a = list.slice();
        for (let i = a.length - 1; i > 0; i--) {
            const j = Math.floor(Math.random() * (i + 1));
            [a[i], a[j]] = [a[j], a[i]];
        }
        return a;
    }
    function setShuffle(on) {
        if (on === shuffled) return;
        // Autoplay picks stay last.
        const own = items.filter(x => !x.auto), auto = items.filter(x => x.auto);
        let next;
        if (on) {
            next = mixed(own.map((x, i) => Object.assign({}, x, { ord: i })));
        } else {
            const back = own.filter(x => x.ord >= 0).sort((a, b) => a.ord - b.ord);
            next = own.map(x => {
                if (!(x.ord >= 0)) return x;
                return plain(back.shift());
            });
            if (current) current = plain(current);
        }
        shuffled = on && own.length > 0;
        items = next.concat(auto);
        prefetchNext();
    }

    // While Spotify plays a playlist by itself (the queue set aside), a Spotify track
    // goes to Spotify's own "next up", so it plays right after the current one.
    readonly property bool spotifyLeads: !active && Spotify.connected && Player.source === "spotify" && Player.hasPlayer
    // What plays next, wherever it comes from: our queue unless Spotify leads.
    readonly property bool ownNext: !spotifyLeads && items.length > 0
    readonly property var upcoming: spotifyLeads ? Spotify.queue : items
    function toSpotify(t) {
        if (!spotifyLeads || norm(t).source !== "spotify") return false;
        Spotify.enqueue(t);
        return true;
    }

    function add(t) {
        if (!t?.uri) return;
        if (toSpotify(t)) return;
        // The user's own tracks go before autoplay picks.
        const at = items.findIndex(x => x.auto);
        const next = items.slice();
        next.splice(at < 0 ? next.length : at, 0, norm(t));
        items = next;
        Spotify.say("В очереди: " + t.title);
        prefetchNext();
    }

    function addNext(t) {
        if (!t?.uri) return;
        if (toSpotify(t)) return;
        items = [norm(t)].concat(items);
        Spotify.say("Следующим: " + t.title);
        prefetchNext();
    }

    // A whole playlist or album: to the end (before autoplay picks), or play it now.
    function addAll(list) {
        if (!list?.length) return;
        const at = items.findIndex(x => x.auto);
        const next = items.slice();
        next.splice(at < 0 ? next.length : at, 0, ...list.map(norm));
        items = next;
        Spotify.say("В очереди: " + list.length + " треков");
        prefetchNext();
    }
    // From the first track to the last, or shuffled.
    function playAll(list, shuffle) {
        if (!list?.length) return;
        let next = list.map((t, i) => Object.assign(norm(t), shuffle ? { ord: i } : {}));
        if (shuffle) next = mixed(next);
        shuffled = shuffle === true && next.length > 1;
        // What the user had queued before stays after it, without a second copy of this list.
        const mine = new Set(next.map(x => x.uri));
        items = next.slice(1).concat(items.filter(x => !x.auto && !mine.has(x.uri)).map(norm));
        start(next[0]);
    }

    function remove(i) {
        const next = items.slice();
        next.splice(i, 1);
        items = next;
    }

    function move(i, delta) {
        const j = i + delta;
        if (j < 0 || j >= items.length) return;
        const next = items.slice();
        const [it] = next.splice(i, 1);
        next.splice(j, 0, it);
        items = next;
    }

    function clear() { items = []; }

    // ---- Playback

    function playNow(t) {
        if (!t?.uri) return;
        start(norm(t));
    }

    function playAt(i) {
        const t = items[i];
        if (!t) return;
        remove(i);
        start(t);
    }

    function advance() {
        if (items.length === 0 && Config.autoplayLiked) autofill(3);
        if (items.length === 0) { finish(); return; }
        const t = items[0];
        items = items.slice(1);
        start(t);
        // Keep autoplay topped up so the carousel always shows what comes next.
        if (t.auto && Config.autoplayLiked && items.length < 2) autofill(3);
    }

    // After the user's queue: random tracks from Spotify's liked songs and the
    // SoundCloud tracks in the history, skipping anything played recently.
    function autofill(n) {
        const recent = new Set(History.tracks.slice(0, 40).map(h => h.title + "\u0001" + h.artist));
        for (const t of items) recent.add(t.title + "\u0001" + t.artist);
        if (current) recent.add(current.title + "\u0001" + current.artist);
        const pool = [];
        for (const t of Spotify.liked) pool.push(t);
        for (const t of Accounts.ytmLiked) pool.push(t);
        for (const t of Accounts.scLikes) pool.push(t);
        for (const t of Likes.tracks) if (/^https?:/.test(t.uri) && /soundcloud|youtube/.test(t.source)) pool.push(t);
        for (const h of History.tracks) if (h.source === "soundcloud" && h.uri) pool.push(h);
        const fresh = pool.filter(t => t.uri && !recent.has(t.title + "\u0001" + t.artist));
        const from = fresh.length ? fresh : pool;
        const picked = [];
        while (picked.length < n && from.length) {
            const t = from.splice(Math.floor(Math.random() * from.length), 1)[0];
            picked.push(norm(Object.assign({}, t, { auto: true })));
        }
        if (picked.length) items = items.concat(picked);
    }

    // Restart the track, or go back: through what the queue played in this
    // session, one step per press; before that, to the last track in the history.
    property var past: []
    function back() {
        if (Player.position > 3) { Player.setPosition(0); return; }
        const prev = past.length ? past[past.length - 1]
            : History.tracks.find(h => h.uri && !(h.title === Player.title && h.artist === Player.artist));
        if (!prev) { Player.setPosition(0); return; }
        past = past.slice(0, -1);
        if (current) items = [shuffled ? current : plain(current)].concat(items);
        start(norm(prev), true);
    }

    // Pick up the queue again after the user took over.
    function resume() { if (!active) advance(); }

    function start(t, goingBack) {
        if (current && !goingBack && current.uri !== t.uri) past = past.concat([current]).slice(-50);
        current = t;
        active = true;
        watch.matched = false;
        watch.nearEnd = false;
        watch.waited = 0;
        if (t.source === "spotify") {
            LocalPlayer.stop();
            Spotify.playTrack(t.uri);
        } else {
            // A Spotify request still on its way must not start it later.
            Spotify.cancelPlay();
            const sp = Player.playerFor("spotify");
            if (sp?.isPlaying) sp.pause();
            quietUntil = Date.now() + 6000;
            freshStart = true;
            LocalPlayer.load(t);
        }
        prefetchNext();
    }

    // Two players must never sound together. While Afterglow plays a track itself,
    // Spotify starting within a few seconds of the hand-over (or of our track
    // starting to sound) is Spotify's own autoplay or a late request: it is paused
    // again. Later than that it is the user: they take over, our track stops.
    property double quietUntil: 0
    property bool freshStart: false
    Connections {
        target: LocalPlayer
        function onIsPlayingChanged() {
            if (LocalPlayer.isPlaying && root.freshStart) {
                root.freshStart = false;
                root.quietUntil = Math.max(root.quietUntil, Date.now() + 5000);
            }
        }
    }
    Timer {
        running: LocalPlayer.isPlaying
        interval: 400
        repeat: true
        onTriggered: {
            const sp = Player.playerFor("spotify");
            if (!sp?.isPlaying) return;
            if (Date.now() < root.quietUntil) {
                sp.pause();
            } else {
                LocalPlayer.stop();
                root.release();
            }
        }
    }

    // Queue ran out: local playback stops; Spotify is left to carry on by itself.
    function finish() {
        if (localActive) LocalPlayer.stop();
        active = false;
        current = null;
    }

    // The user took over in another player.
    function release() {
        active = false;
        current = null;
    }

    // The user started a playlist or album in Spotify: the queue steps aside and
    // waits (shown as set aside); autoplay picks are dropped, they were only filler.
    function park() {
        release();
        if (items.some(x => x.auto)) items = items.filter(x => !x.auto);
    }

    // Download the next three non-Spotify tracks ahead of time.
    function prefetchNext() {
        LocalPlayer.prefetch(items.filter(t => t.source !== "spotify").slice(0, 3));
    }

    Connections {
        target: LocalPlayer
        function onEnded() { if (root.localActive) root.advance(); }
        function onSubstituted(t) {
            if (root.localActive) Spotify.say("«" + (t?.title ?? "") + "» на SoundCloud под DRM, играет с YouTube");
        }
        function onFailed(why) {
            if (!root.localActive) return;
            console.warn("Afterglow: skipping", root.current?.uri, why);
            if (/not a bot|Sign in to confirm/i.test(why) && !Config.youtubeCookies)
                Spotify.say("YouTube требует вход: включи youtubeCookies в настройках");
            else if (/DRM protected/i.test(why))
                Spotify.say("«" + (root.current?.title ?? "") + "» защищён DRM, дальше");
            else
                Spotify.say("Не получилось включить «" + (root.current?.title ?? "") + "», дальше");
            skipFailed.restart();
        }
    }

    Timer {
        id: skipFailed
        interval: 1500
        onTriggered: if (root.localActive && LocalPlayer.status === "error") root.advance()
    }

    // Spotify gives no "track finished" event: watch its MPRIS state instead.
    Timer {
        id: watch
        property bool matched: false
        property bool nearEnd: false
        property int waited: 0
        running: root.spotifyActive
        interval: 500
        repeat: true
        onTriggered: {
            const p = Player.playerFor("spotify");
            if (!p) return;
            p.positionChanged();
            const id = String(p.metadata?.["mpris:trackid"] ?? "");
            const url = String(p.metadata?.["xesam:url"] ?? "");
            const m = id.match(/spotify\/track\/(\w+)/) || url.match(/open\.spotify\.com\/track\/(\w+)/);
            const uri = m ? "spotify:track:" + m[1] : "";
            if (uri === root.current.uri) {
                matched = true;
                if (p.length > 0 && p.position >= p.length - 2.5) nearEnd = true;
                // Next is not on Spotify: hand over just before the end, so Spotify's
                // autoplay does not slip a track of its own in between.
                const next = root.items[0];
                if (nearEnd && next && next.source !== "spotify" && p.position >= p.length - 0.8) root.advance();
                else if (nearEnd && !p.isPlaying) root.advance();
            } else if (matched) {
                // Moved on by itself at the end: ours is next. Mid-song: the user took over.
                if (nearEnd) root.advance(); else root.release();
            } else if (++waited > 50) {
                // Spotify never picked the track up (no device, no Premium...).
                Spotify.say("Spotify не включил трек, пропускаю");
                root.advance();
            }
        }
    }

    // ---- Persistence
    // The queue lives in memory and is saved shortly after each change; the file is
    // read once at start. (A live JsonAdapter re-read the file between rapid edits
    // and rolled them back.)

    readonly property string dir: Platform.dataDir
    property bool loaded: false
    onItemsChanged: {
        if (shuffled && !items.some(x => x.ord >= 0)) shuffled = false;   // the shuffled list is over
        if (loaded) save.restart();
    }

    FileView {
        id: file
        path: root.dir + "/queue.json"
        onLoaded: {
            try {
                const d = JSON.parse(text()), list = d.items || [];
                root.shuffled = d.shuffled === true && list.some(x => x.ord >= 0);
                root.items = list;
            } catch (e) {}
            root.loaded = true;
        }
        onLoadFailed: root.loaded = true
    }

    Process {
        id: mkdir
        running: true
        command: Platform.mkdirCmd(root.dir)
    }

    Timer {
        id: save
        interval: 400
        onTriggered: file.setText(JSON.stringify({ shuffled: root.shuffled, items: root.items }, null, 1))
    }
}
