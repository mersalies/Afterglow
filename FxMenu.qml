import QtQuick

// In-window menu of sound effects (LocalPlayer.effects) for the tracks Afterglow
// plays itself. The pick stays on for the next tracks until switched off.
Glass {
    id: root

    property bool open: false
    signal picked

    readonly property var notes: ({
        "none": "Как в оригинале",
        "nightcore": "Быстрее и выше, ×1,25",
        "slowed": "Медленнее и ниже, ×0,85, с эхом зала",
        "8d": "Звук плавно ходит вокруг головы",
        "bass": "Больше низов",
        "echo": "Повторы в конце фраз"
    })
    // Spotify plays in its own app: its sound cannot be changed from outside.
    readonly property bool usable: Player.local || !Player.hasPlayer

    radius: 18
    width: 300
    height: col.implicitHeight + 16
    color: Theme.menuColor(0.92)

    MouseArea { anchors.fill: parent; onWheel: e => e.accepted = true }

    visible: opacity > 0.01
    opacity: open ? 1 : 0
    scale: open ? 1 : 0.92
    transformOrigin: Item.BottomRight
    Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
    Behavior on scale { NumberAnimation { duration: 260; easing.type: Easing.OutBack; easing.overshoot: 1.2 } }

    Column {
        id: col
        x: 8
        y: 8
        width: parent.width - 16
        spacing: 2

        Text {
            x: 8
            width: parent.width - 16
            topPadding: 4
            bottomPadding: 6
            wrapMode: Text.WordWrap
            text: LocalPlayer.rendering ? "Готовлю эффект…"
                : root.usable ? "Звук для треков, которые играет Afterglow: YouTube, SoundCloud, свои файлы."
                : "Сейчас играет " + Player.sourceName(Player.source, null) + ": его звук отсюда не изменить. Эффект включится на треках, которые играет Afterglow."
            font.family: Theme.font
            font.pixelSize: 12
            color: Theme.textSecondary
        }

        Repeater {
            model: LocalPlayer.effects
            Item {
                id: entry
                required property var modelData
                readonly property bool selected: LocalPlayer.fx === modelData[0]
                width: col.width
                height: 46

                Rectangle {
                    anchors.fill: parent
                    radius: 12
                    color: entry.selected ? Qt.rgba(1, 1, 1, 0.12) : area.containsMouse ? Theme.hover : "transparent"
                    Behavior on color { ColorAnimation { duration: Theme.quick } }
                }
                Column {
                    x: 14
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 50
                    spacing: 1
                    Text {
                        text: entry.modelData[1]
                        font.family: Theme.font
                        font.pixelSize: 14
                        font.weight: Font.DemiBold
                        color: Theme.text
                    }
                    Text {
                        width: parent.width
                        elide: Text.ElideRight
                        text: root.notes[entry.modelData[0]] ?? ""
                        font.family: Theme.font
                        font.pixelSize: 12
                        color: Theme.textSecondary
                    }
                }
                Icon {
                    anchors.right: parent.right
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    kind: "check"
                    size: 18
                    color: "white"
                    opacity: entry.selected ? 1 : 0
                }
                MouseArea {
                    id: area
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        Config.soundFx = entry.modelData[0];
                        root.picked();
                    }
                }
            }
        }
    }
}
