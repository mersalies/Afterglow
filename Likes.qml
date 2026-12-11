pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// The heart button. A Spotify track goes into Spotify's own "Liked Songs"
// (Web API). A YouTube Music track, with the browser's sign-in set
// (youtubeCookies), gets YouTube Music's own thumbs-up (ytm-like.py). SoundCloud,
// Apple Music, Yandex, VK and YouTube give no way to like a track from outside,
// so their tracks are kept in Afterglow's own list
// (~/.local/share/afterglow/liked.json), shown in the library of that service.
Singleton {
    id: root

    // [{ title, artist, album, art, uri, source, at }]
    property alias tracks: adapter.tracks

    readonly property bool viaSpotify: Player.source === "spotify" && Spotify.connected && Player.trackUri.startsWith("spotify:track:")
    // YouTube video id in a watch / youtu.be link, or "".
    function videoId(uri) {
        const m = /(?:[?&]v=|youtu\.be\/)([\w-]{11})/.exec(uri || "");
        return m ? m[1] : "";
    }
    readonly property string ytmId: Player.source === "youtube-music" ? videoId(Player.trackUri) : ""
    readonly property bool viaYtm: ytmId !== "" && Config.youtubeCookies !== "" && Accounts.ytmStatus !== "error"
    // A like sent to YouTube Music that has not answered yet.
    property bool busy: false

    function same(t) { return (t.uri && t.uri === Player.trackUri) || (t.title === Player.title && t.artist === Player.artist); }
    // Is the playing track liked?
    readonly property bool current: Player.title !== ""
        && (viaSpotify ? Spotify.liked.some(t => t.uri === Player.trackUri)
            : tracks.some(same) || (ytmId !== "" && Accounts.ytmLiked.some(t => videoId(t.uri) === ytmId)))
    readonly property string hint: current ? "Убрать из любимых"
        : viaSpotify ? "В любимые треки Spotify"
        : viaYtm ? "В понравившиеся YouTube Music"
        : "В любимые Afterglow (" + Player.sourceName(Player.source, null) + ")"

    function of(source) { return tracks.filter(t => t.source === source); }

    function toggle() {
        if (Player.title === "") return;
        const t = { title: Player.title, artist: Player.artist, album: Player.album, art: Player.localArt || Player.artUrl,
                    uri: Player.trackUri, source: Player.source, length: Player.length, at: Date.now() };
        if (viaSpotify) { Spotify.setLiked(t, !current); return; }
        if (viaYtm) { setYtm(t, ytmId, !current); return; }
        if (current) {
            tracks = tracks.filter(x => !same(x));
            Spotify.say("Убрано из любимых");
        } else {
            tracks = [t].concat(tracks);
            Spotify.say("В любимых Afterglow: " + t.title);
        }
    }

    // ---- YouTube Music: its own thumbs-up through the browser's sign-in. If YouTube
    // Music says no, the like goes to Afterglow's own list as before.
    function setYtm(t, id, like) {
        if (busy) return;
        busy = true;
        const uri = "https://music.youtube.com/watch?v=" + id;
        const p = ytmComp.createObject(root, {
            command: Platform.py(Quickshell.shellDir + "/ytm-like.py", [Config.youtubeCookies, id, like ? "like" : "remove"], true)
        });
        p.done.connect(ok => {
            busy = false;
            Qt.callLater(p.destroy);
            if (ok) {
                const rest = Accounts.ytmLiked.filter(x => videoId(x.uri) !== id);
                Accounts.ytmLiked = like ? [Object.assign({}, t, { uri, source: "youtube-music" })].concat(rest) : rest;
                if (!like) tracks = tracks.filter(x => !same(x));
                Spotify.say(like ? "В понравившихся YouTube Music: " + t.title : "Убрано из понравившихся YouTube Music");
            } else if (like) {
                tracks = [t].concat(tracks.filter(x => !same(x)));
                Spotify.say("YouTube Music не принял лайк, трек в любимых Afterglow");
            } else {
                tracks = tracks.filter(x => !same(x));
                Spotify.say("YouTube Music не ответил, лайк там остался");
            }
        });
        p.running = true;
    }
    Component {
        id: ytmComp
        Process {
            id: yp
            signal done(bool ok)
            property bool said: false
            stdout: StdioCollector { onStreamFinished: yp.said = text.trim() === "ok" }
            onExited: code => yp.done(code === 0 && yp.said)
        }
    }

    readonly property string dir: Platform.dataDir
    FileView {
        id: file
        path: root.dir + "/liked.json"
        onAdapterUpdated: writeAdapter()
        onLoadFailed: error => { if (error === FileViewError.FileNotFound) mkdir.running = true; }
        JsonAdapter {
            id: adapter
            property var tracks: []
        }
    }
    Process {
        id: mkdir
        command: Platform.mkdirCmd(root.dir)
        onExited: file.writeAdapter()
    }
}
