import QtQuick
import QtQuick.Window
import Quickshell

// Quickshell's PanelWindow on Windows, enough for the edge glow: a frameless,
// always-on-top, click-through window that covers its screen (or a strip along
// the anchored edges), never takes focus and stays off the taskbar.
Window {
    id: w

    component Anchors: QtObject {
        property bool top
        property bool bottom
        property bool left
        property bool right
    }
    component Margins: QtObject {
        property real top
        property real bottom
        property real left
        property real right
    }
    readonly property Anchors anchors: Anchors {}
    readonly property Margins margins: Margins {}
    property int exclusionMode: 0
    property int exclusiveZone: 0
    property var mask: null
    property real implicitWidth: 0
    property real implicitHeight: 0

    readonly property rect area: screen ? Qt.rect(screen.virtualX, screen.virtualY, screen.width, screen.height) : Qt.rect(0, 0, 800, 600)
    readonly property bool fillsWidth: anchors.left && anchors.right
    readonly property bool fillsHeight: anchors.top && anchors.bottom

    x: area.x + (fillsWidth || anchors.left ? margins.left : anchors.right ? area.width - width - margins.right : (area.width - width) / 2)
    y: area.y + (fillsHeight || anchors.top ? margins.top : anchors.bottom ? area.height - height - margins.bottom : (area.height - height) / 2)
    width: fillsWidth ? area.width - margins.left - margins.right : implicitWidth
    height: fillsHeight ? area.height - margins.top - margins.bottom : implicitHeight

    flags: Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.Tool
        | Qt.WindowTransparentForInput | Qt.WindowDoesNotAcceptFocus
    color: "transparent"
    visible: true

    Component.onCompleted: Quickshell.registerWindow(w, "panel")
}
