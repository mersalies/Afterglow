import QtQuick

// Small glass chip under the clip chip: this song's lyrics timing, with buttons to
// bring the words earlier or later and to put them back. Shows while the pointer
// is over the window (when the song has synced lyrics) and for a moment after a
// nudge with [ or ].
Glass {
    id: root

    property bool hovered: false
    property bool flashing: false

    Connections {
        target: Lyrics
        function onNudgedChanged() { root.flashing = true; flashTimer.restart(); }
    }
    Timer {
        id: flashTimer
        interval: 2600
        onTriggered: root.flashing = false
    }

    radius: height / 2
    height: 40
    width: row.implicitWidth + 20
    color: Qt.rgba(Player.tint.r * 0.6, Player.tint.g * 0.6, Player.tint.b * 0.6, 0.85)
    opacity: Player.hasPlayer && Lyrics.synced && Config.showLyrics && (hovered || flashing) ? 1 : 0
    visible: opacity > 0.01
    Behavior on opacity { NumberAnimation { duration: 260 } }

    Row {
        id: row
        anchors.verticalCenter: parent.verticalCenter
        x: 12
        spacing: 6

        Icon {
            anchors.verticalCenter: parent.verticalCenter
            kind: "lyrics"
            size: 18
            color: Theme.textSecondary
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: "Текст " + Lyrics.offsetText(Lyrics.trackOffset)
            font.family: Theme.font
            font.pixelSize: 13
            font.weight: Font.DemiBold
            color: Theme.text
        }
        IconButton {
            anchors.verticalCenter: parent.verticalCenter
            icon: "minus"
            size: 30
            tooltip: "Слова позже ([)"
            onClicked: Lyrics.nudge(-0.25)
        }
        IconButton {
            anchors.verticalCenter: parent.verticalCenter
            icon: "plus"
            size: 30
            tooltip: "Слова раньше (])"
            onClicked: Lyrics.nudge(0.25)
        }
        IconButton {
            anchors.verticalCenter: parent.verticalCenter
            visible: Math.abs(Lyrics.trackOffset) > 0.001
            icon: "close"
            size: 30
            tooltip: "Вернуть как было"
            onClicked: Lyrics.resetOffset()
        }
    }
}
