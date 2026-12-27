import QtQuick

// During an instrumental stretch: a music note and the seconds left until the
// next line is sung, over a thin bar that melts away towards it.
Item {
    id: root

    property real fontSize: 22
    readonly property bool shown: Lyrics.interlude

    implicitWidth: Math.max(row.implicitWidth, fontSize * 5)
    implicitHeight: row.implicitHeight + fontSize * 0.6
    opacity: shown ? 1 : 0
    visible: opacity > 0.01
    Behavior on opacity { NumberAnimation { duration: 400; easing.type: Easing.OutCubic } }

    Row {
        id: row
        anchors.horizontalCenter: parent.horizontalCenter
        spacing: root.fontSize * 0.4

        Text {
            text: "♪"
            font.family: Theme.font
            font.pixelSize: root.fontSize * 1.2
            color: Player.accent
            anchors.verticalCenter: parent.verticalCenter
            // A slow breath with the music.
            scale: 1 + (Player.isPlaying ? Audio.bass * 0.25 : 0)
            Behavior on scale { NumberAnimation { duration: 120 } }
        }
        Text {
            // Whole seconds, rounded up: 3, 2, 1 and the line comes in.
            text: Math.ceil(Lyrics.interludeLeft)
            font.family: Theme.font
            font.pixelSize: root.fontSize
            font.weight: Font.DemiBold
            font.features: { "tnum": 1 }
            color: Theme.text
            anchors.verticalCenter: parent.verticalCenter
        }
    }

    Rectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        height: 3
        radius: 1.5
        width: root.implicitWidth * Lyrics.interludeFrac
        color: Player.accent
        opacity: 0.8
    }
}
