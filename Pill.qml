import QtQuick

// Small rounded action: icon + label.
Rectangle {
    id: pill

    property string icon
    property string label
    property bool lit: false      // on: tinted with the cover's colour
    signal clicked

    height: 32
    width: row.implicitWidth + 24
    radius: 16
    color: lit ? Qt.rgba(Player.accent.r, Player.accent.g, Player.accent.b, area.containsMouse ? 0.5 : 0.36)
        : area.containsMouse ? Theme.pressed : Theme.hover
    Behavior on color { ColorAnimation { duration: Theme.quick } }

    Row {
        id: row
        anchors.centerIn: parent
        spacing: 6
        Icon { anchors.verticalCenter: parent.verticalCenter; kind: pill.icon; size: 15; color: Theme.text }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: pill.label
            font.family: Theme.font
            font.pixelSize: 12
            font.weight: Font.DemiBold
            color: Theme.text
        }
    }

    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: pill.clicked()
    }
}
