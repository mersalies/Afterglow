//@ pragma UseQApplication
//@ pragma AppId afterglow
import QtQuick
import Quickshell
import Quickshell.Io

ShellRoot {
    // The installed app does not follow its own files: a package upgrade replaces
    // them one by one, and a reload in the middle of that takes the player down. The
    // new version starts with the next launch. From a working copy edits still show
    // at once.
    Component.onCompleted: if (!Platform.windows && Quickshell.shellDir.startsWith("/usr/")) Quickshell.watchFiles = false

    MainWindow {}

    Variants {
        model: Quickshell.screens
        Glow {}
    }

    // `afterglow ipc call afterglow <fn>`
    IpcHandler {
        target: "afterglow"
        function glow(): void { Config.glowEnabled = !Config.glowEnabled; }
        function lyrics(): void { Config.showLyrics = !Config.showLyrics; }
        function toggle(): void { Player.toggle(); }
        function next(): void { Player.next(); }
        function previous(): void { Player.previous(); }
        // This song's lyrics timing: earlier / later by a quarter second, or back to as found.
        function lyricsEarlier(): void { Lyrics.nudge(0.25); }
        function lyricsLater(): void { Lyrics.nudge(-0.25); }
        function lyricsReset(): void { Lyrics.resetOffset(); }
        // Open "Другой текст" for the playing song.
        function pickLyrics(): void { Lyrics.pickRequested(); }
        // Clear the desk / bring the windows back (Hyprland).
        function desk(): void { Desk.toggle(); }
        // Play a music file now (a path or file:// URL): the one from My files if it is
        // there, with its tags and cover, else by its file name.
        function play(path: string): void {
            const uri = path.startsWith("file:") ? path : Platform.fileUrl(path);
            const known = Accounts.localTracks.find(t => t.uri === uri || Platform.urlPath(t.uri) === Platform.urlPath(uri));
            const name = Platform.baseName(Platform.urlPath(uri)).replace(/\.[^.]+$/, "");
            Queue.playNow(known ?? { title: name, artist: "", album: "", art: "", uri, source: "local", length: 0 });
        }
    }
}
