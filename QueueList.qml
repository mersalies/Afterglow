import QtQuick

// What plays next. Two cases:
//  - Afterglow's queue drives playback: what plays now, then the upcoming tracks
//    with up / down / remove on hover; click a row to play it.
//  - Spotify plays by itself (a playlist, liked songs...): "Играет из …", the
//    playing track and Spotify's real next tracks, in Spotify's (shuffled) order.
//    Afterglow's own queue, if any, waits below as "Отложено".
Item {
    id: root

    signal addRequested

    function sourceLabel(t) { return Player.sourceName(t.source, null); }

    // Spotify leads: the list follows it, our queue is set aside.
    readonly property bool followSpotify: Queue.spotifyLeads
    property bool parkedOpen: false

    component Caption: Text {
        leftPadding: 8
        font.family: Theme.font
        font.pixelSize: 12
        font.weight: Font.DemiBold
        color: Theme.textTertiary
        elide: Text.ElideRight
    }

    component Link: Text {
        id: link
        signal activated
        font.family: Theme.font
        font.pixelSize: 12
        color: linkArea.containsMouse ? Theme.text : Theme.textTertiary
        MouseArea {
            id: linkArea
            anchors.fill: parent
            anchors.margins: -6
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: link.activated()
        }
    }

    component Wide: Rectangle {
        id: wide
        property string icon
        property string label
        signal activated
        width: parent.width
        height: 40
        radius: 20
        color: wideArea.containsMouse ? Theme.pressed : Theme.hover
        Row {
            anchors.centerIn: parent
            spacing: 6
            Icon { anchors.verticalCenter: parent.verticalCenter; kind: wide.icon; size: 16; color: Theme.text }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: wide.label
                font.family: Theme.font
                font.pixelSize: 13
                font.weight: Font.DemiBold
                color: Theme.text
            }
        }
        MouseArea {
            id: wideArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: wide.activated()
        }
    }

    ListView {
        id: list
        anchors.fill: parent
        clip: true
        spacing: 2
        boundsBehavior: Flickable.StopAtBounds
        model: root.followSpotify ? Spotify.queue : Queue.items

        add: Transition { NumberAnimation { properties: "opacity"; from: 0; to: 1; duration: 250 } }
        displaced: Transition { NumberAnimation { properties: "y"; duration: 250; easing.type: Easing.OutCubic } }
        remove: Transition { NumberAnimation { properties: "opacity"; to: 0; duration: 180 } }

        header: Column {
            width: list.width
            spacing: 4

            // ---- Spotify leads
            Caption {
                visible: root.followSpotify
                width: parent.width
                text: Spotify.context ? "Играет из: " + Spotify.context.name : "Сейчас в Spotify"
            }
            TrackRow {
                visible: root.followSpotify
                width: parent.width
                title: Player.title
                subtitle: Player.artist
                art: Player.localArt || Player.artUrl
                active: true
            }

            // ---- Our queue leads
            Caption {
                visible: Queue.active && Queue.current !== null
                text: "Сейчас"
            }
            TrackRow {
                visible: Queue.active && Queue.current !== null
                width: parent.width
                title: Queue.current?.title ?? ""
                subtitle: Queue.current ? [Queue.current.artist, root.sourceLabel(Queue.current)].filter(s => s).join("  ·  ") : ""
                art: Queue.current?.art ?? ""
                active: true
            }

            // The queue is parked and nothing else is followed.
            Wide {
                visible: !root.followSpotify && !Queue.active && Queue.items.length > 0
                icon: "play"
                label: "Играть очередь"
                onActivated: Queue.resume()
            }

            Item {
                width: parent.width
                height: 26
                visible: root.followSpotify ? Spotify.queue.length > 0 : Queue.items.length > 0
                Caption {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.followSpotify ? "Дальше в Spotify" : "Далее · " + Queue.items.length
                }
                Link {
                    visible: !root.followSpotify
                    anchors.right: parent.right
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Очистить"
                    onActivated: Queue.clear()
                }
            }
        }

        delegate: TrackRow {
            required property var modelData
            required property int index
            width: ListView.view.width
            title: modelData.title
            subtitle: root.followSpotify ? modelData.artist
                : [modelData.artist, root.sourceLabel(modelData), modelData.auto ? "из любимых" : ""].filter(s => s).join("  ·  ")
            art: modelData.art
            opacity: modelData.auto ? 0.8 : 1
            editable: !root.followSpotify
            nextable: root.followSpotify
            onClicked: root.followSpotify ? Spotify.playNext(modelData) : Queue.playAt(index)
            onQueuedNext: Queue.addNext(modelData)
            onMovedUp: Queue.move(index, -1)
            onMovedDown: Queue.move(index, 1)
            onRemoved: Queue.remove(index)
        }

        footer: Column {
            width: list.width
            spacing: 2
            topPadding: 8

            // ---- Our queue, set aside while Spotify plays a playlist
            Item {
                width: parent.width
                height: 30
                visible: root.followSpotify && Queue.items.length > 0
                Row {
                    anchors.verticalCenter: parent.verticalCenter
                    leftPadding: 4
                    spacing: 2
                    Icon {
                        anchors.verticalCenter: parent.verticalCenter
                        kind: "chevron"
                        size: 16
                        color: Theme.textTertiary
                        rotation: root.parkedOpen ? 0 : -90
                        Behavior on rotation { NumberAnimation { duration: Theme.quick } }
                    }
                    Caption {
                        anchors.verticalCenter: parent.verticalCenter
                        leftPadding: 2
                        text: "Отложено · " + Queue.items.length
                    }
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.parkedOpen = !root.parkedOpen
                }
                Link {
                    anchors.right: parent.right
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Очистить"
                    onActivated: Queue.clear()
                }
            }
            Wide {
                visible: root.followSpotify && root.parkedOpen && Queue.items.length > 0
                icon: "play"
                label: "Играть очередь"
                onActivated: Queue.resume()
            }
            Repeater {
                model: root.followSpotify && root.parkedOpen ? Queue.items : []
                TrackRow {
                    required property var modelData
                    required property int index
                    width: list.width
                    title: modelData.title
                    subtitle: [modelData.artist, root.sourceLabel(modelData)].filter(s => s).join("  ·  ")
                    art: modelData.art
                    opacity: 0.75
                    editable: true
                    onClicked: Queue.playAt(index)
                    onMovedUp: Queue.move(index, -1)
                    onMovedDown: Queue.move(index, 1)
                    onRemoved: Queue.remove(index)
                }
            }

            Item { width: 1; height: 6 }

            Wide {
                height: 44
                radius: 22
                icon: "search"
                label: "Найти и добавить треки"
                onActivated: root.addRequested()
            }
        }
    }

    Text {
        anchors.centerIn: parent
        width: parent.width - 32
        visible: !root.followSpotify && Queue.items.length === 0 && !Queue.active
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        text: "Очередь пуста. Добавь треки из Spotify, YouTube или SoundCloud, и Afterglow сыграет их по порядку."
        font.family: Theme.font
        font.pixelSize: 13
        lineHeight: 1.3
        color: Theme.textSecondary
    }
}
