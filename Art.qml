pragma Singleton
import QtQuick
import Quickshell

// Covers from the web, as files in ~/.cache/afterglow/art. Images never load an
// http address themselves (see Net.qml): they ask here and are told through
// `ready` when the file is there. Newest asked first, so what is on screen now
// goes before what was scrolled past.
Singleton {
    id: root

    readonly property string dir: Platform.cacheDir + "/art"
    property var files: ({})       // web address -> file:// URL
    property var queue: []         // addresses waiting, newest last
    property var busy: ({})
    property var broken: ({})      // addresses whose saved file did not open
    property int running: 0

    // file: a file:// URL, "" when the cover could not be had.
    signal ready(string url, string file)

    function hash(s) {
        let h = 5381;
        for (let i = 0; i < s.length; i++) h = ((h << 5) + h + s.charCodeAt(i)) | 0;
        return (h >>> 0).toString(16);
    }
    function remote(url) { return /^https?:/.test(url); }
    // What an Image can show right now: "" for a cover that is not here yet.
    function known(url) { return remote(url) ? (files[url] ?? "") : url; }

    function want(url) {
        if (!remote(url) || busy[url]) return;
        const i = queue.indexOf(url);
        if (i >= 0) queue.splice(i, 1);
        queue.push(url);
        if (queue.length > 200) ready(queue.shift(), "");
        pump();
    }
    // The file is gone (cache cleared) or broken: fetch it again next time.
    function forget(url) {
        if (!remote(url)) return;
        delete files[url];
        broken[url] = true;
    }

    function pump() {
        while (running < 6 && queue.length > 0) {
            const url = queue.pop();
            busy[url] = true;
            running++;
            const fresh = broken[url] === true;
            delete broken[url];
            Net.cover(url, dir + "/" + hash(url), fresh, path => {
                delete root.busy[url];
                root.running--;
                const file = path ? Platform.fileUrl(path) : "";
                if (file) root.files[url] = file;
                root.ready(url, file);
                root.pump();
            });
        }
    }
}
