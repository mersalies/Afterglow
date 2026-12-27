pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Every web request of the app goes through net.py, a helper that stays running.
// Not through Qt (XMLHttpRequest, Image with an http address): Qt 6.12's HTTP/2
// code crashes the whole program when a connection breaks half-way. If the helper
// dies, its requests are answered as failed and the next one starts it again.
Singleton {
    id: root

    property int lastId: 0
    property var waiting: ({})     // id -> callback(answer or null)
    property var outbox: []        // lines written before the helper was up
    property bool up: false

    // cb(status, body, retryAfter); status 0 = no answer.
    function request(req, cb) {
        send(req, r => cb(r?.status ?? 0, r?.body ?? "", r?.retryAfter ?? ""));
    }
    // cb(path of the saved cover, "" when it could not be had)
    // `fresh`: the saved one is broken, do not reuse it.
    function cover(url, file, fresh, cb) {
        send({ art: url, file, fresh, limit: Cache.limitBytes(Config.artCacheMB) }, r => cb(r?.file ?? ""));
    }

    function send(req, cb) {
        const id = ++lastId;
        waiting[id] = cb;
        const line = JSON.stringify(Object.assign({ id }, req)) + "\n";
        if (up) { helper.write(line); return; }
        outbox.push(line);
        if (!helper.running && !again.running) helper.running = true;
    }

    function receive(line) {
        let r;
        try { r = JSON.parse(line); } catch (e) { return; }
        const cb = waiting[r.id];
        delete waiting[r.id];
        if (cb) cb(r);
    }

    Process {
        id: helper
        command: Platform.py(Quickshell.shellDir + "/net.py", [], true)
        stdinEnabled: true
        stdout: SplitParser { onRead: line => root.receive(line) }
        onStarted: {
            root.up = true;
            const lines = root.outbox;
            root.outbox = [];
            for (const l of lines) helper.write(l);
        }
        onExited: root.down()
        // A program that cannot be started at all may never report an exit.
        onRunningChanged: if (!running) root.down()
    }
    function down() {
        if (again.running) return;     // both signals come for one stop
        console.warn("Afterglow: the network helper stopped");
        up = false;
        outbox = [];
        const cbs = Object.values(waiting);
        waiting = {};
        again.restart();
        for (const cb of cbs) try { cb(null); } catch (e) { console.warn("Afterglow:", e); }
    }
    // Not at once: a helper that cannot start must not be started in a tight loop.
    Timer {
        id: again
        interval: 2000
        onTriggered: if (root.outbox.length > 0) helper.running = true
    }
}
