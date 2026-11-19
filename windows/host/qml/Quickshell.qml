pragma Singleton
import QtQuick
import AfterglowHost

// The `Quickshell` singleton: env(), shellDir, clipboardText and the host's
// wallpaper switch come from QuickshellBase (host/qs_core.py); the screens are
// Qt Quick's, the only kind a Window's `screen` accepts.
QuickshellBase {
    readonly property var screens: Qt.application.screens
}
