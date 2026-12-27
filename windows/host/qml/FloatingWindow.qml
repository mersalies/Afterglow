import QtQuick
import QtQuick.Window
import Quickshell

// Quickshell's FloatingWindow on Windows: a frameless, translucent top-level
// window with its own resize edges (the app draws its own chrome and moves
// itself with startSystemMove()). The host can turn it into the desktop
// wallpaper (host/windowing.py), which hides the edges.
Window {
    id: w

    property real implicitWidth: 800
    property real implicitHeight: 600
    property size minimumSize: Qt.size(0, 0)
    property size maximumSize: Qt.size(16777215, 16777215)
    // Set by the host while the window is the wallpaper.
    property bool hostWallpaper: false
    signal closed()

    width: implicitWidth
    height: implicitHeight
    minimumWidth: minimumSize.width
    minimumHeight: minimumSize.height
    maximumWidth: maximumSize.width
    maximumHeight: maximumSize.height
    flags: Qt.Window | Qt.FramelessWindowHint
    visible: true
    onClosing: w.closed()

    Component.onCompleted: Quickshell.registerWindow(w, "floating")

    // ---- Resize edges and corners (above the content)

    component Edge: MouseArea {
        required property int edges
        z: 100000
        enabled: !w.hostWallpaper && w.visibility !== Window.Maximized && w.visibility !== Window.FullScreen
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton
        onPressed: w.startSystemResize(edges)
    }
    readonly property int grip: 6

    Edge { edges: Qt.LeftEdge; x: 0; y: w.grip; width: w.grip; height: w.height - 2 * w.grip; cursorShape: Qt.SizeHorCursor }
    Edge { edges: Qt.RightEdge; x: w.width - w.grip; y: w.grip; width: w.grip; height: w.height - 2 * w.grip; cursorShape: Qt.SizeHorCursor }
    Edge { edges: Qt.TopEdge; x: w.grip; y: 0; width: w.width - 2 * w.grip; height: w.grip; cursorShape: Qt.SizeVerCursor }
    Edge { edges: Qt.BottomEdge; x: w.grip; y: w.height - w.grip; width: w.width - 2 * w.grip; height: w.grip; cursorShape: Qt.SizeVerCursor }
    Edge { edges: Qt.TopEdge | Qt.LeftEdge; x: 0; y: 0; width: w.grip * 2; height: w.grip * 2; cursorShape: Qt.SizeFDiagCursor }
    Edge { edges: Qt.BottomEdge | Qt.RightEdge; x: w.width - 2 * w.grip; y: w.height - 2 * w.grip; width: w.grip * 2; height: w.grip * 2; cursorShape: Qt.SizeFDiagCursor }
    Edge { edges: Qt.TopEdge | Qt.RightEdge; x: w.width - 2 * w.grip; y: 0; width: w.grip * 2; height: w.grip * 2; cursorShape: Qt.SizeBDiagCursor }
    Edge { edges: Qt.BottomEdge | Qt.LeftEdge; x: 0; y: w.height - 2 * w.grip; width: w.grip * 2; height: w.grip * 2; cursorShape: Qt.SizeBDiagCursor }
}
