import QtQuick
import QtQuick.Effects

// Quickshell.Widgets.ClippingRectangle: a Rectangle whose children are clipped
// to its rounded shape. The border is drawn again above the content.
Rectangle {
    id: r

    default property alias content: inner.data
    property bool contentUnderBorder: false

    Item {
        id: inner
        anchors.fill: parent
        clip: r.radius <= 0
        layer.enabled: r.radius > 0
        layer.effect: MultiEffect {
            maskEnabled: true
            maskSource: shape
            maskThresholdMin: 0.5
            maskSpreadAtMin: 1.0
        }
    }

    Rectangle {
        id: shape
        anchors.fill: parent
        radius: r.radius
        visible: false
        layer.enabled: true
        layer.smooth: true
    }

    Rectangle {
        anchors.fill: parent
        visible: !r.contentUnderBorder && r.border.width > 0
        radius: r.radius
        color: "transparent"
        border.width: r.border.width
        border.color: r.border.color
    }
}
