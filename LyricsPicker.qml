import QtQuick

// "Другой текст": other versions of the playing song's lyrics from LRCLIB and
// NetEase, searched by artist and title (editable). A pick goes on screen at once
// and is kept as the user's own file, so it wins from then on; "Вернуть
// автоматический" drops it again.
Glass {
    id: root

    property bool open: false
    property var results: []
    property bool searching: false
    property string message: ""
    property int ticket: 0

    function show() {
        open = true;
        input.text = (Player.artist ? Player.artist.split(/,|&| feat\.?| ft\.?/i)[0].trim() + " " : "") + Lyrics.cleanTitle(Player.title);
        search();
        input.forceActiveFocus();
    }
    function hide() { open = false; input.focus = false; }

    function search() {
        const t = ++ticket;
        results = [];
        message = "";
        searching = true;
        Lyrics.findCandidates(input.text, (list, finished) => {
            if (t !== root.ticket) return;
            root.results = list;
            if (finished) {
                root.searching = false;
                if (!list.length) root.message = "Ничего не нашлось. Попробуй написать по-другому.";
            }
        });
    }

    // Close when the song changes: the list was for the one before.
    Connections {
        target: Lyrics
        function onKeyChanged() { root.hide(); }
    }

    radius: 18
    width: 460
    height: Math.min(520, col.implicitHeight + 32)
    // Denser than the menus: the big lyric lines behind must not show through the list.
    color: Qt.rgba(Player.tint.r * 0.35, Player.tint.g * 0.35, Player.tint.b * 0.35, 0.97)
    visible: opacity > 0.01
    opacity: open ? 1 : 0
    scale: open ? 1 : 0.94
    Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
    Behavior on scale { NumberAnimation { duration: 240; easing.type: Easing.OutBack; easing.overshoot: 1.1 } }

    MouseArea { anchors.fill: parent; onWheel: e => e.accepted = true }

    Column {
        id: col
        x: 16
        y: 16
        width: parent.width - 32
        spacing: 10

        Item {
            width: parent.width
            height: 26
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "Другой текст"
                font.family: Theme.font
                font.pixelSize: 16
                font.weight: Font.DemiBold
                color: Theme.text
            }
            IconButton {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                icon: "close"
                size: 28
                tooltip: "Закрыть (Esc)"
                onClicked: root.hide()
            }
        }

        Rectangle {
            width: parent.width
            height: 36
            radius: 10
            color: Qt.rgba(0, 0, 0, 0.22)
            border.width: input.activeFocus ? 1 : 0
            border.color: Player.accent
            Icon {
                x: 10
                anchors.verticalCenter: parent.verticalCenter
                kind: "search"
                size: 16
                color: Theme.textTertiary
            }
            TextInput {
                id: input
                anchors.fill: parent
                anchors.leftMargin: 34
                anchors.rightMargin: 12
                verticalAlignment: TextInput.AlignVCenter
                font.family: Theme.font
                font.pixelSize: 13
                color: Theme.text
                clip: true
                onAccepted: root.search()
                Keys.onEscapePressed: root.hide()
            }
        }

        Text {
            width: parent.width
            visible: text !== ""
            wrapMode: Text.WordWrap
            text: root.searching && root.results.length === 0 ? "Ищу в LRCLIB и NetEase…" : root.message
            font.family: Theme.font
            font.pixelSize: 12
            color: Theme.textSecondary
        }

        ListView {
            id: list
            width: parent.width
            height: Math.min(contentHeight, 340)
            clip: true
            spacing: 2
            model: root.results
            boundsBehavior: Flickable.StopAtBounds

            delegate: Rectangle {
                id: row
                required property var modelData
                width: list.width
                height: 50
                radius: 10
                color: area.containsMouse ? Theme.hover : "transparent"

                Column {
                    x: 10
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 20 - tag.width - 8
                    spacing: 2
                    Text {
                        width: parent.width
                        elide: Text.ElideRight
                        text: row.modelData.title
                        font.family: Theme.font
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                        color: Theme.text
                    }
                    Text {
                        width: parent.width
                        elide: Text.ElideRight
                        text: [row.modelData.artist, row.modelData.album, row.modelData.length > 0 ? Player.fmt(row.modelData.length) : ""]
                            .filter(x => x).join(" · ")
                        font.family: Theme.font
                        font.pixelSize: 11
                        color: Theme.textSecondary
                    }
                }
                Text {
                    id: tag
                    anchors.right: parent.right
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    text: row.modelData.from + (row.modelData.synced === true ? " · синхронный" : row.modelData.synced === false ? " · без таймингов" : "")
                    font.family: Theme.font
                    font.pixelSize: 11
                    color: row.modelData.synced === true ? Qt.lighter(Player.accent, 1.3) : Theme.textTertiary
                }
                MouseArea {
                    id: area
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Lyrics.choose(row.modelData, (ok, why) => {
                        if (ok) { root.hide(); Spotify.say("Текст заменён и запомнен для этой песни"); }
                        else root.message = why;
                    })
                }
            }
        }

        Text {
            visible: Lyrics.picked
            text: "Вернуть текст, найденный автоматически"
            font.family: Theme.font
            font.pixelSize: 12
            font.underline: back.containsMouse
            color: Theme.textSecondary
            MouseArea {
                id: back
                anchors.fill: parent
                anchors.margins: -4
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: { Lyrics.unpick(); root.hide(); }
            }
        }
    }
}
