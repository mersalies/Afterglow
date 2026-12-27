pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// "Clear the desk" (Hyprland only): every window on the workspaces now shown,
// except Afterglow, moves to a hidden special workspace; the second press puts
// each one back where it was (desk.py). What was hidden is kept in
// ~/.local/share/afterglow/desk.json, so a restart of Afterglow loses nothing.
Singleton {
    id: root

    readonly property bool available: !Platform.windows && AppWindow.hyprland
    property bool cleared: false
    property bool busy: false

    readonly property string stateFile: Platform.dataDir + "/desk.json"
    readonly property string helper: Quickshell.shellDir + "/desk.py"

    function toggle() {
        if (!available || busy) return;
        busy = true;
        job.mode = cleared ? "restore" : "clear";
        job.command = Platform.py(helper, [job.mode, stateFile], true);
        job.running = true;
    }

    Process {
        id: job
        property string mode: ""
        stdout: StdioCollector {
            onStreamFinished: {
                const n = parseInt(text.trim());
                if (job.mode === "status") { root.cleared = n === 1; return; }
                if (isNaN(n)) return;
                if (job.mode === "clear") {
                    root.cleared = n > 0 || root.cleared;
                    Spotify.say(n > 0 ? "Стол чист: убрано окон — " + n + ". Ещё раз — вернуть" : "Убирать нечего");
                } else {
                    root.cleared = false;
                    Spotify.say(n > 0 ? "Окна вернулись: " + n : "Окна уже на местах");
                }
            }
        }
        onExited: root.busy = false
    }

    // Windows hidden before a restart are still hidden: show the button as pressed.
    Component.onCompleted: if (available) {
        job.mode = "status";
        job.command = Platform.py(helper, ["status", stateFile], true);
        job.running = true;
    }
}
