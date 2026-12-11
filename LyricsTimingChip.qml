import QtQuick

// Small glass chip under the clip chip: this song's lyrics timing, with buttons to
// bring the words earlier or later and to put them back, and "Другой текст" to
// pick another version. Shows while the pointer is over the window and for a
// moment after a nudge with [ or ].
Glass {
    id: root

    property bool hovered: false
    property bool flashing: false
    signal pickClicked

    readonly property bool timed: Lyrics.status === "ready" && Lyrics.synced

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
    opacity: Player.hasPlayer && Player.title !== "" && Lyrics.status !== "loading" && Lyrics.status !== "idle"
        && Config.showLyrics && (hovered || flashing) ? 1 : 0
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
            text: root.timed ? "Текст " + Lyrics.offsetText(Lyrics.trackOffset)
                : Lyrics.status === "none" ? "Текста не нашлось" : "Текст без таймингов"
            font.family: Theme.font
            font.pixelSize: 13
            font.weight: Font.DemiBold
            color: Theme.text
        }
        IconButton {
            anchors.verticalCenter: parent.verticalCenter
            visible: root.timed
            icon: "minus"
            size: 30
            tooltip: "Слова позже ([)"
            onClicked: Lyrics.nudge(-0.25)
        }
        IconButton {
            anchors.verticalCenter: parent.verticalCenter
            visible: root.timed
            icon: "plus"
            size: 30
            tooltip: "Слова раньше (])"
            onClicked: Lyrics.nudge(0.25)
        }
        IconButton {
            anchors.verticalCenter: parent.verticalCenter
            visible: root.timed && Math.abs(Lyrics.trackOffset) > 0.001
            icon: "close"
            size: 30
            tooltip: "Вернуть как было"
            onClicked: Lyrics.resetOffset()
        }
        IconButton {
            anchors.verticalCenter: parent.verticalCenter
            icon: "search"
            size: 30
            toggled: Lyrics.picked
            tooltip: Lyrics.picked ? "Текст выбран вручную. Другой текст (T)" : "Другой текст (T)"
            onClicked: root.pickClicked()
        }
    }
}
