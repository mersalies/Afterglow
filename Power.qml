pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Light mode: on battery or in the system's power saver Afterglow does less —
// no sparks, the glow's colours hold still, the spectrum reader runs slower and
// clips stay off (the cover shows instead). `Config.lightMode` decides:
// "auto" (battery / power saver), "on" (always), "off" (never).
//
// Asked every 30 s (and at start): on Linux sysfs power supplies and
// powerprofilesctl / platform_profile, on Windows GetSystemPowerStatus.
Singleton {
    id: root

    property bool onBattery: false
    property bool saver: false

    readonly property bool light: Config.lightMode === "on"
        || (Config.lightMode !== "off" && (onBattery || saver))
    // Why light mode is on, for the settings.
    readonly property string reason: Config.lightMode === "on" ? "включён вручную"
        : !light ? "" : onBattery && saver ? "на батарее, энергосбережение"
        : onBattery ? "на батарее" : "энергосбережение"

    // Battery present and no mains / USB supply online -> on battery.
    // Power saver: power-profiles-daemon, or the firmware's low-power profile.
    readonly property var linuxCommand: ["sh", "-c",
        'bat=0; ac=0; ' +
        'for d in /sys/class/power_supply/*; do t=$(cat "$d/type" 2>/dev/null); ' +
        'case "$t" in Battery) [ "$(cat "$d/scope" 2>/dev/null)" = Device ] || bat=1;; ' +
        'Mains|USB*) [ "$(cat "$d/online" 2>/dev/null)" = 1 ] && ac=1;; esac; done; ' +
        'b=0; [ $bat = 1 ] && [ $ac = 0 ] && b=1; ' +
        'p=$(powerprofilesctl get 2>/dev/null || cat /sys/firmware/acpi/platform_profile 2>/dev/null); ' +
        's=0; case "$p" in power-saver|low-power|quiet) s=1;; esac; ' +
        'echo "$b $s"']

    Process {
        id: probe
        command: Platform.windows ? Platform.sys(["power"]) : root.linuxCommand
        stdout: StdioCollector {
            onStreamFinished: {
                const m = /^(\d)\s+(\d)/.exec(text.trim());
                if (!m) return;
                root.onBattery = m[1] === "1";
                root.saver = m[2] === "1";
            }
        }
    }
    Timer {
        running: true
        interval: 30000
        repeat: true
        triggeredOnStart: true
        onTriggered: if (!probe.running) probe.running = true
    }
    // Ask again at once when the setting changes, so the switch answers immediately.
    Connections {
        target: Config
        function onLightModeChanged() { if (!probe.running) probe.running = true; }
    }
}
