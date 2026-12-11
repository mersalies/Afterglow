import QtQuick

// In-window menu of the window's looks: one place to switch the view and the
// stage's way of showing covers (it replaces three separate buttons).
Glass {
    id: root

    property bool open: false
    signal picked

    // [id, name, hint]; pick() and isOn() say what each one does.
    readonly property var entries: [
        ["lyrics", "Сцена", "Слова песни по центру"],
        ["arc", "Витрина · дуга", "Обложки дугой, без панелей"],
        ["dial", "Витрина · диск", "Обложка диском, очередь вокруг"],
        ["solo", "Витрина · одна обложка", "Обложка и строка текста"],
        ["covers", "Обложки", "Карусель между панелями"]
    ]
    function isOn(id) {
        if (id === "lyrics" || id === "covers") return Config.view === id;
        if (Config.view !== "stage") return false;
        if (id === "solo") return Config.stageFocus;
        return !Config.stageFocus && (Config.stageStyle === "dial" ? "dial" : "arc") === id;
    }
    function pick(id) {
        if (id === "lyrics" || id === "covers") Config.view = id;
        else {
            Config.view = "stage";
            Config.stageFocus = id === "solo";
            if (id !== "solo") Config.stageStyle = id;
        }
        Spotify.say("Вид: " + entries.find(x => x[0] === id)[1]);
    }

    radius: 18
    width: 300
    height: list.implicitHeight + 16
    color: Theme.menuColor(0.92)

    // Swallow clicks and wheel in the gaps so nothing behind the menu reacts.
    MouseArea { anchors.fill: parent; onWheel: e => e.accepted = true }

    visible: opacity > 0.01
    opacity: open ? 1 : 0
    scale: open ? 1 : 0.92
    transformOrigin: Item.BottomRight
    Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
    Behavior on scale { NumberAnimation { duration: 260; easing.type: Easing.OutBack; easing.overshoot: 1.2 } }

    Column {
        id: list
        x: 8
        y: 8
        width: parent.width - 16
        spacing: 2

        Repeater {
            model: root.entries
            Item {
                id: entry
                required property var modelData
                readonly property bool selected: root.isOn(modelData[0])
                width: list.width
                height: 50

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
                        text: entry.modelData[2]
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
                        root.pick(entry.modelData[0]);
                        root.picked();
                    }
                }
            }
        }
    }
}
