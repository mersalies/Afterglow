import QtQuick

// Shown at the top while two kinds of player play at once (Spotify and a YouTube
// tab, say): a button per player. A click keeps that one and pauses the others;
// "оставить оба" keeps them all playing and only shows the picked one.
Glass {
    id: root

    readonly property var keys: Player.conflict
    readonly property bool shown: keys.length > 1

    radius: height / 2
    height: 44
    width: row.implicitWidth + 24
    color: Qt.rgba(Player.tint.r * 0.45, Player.tint.g * 0.45, Player.tint.b * 0.45, 0.94)
    opacity: shown ? 1 : 0
    visible: opacity > 0.01
    scale: shown ? 1 : 0.94
    Behavior on opacity { NumberAnimation { duration: 220 } }
    Behavior on scale { NumberAnimation { duration: 260; easing.type: Easing.OutBack } }

    Row {
        id: row
        x: 14
        anchors.verticalCenter: parent.verticalCenter
        spacing: 8

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: "Играют сразу " + root.keys.length + (root.keys.length > 4 ? " плееров" : " плеера") + ". Слушать:"
            font.family: Theme.font
            font.pixelSize: 13
            font.weight: Font.DemiBold
            color: Theme.text
        }

        Repeater {
            model: root.keys
            Rectangle {
                id: pick
                required property string modelData
                anchors.verticalCenter: parent.verticalCenter
                height: 32
                width: pickRow.implicitWidth + 18
                radius: 16
                color: pickArea.containsMouse ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(0, 0, 0, 0.2)
                border.width: 1
                border.color: Player.followKey === modelData ? Qt.rgba(1, 1, 1, 0.4) : Theme.hairline
                Row {
                    id: pickRow
                    anchors.centerIn: parent
                    spacing: 6
                    PlatformBadge { platform: pick.modelData; size: 20; anchors.verticalCenter: parent.verticalCenter }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: Player.sourceName(pick.modelData, Player.playerFor(pick.modelData))
                        font.family: Theme.font
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                        color: Theme.text
                    }
                }
                MouseArea {
                    id: pickArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Player.hearOnly(pick.modelData)
                }
            }
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: root.keys.length > 2 ? "оставить все" : "оставить оба"
            font.family: Theme.font
            font.pixelSize: 12
            font.underline: both.containsMouse
            color: Theme.textSecondary
            MouseArea {
                id: both
                anchors.fill: parent
                anchors.margins: -6
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Player.followBoth(Player.followKey || Player.sourceKey(Player.active))
            }
        }
    }
}
