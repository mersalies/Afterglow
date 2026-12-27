import QtQuick

// A small Image whose `art` may be a web address: shown from the cover cache.
Image {
    id: root

    property string art
    property int tries: 0

    fillMode: Image.PreserveAspectCrop
    asynchronous: true

    function show() {
        source = Art.known(art);
        if (art !== "" && String(source) === "") Art.want(art);
    }
    onArtChanged: { tries = 0; show(); }
    // A cached file that is gone or broken: once more from the web.
    onStatusChanged: if (status === Image.Error && Art.remote(art) && tries++ < 1) { Art.forget(art); Qt.callLater(show); }

    Connections {
        target: Art
        function onReady(url, file) { if (url === root.art && file !== "") root.source = file; }
    }
}
