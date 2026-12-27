import QtQuick
import QtQuick.Window
import org.kde.layershell as LayerShell

// Probe: the edge glow as a layer-shell surface without Quickshell. The shader is
// Afterglow's own (shaders/edge.frag.qsb).
Window {
    id: win

    property color colorA: "#00ff66"
    property color colorB: "#ff00cc"
    property string shader
    property int frames: 0

    visible: false      // glow.py puts it on its screen first
    color: "transparent"
    flags: Qt.FramelessWindowHint | Qt.WindowTransparentForInput | Qt.WindowDoesNotAcceptFocus

    LayerShell.Window.scope: "afterglow-probe"
    LayerShell.Window.layer: LayerShell.Window.LayerOverlay
    LayerShell.Window.anchors: LayerShell.Window.AnchorTop | LayerShell.Window.AnchorBottom
        | LayerShell.Window.AnchorLeft | LayerShell.Window.AnchorRight
    LayerShell.Window.exclusionZone: -1
    LayerShell.Window.keyboardInteractivity: LayerShell.Window.KeyboardInteractivityNone

    onFrameSwapped: frames++

    ShaderEffect {
        anchors.fill: parent
        property size size: Qt.size(width, height)
        property real radius: 14
        property real inset: 1.5
        property real lineWidth: 3.3
        property real gain: 1
        property real halo: 16
        property real flash: 0
        property color colorA: win.colorA
        property color colorB: win.colorB
        property real sides: 0
        property real pulse: 0
        property real phase: 0
        SequentialAnimation on pulse {
            loops: Animation.Infinite
            NumberAnimation { to: 1; duration: 120; easing.type: Easing.OutQuad }
            NumberAnimation { to: 0; duration: 380 }
        }
        NumberAnimation on phase { from: 0; to: 1; duration: 12000; loops: Animation.Infinite }
        fragmentShader: win.shader
    }
}
