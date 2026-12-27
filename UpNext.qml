pragma Singleton
import QtQuick
import Quickshell

// The track after this one, and when to get it ready. The playing track always
// goes first: only when its clip is settled (found, or known not to exist) is the
// next one's clip fetched, and likewise its lyrics once the playing ones are. Its
// cover is small and is fetched at once, so there is always something to show.
Singleton {
    id: root

    readonly property var item: Queue.upcoming[0] ?? null
    // Spotify's queue lists every artist ("Егор Крид, OG Buda"), while its app
    // reports only the first one: name the track the way it will play.
    readonly property string artist: !item ? ""
        : item.source === "spotify" ? (item.lead || (item.artist || "").split(", ")[0]) : (item.artist || "")
    readonly property string key: item?.title ? artist + "\u0001" + item.title : ""
    readonly property string playing: Player.title !== "" ? Player.artist + "\u0001" + Player.title : ""

    // Our queue has handed Spotify a track that is not playing yet: `item` is
    // already the one after it, and nothing may push that track's clip aside.
    readonly property bool starting: Queue.spotifyActive === true && Queue.current?.uri !== Player.trackUri

    readonly property bool settled: playing !== "" && !starting && Clip.settled
    // The track Clip and Lyrics get ready. It changes only after a calm moment, so
    // it stays the same while the queue moves on and the player catches up.
    property string prepare: ""
    property var track: null         // { artist, title, album, length } of `prepare`

    onSettledChanged: hold()
    onKeyChanged: hold()
    onPlayingChanged: { prepare = ""; hold(); }
    function hold() { if (settled) wait.restart(); else wait.stop(); }
    Timer {
        id: wait
        interval: 1500
        onTriggered: {
            if (!root.settled || root.key === "" || root.key === root.playing) return;
            root.track = { artist: root.artist, title: root.item.title, album: root.item.album || "", length: root.item.length || 0 };
            root.prepare = root.key;
        }
    }

    // The cover the player will report: Spotify's queue gives us its 300 px one.
    readonly property string art: (item?.art ?? "").replace("/image/ab67616d00001e02", "/image/ab67616d0000b273")
    onArtChanged: Art.want(art)
}
